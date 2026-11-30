// AVCodec surfaces are platform resources, not protocol state. No media logging.
#include <multimedia/player_framework/native_avcodec_videoencoder.h>
#include <multimedia/player_framework/native_avcodec_videodecoder.h>
#include <multimedia/player_framework/native_avbuffer.h>
#include <multimedia/player_framework/native_avformat.h>
#include <multimedia/player_framework/native_avcapability.h>
#include <native_window/external_window.h>
#include <atomic>
#include <cstdint>
#include <cstring>
#include <cstdlib>
#include <deque>
#include <map>
#include <memory>
#include <mutex>
#include <vector>

namespace {
constexpr size_t MAX_FRAME = 2 * 1024 * 1024;
struct Input { uint32_t index; OH_AVBuffer *buffer; };
struct Packet { std::vector<uint8_t> data; int64_t pts; bool key; };
struct Video {
    OH_AVCodec *encoder = nullptr, *decoder = nullptr;
    OHNativeWindow *camera = nullptr, *display = nullptr;
    std::mutex mutex, api;
    std::atomic<bool> closing{false};
    std::atomic<int> error{0};
    std::deque<std::vector<uint8_t>> encoded;
    std::vector<uint8_t> config;
    std::deque<Input> inputs;
    std::deque<Packet> packets;
    bool awaitingKey = true;
    ~Video() { close(); }
    void close() {
        if (closing.exchange(true)) return;
        // Never hold the queue lock while waiting for callbacks to finish.
        if (encoder) { OH_VideoEncoder_Stop(encoder); OH_VideoEncoder_Destroy(encoder); encoder = nullptr; }
        if (decoder) { OH_VideoDecoder_Stop(decoder); OH_VideoDecoder_Destroy(decoder); decoder = nullptr; }
        if (camera) { OH_NativeWindow_DestroyNativeWindow(camera); camera = nullptr; }
        if (display) { OH_NativeWindow_DestroyNativeWindow(display); display = nullptr; }
        std::lock_guard<std::mutex> lock(mutex);
        encoded.clear(); config.clear(); inputs.clear(); packets.clear();
    }
    void feed() {
        while (!closing.load()) {
            Input input; Packet packet;
            {
                std::lock_guard<std::mutex> lock(mutex);
                if (inputs.empty() || packets.empty()) return;
                input = inputs.front(); inputs.pop_front(); packet = std::move(packets.front()); packets.pop_front();
            }
            const auto capacity = OH_AVBuffer_GetCapacity(input.buffer);
            auto *address = OH_AVBuffer_GetAddr(input.buffer);
            if (!address || packet.data.size() > static_cast<size_t>(capacity < 0 ? 0 : capacity)) { error.store(1); return; }
            memcpy(address, packet.data.data(), packet.data.size());
            OH_AVCodecBufferAttr attr{}; attr.size = static_cast<int32_t>(packet.data.size()); attr.pts = packet.pts;
            attr.flags = packet.key ? AVCODEC_BUFFER_FLAGS_SYNC_FRAME : AVCODEC_BUFFER_FLAGS_NONE;
            if (OH_AVBuffer_SetBufferAttr(input.buffer, &attr) != AV_ERR_OK || OH_VideoDecoder_PushInputBuffer(decoder, input.index) != AV_ERR_OK) { error.store(1); return; }
        }
    }
};
std::mutex registryMutex;
std::map<uint64_t,std::shared_ptr<Video>> registry;
std::atomic<uint64_t> nextId{1};
std::shared_ptr<Video> get(uint64_t id) { std::lock_guard<std::mutex> lock(registryMutex); auto it=registry.find(id); return it==registry.end()?nullptr:it->second; }
void onError(OH_AVCodec *, int32_t, void *data) { static_cast<Video*>(data)->error.store(1); }
void onChanged(OH_AVCodec *, OH_AVFormat *, void *) {}
void encoderInput(OH_AVCodec *,uint32_t,OH_AVBuffer *,void *) {}
void encoderOutput(OH_AVCodec *codec,uint32_t index,OH_AVBuffer *buffer,void *data) {
    auto *video=static_cast<Video*>(data); OH_AVCodecBufferAttr attr{};
    auto *address=OH_AVBuffer_GetAddr(buffer); auto capacity=OH_AVBuffer_GetCapacity(buffer);
    if (!video->closing.load() && OH_AVBuffer_GetBufferAttr(buffer,&attr)==AV_ERR_OK && address && attr.offset>=0 && attr.size>0 && attr.size<=static_cast<int32_t>(MAX_FRAME) && attr.offset<=capacity-attr.size) {
        std::vector<uint8_t> bytes(address+attr.offset,address+attr.offset+attr.size);
        std::lock_guard<std::mutex> lock(video->mutex);
        if (attr.flags & AVCODEC_BUFFER_FLAGS_CODEC_DATA) video->config=std::move(bytes);
        else {
            bool key=(attr.flags & AVCODEC_BUFFER_FLAGS_SYNC_FRAME)!=0;
            if (video->encoded.size()>=3) { video->encoded.clear(); video->awaitingKey=true; }
            if (!video->awaitingKey || key) {
                if (key && !video->config.empty()) { auto joined=video->config; joined.insert(joined.end(),bytes.begin(),bytes.end()); bytes=std::move(joined); }
                video->awaitingKey=false; video->encoded.push_back(std::move(bytes));
            }
        }
    }
    OH_VideoEncoder_FreeOutputBuffer(codec,index);
}
void decoderInput(OH_AVCodec *,uint32_t index,OH_AVBuffer *buffer,void *data) {
    auto *video=static_cast<Video*>(data);
    if (video->closing.load()) return;
    { std::lock_guard<std::mutex> lock(video->mutex); video->inputs.push_back({index,buffer}); }
    video->feed();
}
void decoderOutput(OH_AVCodec *codec,uint32_t index,OH_AVBuffer *,void *data) {
    auto *video=static_cast<Video*>(data);
    if (!video->closing.load()) OH_VideoDecoder_RenderOutputBuffer(codec,index);
    else OH_VideoDecoder_FreeOutputBuffer(codec,index);
}
}

extern "C" {
struct WhVideoOpen { uint64_t handle, surface; int32_t stage, code; };
struct WhVideoBytes { uint8_t *data; size_t size; };
static WhVideoOpen openFailure(int32_t stage,int32_t code) { return {0,0,stage,code}; }
WhVideoOpen wh_video_open(uint64_t surface,int32_t width,int32_t height,int32_t fps) {
    if (!surface || width<160 || height<120 || width>1280 || height>1280 || fps<1 || fps>60) return openFailure(1,-1);
    auto video=std::make_shared<Video>();
    video->encoder=OH_VideoEncoder_CreateByMime("video/avc");
    if (!video->encoder) {
        int available=0; OH_AVCodecCategory categories[]={HARDWARE,SOFTWARE};
        for (auto category:categories) {
            auto *capability=OH_AVCodec_GetCapabilityByCategory("video/avc",true,category);
            if (!capability) continue;
            available|=category==HARDWARE?1:2;
            auto *name=OH_AVCapability_GetName(capability);
            if (name && name[0]) video->encoder=OH_VideoEncoder_CreateByName(name);
            if (video->encoder) break;
        }
        if (!video->encoder) return openFailure(2,available);
    }
    video->decoder=OH_VideoDecoder_CreateByMime("video/avc");
    if (!video->decoder) return openFailure(3,-1);
    OH_AVCodecCallback enc{onError,onChanged,encoderInput,encoderOutput},dec{onError,onChanged,decoderInput,decoderOutput};
    auto result=OH_VideoEncoder_RegisterCallback(video->encoder,enc,video.get());
    if (result!=AV_ERR_OK) return openFailure(4,result);
    result=OH_VideoDecoder_RegisterCallback(video->decoder,dec,video.get());
    if (result!=AV_ERR_OK) return openFailure(5,result);
    auto *format=OH_AVFormat_Create();
    OH_AVFormat_SetIntValue(format,OH_MD_KEY_WIDTH,width); OH_AVFormat_SetIntValue(format,OH_MD_KEY_HEIGHT,height);
    OH_AVFormat_SetDoubleValue(format,OH_MD_KEY_FRAME_RATE,static_cast<double>(fps));
    OH_AVFormat_SetLongValue(format,OH_MD_KEY_BITRATE,500000);
    OH_AVFormat_SetIntValue(format,OH_MD_KEY_PIXEL_FORMAT,AV_PIXEL_FORMAT_SURFACE_FORMAT);
    OH_AVFormat_SetIntValue(format,OH_MD_KEY_PROFILE,AVC_PROFILE_BASELINE);
    OH_AVFormat_SetIntValue(format,OH_MD_KEY_I_FRAME_INTERVAL,1000);
    result=OH_VideoEncoder_Configure(video->encoder,format); OH_AVFormat_Destroy(format);
    if (result!=AV_ERR_OK) return openFailure(6,result);
    result=OH_VideoEncoder_GetSurface(video->encoder,&video->camera);
    if (result!=AV_ERR_OK) return openFailure(7,result);
    uint64_t cameraSurface=0;
    auto windowResult=OH_NativeWindow_GetSurfaceId(video->camera,&cameraSurface);
    if (windowResult!=0 || !cameraSurface) return openFailure(8,windowResult);
    windowResult=OH_NativeWindow_CreateNativeWindowFromSurfaceId(surface,&video->display);
    if (windowResult!=0) return openFailure(9,windowResult);
    format=OH_AVFormat_Create();
    OH_AVFormat_SetIntValue(format,OH_MD_KEY_WIDTH,width); OH_AVFormat_SetIntValue(format,OH_MD_KEY_HEIGHT,height);
    OH_AVFormat_SetIntValue(format,OH_MD_KEY_MAX_INPUT_SIZE,static_cast<int32_t>(MAX_FRAME));
    result=OH_VideoDecoder_Configure(video->decoder,format); OH_AVFormat_Destroy(format);
    if (result!=AV_ERR_OK) return openFailure(10,result);
    result=OH_VideoDecoder_SetSurface(video->decoder,video->display); if(result!=AV_ERR_OK)return openFailure(11,result);
    result=OH_VideoDecoder_Prepare(video->decoder); if(result!=AV_ERR_OK)return openFailure(12,result);
    result=OH_VideoEncoder_Prepare(video->encoder); if(result!=AV_ERR_OK)return openFailure(13,result);
    result=OH_VideoDecoder_Start(video->decoder); if(result!=AV_ERR_OK)return openFailure(14,result);
    result=OH_VideoEncoder_Start(video->encoder); if(result!=AV_ERR_OK)return openFailure(15,result);
    auto id=nextId.fetch_add(1);
    { std::lock_guard<std::mutex> lock(registryMutex); registry[id]=video; }
    return {id,cameraSurface,0,0};
}
void wh_video_close(uint64_t id) {
    std::shared_ptr<Video> video;
    { std::lock_guard<std::mutex> lock(registryMutex); auto it=registry.find(id); if(it==registry.end())return; video=it->second; registry.erase(it); }
    std::lock_guard<std::mutex> lock(video->api); video->close();
}
WhVideoBytes wh_video_read(uint64_t id) {
    auto video=get(id); if(!video)return {};
    std::lock_guard<std::mutex> api(video->api);
    if(video->closing.load()||video->error.load())return {};
    std::lock_guard<std::mutex> lock(video->mutex); if(video->encoded.empty())return {};
    auto bytes=std::move(video->encoded.front()); video->encoded.pop_front();
    auto *out=static_cast<uint8_t*>(malloc(bytes.size())); if(!out)return {};
    memcpy(out,bytes.data(),bytes.size()); return {out,bytes.size()};
}
int wh_video_write(uint64_t id,const uint8_t *bytes,size_t size) {
    auto video=get(id); if(!video||!bytes||size<10||size>MAX_FRAME+6)return -1;
    std::lock_guard<std::mutex> api(video->api); if(video->closing.load()||video->error.load())return -1;
    uint32_t timestamp=static_cast<uint32_t>(bytes[1])|(static_cast<uint32_t>(bytes[2])<<8)|(static_cast<uint32_t>(bytes[3])<<16)|(static_cast<uint32_t>(bytes[4])<<24);
    Packet packet{{bytes+6,bytes+size},static_cast<int64_t>(timestamp)*1000000/90000,bytes[5]!=0};
    { std::lock_guard<std::mutex> lock(video->mutex); if(video->packets.size()>=3)video->packets.pop_front(); video->packets.push_back(std::move(packet)); }
    video->feed(); return 0;
}
int wh_video_keyframe(uint64_t id) {
    auto video=get(id); if(!video)return -1;
    std::lock_guard<std::mutex> api(video->api); if(video->closing.load())return -1;
    auto *format=OH_AVFormat_Create(); OH_AVFormat_SetIntValue(format,OH_MD_KEY_REQUEST_I_FRAME,1);
    auto result=OH_VideoEncoder_SetParameter(video->encoder,format); OH_AVFormat_Destroy(format); return result==AV_ERR_OK?0:-1;
}
int wh_video_error(uint64_t id) { auto video=get(id); return !video||video->error.load()?1:0; }
void wh_video_free(uint8_t *bytes) { free(bytes); }
}
