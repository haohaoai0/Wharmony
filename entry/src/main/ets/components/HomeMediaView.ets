import { image } from '@kit.ImageKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { HomeItem, emptyHomeItem } from '../models/HomeFeedModels';
import { homeFeedService } from '../services/HomeFeedService';
import { writeChatFile } from '../services/ChatContentService';
import { waEngineService } from '../services/WaEngineService';
import { SettingsFootnote } from './SettingsPrimitives';

@Component
export struct HomeMediaView {
  @Prop item: HomeItem = emptyHomeItem();
  @Prop @Watch('lifecycle') active: boolean = false;
  @Prop readable: boolean = false;
  @State pixels: image.PixelMap | null = null;
  @State uri: string = '';
  @State busy: boolean = false;
  @State failed: boolean = false;
  private alive: boolean = false;
  private epoch: number = 0;
  private timer: number = -1;
  private observer: number = -1;
  private path: string = '';
  private player: VideoController = new VideoController();
  aboutToAppear(): void {
    this.alive = true;
    this.observer = waEngineService.observeForeground((): void => { this.lifecycle(); });
    this.lifecycle();
  }
  aboutToDisappear(): void { this.alive = false; waEngineService.removeForegroundObserver(this.observer); this.clear(); }
  private permitted(): boolean { return this.alive && this.active && this.readable && waEngineService.isForeground() && (this.item.expiresAt === 0 || this.item.expiresAt > Date.now()); }
  private lifecycle(): void {
    if (!this.permitted()) { this.clear(); return; }
    this.load();
    if (this.timer < 0) { this.timer = setInterval((): void => { if (!this.permitted()) { this.clear(); } }, 500); }
  }
  private clear(): void {
    this.epoch++; this.busy = false; clearInterval(this.timer); this.timer = -1;
    try { this.player.stop(); } catch (error) {}
    this.uri = '';
    const pixels = this.pixels; this.pixels = null;
    if (pixels !== null) { pixels.release().catch((): void => {}); }
    const path = this.path; this.path = '';
    if (path.length > 0) { fileIo.unlink(path).catch((): void => {}); }
  }
  private async load(): Promise<void> {
    if (!this.permitted() || this.busy || this.pixels !== null || this.uri.length > 0) { return; }
    const epoch = this.epoch; this.busy = true; this.failed = false;
    let source: image.ImageSource | null = null;
    try {
      const data = await homeFeedService.media(this.item);
      if (!this.permitted() || epoch !== this.epoch) { return; }
      if (this.item.kind === 'image' || this.item.kind === 'sticker') {
        source = image.createImageSource(data); const info = await source.getImageInfo();
        if (info.size.width <= 0 || info.size.height <= 0 || info.size.width * info.size.height > 80000000) { throw new Error('CHAT_IMAGE_SIZE'); }
        const ratio = Math.min(1, 1600 / Math.max(info.size.width, info.size.height));
        const pixels = await source.createPixelMap({ desiredSize: { width: Math.max(1, Math.round(info.size.width * ratio)), height: Math.max(1, Math.round(info.size.height * ratio)) } });
        if (!this.permitted() || epoch !== this.epoch) { await pixels.release(); return; }
        this.pixels = pixels;
      } else {
        const context = this.getUIContext().getHostContext(); if (context === undefined) { return; }
        const path = context.cacheDir + '/home-media-' + Date.now().toString() + '-' + Math.floor(Math.random() * 1000000000).toString() + '.mp4';
        await writeChatFile(path, data);
        if (!this.permitted() || epoch !== this.epoch) { await fileIo.unlink(path); return; }
        this.path = path; this.uri = fileUri.getUriFromPath(path);
      }
    } catch (error) { if (this.permitted() && epoch === this.epoch) { this.failed = true; } }
    finally { if (source !== null) { await source.release(); } if (epoch === this.epoch) { this.busy = false; } }
  }
  build() {
    Column({ space: $r('app.float.content_gap') }) {
      if (this.busy) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
      if (this.pixels !== null) { Image(this.pixels).id('wharmony_home_image').width('100%').objectFit(ImageFit.Contain) }
      if (this.uri.length > 0) { Video({ src: this.uri, controller: this.player }).id('wharmony_home_video').width('100%').height($r('app.float.home_media_height')).controls(true).autoPlay(false) }
      if (this.failed) {
        SettingsFootnote({ text: $r('app.string.chat_media_load_failed'), error: true })
        Button($r('app.string.home_refresh')).onClick((): void => { this.load(); })
      }
    }.width('100%')
  }
}
