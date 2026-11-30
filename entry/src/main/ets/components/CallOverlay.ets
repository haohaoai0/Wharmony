import { CALL_REVISION_KEY, callService, callFailure } from '../services/CallService';
import { CallSnapshot } from '../models/CallModels';
import { accentColor, APP_ACCENT_KEY } from '../theme/AccentColors';

@Component
export struct CallOverlay {
  @StorageProp(CALL_REVISION_KEY) revision: number = 0;
  @StorageProp(APP_ACCENT_KEY) accent: string = 'green';
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State busy: boolean = false;
  @State errorCode: string = '';
  private remoteVideo: XComponentController = new XComponentController();
  private localVideo: XComponentController = new XComponentController();
  private value(): CallSnapshot { return callService.snapshot(); }
  private async act(action: string): Promise<void> {
    if (this.busy && action !== 'hangup' && action !== 'reject') { return; }
    this.busy = true; this.errorCode = '';
    try {
      if (action === 'accept') { await callService.accept(); }
      else if (action === 'reject') { await callService.reject(); }
      else if (action === 'mute') { await callService.mute(); }
      else if (action === 'speaker') { await callService.setSpeaker(!callService.speaker()); }
      else { await callService.hangup(); }
    } catch (error) { this.errorCode = (error as Error).message; }
    finally { this.busy = false; }
  }
  private label(): Resource {
    const value = this.value();
    if (value.phase === 'ringing') { return value.video ? $r('app.string.call_video_incoming') : $r('app.string.call_audio_incoming'); }
    if (value.phase === 'ended') { return $r('app.string.call_ended'); }
    if (value.phase === 'active' && value.relayReady && value.microphoneSamples > 0 && value.speakerSamples > 0) { return $r('app.string.call_in_progress'); }
    return $r('app.string.call_connecting_media');
  }
  build() {
    if (this.revision >= 0 && this.value().phase !== 'idle') {
      Column({ space: $r('app.float.settings_group_gap') }) {
        Blank()
        Text(this.value().title.length > 0 ? this.value().title : this.value().peer.split('@')[0])
          .id('wharmony_call_peer').fontSize($r('app.float.heading_size')).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        Text(this.label()).id('wharmony_call_phase').fontSize($r('app.float.body_size')).fontColor($r('app.color.text_secondary'))
        if (this.value().phase !== 'ended') { Text($r('app.string.call_foreground_required')).fontSize($r('app.float.caption_size')).fontColor($r('app.color.text_secondary')) }
        if (this.value().video && this.value().phase !== 'ringing' && this.value().phase !== 'ended') {
          Stack({ alignContent: Alignment.BottomEnd }) {
            XComponent({ id: 'call-remote', type: XComponentType.SURFACE, controller: this.remoteVideo })
              .id('wharmony_call_remote_video').width('100%').height('100%').rotate({ angle: callService.rotation() })
              .onLoad((): void => { callService.attachVideoSurface(this.value().token, this.remoteVideo.getXComponentSurfaceId(), false); })
            XComponent({ id: 'call-local', type: XComponentType.SURFACE, controller: this.localVideo })
              .id('wharmony_call_local_video').width($r('app.float.call_preview_width')).height($r('app.float.call_preview_height'))
              .onLoad((): void => { callService.attachVideoSurface(this.value().token, this.localVideo.getXComponentSurfaceId(), true); })
          }.width('100%').layoutWeight(1)
        }
        if (this.value().errorCode.length > 0 || this.errorCode.length > 0) {
          Text(callFailure(this.errorCode.length > 0 ? this.errorCode : this.value().errorCode)).fontColor($r('app.color.text_error')).fontSize($r('app.float.body_size'))
        }
        Blank()
        if (this.value().phase === 'ringing') {
          Row({ space: $r('app.float.content_gap') }) {
            Button($r('app.string.call_reject')).id('wharmony_call_reject').onClick((): void => { this.act('reject'); })
            Button($r('app.string.call_accept')).id('wharmony_call_accept').backgroundColor(accentColor(this.accent)).onClick((): void => { this.act('accept'); })
          }
        } else if (this.value().phase === 'ended') {
          Button($r('app.string.call_close')).id('wharmony_call_close').onClick((): void => { callService.dismiss(); })
        } else {
          Row({ space: $r('app.float.content_gap') }) {
            Button(this.value().muted ? $r('app.string.call_unmute') : $r('app.string.call_mute')).id('wharmony_call_mute').enabled(!this.busy).onClick((): void => { this.act('mute'); })
            Button(callService.speaker() ? $r('app.string.call_earpiece') : $r('app.string.call_speaker')).id('wharmony_call_speaker').enabled(!this.busy).onClick((): void => { this.act('speaker'); })
          }
          Button($r('app.string.call_hangup')).id('wharmony_call_hangup').onClick((): void => { this.act('hangup'); })
        }
      }.id('wharmony_call_overlay').width('100%').height('100%')
        .padding({ top: this.topInset, bottom: this.bottomInset, left: $r('app.float.chrome_page_margin'), right: $r('app.float.chrome_page_margin') })
        .backgroundColor($r('app.color.page_background'))
    }
  }
}
