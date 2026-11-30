import { SettingsDestination } from './SettingsDestination';
import { APP_ACCENT_KEY, accentColor } from '../theme/AccentColors';
import { settingsCanvas, settingsPagePadding } from '../theme/PresentationTheme';
import { ChromeMetrics } from '../theme/WharmonyChrome';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { ControlMaterialCache } from '../theme/SystemMaterial';
import { ChatWallpaper, BUILTIN_CHAT_WALLPAPERS, chatWallpaper } from '../models/ChatWallpapers';
import { ChatWallpaperSettings, chatAppearanceStore } from '../services/ChatAppearanceStore';
import { ChatWallpaperLayer } from '../components/ChatWallpaperLayer';
import { SnapshotDataSource } from '../utils/SnapshotDataSource';

@Component
export struct BuiltinWallpapersPage {
  @Prop chatId: string = '';
  @StorageProp('chatWallpaperApplyGlobally') applyGlobally: boolean = true;
  @StorageProp('chatAppearanceRevision') appearanceRevision: number = 0;
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp('wharmony.dark_appearance') darkAppearance: boolean = false;
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State previewId: string = '';
  @State saveFailed: boolean = false;
  private metrics: ChromeMetrics = new ChromeMetrics();
  private material: ControlMaterialCache = new ControlMaterialCache();
  private alive: boolean = false;
  private operation: number = 0;
  @State saving: boolean = false;
  onApplied: () => void = (): void => {};
  private scroller: Scroller = new Scroller();
  private data: SnapshotDataSource<ChatWallpaper> = new SnapshotDataSource<ChatWallpaper>(
    (row: ChatWallpaper): string => row.id);
  @State columns: string = 'repeat(auto-fit, 108vp)';

  aboutToAppear(): void {
    this.metrics.load(this.getUIContext());
    this.alive = true;
    try {
      const context = this.getUIContext();
      const pixels = context.getHostContext()?.resourceManager.getNumber($r('app.float.wallpaper_min_column').id);
      if (pixels !== undefined) { this.columns = `repeat(auto-fit, ${context.px2vp(pixels)}vp)`; }
    } catch (error) { this.columns = 'repeat(auto-fit, 108vp)'; }
    this.data.replace(BUILTIN_CHAT_WALLPAPERS);

  }

  aboutToDisappear(): void { this.alive = false; this.operation++; }

  private closePreview(): boolean {
    if (this.saving) { return true; }
    if (this.previewId.length > 0) { this.previewId = ''; this.saveFailed = false; return true; }
    return false;
  }

  private wallpaperSettings(): ChatWallpaperSettings {
    const revision = this.appearanceRevision;
    if (revision < 0) { return { wallpaper: 'classic', source: 'doodle', photo: '', official: '' }; }
    return chatAppearanceStore.wallpaperForChat(this.chatId);
  }
  private selected(id: string): boolean {
    const settings = this.wallpaperSettings();
    return settings.source === 'official' && settings.official === id;
  }
  private scopeCaption(): Resource {
    return this.chatId.length === 0 || this.applyGlobally ? $r('app.string.chat_theme_global_caption') : $r('app.string.chat_theme_chat_caption');
  }

  private async apply(): Promise<void> {
    if (this.saving) { return; }
    const operation = ++this.operation;
    this.saving = true;
    try {
      await chatAppearanceStore.saveOfficialWallpaper(this.previewId, this.chatId, this.applyGlobally);
    } catch (error) {
      if (this.alive && this.operation === operation) { this.saveFailed = true; this.saving = false; }
      return;
    }
    if (this.alive && this.operation === operation) {
      this.saveFailed = false;
      this.saving = false;
      try {
        const context = this.getUIContext().getHostContext();
        if (context !== undefined) {
          this.getUIContext().getPromptAction().showToast({
            message: context.resourceManager.getStringSync($r('app.string.wallpaper_applied').id)
          });
        }
      } catch (error) { /* A toast failure does not undo the committed appearance. */ }
      this.onApplied();
    }
  }

  @Builder
  private card(item: ChatWallpaper) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Column({ space: $r('app.float.chat_small_gap') }) {
        Stack({ alignContent: Alignment.BottomEnd }) {
          ChatWallpaperLayer({ wallpaperId: item.id })
          if (this.selected(item.id)) {
            SymbolGlyph($r('sys.symbol.checkmark_circle_fill_1'))
              .fontSize($r('app.float.chat_icon_size')).fontColor([accentColor(this.accentTheme)])
              .backgroundColor($r('app.color.surface')).borderRadius($r('app.float.chat_bubble_radius'))
              .margin($r('app.float.chat_small_gap'))
          }
        }.width('100%').aspectRatio(0.5625).clip(true).borderRadius($r('app.float.wallpaper_card_radius'))
        Text(item.name).fontSize($r('app.float.caption_size')).fontColor($r('app.color.text_primary'))
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).textAlign(TextAlign.Start).width('100%')
      }
    }
    .id(`wharmony_wallpaper_${item.id}`)
    .width('100%').padding($r('app.float.wallpaper_card_inset')).backgroundColor(Color.Transparent)
    .accessibilityText(item.name)
    .accessibilitySelected(this.selected(item.id))
    .onClick((): void => { this.previewId = item.id; this.saveFailed = false; })
  }

  @Builder
  private picker() {
    Column({ space: $r('app.float.chat_item_gap') }) {
      Text(this.scopeCaption()).width('100%')
        .fontSize($r('app.float.caption_size')).fontColor($r('app.color.text_secondary'))
      Grid(this.scroller) {
        LazyForEach(this.data, (item: ChatWallpaper) => { GridItem() { this.card(item) } },
          (item: ChatWallpaper): string => item.id)
      }
      .id('wharmony_wallpaper_grid')
      .columnsTemplate(this.columns)
      .columnsGap($r('app.float.chat_item_gap')).rowsGap($r('app.float.chat_item_gap'))
      .cachedCount(2).scrollBar(BarState.Off).width('100%').layoutWeight(1)
        .backgroundColor($r('app.color.settings_surface')).borderRadius($r('app.float.settings_group_radius'))
    }
    .width('100%').height('100%')
    .padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
    .backgroundColor(settingsCanvas())
  }

  @Builder
  private preview() {
    Stack({ alignContent: Alignment.Bottom }) {
      ChatWallpaperLayer({ wallpaperId: this.previewId })
      Column({ space: $r('app.float.chat_item_gap') }) {
        Text(chatWallpaper(this.previewId).name)
          .fontSize($r('app.float.heading_size')).fontColor($r('app.color.text_primary'))
        Text(this.scopeCaption())
          .fontSize($r('app.float.caption_size')).fontColor($r('app.color.text_secondary'))
        if (this.saveFailed) {
          Text($r('app.string.wallpaper_save_failed')).fontSize($r('app.float.caption_size'))
            .fontColor($r('app.color.text_error'))
        }
        Button($r('app.string.wallpaper_apply'))
          .id('wharmony_apply_wallpaper').width('100%').height($r('app.float.button_height'))
          .fontColor($r('app.color.text_on_accent')).backgroundColor(accentColor(this.accentTheme))
          .enabled(!this.saving).onClick((): void => { this.apply(); })
      }
      .width('100%').padding({ left: $r('app.float.page_gutter'), right: $r('app.float.page_gutter'),
        top: $r('app.float.page_gutter'), bottom: this.bottomInset + this.metrics.rootBarHeight + this.metrics.sectionGap }).backgroundColor($r('app.color.settings_surface'))
    }.id('wharmony_wallpaper_preview').width('100%').height('100%')
  }

  build() {
    SettingsDestination({ title: this.previewId.length > 0 ? $r('app.string.wallpaper_preview') : $r('app.string.builtin_wallpapers_title'),
      scroller: this.scroller, controlId: 'wharmony_builtin_wallpapers', bindScroll: this.previewId.length === 0, onBack: (): boolean => this.closePreview() }) {
      if (this.previewId.length > 0) { this.preview() } else { this.picker() }
    }
  }
}
