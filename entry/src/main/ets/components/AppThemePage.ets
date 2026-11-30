import { SettingsDestination } from './SettingsDestination';
import { SettingsGroup, SettingsDivider, SettingsFootnote } from './SettingsPrimitives';
import { settingsPagePadding } from '../theme/PresentationTheme';
import { common } from '@kit.AbilityKit';
import { APP_ACCENT_KEY, APP_ACCENTS, AccentOption, accentColor } from '../theme/AccentColors';
import { appThemeStore } from '../services/AppThemeStore';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { ChromeMetrics } from '../theme/WharmonyChrome';
import { ControlMaterialCache } from '../theme/SystemMaterial';

@Component
export struct AppThemePage {
  private metrics: ChromeMetrics = new ChromeMetrics();
  aboutToAppear(): void { this.metrics.load(this.getUIContext()); }
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @StorageProp('wharmony.dark_appearance') darkAppearance: boolean = false;
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State saveFailed: boolean = false;
  private scroller: Scroller = new Scroller();
  private pageMaterial: ControlMaterialCache = new ControlMaterialCache();

  private select(id: string): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.saveFailed = !appThemeStore.save(context, id);
  }
  build() {
    SettingsDestination({ title: $r('app.string.app_accent_title'), scroller: this.scroller }) {
      Scroll(this.scroller) {
        Column({ space: $r('app.float.settings_group_gap') }) {
          SettingsGroup({ footer: $r('app.string.app_accent_global_caption') }) {
          ForEach(APP_ACCENTS, (option: AccentOption, index: number) => {
            if (index > 0) { SettingsDivider() }
            Button({ type: ButtonType.Normal, stateEffect: true }) {
              Row({ space: $r('app.float.chat_row_gap') }) {
                Column().width($r('app.float.chrome_palette_dot')).height($r('app.float.chrome_palette_dot'))
                  .borderRadius($r('app.float.chrome_palette_dot')).backgroundColor(accentColor(option.id))
                Text(option.label).layoutWeight(1).fontSize($r('app.float.chat_message_size')).fontColor($r('app.color.text_primary'))
                if (this.accentTheme === option.id) {
                  SymbolGlyph($r('sys.symbol.checkmark')).fontSize($r('app.float.chat_icon_size')).fontColor([accentColor(this.accentTheme)])
                }
              }.width('100%').padding($r('app.float.chat_row_padding'))
                .constraintSize({ minHeight: $r('app.float.chrome_settings_row_height') })
            }.id('wharmony_accent_' + option.id).width('100%').padding(0).backgroundColor(Color.Transparent)
              .accessibilityDescription(this.accentTheme === option.id ? $r('app.string.theme_selected') : $r('app.string.theme_not_selected'))
              .onClick((): void => { this.select(option.id); })
          }, (option: AccentOption): string => option.id)
          }
          if (this.saveFailed) { SettingsFootnote({ text: $r('app.string.theme_save_failed'), error: true }) }
        }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
          .padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
      }.id('wharmony_app_theme_page').width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
    }
  }
}
