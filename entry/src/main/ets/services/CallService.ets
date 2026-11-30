import { common } from '@kit.AbilityKit';
import { audio } from '@kit.AudioKit';
import { prepareCall, startCall, getCallSnapshot, controlCall } from 'wa_native';
import { CallSnapshot, emptyCallSnapshot } from '../models/CallModels';
import { CallAudioHost } from './CallAudioHost';
import { CallVideoHost } from './CallVideoHost';
import { waEngineService } from './WaEngineService';

export const CALL_REVISION_KEY: string = 'wharmony.call_revision';
export class CallService {
  private context: common.UIAbilityContext | null = null;
  private current: CallSnapshot = emptyCallSnapshot();
  private audioHost: CallAudioHost = new CallAudioHost();
  private videoHost: CallVideoHost = new CallVideoHost();
  private surfaceToken: string = '';
  private displaySurface: string = '';
  private localSurface: string = '';
  private rotationAngle: number = 0;
  private linked: boolean = false;
  private timer: number = -1;
  private observer: number = -1;
  private revision: number = 0;
  private epoch: number = 0;
  private reading: boolean = false;
  private preparing: boolean = false;
  private speakerEnabled: boolean = false;
  initialize(context: common.UIAbilityContext): void {
    this.context = context;
    if (this.observer < 0) {
      this.observer = waEngineService.observeForeground((foreground: boolean): void => {
        if (!foreground) { this.stopPump(); this.hangup().catch((): void => {}); }
        else { this.startPump(); }
      });
    }
  }
  snapshot(): CallSnapshot { return this.current; }
  speaker(): boolean { return this.speakerEnabled; }
  rotation(): number { return this.rotationAngle; }
  attachVideoSurface(token: string, surface: string, local: boolean): void {
    if (token !== this.current.token) { return; }
    if (this.surfaceToken !== token) { this.surfaceToken = token; this.displaySurface = ''; this.localSurface = ''; }
    if (local) { this.localSurface = surface; } else { this.displaySurface = surface; }
  }
  private async waitVideoSurface(token: string, epoch: number): Promise<void> {
    for (let attempt = 0; attempt < 120; attempt++) {
      if (epoch !== this.epoch) { throw new Error('CALL_SESSION_CHANGED'); }
      if (this.surfaceToken === token && this.displaySurface.length > 0 && this.localSurface.length > 0) { return; }
      await new Promise<void>((resolve): void => { setTimeout(resolve, 50); });
    }
    throw new Error('CALL_VIDEO_SETUP_FAILED');
  }
  dismiss(): void {
    if (this.current.phase === 'ended') { this.dismissedToken = this.current.token; this.publish(emptyCallSnapshot()); }
  }
  private dismissedToken: string = '';
  private publish(value: CallSnapshot): void {
    this.current = value; this.revision++; AppStorage.setOrCreate(CALL_REVISION_KEY, this.revision);
  }
  setLinked(linked: boolean): void {
    if (this.linked === linked) { return; }
    this.linked = linked; this.epoch++;
    if (linked) { this.startPump(); }
    else {
      this.stopPump(); this.audioHost.close().catch((): void => {}); this.videoHost.close().catch((): void => {});
      const token = this.current.token;
      if (token.length > 0) { controlCall(token, 'hangup').catch((): void => {}); }
      if (this.speakerEnabled) { this.setSpeaker(false).catch((): void => {}); }
      this.publish(emptyCallSnapshot());
    }
  }
  private stopPump(): void { clearInterval(this.timer); this.timer = -1; }
  private startPump(): void {
    if (!this.linked || this.context === null || !waEngineService.isForeground() || this.timer >= 0) { return; }
    this.refresh(); this.timer = setInterval((): void => { this.refresh(); }, 500);
  }
  private async refresh(): Promise<void> {
    if (!this.linked || this.reading || !waEngineService.isForeground()) { return; }
    const epoch = this.epoch; this.reading = true;
    try {
      const snapshot = JSON.parse(await getCallSnapshot()) as CallSnapshot;
      if (epoch !== this.epoch || !this.linked) { return; }
      if (snapshot.phase === 'ended' && snapshot.token === this.dismissedToken) { return; }
      if (snapshot.phase === 'idle' && this.preparing && this.current.incoming) { this.epoch++; }
      if (JSON.stringify(this.current) !== JSON.stringify(snapshot)) { this.publish(snapshot); }
      if (snapshot.phase === 'ended' || snapshot.phase === 'idle' || snapshot.token.length === 0) { await this.audioHost.close(); await this.videoHost.close(); if (this.speakerEnabled) { await this.setSpeaker(false); } }
      else if (snapshot.video) { await this.videoHost.requestKeyframe(snapshot.keyframeRequests); }
    } catch (error) { /* Account lifecycle owns reconnection. Never log an offer or raw error. */ }
    finally { this.reading = false; }
  }
  private async establish(peer: string, video: boolean, incoming: boolean): Promise<void> {
    if (this.context === null || !this.linked) { throw new Error('ACCOUNT_NOT_LINKED'); }
    if (!waEngineService.isForeground()) { throw new Error('APP_BACKGROUND'); }
    if (this.preparing || (this.current.token.length > 0 && this.current.phase !== 'ended' && this.current.phase !== 'ringing')) { throw new Error('CALL_ALREADY_ACTIVE'); }
    const epoch = this.epoch; this.preparing = true;
    let token = '';
    try {
      const prepared = JSON.parse(await prepareCall(peer, video, incoming)) as CallSnapshot;
      token = prepared.token;
      if (epoch !== this.epoch) { throw new Error('CALL_SESSION_CHANGED'); }
      this.publish(prepared);
      await this.audioHost.open(this.context, token, (): void => { this.hangup().catch((): void => {}); });
      if (epoch !== this.epoch) { throw new Error('CALL_SESSION_CHANGED'); }
      if (video) {
        await this.waitVideoSurface(token, epoch);
        await this.videoHost.open(this.context, token, this.displaySurface, this.localSurface,
          (): void => { this.hangup().catch((): void => {}); }, (angle: number): void => {
            if (epoch === this.epoch && this.rotationAngle !== angle) {
              this.rotationAngle = angle; this.revision++; AppStorage.setOrCreate(CALL_REVISION_KEY, this.revision);
            }
          });
      }
      if (epoch !== this.epoch) { throw new Error('CALL_SESSION_CHANGED'); }
      const started = JSON.parse(await startCall(token)) as CallSnapshot;
      if (epoch !== this.epoch) { throw new Error('CALL_SESSION_CHANGED'); }
      this.publish(started);
      if (video) {
        const rotated = JSON.parse(await controlCall(token, 'rotate:' + this.videoHost.orientation().toString())) as CallSnapshot;
        if (epoch === this.epoch) { this.publish(rotated); }
      }
    } catch (error) {
      await this.audioHost.close();
      await this.videoHost.close();
      if (token.length > 0) { try { await controlCall(token, incoming ? 'reject' : 'hangup'); } catch (cleanup) {} try { await controlCall(token, 'hangup'); } catch (cleanup) {} }
      if (epoch === this.epoch) {
        const stopped = emptyCallSnapshot(); stopped.token = token; stopped.phase = 'ended';
        stopped.errorCode = (error as Error).message; this.publish(stopped);
      }
      throw error as Error;
    } finally { this.preparing = false; }
  }
  async place(peer: string, video: boolean = false): Promise<void> { await this.establish(peer, video, false); }
  async accept(): Promise<void> { await this.establish(this.current.peer, this.current.video, true); }
  async reject(): Promise<void> {
    const epoch = ++this.epoch; const token = this.current.token;
    await this.audioHost.close();
    await this.videoHost.close();
    const value = JSON.parse(await controlCall(token, 'reject')) as CallSnapshot;
    if (epoch === this.epoch) { this.publish(value); }
  }
  async hangup(): Promise<void> {
    const token = this.current.token; const epoch = ++this.epoch;
    await this.audioHost.close();
    await this.videoHost.close();
    if (token.length === 0) { return; }
    if (this.current.incoming && this.current.phase !== 'ended') { try { await controlCall(token, 'reject'); } catch (error) {} }
    const value = JSON.parse(await controlCall(token, 'hangup')) as CallSnapshot;
    if (epoch === this.epoch) { this.publish(value); }
    if (this.speakerEnabled) { await this.setSpeaker(false); }
  }
  async mute(): Promise<void> {
    const epoch = this.epoch;
    const value = JSON.parse(await controlCall(this.current.token, this.current.muted ? 'unmute' : 'mute')) as CallSnapshot;
    if (epoch === this.epoch) { this.publish(value); }
  }
  async setSpeaker(enabled: boolean): Promise<void> {
    await audio.getAudioManager().getRoutingManager().setCommunicationDevice(audio.CommunicationDeviceType.SPEAKER, enabled);
    this.speakerEnabled = enabled; this.revision++; AppStorage.setOrCreate(CALL_REVISION_KEY, this.revision);
  }
  async release(): Promise<void> {
    this.epoch++; this.linked = false; this.stopPump();
    waEngineService.removeForegroundObserver(this.observer); this.observer = -1;
    try { await this.hangup(); }
    finally { this.context = null; this.publish(emptyCallSnapshot()); this.surfaceToken = ''; this.displaySurface = ''; this.localSurface = ''; }
  }
}
export const callService: CallService = new CallService();
export function callFailure(code: string): Resource {
  if (code === 'CALL_ALREADY_ACTIVE') { return $r('app.string.call_already_active'); }
  if (code === 'ACCOUNT_NOT_LINKED') { return $r('app.string.link_device'); }
  if (code === 'CALL_AUDIO_SETUP_FAILED' || code === 'PERMISSION_DENIED') { return $r('app.string.call_audio_failed'); }
  if (code === 'CALL_VIDEO_UNSUPPORTED') { return $r('app.string.call_video_unavailable'); }
  if (code.startsWith('CALL_VIDEO_') || code === 'INVALID_CALL_VIDEO') { return $r('app.string.call_video_failed'); }
  return $r('app.string.call_failed');
}
