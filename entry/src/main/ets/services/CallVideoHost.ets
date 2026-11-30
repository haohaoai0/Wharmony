import { common } from '@kit.AbilityKit';
import { camera } from '@kit.CameraKit';
import { openCallVideo, closeCallVideo, readCameraVideo, writeRemoteVideo, requestCameraKeyframe, pushCallVideo, pullCallVideo } from 'wa_native';
import { requireChatPermission } from './ChatContentService';

interface CodecSurface { handle: string; surface: string; }
export class CallVideoHost {
  private input: camera.CameraInput | null = null;
  private session: camera.VideoSession | null = null;
  private output: camera.VideoOutput | null = null;
  private preview: camera.PreviewOutput | null = null;
  private codec: string = '';
  private token: string = '';
  private timer: number = -1;
  private generation: number = 0;
  private pumping: boolean = false;
  private keyframes: number = 0;
  private cameraOrientation: number = 0;
  orientation(): number { return this.cameraOrientation; }
  private onFailure: () => void = (): void => {};
  private rotation: (angle: number) => void = (): void => {};
  async open(context: common.UIAbilityContext, token: string, display: string, local: string,
    onFailure: () => void, rotation: (angle: number) => void): Promise<void> {
    await this.close(); const generation = ++this.generation;
    this.onFailure = onFailure; this.rotation = rotation;
    await requireChatPermission(context, 'ohos.permission.CAMERA');
    if (generation !== this.generation) { throw new Error('CALL_SESSION_CHANGED'); }
    try {
      const manager = camera.getCameraManager(context);
      const devices = manager.getSupportedCameras();
      const front = devices.find((value: camera.CameraDevice): boolean => value.cameraPosition === camera.CameraPosition.CAMERA_POSITION_FRONT);
      const device = front === undefined ? devices[0] : front;
      if (device === undefined) { throw new Error('CALL_VIDEO_UNSUPPORTED'); }
      this.cameraOrientation = Math.floor(((device.cameraOrientation % 360) + 360) % 360 / 90);
      const capability = manager.getSupportedOutputCapability(device, camera.SceneMode.NORMAL_VIDEO);
      const profiles = capability.videoProfiles.filter((value: camera.VideoProfile): boolean => value.size.width <= 1280 && value.size.height <= 1280 && value.frameRateRange.min <= 30);
      profiles.sort((a: camera.VideoProfile, b: camera.VideoProfile): number => Math.abs(a.size.width * a.size.height - 640 * 480) - Math.abs(b.size.width * b.size.height - 640 * 480));
      const profile = profiles[0];
      if (profile === undefined) { throw new Error('CALL_VIDEO_UNSUPPORTED'); }
      const result = JSON.parse(await openCallVideo(display, profile.size.width, profile.size.height, Math.max(1, profile.frameRateRange.min))) as CodecSurface;
      if (generation !== this.generation) { await closeCallVideo(result.handle); throw new Error('CALL_SESSION_CHANGED'); }
      this.codec = result.handle; this.token = token;
      const input = manager.createCameraInput(device); this.input = input; await input.open();
      if (generation !== this.generation) { throw new Error('CALL_SESSION_CHANGED'); }
      const session = manager.createSession<camera.VideoSession>(camera.SceneMode.NORMAL_VIDEO); this.session = session;
      session.beginConfig(); session.addInput(input);
      const output = manager.createVideoOutput(profile, result.surface); this.output = output; session.addOutput(output);
      const previewProfile = capability.previewProfiles.find((value: camera.Profile): boolean => value.size.width === profile.size.width && value.size.height === profile.size.height);
      if (previewProfile !== undefined && local.length > 0) {
        const preview = manager.createPreviewOutput(previewProfile, local);
        if (session.canAddOutput(preview)) { this.preview = preview; session.addOutput(preview); }
        else { await preview.release(); }
      }
      await session.commitConfig();
      if (generation !== this.generation) { throw new Error('CALL_SESSION_CHANGED'); }
      await session.start(); await output.start();
      if (generation !== this.generation) { throw new Error('CALL_SESSION_CHANGED'); }
      this.timer = setInterval((): void => { this.pump(generation); }, 20);
    } catch (error) {
      if (generation === this.generation) { await this.close(); }
      const code = (error as Error).message;
      if (code === 'CALL_VIDEO_UNSUPPORTED' || code === 'CALL_VIDEO_SETUP_FAILED:2:0') { throw new Error('CALL_VIDEO_UNSUPPORTED'); }
      throw new Error('CALL_VIDEO_SETUP_FAILED');
    }
  }
  private async pump(generation: number): Promise<void> {
    if (generation !== this.generation || this.pumping || this.codec.length === 0) { return; }
    this.pumping = true; const codec = this.codec; const token = this.token;
    try {
      const cameraBytes = await readCameraVideo(codec);
      if (generation !== this.generation) { return; }
      if (cameraBytes.byteLength > 0) {
        try { await pushCallVideo(token, cameraBytes); }
        catch (error) { if ((error as Error).message !== 'CALL_VIDEO_BACKPRESSURE') { throw error as Error; } }
      }
      if (generation !== this.generation) { return; }
      const remote = await pullCallVideo(token);
      if (generation !== this.generation) { return; }
      if (remote.byteLength > 6) { this.rotation((new Uint8Array(remote)[0] & 3) * 90); await writeRemoteVideo(codec, remote); }
    } catch (error) { if (generation === this.generation) { this.onFailure(); } }
    finally { this.pumping = false; }
  }
  async requestKeyframe(count: number): Promise<void> {
    if (count <= this.keyframes || this.codec.length === 0) { return; }
    this.keyframes = count; await requestCameraKeyframe(this.codec);
  }
  async close(): Promise<void> {
    this.generation++; clearInterval(this.timer); this.timer = -1; this.token = ''; this.keyframes = 0;
    const session = this.session; this.session = null;
    const output = this.output; this.output = null;
    const preview = this.preview; this.preview = null;
    const input = this.input; this.input = null;
    const codec = this.codec; this.codec = '';
    if (output !== null) { try { await output.stop(); } catch (error) {} }
    if (session !== null) { try { await session.stop(); } catch (error) {} try { await session.release(); } catch (error) {} }
    if (output !== null) { try { await output.release(); } catch (error) {} }
    if (preview !== null) { try { await preview.release(); } catch (error) {} }
    if (input !== null) { try { await input.close(); } catch (error) {} }
    if (codec.length > 0) { try { await closeCallVideo(codec); } catch (error) {} }
  }
}
