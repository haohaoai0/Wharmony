import { fileIo, fileUri } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { ChatMessage, messagePlaceholder } from '../models/ChatModels';
import { readChatContent } from '../models/ChatContentModels';
import { downloadChatMedia, writeChatFile, saveChatMedia, safeChatFileName } from '../services/ChatContentService';
import { APP_ACCENT_KEY, accentColor } from '../theme/AccentColors';
import { SettingsFootnote } from './SettingsPrimitives';

@Component
export struct ChatMediaViewer {
  @Prop message: ChatMessage;
  onClose: () => void = (): void => {};
  @StorageProp(APP_ACCENT_KEY) accent: string = 'green';
  @State busy: boolean = false;
  @State error: ResourceStr = '';
  @State loaded: boolean = false;
  @State pixels: image.PixelMap | null = null;
  @State uri: string = '';
  @State result: ResourceStr = '';
  private bytes: ArrayBuffer = new ArrayBuffer(0);
  private path: string = '';
  private alive: boolean = false;
  private epoch: number = 0;
  aboutToAppear(): void { this.alive = true; this.load(); }
  aboutToDisappear(): void { this.alive = false; this.epoch++; this.bytes = new ArrayBuffer(0); this.cleanup(); }
  private async cleanup(): Promise<void> {
    const pixels = this.pixels; this.pixels = null; if (pixels !== null) { try { await pixels.release(); } catch (error) {} }
    const path = this.path; this.path = ''; if (path.length > 0) { try { await fileIo.unlink(path); } catch (error) {} }
  }
  private async load(): Promise<void> {
    if (this.busy) { return; } const epoch = ++this.epoch; this.busy = true; this.error = '';
    let source: image.ImageSource | null = null;
    try {
      const bytes = await downloadChatMedia(this.message.chatId, this.message.rowId.toString());
      if (!this.alive || epoch !== this.epoch) { return; }
      this.bytes = bytes;
      if (this.message.kind === 'image' || this.message.kind === 'sticker') {
        source = image.createImageSource(bytes); const info = await source.getImageInfo();
        if (info.size.width <= 0 || info.size.height <= 0 || info.size.width * info.size.height > 80000000) { throw new Error('CHAT_IMAGE_SIZE'); }
        const ratio = Math.min(1, 1800 / Math.max(info.size.width, info.size.height));
        const pixels = await source.createPixelMap({ desiredSize: { width: Math.max(1, Math.round(info.size.width * ratio)), height: Math.max(1, Math.round(info.size.height * ratio)) } });
        if (!this.alive || epoch !== this.epoch) { await pixels.release(); return; } this.pixels = pixels;
      } else if (this.message.kind === 'video' || this.message.kind === 'audio') {
        const context = this.getUIContext().getHostContext(); if (context === undefined) { throw new Error('NO_CONTEXT'); }
        const content = readChatContent(this.message.content);
        const extension = this.message.kind === 'video' ? '.mp4' : content.mime.indexOf('amr') >= 0 ? '.amr' : content.mime.indexOf('ogg') >= 0 ? '.ogg' : content.mime.indexOf('mpeg') >= 0 ? '.mp3' : '.m4a';
        const path = context.cacheDir + '/chat-view-' + Date.now().toString() + '-' + this.message.rowId.toString() + extension;
        await writeChatFile(path, bytes);
        if (!this.alive || epoch !== this.epoch) { try { await fileIo.unlink(path); } catch (error) {} return; }
        this.path = path; this.uri = fileUri.getUriFromPath(path);
      }
      this.loaded = true;
    } catch (error) { if (this.alive && epoch === this.epoch) { this.error = $r('app.string.chat_media_load_failed'); } }
    finally { if (source !== null) { await source.release(); } if (this.alive && epoch === this.epoch) { this.busy = false; } }
  }
  private async save(): Promise<void> {
    if (!this.loaded || this.busy) { return; } const context = this.getUIContext().getHostContext(); if (context === undefined) { return; }
    this.busy = true; const epoch = this.epoch;
    try {
      const content = readChatContent(this.message.content);
      const saved = await saveChatMedia(context, safeChatFileName(content.name, 'Wharmony-' + this.message.kind + (this.message.kind === 'image' ? '.jpg' : '')), this.bytes);
      if (this.alive && epoch === this.epoch) { this.result = saved ? $r('app.string.chat_media_saved') : ''; }
    } catch (error) { if (this.alive && epoch === this.epoch) { this.error = $r('app.string.chat_media_save_failed'); } }
    finally { if (this.alive && epoch === this.epoch) { this.busy = false; } }
  }
  build() {
    Column({ space: $r('app.float.chat_item_gap') }) {
      Row() {
        Button($r('app.string.cancel_action')).id('wharmony_media_close').backgroundColor(Color.Transparent)
          .fontColor(accentColor(this.accent)).onClick((): void => { this.onClose(); })
        Text(messagePlaceholder(this.message.kind)).fontSize($r('app.float.chat_title_size')).layoutWeight(1).textAlign(TextAlign.Center)
        Button($r('app.string.chat_media_save')).id('wharmony_media_save').enabled(this.loaded && !this.busy)
          .backgroundColor(Color.Transparent).fontColor(accentColor(this.accent)).onClick((): void => { this.save(); })
      }.width('100%')
      if (this.busy) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
      if (this.error !== '') { SettingsFootnote({ text: this.error, error: true, controlId: 'wharmony_media_error' }) }
      if (this.result !== '') { SettingsFootnote({ text: this.result }) }
      if (this.pixels !== null) { Image(this.pixels).objectFit(ImageFit.Contain).layoutWeight(1).width('100%') }
      else if (this.uri.length > 0) {
        Video({ src: this.uri }).id('wharmony_media_player').width('100%').layoutWeight(1).controls(true).autoPlay(false)
          .onError((): void => { this.error = $r('app.string.chat_media_play_failed'); })
      } else {
        Text(readChatContent(this.message.content).name).fontSize($r('app.float.heading_size')).fontColor($r('app.color.text_primary'))
        Blank().layoutWeight(1)
      }
      if (!this.loaded && !this.busy) { Button($r('app.string.settings_refresh')).onClick((): void => { this.load(); }) }
    }.id('wharmony_media_viewer').width('100%').height('100%').padding($r('app.float.chat_page_padding')).backgroundColor(Color.Transparent)
  }
}
