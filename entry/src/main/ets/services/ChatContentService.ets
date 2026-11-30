import { sendContent, getMessageMedia } from 'wa_native';
import { common, abilityAccessCtrl, Permissions } from '@kit.AbilityKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { fileIo, picker, fileUri } from '@kit.CoreFileKit';
import { camera, cameraPicker } from '@kit.CameraKit';
import { image } from '@kit.ImageKit';
import { media } from '@kit.MediaKit';
import { geoLocationManager } from '@kit.LocationKit';
import { ChatContent } from '../models/ChatContentModels';
import { ChatMessage } from '../models/ChatModels';
import { photoOrientation } from './ProfilePhotoService';

export const CHAT_MEDIA_LIMIT: number = 32 * 1024 * 1024;
export class ChatAttachment {
  content: ChatContent = new ChatContent();
  data: ArrayBuffer = new ArrayBuffer(0);
  uri: string = '';
}

export async function readChatFile(uri: string): Promise<ArrayBuffer> {
  const file = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
  try {
    const stat = await fileIo.stat(file.fd);
    if (stat.size <= 0 || stat.size > CHAT_MEDIA_LIMIT) { throw new Error('CHAT_MEDIA_SIZE'); }
    const result = new Uint8Array(stat.size);
    let offset = 0;
    while (offset < result.byteLength) {
      const part = new ArrayBuffer(Math.min(65536, result.byteLength - offset));
      const count = await fileIo.read(file.fd, part);
      if (count <= 0 || count > part.byteLength) { throw new Error('CHAT_MEDIA_READ_FAILED'); }
      result.set(new Uint8Array(part, 0, count), offset); offset += count;
    }
    return result.buffer;
  } finally { await fileIo.close(file); }
}
export async function writeChatFile(uri: string, bytes: ArrayBuffer): Promise<void> {
  const file = await fileIo.open(uri, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
  try {
    let offset = 0;
    while (offset < bytes.byteLength) {
      const part = bytes.slice(offset, Math.min(offset + 65536, bytes.byteLength));
      const count = await fileIo.write(file.fd, part);
      if (count <= 0 || count > part.byteLength) { throw new Error('CHAT_MEDIA_WRITE_FAILED'); }
      offset += count;
    }
    await fileIo.fsync(file.fd);
  } finally { await fileIo.close(file); }
}
export function safeChatFileName(value: string, fallback: string): string {
  const name = value.split('/').pop()?.split('\\').pop()?.replace(/[\x00-\x1f<>:"|?*]/g, '_').slice(0, 120) || '';
  return name.length > 0 && name !== '.' && name !== '..' ? name : fallback;
}
function chatUriName(uri: string, fallback: string): string {
  let name = uri.split('/').pop()?.split('?')[0].split('#')[0] ?? '';
  try { name = decodeURIComponent(name); } catch (error) { /* Preserve a malformed percent escape as a literal filename. */ }
  return safeChatFileName(name, fallback);
}
function fileMime(name: string): string {
  const lower = name.toLowerCase();
  if (lower.endsWith('.pdf')) { return 'application/pdf'; }
  if (lower.endsWith('.txt')) { return 'text/plain'; }
  if (lower.endsWith('.docx')) { return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'; }
  if (lower.endsWith('.xlsx')) { return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'; }
  if (lower.endsWith('.mp4')) { return 'video/mp4'; }
  if (lower.endsWith('.mp3')) { return 'audio/mpeg'; }
  if (lower.endsWith('.amr')) { return 'audio/amr-wb'; }
  return 'application/octet-stream';
}
async function photoAttachment(uri: string): Promise<ChatAttachment> {
  const bytes = await readChatFile(uri); const result = new ChatAttachment(); result.uri = uri;
  const source = image.createImageSource(bytes);
  let pixels: image.PixelMap | null = null; let packer: image.ImagePacker | null = null;
  try {
    const info = await source.getImageInfo(); const width = info.size.width; const height = info.size.height;
    if (width <= 0 || height <= 0 || width * height > 80000000) { throw new Error('CHAT_IMAGE_SIZE'); }
    const ratio = Math.min(1, 2048 / Math.max(width, height));
    pixels = await source.createPixelMap({ editable: true, desiredSize: { width: Math.max(1, Math.round(width * ratio)), height: Math.max(1, Math.round(height * ratio)) } });
    let orientation = 1;
    try { orientation = photoOrientation(await source.getImageProperty(image.PropertyKey.ORIENTATION)); } catch (error) {}
    if (orientation === 2 || orientation === 5 || orientation === 7) { await pixels.flip(true, false); }
    else if (orientation === 4) { await pixels.flip(false, true); }
    if (orientation === 3) { await pixels.rotate(180); }
    else if (orientation === 5 || orientation === 8) { await pixels.rotate(270); }
    else if (orientation === 6 || orientation === 7) { await pixels.rotate(90); }
    packer = image.createImagePacker(); result.data = await packer.packing(pixels, { format: 'image/jpeg', quality: 90 });
    result.content.kind = 'image'; result.content.mime = 'image/jpeg'; result.content.name = 'Photo.jpg'; result.content.size = result.data.byteLength;
    return result;
  } finally { if (packer !== null) { await packer.release(); } if (pixels !== null) { await pixels.release(); } await source.release(); }
}
async function videoMetadata(uri: string): Promise<media.AVMetadata | null> {
  const file = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
  let extractor: media.AVMetadataExtractor | null = null;
  try {
    const stat = await fileIo.stat(file.fd);
    if (stat.size <= 0 || stat.size > CHAT_MEDIA_LIMIT) { throw new Error('CHAT_MEDIA_SIZE'); }
    try {
      // A picker URI has no reliable extension or media-type path segment.
      // Use its granted descriptor exclusively for metadata extraction, then
      // release the extractor before opening a separate descriptor for bytes.
      extractor = await media.createAVMetadataExtractor();
      extractor.fdSrc = { fd: file.fd, offset: 0, length: stat.size };
      const metadata = await extractor.fetchMetadata();
      const mime = metadata.mimeType?.toLowerCase() ?? '';
      const hasVideo = metadata.hasVideo?.toLowerCase() ?? '';
      return mime.startsWith('video/') || hasVideo === 'yes' || hasVideo === 'true' || hasVideo === '1' ? metadata : null;
    } catch (error) { return null; }
  } finally {
    if (extractor !== null) { try { await extractor.release(); } catch (error) {} }
    await fileIo.close(file);
  }
}
async function videoAttachment(uri: string, metadata: media.AVMetadata): Promise<ChatAttachment> {
  const mime = metadata.mimeType?.toLowerCase() ?? '';
  if (!mime.startsWith('video/')) { throw new Error('CHAT_MEDIA_TYPE'); }
  const result = new ChatAttachment(); result.uri = uri; result.data = await readChatFile(uri);
  result.content.kind = 'video'; result.content.mime = mime;
  const fallback = mime === 'video/mp4' ? 'Video.mp4' : mime === 'video/quicktime' ? 'Video.mov' : mime === 'video/webm' ? 'Video.webm' : 'Video';
  result.content.name = chatUriName(uri, fallback); result.content.size = result.data.byteLength;
  const milliseconds = Number(metadata.duration ?? '0');
  result.content.seconds = Number.isFinite(milliseconds) && milliseconds > 0 ? Math.ceil(milliseconds / 1000) : 0;
  return result;
}
export async function chooseChatAttachment(context: common.Context, kind: string): Promise<ChatAttachment | null> {
  if (kind === 'camera') {
    let picked: cameraPicker.PickerResult;
    try {
      picked = await cameraPicker.pick(context, [cameraPicker.PickerMediaType.PHOTO, cameraPicker.PickerMediaType.VIDEO],
        { cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK, videoDuration: 120 });
    } catch (error) { throw new Error('CHAT_CAMERA_UNAVAILABLE'); }
    if (picked.resultCode !== 0 || picked.resultUri.length === 0) { return null; }
    if (picked.mediaType === cameraPicker.PickerMediaType.PHOTO) { return photoAttachment(picked.resultUri); }
    const metadata = await videoMetadata(picked.resultUri);
    if (metadata === null) { throw new Error('CHAT_MEDIA_TYPE'); }
    return videoAttachment(picked.resultUri, metadata);
  }
  if (kind === 'photo') {
    const picked = await new photoAccessHelper.PhotoViewPicker().select({ MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_VIDEO_TYPE, maxSelectNumber: 1 });
    if (picked.photoUris.length === 0) { return null; }
    const uri = picked.photoUris[0];
    const metadata = await videoMetadata(uri);
    return metadata === null ? photoAttachment(uri) : videoAttachment(uri, metadata);
  }
  if (kind !== 'document') { throw new Error('CHAT_ATTACHMENT_TYPE'); }
  const picked = await new picker.DocumentViewPicker(context).select({ maxSelectNumber: 1 });
  if (picked.length === 0) { return null; }
  const result = new ChatAttachment(); result.uri = picked[0]; result.data = await readChatFile(result.uri);
  result.content.kind = 'document'; result.content.name = chatUriName(result.uri, 'Document');
  result.content.mime = fileMime(result.content.name); result.content.size = result.data.byteLength; return result;
}
export async function requireChatPermission(context: common.Context, permission: Permissions): Promise<void> {
  const answer = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(context, [permission]);
  if (answer.authResults.length !== 1 || answer.authResults[0] !== 0) { throw new Error('CHAT_PERMISSION_DENIED'); }
}
export async function currentChatLocation(context: common.Context, current: () => boolean = (): boolean => true): Promise<ChatContent> {
  if (!current()) { throw new Error('CHAT_LOCATION_CANCELLED'); }
  await requireChatPermission(context, 'ohos.permission.APPROXIMATELY_LOCATION');
  if (!current()) { throw new Error('CHAT_LOCATION_CANCELLED'); }
  // The getCurrentLocation SDK contract requires approximate location. Precise
  // LOCATION permission is deliberately not requested for a single coarse fix.
  const location = await geoLocationManager.getCurrentLocation({ priority: geoLocationManager.LocationRequestPriority.FIRST_FIX, scenario: geoLocationManager.LocationRequestScenario.UNSET, timeoutMs: 15000 });
  if (!current()) { throw new Error('CHAT_LOCATION_CANCELLED'); }
  const content = new ChatContent(); content.kind = 'location'; content.latitude = location.latitude; content.longitude = location.longitude; return content;
}
export async function sendChatContent(address: string, content: ChatContent, data: ArrayBuffer, operation: string): Promise<ChatMessage> {
  return JSON.parse(await sendContent(address, JSON.stringify(content), data, operation)) as ChatMessage;
}
export async function downloadChatMedia(address: string, row: string): Promise<ArrayBuffer> {
  const bytes = await getMessageMedia(address, row);
  if (bytes.byteLength <= 0 || bytes.byteLength > CHAT_MEDIA_LIMIT) { throw new Error('CHAT_MEDIA_SIZE'); }
  return bytes;
}
export async function saveChatMedia(context: common.Context, name: string, bytes: ArrayBuffer): Promise<boolean> {
  const paths = await new picker.DocumentViewPicker(context).save({ newFileNames: [safeChatFileName(name, 'Wharmony-media')] });
  if (paths.length === 0) { return false; }
  await writeChatFile(paths[0], bytes); return true;
}

export class ChatVoiceRecorder {
  private recorder: media.AVRecorder | null = null;
  private file: fileIo.File | null = null;
  private path: string = '';
  private failed: boolean = false;
  private epoch: number = 0;
  private current(epoch: number, active: () => boolean): boolean { return epoch === this.epoch && active(); }
  async start(context: common.Context, active: () => boolean = (): boolean => true): Promise<void> {
    await this.dispose();
    const epoch = this.epoch;
    if (!this.current(epoch, active)) { throw new Error('CHAT_RECORDING_CANCELLED'); }
    await requireChatPermission(context, 'ohos.permission.MICROPHONE');
    if (!this.current(epoch, active)) { throw new Error('CHAT_RECORDING_CANCELLED'); }
    const path = context.cacheDir + '/voice-' + Date.now().toString() + '-' + Math.floor(Math.random() * 1000000).toString() + '.amr';
    this.path = path;
    this.failed = false;
    try {
      const file = await fileIo.open(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      if (!this.current(epoch, active)) {
        await fileIo.close(file); try { await fileIo.unlink(path); } catch (error) {}
        throw new Error('CHAT_RECORDING_CANCELLED');
      }
      this.file = file;
      const recorder = await media.createAVRecorder();
      if (!this.current(epoch, active)) { await recorder.release(); throw new Error('CHAT_RECORDING_CANCELLED'); }
      this.recorder = recorder;
      recorder.on('error', (): void => { if (this.current(epoch, active)) { this.failed = true; } });
      if (!this.current(epoch, active)) { throw new Error('CHAT_RECORDING_CANCELLED'); }
      await recorder.prepare({ audioSourceType: media.AudioSourceType.AUDIO_SOURCE_TYPE_MIC,
        profile: { audioBitrate: 23850, audioChannels: 1, audioCodec: media.CodecMimeType.AUDIO_AMR_WB, audioSampleRate: 16000, fileFormat: media.ContainerFormatType.CFT_AMR },
        url: 'fd://' + file.fd.toString() });
      if (!this.current(epoch, active)) { throw new Error('CHAT_RECORDING_CANCELLED'); }
      await recorder.start();
      if (!this.current(epoch, active)) { throw new Error('CHAT_RECORDING_CANCELLED'); }
    } catch (error) {
      const cancelled = !this.current(epoch, active);
      if (epoch === this.epoch) { await this.dispose(); }
      throw new Error(cancelled ? 'CHAT_RECORDING_CANCELLED' : 'CHAT_RECORDING_FAILED');
    }
  }
  async pause(): Promise<void> { if (this.recorder === null || this.failed) { throw new Error('CHAT_RECORDING_FAILED'); } await this.recorder.pause(); }
  async resume(): Promise<void> { if (this.recorder === null || this.failed) { throw new Error('CHAT_RECORDING_FAILED'); } await this.recorder.resume(); }
  async finish(seconds: number): Promise<ChatAttachment> {
    if (this.recorder === null || this.failed) { throw new Error('CHAT_RECORDING_FAILED'); }
    await this.recorder.stop(); await this.recorder.release(); this.recorder = null;
    if (this.file !== null) { await fileIo.close(this.file); this.file = null; }
    const result = new ChatAttachment(); result.data = await readChatFile(this.path); result.uri = fileUri.getUriFromPath(this.path);
    result.content.kind = 'audio'; result.content.name = 'Voice.amr'; result.content.mime = 'audio/amr-wb'; result.content.ptt = true;
    result.content.seconds = Math.max(1, Math.ceil(seconds)); result.content.size = result.data.byteLength; return result;
  }
  async dispose(): Promise<void> {
    this.epoch++;
    const recorder = this.recorder; this.recorder = null;
    if (recorder !== null) { try { await recorder.release(); } catch (error) {} }
    const file = this.file; this.file = null; if (file !== null) { try { await fileIo.close(file); } catch (error) {} }
    const path = this.path; this.path = ''; if (path.length > 0) { try { await fileIo.unlink(path); } catch (error) {} }
  }
}
