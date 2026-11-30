import { image } from '@kit.ImageKit';

export const PAGE_BACKGROUND_TEXTURE_PIXELS: number = 2000000;
const MAX_CACHED_TEXTURES: number = 4;
const MAX_CACHED_BYTES: number = 32 * 1024 * 1024;

export class PageBackgroundTexture {
  key: string;
  appearance: string;
  pixels: image.PixelMap | undefined = undefined;
  ready: Promise<image.PixelMap | undefined> = Promise.resolve<image.PixelMap | undefined>(undefined);
  users: number = 0;
  bytes: number = 0;
  lastUsed: number = 0;
  retired: boolean = false;
  constructor(key: string, appearance: string) { this.key = key; this.appearance = appearance; }
}

// HarmonyX's page-background approach: cache wallpaper pixels, never a page,
// UIContext, message surface or navigation snapshot. Each mounted page leases
// its texture so an appearance change cannot release another page's live image.
export class PageBackgroundTextureCache {
  private entries: Map<string, PageBackgroundTexture> = new Map<string, PageBackgroundTexture>();
  private appearance: string = '';
  private clock: number = 0;
  private selectAppearance(appearance: string): void {
    if (appearance === this.appearance) { return; }
    this.appearance = appearance; this.clear();
  }
  reuse(appearance: string): PageBackgroundTexture | undefined {
    this.selectAppearance(appearance);
    let newest: PageBackgroundTexture | undefined = undefined;
    for (const entry of this.entries.values()) {
      if (entry.pixels !== undefined && (newest === undefined || entry.lastUsed > newest.lastUsed)) { newest = entry; }
    }
    if (newest !== undefined) { newest.users++; newest.lastUsed = ++this.clock; }
    return newest;
  }
  acquire(key: string, appearance: string, create: () => Promise<image.PixelMap>): PageBackgroundTexture {
    this.selectAppearance(appearance);
    const cached = this.entries.get(key);
    if (cached !== undefined) { cached.users++; cached.lastUsed = ++this.clock; return cached; }
    const entry = new PageBackgroundTexture(key, appearance);
    entry.users = 1; entry.lastUsed = ++this.clock; this.entries.set(key, entry);
    entry.ready = this.compose(entry, create);
    return entry;
  }
  private async compose(entry: PageBackgroundTexture, create: () => Promise<image.PixelMap>): Promise<image.PixelMap | undefined> {
    try {
      const pixels = await create(); entry.pixels = pixels; entry.bytes = pixels.getPixelBytesNumber();
      if (entry.retired && entry.users === 0) { this.dispose(entry); return undefined; }
      this.trim(); return pixels;
    } catch (error) {
      if (this.entries.get(entry.key) === entry) { this.entries.delete(entry.key); }
      entry.retired = true; this.dispose(entry); return undefined;
    }
  }
  release(entry: PageBackgroundTexture): void {
    entry.users = Math.max(0, entry.users - 1);
    if (entry.retired && entry.users === 0) { this.dispose(entry); }
    this.trim();
  }
  private dispose(entry: PageBackgroundTexture): void {
    const pixels = entry.pixels; entry.pixels = undefined; entry.bytes = 0;
    if (pixels !== undefined) { try { pixels.release().catch((): void => {}); } catch (error) {} }
  }
  private trim(): void {
    let bytes = 0; const idle: PageBackgroundTexture[] = [];
    this.entries.forEach((entry: PageBackgroundTexture): void => {
      bytes += entry.bytes;
      if (entry.users === 0 && entry.pixels !== undefined) { idle.push(entry); }
    });
    idle.sort((left: PageBackgroundTexture, right: PageBackgroundTexture): number => left.lastUsed - right.lastUsed);
    for (const entry of idle) {
      if (this.entries.size <= MAX_CACHED_TEXTURES && bytes <= MAX_CACHED_BYTES) { break; }
      bytes -= entry.bytes; this.entries.delete(entry.key); entry.retired = true; this.dispose(entry);
    }
  }
  clear(): void {
    this.entries.forEach((entry: PageBackgroundTexture): void => {
      entry.retired = true; if (entry.users === 0) { this.dispose(entry); }
    });
    this.entries.clear();
  }
}
export const pageBackgroundTextureCache: PageBackgroundTextureCache = new PageBackgroundTextureCache();
