import { CHAT_PALETTES, ChatPalette, ChatWallpaperSettings, chatAppearanceStore } from '../services/ChatAppearanceStore';
import { ChromeMetrics } from '../theme/WharmonyChrome';
import { settingsPagePadding } from '../theme/PresentationTheme';
import { SettingsDestination } from './SettingsDestination';
import { SettingsFootnote } from './SettingsPrimitives';

@Component
export struct ChatPalettePage {
  @Prop wallpaper: boolean = false;
  @Prop chatId: string = '';
  @StorageProp('chatWallpaperApplyGlobally') applyGlobally: boolean = true;
  @StorageProp('chatAppearanceRevision') appearanceRevision: number = 0;
  @StorageProp('chatBubbleTheme') bubbleTheme: string = 'classic';
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State saving: boolean = false;
  @State failed: boolean = false;
  private metrics: ChromeMetrics = new ChromeMetrics();
  private scroller: Scroller = new Scroller();
  private alive: boolean = false;
  private generation: number = 0;
  private wallpaperSettings(): ChatWallpaperSettings {
    const revision = this.appearanceRevision;
    if (revision < 0) { return { wallpaper: 'classic', source: 'doodle', photo: '', official: '' }; }
    return chatAppearanceStore.wallpaperForChat(this.chatId);
  }
  aboutToAppear(): void { this.alive = true; this.metrics.load(this.getUIContext()); }
  aboutToDisappear(): void { this.alive = false; this.generation++; }
  private async select(id: string): Promise<void> {
    if (this.saving) { return; }
    this.saving = true; const generation = ++this.generation;
    try {
      await chatAppearanceStore.savePalette(id, this.wallpaper ? 'wallpaper' : 'bubble', this.chatId, this.applyGlobally);
      if (this.alive && generation === this.generation) { this.failed = false; }
    } catch (error) { if (this.alive && generation === this.generation) { this.failed = true; } }
    finally { if (this.alive && generation === this.generation) { this.saving = false; } }
  }
  build() {
    SettingsDestination({ title: this.wallpaper ? $r('app.string.wallpaper_solid') : $r('app.string.bubble_title'), scroller: this.scroller,
      actionLabel: $r('app.string.reset_theme'), actionId: 'wharmony_palette_reset', actionEnabled: !this.saving,
      onAction: (): void => { this.select('classic'); } }) {
      Scroll(this.scroller) {
        Column({ space: $r('app.float.settings_swatch_gap') }) {
          ForEach([0, 1], (row: number) => {
            Row({ space: $r('app.float.settings_swatch_gap') }) {
              ForEach(CHAT_PALETTES.slice(row * 4, row * 4 + 4), (palette: ChatPalette) => {
                Column() {
                  Button({ type: ButtonType.Circle, stateEffect: true }) {
                    if ((this.wallpaper ? this.wallpaperSettings().wallpaper : this.bubbleTheme) === palette.id) {
                      SymbolGlyph($r('sys.symbol.checkmark_circle_fill')).fontSize($r('app.float.settings_check_size'))
                        .fontColor([$r('app.color.text_primary')])
                    }
                  }.id('wharmony_palette_' + palette.id).width($r('app.float.settings_swatch_size')).height($r('app.float.settings_swatch_size'))
                    .backgroundColor(this.wallpaper ? palette.background : palette.bubble).accessibilityText(palette.label)
                    .accessibilitySelected((this.wallpaper ? this.wallpaperSettings().wallpaper : this.bubbleTheme) === palette.id).enabled(!this.saving)
                    .border({ width: $r('app.float.chat_hairline'), color: $r('app.color.settings_separator') })
                    .onClick((): void => { this.select(palette.id); })
                }.layoutWeight(1)
              }, (palette: ChatPalette): string => palette.id)
            }.width('100%')
          }, (row: number): string => row.toString())
          if (this.failed) { SettingsFootnote({ text: $r('app.string.theme_save_failed'), error: true }) }
        }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
          .padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
      }.id('wharmony_chat_palette').width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
    }
  }
}
