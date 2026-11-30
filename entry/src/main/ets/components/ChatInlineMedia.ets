import { image } from '@kit.ImageKit';
import { ChatMessage } from '../models/ChatModels';
import { readChatContent } from '../models/ChatContentModels';
import { InlineMediaAsset, InlineAudioSession, loadInlineMedia, mediaPlayback, mediaTime } from '../services/InlineMediaService';
import { APP_ACCENT_KEY, accentColor } from '../theme/AccentColors';

@Component
export struct ChatInlineMedia {
  @Prop @Watch('messageChanged') message: ChatMessage;
  @Prop @Watch('activityChanged') active: boolean = true;
  onOpen: (message: ChatMessage) => void = (): void => {};
  onReady: () => void = (): void => {};
  @StorageProp(APP_ACCENT_KEY) accent: string = 'green';
  @State pixels: image.PixelMap | null = null;
  @State uri: string = '';
  @State ratio: number = 1;
  @State busy: boolean = false;
  @State failed: boolean = false;
  @State loaded: boolean = false;
  @State playbackState: string = 'idle';
  @State playing: boolean = false;
  @State playbackBusy: boolean = false;
  @State playbackPosition: number = 0;
  @State duration: number = 0;
  @State videoMounted: boolean = false;
  private alive: boolean = false;
  private visible: boolean = false;
  private fullscreen: boolean = false;
  private epoch: number = 0;
  private resourceKey: string = '';
  private asset: InlineMediaAsset | null = null;
  private audio: InlineAudioSession = new InlineAudioSession();
  private audioReady: boolean = false;
  private requestedPlayback: boolean = false;
  private video: VideoController = new VideoController();

  aboutToAppear(): void { this.alive = true; this.resourceKey = this.mediaKey(); this.duration = readChatContent(this.message.content).seconds * 1000; }
  aboutToDisappear(): void { this.alive = false; this.clearMedia(); }
  private mediaKey(): string { return this.message.chatId + ':' + this.message.rowId.toString() + ':' + this.message.messageId + ':' + this.message.kind; }
  private messageChanged(): void {
    if (this.resourceKey !== this.mediaKey()) { this.clearMedia(); this.resourceKey = this.mediaKey(); this.failed = false; this.load(); }
  }
  private activityChanged(): void { if (!this.active) { this.clearMedia(); } else { this.load(); } }
  private visibleChanged(visible: boolean, ratio: number): void {
    this.visible = visible && ratio > 0;
    if (this.visible) { this.load(); } else if (!this.fullscreen) { this.clearMedia(); }
  }
  private valid(epoch: number): boolean { return this.alive && this.active && (this.visible || this.fullscreen) && this.epoch === epoch; }
  private clearMedia(): void {
    this.epoch++; this.requestedPlayback = false; this.playing = false; this.playbackBusy = false; this.playbackState = 'idle';
    mediaPlayback.release(this.resourceKey);
    if (this.videoMounted) { try { this.video.pause(); } catch (error) {} }
    this.videoMounted = false; this.audioReady = false;
    const asset = this.asset; this.asset = null;
    this.pixels = null; this.uri = ''; this.loaded = false; this.busy = false; this.playbackPosition = 0;
    this.audio.dispose().then(async (): Promise<void> => { if (asset !== null) { await asset.release(); } });
  }
  private async load(): Promise<void> {
    if (!this.alive || !this.active || !this.visible || this.busy || this.loaded || this.failed) { return; }
    const context = this.getUIContext().getHostContext(); if (context === undefined) { return; }
    const epoch = ++this.epoch; this.busy = true;
    try {
      const asset = await loadInlineMedia(context, this.message, (): boolean => this.valid(epoch));
      if (!this.valid(epoch)) { await asset.release(); return; }
      this.onReady();
      this.asset = asset; this.pixels = asset.pixels; this.uri = asset.uri;
      this.ratio = Number.isFinite(asset.ratio) && asset.ratio > 0 ? Math.max(0.55, Math.min(1.9, asset.ratio)) : 1;
      this.duration = readChatContent(this.message.content).seconds * 1000; this.loaded = true;
    } catch (error) { if (this.valid(epoch)) { this.failed = true; } }
    finally { if (this.valid(epoch)) { this.busy = false; } }
  }
  private pause(): void {
    this.requestedPlayback = false; this.playing = false; this.playbackBusy = false;
    this.audio.pause().catch((): void => {});
    if (this.videoMounted) { try { this.video.pause(); } catch (error) {} }
  }
  private audioUpdated(state: string, position: number, duration: number, epoch: number): void {
    if (!this.valid(epoch)) { return; }
    this.playbackState = state; this.playbackPosition = position;
    if (duration > 0) { this.duration = duration; }
    this.playing = state === 'playing';
    if (state === 'prepared' || state === 'playing' || state === 'paused' || state === 'completed') { this.audioReady = true; }
    if (state === 'playing' || state === 'paused' || state === 'completed' || state === 'error') { this.playbackBusy = false; }
    if (state === 'error') { this.failed = true; this.audioReady = false; }
    if (state === 'completed') { this.requestedPlayback = false; mediaPlayback.release(this.resourceKey); }
    if (state === 'playing' && !this.requestedPlayback) { this.pause(); }
  }
  private async toggleAudio(): Promise<void> {
    if (this.busy || this.playbackBusy || !this.valid(this.epoch)) { return; }
    if (!this.loaded) { this.failed = false; await this.load(); }
    if (this.asset === null || !this.loaded) { return; }
    const epoch = this.epoch;
    try {
      if (this.playing) { this.pause(); return; }
      this.failed = false; this.requestedPlayback = true; this.playbackBusy = true;
      mediaPlayback.claim(this.resourceKey, (): void => { this.pause(); });
      if (!this.audioReady) {
        await this.audio.open(this.asset.path, (state: string, position: number, duration: number): void => { this.audioUpdated(state, position, duration, epoch); });
      } else { await this.audio.toggle(); }
    } catch (error) {
      if (this.valid(epoch)) { this.failed = true; this.playing = false; this.playbackBusy = false; this.audioReady = false; }
    }
  }
  private startVideo(): void {
    if (!this.loaded || !this.active) { this.failed = false; this.load(); return; }
    this.failed = false; this.requestedPlayback = true;
    mediaPlayback.claim(this.resourceKey, (): void => { this.pause(); }); this.videoMounted = true;
  }
  private retry(): void {
    this.failed = false;
    if (!this.loaded) { this.load(); }
    else if (this.message.kind === 'audio') { this.toggleAudio(); }
    else if (this.message.kind === 'video') { this.startVideo(); }
  }

  @Builder private audioBar() {
    Row({ space: $r('app.float.chat_item_gap') }) {
      Button({ type: ButtonType.Circle }) {
        if (this.busy || this.playbackBusy) { LoadingProgress().width($r('app.float.chat_icon_size')).height($r('app.float.chat_icon_size')).color(accentColor(this.accent)) }
        else { SymbolGlyph(this.playing ? $r('sys.symbol.pause_fill') : $r('sys.symbol.play_fill')).fontSize($r('app.float.chat_icon_size')).fontColor([accentColor(this.accent)]) }
      }.id('wharmony_inline_audio_toggle_' + this.message.rowId.toString()).width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size'))
        .backgroundColor(Color.Transparent).enabled(this.active && !this.busy && !this.playbackBusy)
        .accessibilityText(this.playing ? $r('app.string.chat_inline_pause') : $r('app.string.chat_inline_play'))
        .onClick((): void => { this.toggleAudio(); })
      Column() {
        Slider({ value: this.playbackPosition / 1000, min: 0, max: Math.max(1, this.duration / 1000), step: 0.1 })
          .id('wharmony_inline_audio_seek_' + this.message.rowId.toString()).width('100%').selectedColor(accentColor(this.accent))
          .enabled(this.audioReady).onChange((value: number, mode: SliderChangeMode): void => { if (mode === SliderChangeMode.End) { this.audio.seek(value * 1000); } })
        Row() {
          Text(mediaTime(this.playbackPosition > 0 && this.playing ? this.playbackPosition : this.duration)).fontSize($r('app.float.chat_meta_size')).fontColor($r('app.color.text_secondary'))
          Blank()
          SymbolGlyph($r('sys.symbol.mic')).fontSize($r('app.float.chat_meta_size')).fontColor([accentColor(this.accent)])
        }.width('100%')
      }.layoutWeight(1)
    }.width('100%').height($r('app.float.chat_inline_audio_height'))
      .id('wharmony_inline_audio_state_' + this.message.rowId.toString() + '_' + this.playbackState)
  }
  @Builder private visualMedia() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.message.kind === 'video' && this.videoMounted && this.uri.length > 0) {
        Video({ src: this.uri, controller: this.video }).id('wharmony_inline_video_' + this.message.rowId.toString() + '_' + this.playbackState)
          .width('100%').height('100%').controls(true).autoPlay(false).objectFit(ImageFit.Contain)
          .onPrepared((): void => { if (this.requestedPlayback && this.valid(this.epoch)) { this.video.start(); } })
          .onStart((): void => {
            if (!this.valid(this.epoch) || !this.requestedPlayback) { try { this.video.pause(); } catch (error) {} return; }
            this.playing = true; this.playbackState = 'playing'; mediaPlayback.claim(this.resourceKey, (): void => { this.pause(); });
          })
          .onPause((): void => { this.playing = false; this.playbackState = 'paused'; })
          .onFinish((): void => { this.playing = false; this.requestedPlayback = false; this.playbackState = 'completed'; mediaPlayback.release(this.resourceKey); })
          .onFullscreenChange((info: FullscreenInfo): void => { this.fullscreen = info.fullscreen; })
          .onError((): void => { this.playing = false; this.failed = true; this.videoMounted = false; })
      } else {
        if (this.pixels !== null) {
          Image(this.pixels).id('wharmony_inline_image_' + this.message.rowId.toString()).width('100%').height('100%').objectFit(ImageFit.Contain)
            .accessibilityText(this.message.kind === 'video' ? $r('app.string.message_video') : $r('app.string.message_image'))
            .onClick((): void => { if (this.message.kind === 'video') { this.startVideo(); } else { mediaPlayback.stopAll(); this.onOpen(this.message); } })
        } else if (!this.busy) {
          SymbolGlyph(this.message.kind === 'video' ? $r('sys.symbol.video') : $r('sys.symbol.ohos_photo'))
            .fontSize($r('app.float.chat_inline_placeholder_icon')).fontColor([$r('app.color.text_secondary')])
        }
        if (this.busy) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')).color(accentColor(this.accent)) }
        else if (this.message.kind === 'video' && this.loaded) {
          Button({ type: ButtonType.Circle }) { SymbolGlyph($r('sys.symbol.play_fill')).fontSize($r('app.float.chat_icon_size')).fontColor([$r('app.color.text_on_accent')]) }
            .id('wharmony_inline_video_play_' + this.message.rowId.toString()).width($r('app.float.chat_inline_play_size')).height($r('app.float.chat_inline_play_size'))
            .backgroundColor($r('app.color.chat_inline_play_surface')).accessibilityText($r('app.string.chat_inline_play')).onClick((): void => { this.startVideo(); })
        }
      }
    }.width('100%').aspectRatio(this.ratio).backgroundColor(Color.Transparent).borderRadius($r('app.float.chat_bubble_radius')).clip(true)
      .id('wharmony_inline_visual_' + this.message.rowId.toString() + '_' + (this.loaded ? 'ready' : 'loading'))
  }
  build() {
    Column({ space: $r('app.float.chat_small_gap') }) {
      if (this.message.kind === 'audio') { this.audioBar() } else { this.visualMedia() }
      if (this.failed) {
        Button($r('app.string.chat_inline_retry')).id('wharmony_inline_retry_' + this.message.rowId.toString())
          .backgroundColor(Color.Transparent).fontSize($r('app.float.chat_meta_size')).fontColor($r('app.color.text_error')).onClick((): void => { this.retry(); })
      }
      if (readChatContent(this.message.content).caption.length > 0) {
        Text(readChatContent(this.message.content).caption).fontSize($r('app.float.chat_message_size')).fontColor($r('app.color.text_primary')).wordBreak(WordBreak.BREAK_WORD)
      }
    }.width(this.message.kind === 'sticker' ? $r('app.float.chat_inline_sticker_width') : $r('app.float.chat_inline_media_width'))
      .constraintSize({ maxWidth: '100%' }).alignItems(HorizontalAlign.Start)
      .onVisibleAreaChange([0, 0.1], (visible: boolean, ratio: number): void => { this.visibleChanged(visible, ratio); })
  }
}
