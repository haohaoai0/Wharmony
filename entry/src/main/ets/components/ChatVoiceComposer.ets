import { ChatVoiceRecorder, ChatAttachment, sendChatContent } from '../services/ChatContentService';
import { APP_ACCENT_KEY, accentColor } from '../theme/AccentColors';
import { SettingsFootnote } from './SettingsPrimitives';

@Component
export struct ChatVoiceComposer {
  @Prop address: string = '';
  @Prop @Watch('visibilityChanged') active: boolean = true;
  onClose: () => void = (): void => {};
  onSent: () => void = (): void => {};
  @StorageProp(APP_ACCENT_KEY) accent: string = 'green';
  @State state: string = 'starting';
  @State seconds: number = 0;
  @State busy: boolean = false;
  @State error: ResourceStr = '';
  @State previewUri: string = '';
  private recorder: ChatVoiceRecorder = new ChatVoiceRecorder();
  private attachment: ChatAttachment | null = null;
  private alive: boolean = false;
  private timer: number = -1;
  private started: number = 0;
  private elapsed: number = 0;
  private operation: string = '';
  aboutToAppear(): void { this.alive = true; this.start(); }
  aboutToDisappear(): void { this.alive = false; this.clearTimer(); this.recorder.dispose(); this.attachment = null; }
  private clearTimer(): void { if (this.timer >= 0) { clearInterval(this.timer); this.timer = -1; } }
  private async start(): Promise<void> {
    const context = this.getUIContext().getHostContext(); if (context === undefined) { this.state = 'failed'; return; }
    try {
      await this.recorder.start(context);
      if (!this.alive || !this.active) { await this.recorder.dispose(); return; }
      this.state = 'recording'; this.started = Date.now();
      this.timer = setInterval((): void => { if (this.state === 'recording') { this.seconds = (this.elapsed + Date.now() - this.started) / 1000;
        if (this.seconds >= 120) { this.finish(); } } }, 250);
    } catch (error) { if (this.alive) { this.state = 'failed'; this.error = $r('app.string.chat_recording_failed'); } }
  }
  private visibilityChanged(): void { if (!this.active && this.state === 'recording') { this.finish(); } }
  private async pause(): Promise<void> {
    if (this.busy || this.state !== 'recording' && this.state !== 'paused') { return; } this.busy = true;
    try {
      if (this.state === 'recording') { await this.recorder.pause(); this.elapsed += Date.now() - this.started; this.seconds = this.elapsed / 1000; this.state = 'paused'; }
      else { await this.recorder.resume(); this.started = Date.now(); this.state = 'recording'; }
    } catch (error) { this.error = $r('app.string.chat_recording_failed'); }
    finally { this.busy = false; }
  }
  private async finish(): Promise<void> {
    if (this.busy || this.state !== 'recording' && this.state !== 'paused') { return; } this.busy = true;
    if (this.state === 'recording') { this.elapsed += Date.now() - this.started; }
    this.clearTimer(); this.seconds = this.elapsed / 1000;
    try {
      const result = await this.recorder.finish(this.seconds);
      if (!this.alive) { return; } this.attachment = result; this.previewUri = result.uri; this.state = 'preview';
    } catch (error) { if (this.alive) { this.error = $r('app.string.chat_recording_failed'); this.state = 'failed'; } }
    finally { if (this.alive) { this.busy = false; } }
  }
  private async send(): Promise<void> {
    if (this.busy || this.attachment === null || this.state !== 'preview') { return; } this.busy = true;
    if (this.operation.length === 0) { this.operation = 'v-' + Date.now().toString() + '-' + Math.floor(Math.random() * 1000000000).toString(); }
    try {
      await sendChatContent(this.address, this.attachment.content, this.attachment.data, this.operation);
      if (this.alive) { this.onSent(); this.onClose(); }
    } catch (error) { if (this.alive) { this.error = $r('app.string.chat_attachment_failed'); } }
    finally { if (this.alive) { this.busy = false; } }
  }
  build() {
    Column({ space: $r('app.float.chat_small_gap') }) {
      if (this.error !== '') { SettingsFootnote({ text: this.error, error: true }) }
      Text($r('app.string.chat_voice_duration', Math.floor(this.seconds / 60), Math.floor(this.seconds % 60).toString().padStart(2, '0')))
        .fontSize($r('app.float.chat_title_size')).fontColor(this.state === 'recording' ? $r('app.color.text_error') : $r('app.color.text_primary'))
      if (this.previewUri.length > 0) { Video({ src: this.previewUri }).id('wharmony_voice_preview').controls(true).autoPlay(false)
        .height($r('app.float.chat_voice_player_height')).width('100%').onError((): void => { this.error = $r('app.string.chat_media_play_failed'); }) }
      Row({ space: $r('app.float.chat_item_gap') }) {
        Button($r('app.string.chat_voice_delete')).id('wharmony_voice_delete').enabled(!this.busy).onClick((): void => { this.onClose(); })
        if (this.state === 'recording' || this.state === 'paused') {
          Button(this.state === 'paused' ? $r('app.string.chat_voice_resume') : $r('app.string.chat_voice_pause'))
            .id('wharmony_voice_pause').enabled(!this.busy).onClick((): void => { this.pause(); })
          Button($r('app.string.chat_voice_finish')).id('wharmony_voice_finish').enabled(!this.busy).onClick((): void => { this.finish(); })
        } else if (this.state === 'preview') {
          Button($r('app.string.send_message')).id('wharmony_voice_send').enabled(!this.busy && this.active)
            .backgroundColor(accentColor(this.accent)).fontColor($r('app.color.text_on_accent')).onClick((): void => { this.send(); })
        }
      }
    }.id('wharmony_voice_composer').width('100%').padding($r('app.float.chat_input_padding'))
      .backgroundColor($r('app.color.surface')).borderRadius($r('app.float.chat_composer_radius'))
  }
}
