import { common } from '@kit.AbilityKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { media } from '@kit.MediaKit';
import { audio } from '@kit.AudioKit';
import { ChatMessage } from '../models/ChatModels';
import { readChatContent } from '../models/ChatContentModels';
import { downloadChatMedia, writeChatFile } from './ChatContentService';
import { photoOrientation } from './ProfilePhotoService';

// Presentation resources only. Rust retains the authoritative media and enforces
// message privacy/revocation; these decoded pixels and player files are temporary.
export class InlineMediaAsset {
  pixels: image.PixelMap | null = null;
  path: string = '';
  uri: string = '';
  ratio: number = 1;
  async release(): Promise<void> {
    const pixels = this.pixels; this.pixels = null;
    if (pixels !== null) { try { await pixels.release(); } catch (error) {} }
    const path = this.path; this.path = ''; this.uri = '';
    if (path.length > 0) { try { await fileIo.unlink(path); } catch (error) {} }
  }
}

class MediaLoadGate {
  private running: number = 0;
  private waiting: (() => void)[] = [];
  async acquire(): Promise<void> {
    if (this.running >= 2) { await new Promise<void>((resolve): void => { this.waiting.push(resolve); }); }
    else { this.running++; }
  }
  release(): void {
    const next = this.waiting.shift();
    if (next !== undefined) { next(); } else { this.running--; }
  }
}
const loadGate: MediaLoadGate = new MediaLoadGate();

export function mediaTime(milliseconds: number): string {
  const seconds = Math.floor(Math.max(0, Number.isFinite(milliseconds) ? milliseconds : 0) / 1000);
  return Math.floor(seconds / 60).toString() + ':' + (seconds % 60).toString().padStart(2, '0');
}

export async function loadInlineMedia(context: common.Context, message: ChatMessage, current: () => boolean): Promise<InlineMediaAsset> {
  if (!['image', 'sticker', 'audio', 'video'].includes(message.kind)) { throw new Error('INLINE_MEDIA_KIND'); }
  const asset = new InlineMediaAsset();
  await loadGate.acquire();
  try {
    if (!current()) { throw new Error('INLINE_MEDIA_CANCELLED'); }
    const bytes = await downloadChatMedia(message.chatId, message.rowId.toString());
    if (!current()) { throw new Error('INLINE_MEDIA_CANCELLED'); }
    if (message.kind === 'image' || message.kind === 'sticker') {
      const source = image.createImageSource(bytes);
      try {
        const info = await source.getImageInfo();
        if (info.size.width <= 0 || info.size.height <= 0 || info.size.width * info.size.height > 80000000) { throw new Error('INLINE_IMAGE_SIZE'); }
        const ratio = Math.min(1, 800 / Math.max(info.size.width, info.size.height));
        asset.pixels = await source.createPixelMap({ editable: true,
          desiredSize: { width: Math.max(1, Math.round(info.size.width * ratio)), height: Math.max(1, Math.round(info.size.height * ratio)) } });
        let orientation = 1;
        try { orientation = photoOrientation(await source.getImageProperty(image.PropertyKey.ORIENTATION)); } catch (error) {}
        if (orientation === 2 || orientation === 5 || orientation === 7) { await asset.pixels.flip(true, false); }
        else if (orientation === 4) { await asset.pixels.flip(false, true); }
        if (orientation === 3) { await asset.pixels.rotate(180); }
        else if (orientation === 5 || orientation === 8) { await asset.pixels.rotate(270); }
        else if (orientation === 6 || orientation === 7) { await asset.pixels.rotate(90); }
        const actual = await asset.pixels.getImageInfo(); asset.ratio = actual.size.width / actual.size.height;
      } finally { await source.release(); }
    } else {
      const content = readChatContent(message.content);
      const extension = message.kind === 'video' ? '.mp4' : content.mime.includes('amr') ? '.amr' : content.mime.includes('ogg') ? '.ogg' : content.mime.includes('mpeg') ? '.mp3' : '.m4a';
      asset.path = context.cacheDir + '/chat-inline-' + Date.now().toString() + '-' + Math.floor(Math.random() * 1000000000).toString() + extension;
      await writeChatFile(asset.path, bytes); asset.uri = fileUri.getUriFromPath(asset.path);
      if (!current()) { throw new Error('INLINE_MEDIA_CANCELLED'); }
      if (message.kind === 'video') {
        asset.ratio = 16 / 9;
        const file = await fileIo.open(asset.path, fileIo.OpenMode.READ_ONLY);
        let generator: media.AVImageGenerator | null = null;
        try {
          const stat = await fileIo.stat(file.fd); generator = await media.createAVImageGenerator();
          generator.fdSrc = { fd: file.fd, offset: 0, length: stat.size };
          asset.pixels = await generator.fetchFrameByTime(0, media.AVImageQueryOptions.AV_IMAGE_QUERY_NEXT_SYNC, { width: 640, height: 640 });
          const info = await asset.pixels.getImageInfo(); asset.ratio = info.size.width / info.size.height;
        } catch (error) {
          // A missing poster must not prevent playback of a valid downloaded video.
          if (!current()) { throw new Error('INLINE_MEDIA_CANCELLED'); }
        } finally {
          if (generator !== null) { await generator.release(); } await fileIo.close(file);
        }
      }
    }
    if (!current()) { throw new Error('INLINE_MEDIA_CANCELLED'); }
    return asset;
  } catch (error) { await asset.release(); throw new Error('INLINE_MEDIA_LOAD_FAILED'); }
  finally { loadGate.release(); }
}

export class MediaPlaybackCoordinator {
  private owner: string = '';
  private stop: (() => void) | null = null;
  claim(owner: string, stop: () => void): void {
    if (this.owner !== owner) { this.stopAll(); }
    this.owner = owner; this.stop = stop;
  }
  release(owner: string): void { if (owner === this.owner) { this.owner = ''; this.stop = null; } }
  stopAll(): void {
    const stop = this.stop; this.stop = null; this.owner = '';
    if (stop !== null) { stop(); }
  }
}
export const mediaPlayback: MediaPlaybackCoordinator = new MediaPlaybackCoordinator();

export class InlineAudioSession {
  private player: media.AVPlayer | null = null;
  private file: fileIo.File | null = null;
  private generation: number = 0;
  private position: number = 0;
  private duration: number = 0;
  private requestedPlayback: boolean = false;
  private notify: (state: string, position: number, duration: number) => void = (): void => {};
  async open(path: string, notify: (state: string, position: number, duration: number) => void): Promise<void> {
    const cleanup = this.dispose();
    const generation = this.generation;
    await cleanup;
    if (generation !== this.generation) { return; }
    this.notify = notify; this.position = 0; this.duration = 0; this.requestedPlayback = true;
    const file = await fileIo.open(path, fileIo.OpenMode.READ_ONLY);
    if (generation !== this.generation) { await fileIo.close(file); return; }
    this.file = file;
    try {
      const player = await media.createAVPlayer();
      if (generation !== this.generation) { await player.release(); return; }
      this.player = player;
      player.on('stateChange', (state: string): void => {
        if (generation !== this.generation || this.player !== player) { return; }
        this.notify(state, this.position, this.duration);
        if (state === 'initialized') {
          try {
            player.audioRendererInfo = { usage: audio.StreamUsage.STREAM_USAGE_VOICE_MESSAGE, rendererFlags: 0 };
            player.prepare().catch((): void => { if (generation === this.generation) { this.notify('error', this.position, this.duration); } });
          } catch (error) { this.notify('error', this.position, this.duration); }
        } else if (state === 'prepared') {
          this.duration = Math.max(0, player.duration);
          if (this.requestedPlayback) {
            player.play().catch((): void => { if (generation === this.generation) { this.notify('error', this.position, this.duration); } });
          }
        }
      });
      player.on('timeUpdate', (position: number): void => {
        if (generation === this.generation) { this.position = position; this.notify(player.state, position, this.duration); }
      });
      player.on('durationUpdate', (duration: number): void => {
        if (generation === this.generation) { this.duration = duration; this.notify(player.state, this.position, duration); }
      });
      player.on('error', (): void => { if (generation === this.generation) { this.notify('error', this.position, this.duration); } });
      const stat = await fileIo.stat(file.fd);
      if (generation === this.generation) { player.fdSrc = { fd: file.fd, offset: 0, length: stat.size }; }
    } catch (error) { if (generation === this.generation) { await this.dispose(); } throw new Error('INLINE_AUDIO_FAILED'); }
  }
  async toggle(): Promise<void> {
    if (this.player === null) { return; }
    if (this.player.state === 'playing') { this.requestedPlayback = false; await this.player.pause(); }
    else if (this.player.state === 'paused' || this.player.state === 'prepared' || this.player.state === 'completed') { this.requestedPlayback = true; await this.player.play(); }
  }
  async pause(): Promise<void> { this.requestedPlayback = false; if (this.player?.state === 'playing') { await this.player.pause(); } }
  seek(position: number): void {
    if (this.player !== null && ['playing', 'paused', 'prepared', 'completed'].includes(this.player.state)) {
      this.player.seek(Math.max(0, Math.min(position, this.duration)), media.SeekMode.SEEK_CLOSEST);
    }
  }
  async dispose(): Promise<void> {
    this.generation++;
    this.requestedPlayback = false;
    const player = this.player; this.player = null;
    const file = this.file; this.file = null;
    if (player !== null) { try { await player.release(); } catch (error) {} }
    if (file !== null) { try { await fileIo.close(file); } catch (error) {} }
  }
}
