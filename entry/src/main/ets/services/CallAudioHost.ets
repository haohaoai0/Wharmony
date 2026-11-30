import { common } from '@kit.AbilityKit';
import { audio } from '@kit.AudioKit';
import { pushCallAudio, pullCallAudio } from 'wa_native';
import { requireChatPermission } from './ChatContentService';

// Platform PCM only. Rust owns codec negotiation, E2E media, relay and call state.
export class CallAudioHost {
  private capturer: audio.AudioCapturer | null = null;
  private renderer: audio.AudioRenderer | null = null;
  private token: string = '';
  private generation: number = 0;
  private timer: number = -1;
  private inputBusy: boolean = false;
  private outputBusy: boolean = false;
  private chunks: Uint8Array[] = [];
  private offset: number = 0;
  private onFailure: () => void = (): void => {};
  private fill(buffer: ArrayBuffer): void {
    const target = new Uint8Array(buffer); target.fill(0);
    let written = 0;
    while (written < target.length && this.chunks.length > 0) {
      const first = this.chunks[0]; const count = Math.min(target.length - written, first.length - this.offset);
      target.set(first.subarray(this.offset, this.offset + count), written); this.offset += count; written += count;
      if (this.offset >= first.length) { this.chunks.shift(); this.offset = 0; }
    }
  }
  private async pull(generation: number): Promise<void> {
    if (generation !== this.generation || this.token.length === 0 || this.outputBusy) { return; }
    this.outputBusy = true;
    try {
      const buffer = await pullCallAudio(this.token);
      if (generation !== this.generation || buffer.byteLength === 0) { return; }
      if (this.chunks.length >= 8) { this.chunks.shift(); this.offset = 0; }
      this.chunks.push(new Uint8Array(buffer));
    } catch (error) { if (generation === this.generation) { this.onFailure(); } }
    finally { this.outputBusy = false; }
  }
  private async input(buffer: ArrayBuffer, generation: number): Promise<void> {
    if (generation !== this.generation || this.token.length === 0 || this.inputBusy) { return; }
    this.inputBusy = true;
    try { await pushCallAudio(this.token, buffer); }
    catch (error) { if (generation === this.generation) { this.onFailure(); } }
    finally { this.inputBusy = false; }
  }
  async open(context: common.UIAbilityContext, token: string, onFailure: () => void): Promise<void> {
    await this.close();
    const generation = ++this.generation; this.onFailure = onFailure;
    await requireChatPermission(context, 'ohos.permission.MICROPHONE');
    if (generation !== this.generation) { throw new Error('CALL_SESSION_CHANGED'); }
    const stream: audio.AudioStreamInfo = { samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
      channels: audio.AudioChannel.CHANNEL_1, sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
      encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW };
    try {
      const renderer = await audio.createAudioRenderer({ streamInfo: stream,
        rendererInfo: { usage: audio.StreamUsage.STREAM_USAGE_VOICE_COMMUNICATION, rendererFlags: 0 } });
      if (generation !== this.generation) { await renderer.release(); throw new Error('CALL_SESSION_CHANGED'); }
      this.renderer = renderer;
      renderer.on('writeData', (buffer: ArrayBuffer): audio.AudioDataCallbackResult => { this.fill(buffer); return audio.AudioDataCallbackResult.VALID; });
      const capturer = await audio.createAudioCapturer({ streamInfo: stream,
        capturerInfo: { source: audio.SourceType.SOURCE_TYPE_VOICE_COMMUNICATION, capturerFlags: 0 } });
      if (generation !== this.generation) { await capturer.release(); throw new Error('CALL_SESSION_CHANGED'); }
      this.capturer = capturer; this.token = token;
      capturer.on('readData', (buffer: ArrayBuffer): void => { this.input(buffer, generation); });
      await renderer.start(); await capturer.start();
      if (generation !== this.generation) { throw new Error('CALL_SESSION_CHANGED'); }
      this.timer = setInterval((): void => { this.pull(generation); }, 20);
    } catch (error) { if (generation === this.generation) { await this.close(); } throw new Error('CALL_AUDIO_SETUP_FAILED'); }
  }
  async close(): Promise<void> {
    this.generation++; this.token = ''; clearInterval(this.timer); this.timer = -1; this.chunks = []; this.offset = 0;
    const capturer = this.capturer; this.capturer = null;
    const renderer = this.renderer; this.renderer = null;
    if (capturer !== null) { try { await capturer.stop(); } catch (error) {} try { capturer.off('readData'); await capturer.release(); } catch (error) {} }
    if (renderer !== null) { try { await renderer.stop(); } catch (error) {} try { renderer.off('writeData'); await renderer.release(); } catch (error) {} }
  }
}
