import { ChatWallpaper } from './ChatWallpaper';
import { SettingsGroup, SettingsFootnote } from './SettingsPrimitives';
import { APP_ACCENT_KEY, accentColor } from '../theme/AccentColors';
import { chatAppearanceStore, wallpaperDim } from '../services/ChatAppearanceStore';

@Component
export struct WallpaperDimControl {
  @Prop @Watch('scopeChanged') chatId: string = '';
  @Prop @Watch('scopeChanged') applyGlobally: boolean = true;
  @StorageProp(APP_ACCENT_KEY) accent: string = 'green';
  @StorageProp('chatAppearanceRevision') @Watch('appearanceChanged') revision: number = 0;
  @State percent: number = 0;
  @State saving: boolean = false;
  @State failed: boolean = false;
  private alive: boolean = false;
  private generation: number = 0;
  private previewOwner: number = 0;

  private global(): boolean { return this.applyGlobally || this.chatId.length === 0; }
  private committed(): number {
    const settings = this.global() ? chatAppearanceStore.wallpaperForApplication() : chatAppearanceStore.wallpaperForChat(this.chatId);
    return Math.round(wallpaperDim(settings.dim) * 100);
  }
  aboutToAppear(): void { this.alive = true; this.percent = this.committed(); }
  aboutToDisappear(): void { this.alive = false; this.generation++; this.cancelPreview(); }
  private cancelPreview(): void {
    chatAppearanceStore.endDimPreview(this.previewOwner); this.previewOwner = 0;
  }
  private scopeChanged(): void {
    this.generation++; this.cancelPreview(); this.saving = false; this.failed = false;
    if (this.alive) { this.percent = this.committed(); }
  }
  private appearanceChanged(): void {
    if (this.alive && this.previewOwner === 0 && !this.saving) { this.percent = this.committed(); }
  }
  private change(value: number, mode: SliderChangeMode): void {
    if (!this.alive || this.saving || !Number.isFinite(value)) { return; }
    this.percent = Math.round(Math.max(0, Math.min(100, value)));
    if (this.previewOwner === 0) {
      this.previewOwner = chatAppearanceStore.beginDimPreview(this.chatId, this.global(), this.percent / 100);
    } else { chatAppearanceStore.updateDimPreview(this.previewOwner, this.percent / 100); }
    if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) { this.commit(); }
  }
  private async commit(): Promise<void> {
    const generation = ++this.generation;
    const owner = this.previewOwner;
    const chatId = this.chatId;
    const global = this.global();
    const dim = this.percent / 100;
    this.saving = true; this.failed = false;
    try { await chatAppearanceStore.saveWallpaperDim(dim, chatId, global); }
    catch (error) { if (this.alive && generation === this.generation) { this.failed = true; } }
    finally {
      chatAppearanceStore.endDimPreview(owner);
      if (this.alive && generation === this.generation) {
        this.previewOwner = 0; this.saving = false; this.percent = this.committed();
      }
    }
  }

  build() {
    SettingsGroup({ title: $r('app.string.wallpaper_dim_title'), footer: $r('app.string.wallpaper_dim_caption') }) {
      Column({ space: $r('app.float.settings_caption_gap') }) {
        Stack() {
          ChatWallpaper({ chatId: this.chatId, application: this.global(), dimOverride: this.percent / 100 })
        }.id('wharmony_wallpaper_dim_sample').width('100%').height($r('app.float.wallpaper_dim_preview_height'))
          .borderRadius($r('app.float.chat_bubble_radius')).clip(true)
        Row() {
          Text($r('app.string.wallpaper_dim_light')).fontSize($r('app.float.settings_caption_size')).fontColor($r('app.color.text_secondary'))
          Blank()
          Text($r('app.string.wallpaper_dim_value', this.percent)).id('wharmony_wallpaper_dim_value')
            .fontSize($r('app.float.settings_row_text_size')).fontColor($r('app.color.text_primary'))
          Blank()
          Text($r('app.string.wallpaper_dim_dark')).fontSize($r('app.float.settings_caption_size')).fontColor($r('app.color.text_secondary'))
        }.width('100%')
        Slider({ value: this.percent, min: 0, max: 100, step: 1 }).id('wharmony_wallpaper_dim_slider').width('100%')
          .selectedColor(accentColor(this.accent)).trackColor($r('app.color.input_background'))
          .accessibilityText($r('app.string.wallpaper_dim_title')).enabled(!this.saving)
          .onChange((value: number, mode: SliderChangeMode): void => { this.change(value, mode); })
        if (this.failed) { SettingsFootnote({ text: $r('app.string.theme_save_failed'), error: true, controlId: 'wharmony_wallpaper_dim_error' }) }
      }.width('100%').padding($r('app.float.settings_row_inset'))
    }
  }
}
