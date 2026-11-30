import { SettingsDestination } from './SettingsDestination';
import { SettingsGroup, SettingsDivider, SettingsFootnote, SettingsSwitchRow } from './SettingsPrimitives';
import { settingsPagePadding } from '../theme/PresentationTheme';
import { APP_ACCENT_KEY, accentColor } from '../theme/AccentColors';
import { ChatPalette, CHAT_PALETTES, ChatWallpaperSettings, chatPalette, chatAppearanceStore } from '../services/ChatAppearanceStore';
import { ChromeMetrics } from '../theme/WharmonyChrome';
import { SettingsRow } from './SettingsRow';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { common } from '@kit.AbilityKit';
import { importChatWallpaper } from '../services/WallpaperImportService';
import { ChatWallpaper } from './ChatWallpaper';
import { WallpaperDimControl } from './WallpaperDimControl';

@Component
export struct ChatThemesPage {
  @Prop chatId: string = '';
  @StorageProp('chatWallpaperApplyGlobally') applyGlobally: boolean = true;
  @StorageProp('chatAppearanceRevision') appearanceRevision: number = 0;
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp('wharmony.dark_appearance') darkAppearance: boolean = false;
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @StorageProp('chatBubbleTheme') bubbleTheme: string = 'classic';
  @StorageProp('chatWallpaperTheme') wallpaperTheme: string = 'classic';
  @StorageProp('chatAppearanceRecovery') appearanceRecovery: string = '';
  @State saveFailed: boolean = false;
  @State picking: boolean = false;
  private scroller: Scroller = new Scroller();
  private alive: boolean = false;
  private operation: number = 0;
  private metrics: ChromeMetrics = new ChromeMetrics();
  onBuiltinWallpapers: () => void = (): void => {};
  onPalette: (wallpaper: boolean) => void = (): void => {};

  aboutToAppear(): void { this.metrics.load(this.getUIContext()); this.alive = true; }
  aboutToDisappear(): void { this.alive = false; this.operation++; }
  private current(operation: number): boolean { return this.alive && this.operation === operation; }
  private wallpaperSettings(): ChatWallpaperSettings { return chatAppearanceStore.wallpaperForChat(this.chatId); }
  private globalWallpaper(): boolean { return this.chatId.length === 0 || this.applyGlobally; }
  private toggleGlobal(value: boolean): boolean {
    if (this.chatId.length === 0) { return true; }
    AppStorage.setOrCreate('chatWallpaperApplyGlobally', value);
    return value;
  }

  private async select(id: string): Promise<void> {
    const operation = ++this.operation;
    try {
      await chatAppearanceStore.savePalette(id, 'both', this.chatId, this.applyGlobally);
      if (this.current(operation)) { this.saveFailed = false; }
    } catch (error) { if (this.current(operation)) { this.saveFailed = true; } }
  }
  private selected(id: string): boolean { return this.bubbleTheme === id && this.wallpaperSettings().wallpaper === id; }

  private async setWallpaper(source: string): Promise<void> {
    const operation = ++this.operation;
    try { await chatAppearanceStore.saveWallpaper(source, '', this.chatId, this.applyGlobally); if (this.current(operation)) { this.saveFailed = false; } }
    catch (error) { if (this.current(operation)) { this.saveFailed = true; } }
  }
  private async reset(): Promise<void> {
    const operation = ++this.operation;
    try {
      await chatAppearanceStore.reset(this.chatId, this.applyGlobally);
      if (this.current(operation)) { this.saveFailed = false; }
    } catch (error) { if (this.current(operation)) { this.saveFailed = true; } }
  }
  private async pickPhoto(): Promise<void> {
    if (this.picking) { return; }
    const operation = ++this.operation;
    this.picking = true;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const saved = await importChatWallpaper(context, (): boolean => this.current(operation), this.chatId, this.applyGlobally);
      if (saved && this.current(operation)) { this.saveFailed = false; }
    } catch (error) {
      if (this.current(operation)) { this.saveFailed = true; }
    } finally {
      this.picking = false;
    }
  }

  @Builder
  private preview(palette: ChatPalette) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Stack({ alignContent: Alignment.Bottom }) {
        ChatWallpaper({ palette: palette.id, sample: true })
        Column({ space: $r('app.float.content_gap') }) {
          Row() {
            Column().width('62%').height($r('app.float.chrome_preview_bubble_height'))
              .backgroundColor($r('app.color.surface')).borderRadius($r('app.float.chrome_preview_radius'))
            Blank()
          }.width('100%')
          Row() {
            Blank()
            Column().width('62%').height($r('app.float.chrome_preview_bubble_height'))
              .backgroundColor(palette.bubble).borderRadius($r('app.float.chrome_preview_radius'))
          }.width('100%')
          Blank().layoutWeight(1)
          if (this.selected(palette.id)) {
            SymbolGlyph($r('sys.symbol.checkmark_circle_fill')).fontSize($r('app.float.chrome_preview_check'))
              .fontColor([accentColor(this.accentTheme)])
          }
        }.width('100%').height('100%').padding($r('app.float.content_gap'))
      }.width($r('app.float.settings_preview_width')).height($r('app.float.settings_preview_height'))
        .linearGradient({ angle: 140, colors: [[palette.highlight, 0], [palette.background, 0.7]] })
        .borderRadius($r('app.float.card_radius')).clip(true)
    }.id('wharmony_theme_' + palette.id).padding(0).backgroundColor(palette.background)
      .border({ width: this.selected(palette.id) ? $r('app.float.chat_selection_border') : $r('app.float.chat_hairline'),
        color: this.selected(palette.id) ? $r('app.color.text_primary') : $r('app.color.chat_divider'),
        radius: $r('app.float.card_radius') }).clip(true)
      .accessibilityText(palette.label).accessibilityDescription(this.selected(palette.id) ? $r('app.string.theme_selected') : $r('app.string.theme_not_selected'))
      .onClick((): void => { this.select(palette.id); })
  }
  build() {
    SettingsDestination({ title: $r('app.string.chat_themes_title'), scroller: this.scroller, actionLabel: $r('app.string.reset_theme'),
      actionId: 'wharmony_theme_reset', onAction: (): void => { this.reset(); } }) {
      Scroll(this.scroller) {
        Column({ space: $r('app.float.settings_group_gap') }) {
          if (this.chatId.length > 0) {
            SettingsGroup() {
              SettingsSwitchRow({ label: $r('app.string.wallpaper_apply_globally'), isOn: this.applyGlobally,
                controlId: 'wharmony_wallpaper_apply_globally', onToggle: (value: boolean): boolean => this.toggleGlobal(value) })
            }
          }
          Row({ space: $r('app.float.settings_row_gap') }) {
            Button({ type: ButtonType.Normal, stateEffect: true }) {
              Column({ space: $r('app.float.settings_caption_gap') }) {
                SymbolGlyph($r('sys.symbol.message')).fontSize($r('app.float.chat_icon_size')).fontColor([chatPalette(this.bubbleTheme).bubble])
                Text($r('app.string.bubble_title')).fontSize($r('app.float.settings_caption_size')).fontColor($r('app.color.text_primary'))
              }.width('100%').padding($r('app.float.settings_row_inset'))
            }.id('wharmony_customize_bubble').layoutWeight(1).padding(0).backgroundColor($r('app.color.settings_surface'))
              .borderRadius($r('app.float.settings_group_radius')).onClick((): void => { this.onPalette(false); })
            Button({ type: ButtonType.Normal, stateEffect: true }) {
              Column({ space: $r('app.float.settings_caption_gap') }) {
                SymbolGlyph($r('sys.symbol.ohos_photo')).fontSize($r('app.float.chat_icon_size')).fontColor([accentColor(this.accentTheme)])
                Text($r('app.string.builtin_wallpapers_title')).fontSize($r('app.float.settings_caption_size')).fontColor($r('app.color.text_primary'))
              }.width('100%').padding($r('app.float.settings_row_inset'))
            }.id('wharmony_open_builtin_wallpapers').layoutWeight(1).padding(0).backgroundColor($r('app.color.settings_surface'))
              .borderRadius($r('app.float.settings_group_radius')).onClick(this.onBuiltinWallpapers)
          }.width('100%')
          WallpaperDimControl({ chatId: this.chatId, applyGlobally: this.globalWallpaper() })
          SettingsGroup({ title: $r('app.string.theme_presets'), footer: $r('app.string.theme_changes_caption') }) {
            Scroll() {
              Row({ space: $r('app.float.settings_row_gap') }) {
                ForEach(CHAT_PALETTES, (palette: ChatPalette) => { this.preview(palette) }, (palette: ChatPalette): string => palette.id)
              }.padding($r('app.float.settings_caption_gap'))
            }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
          }
          SettingsGroup({ title: $r('app.string.theme_customize') }) {
            SettingsRow({ grouped: true, label: $r('app.string.bubble_title'), value: chatPalette(this.bubbleTheme).label,
              onAction: (): void => { this.onPalette(false); } })
            SettingsDivider()
            SettingsRow({ grouped: true, label: $r('app.string.wallpaper_title'), value: chatPalette(this.wallpaperTheme).label,
              controlId: 'wharmony_customize_wallpaper', onAction: (): void => { this.onPalette(true); } })
          }
          SettingsGroup({ title: $r('app.string.wallpaper_sources'), footer: $r('app.string.wallpaper_local_caption') }) {
            SettingsRow({ grouped: true, label: $r('app.string.wallpaper_doodle'), selected: this.wallpaperSettings().source === 'doodle', showChevron: false,
              controlId: 'wharmony_wallpaper_doodle', onAction: (): void => { this.setWallpaper('doodle'); } })
            SettingsDivider()
            SettingsRow({ grouped: true, label: $r('app.string.wallpaper_solid'), selected: this.wallpaperSettings().source === 'solid', showChevron: false,
              controlId: 'wharmony_wallpaper_solid', onAction: (): void => { this.setWallpaper('solid'); } })
            SettingsDivider()
            SettingsRow({ grouped: true, label: $r('app.string.wallpaper_photo'), selected: this.wallpaperSettings().source === 'photo',
              controlId: 'wharmony_wallpaper_photo', interactable: !this.picking, onAction: (): void => { this.pickPhoto(); } })
          }
          if (this.wallpaperSettings().source === 'photo') { SettingsFootnote({ text: $r('app.string.wallpaper_photo_palette_caption') }) }
          if (this.appearanceRecovery.length > 0) {
            SettingsFootnote({ text: this.appearanceRecovery === 'PHOTO_MISSING' ? $r('app.string.wallpaper_photo_missing') : $r('app.string.theme_settings_recovered'), error: true })
          }
          if (this.saveFailed) { SettingsFootnote({ text: $r('app.string.theme_save_failed'), error: true }) }
          SettingsFootnote({ text: this.globalWallpaper() ? $r('app.string.chat_theme_global_caption') : $r('app.string.chat_theme_chat_caption') })
        }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
          .padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
      }.id('wharmony_chat_themes').width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
    }
  }
}
