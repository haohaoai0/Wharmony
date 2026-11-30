import { image } from '@kit.ImageKit';
import { chatAppearanceStore, chatPalette, wallpaperTextureStyle } from '../services/ChatAppearanceStore';
import { PageBackgroundTexture, pageBackgroundTextureCache, PAGE_BACKGROUND_TEXTURE_PIXELS } from '../services/PageBackgroundTextureCache';
import { ChatWallpaper } from './ChatWallpaper';

@Component
struct ApplicationPageBackground {
  @StorageProp('chatAppearanceRevision') @Watch('backgroundChanged') revision: number = 0;
  @StorageProp('wharmony.dark_appearance') @Watch('backgroundChanged') dark: boolean = false;
  @StorageProp('chatWallpaperDimPreviewRevision') dimPreviewRevision: number = 0;
  @State pixels: image.PixelMap | undefined = undefined;
  @State fallback: boolean = false;
  private mounted: boolean = false;
  private generation: number = 0;
  private viewportWidth: number = 0;
  private viewportHeight: number = 0;
  private displayed: PageBackgroundTexture | undefined = undefined;
  private pending: PageBackgroundTexture | undefined = undefined;
  private resizeTimer: number = -1;

  private appearance(): string {
    const wallpaper = chatAppearanceStore.wallpaperForApplication();
    return wallpaperTextureStyle(wallpaper) + '|' + this.dark.toString() + '|' + this.getUIContext().vp2px(1).toString();
  }
  aboutToAppear(): void {
    this.mounted = true;
    this.displayed = pageBackgroundTextureCache.reuse(this.appearance());
    this.pixels = this.displayed?.pixels;
    this.refresh();
  }
  aboutToDisappear(): void {
    this.mounted = false; this.generation++;
    if (this.resizeTimer >= 0) { clearTimeout(this.resizeTimer); this.resizeTimer = -1; }
    this.pixels = undefined;
    if (this.pending !== undefined) { pageBackgroundTextureCache.release(this.pending); this.pending = undefined; }
    if (this.displayed !== undefined) { pageBackgroundTextureCache.release(this.displayed); this.displayed = undefined; }
  }
  private backgroundChanged(): void { if (this.mounted) { this.refresh(); } }
  private show(entry: PageBackgroundTexture): void {
    const previous = this.displayed; this.displayed = entry; this.pending = undefined;
    this.pixels = entry.pixels; this.fallback = false;
    if (previous !== undefined) { pageBackgroundTextureCache.release(previous); }
  }
  private refresh(): void {
    if (!this.mounted) { return; }
    const appearance = this.appearance();
    if (this.displayed !== undefined && this.displayed.appearance !== appearance) {
      this.pixels = undefined; pageBackgroundTextureCache.release(this.displayed); this.displayed = undefined;
    }
    if (this.viewportWidth <= 0 || this.viewportHeight <= 0) { return; }
    const width = this.viewportWidth; const height = this.viewportHeight;
    const key = appearance + '|' + width.toString() + 'x' + height.toString();
    if (this.displayed?.key === key || this.pending?.key === key) { return; }
    const generation = ++this.generation;
    if (this.pending !== undefined) { pageBackgroundTextureCache.release(this.pending); this.pending = undefined; }
    const context = this.getUIContext();
    const scale = Math.min(1, Math.sqrt(PAGE_BACKGROUND_TEXTURE_PIXELS / (context.vp2px(width) * context.vp2px(height))));
    const entry = pageBackgroundTextureCache.acquire(key, appearance,
      (): Promise<image.PixelMap> => context.getComponentSnapshot().createFromBuilder(
        (): void => { this.rasterSource(width, height); }, 300, true, { scale: scale, waitUntilRenderFinished: true }));
    if (entry.pixels !== undefined) { this.show(entry); return; }
    this.pending = entry;
    entry.ready.then((pixels: image.PixelMap | undefined): void => {
      if (!this.mounted || generation !== this.generation) { return; }
      if (pixels !== undefined) { this.show(entry); }
      else { this.pending = undefined; pageBackgroundTextureCache.release(entry); this.fallback = this.displayed === undefined; }
    });
  }
  @Builder private rasterSource(width: number, height: number) {
    Stack() { ChatWallpaper({ application: true, syncImages: true, dimOverride: 0 }) }.width(width).height(height)
  }
  private dim(): number {
    const revision = this.revision + this.dimPreviewRevision;
    return revision < 0 ? 0 : chatAppearanceStore.effectiveWallpaperDim('', true);
  }
  build() {
    Stack() {
      if (this.pixels !== undefined) {
        Image(this.pixels).id('wharmony_page_background_texture').width('100%').height('100%').objectFit(ImageFit.Cover).syncLoad(true).draggable(false)
      } else if (this.fallback) { ChatWallpaper({ application: true, syncImages: true, dimOverride: 0 }) }
      Column().id('wharmony_application_wallpaper_dim').width('100%').height('100%')
        .backgroundColor($r('app.color.wallpaper_dim_overlay')).opacity(this.dim())
    }.id('wharmony_page_background').width('100%').height('100%')
      .backgroundColor(chatPalette(chatAppearanceStore.wallpaperForApplication().wallpaper).background)
      .clip(true).hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
      .onAreaChange((oldArea: Area, newArea: Area): void => {
        const width = Math.round(Number(newArea.width)); const height = Math.round(Number(newArea.height));
        if (width > 0 && height > 0 && (width !== this.viewportWidth || height !== this.viewportHeight)) {
          this.viewportWidth = width; this.viewportHeight = height;
          if (this.resizeTimer >= 0) { clearTimeout(this.resizeTimer); }
          this.resizeTimer = setTimeout((): void => { this.resizeTimer = -1; this.refresh(); }, 100);
        }
      })
  }
}

// Like HarmonyX, each native destination owns this complete, clipped surface.
// Only wallpaper pixels are shared; foreground controls never enter the cache.
@Builder
export function applicationPageBackground(): void { ApplicationPageBackground(); }
