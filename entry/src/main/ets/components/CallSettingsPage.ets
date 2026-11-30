import { SettingsDestination } from './SettingsDestination';
import { SettingsGroup, SettingsDivider, SettingsFootnote } from './SettingsPrimitives';
import { settingsPagePadding } from '../theme/PresentationTheme';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { ChromeMetrics } from '../theme/WharmonyChrome';
import { ControlMaterialCache } from '../theme/SystemMaterial';
import { SettingsRow } from './SettingsRow';

@Component
export struct CallSettingsPage {
  onPrivacy: () => void = (): void => {};
  onBlocked: () => void = (): void => {};
  @StorageProp('wharmony.dark_appearance') darkAppearance: boolean = false;
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  private scroller: Scroller = new Scroller();
  private metrics: ChromeMetrics = new ChromeMetrics();
  private pageMaterial: ControlMaterialCache = new ControlMaterialCache();

  aboutToAppear(): void { this.metrics.load(this.getUIContext()); }

  build() {
    SettingsDestination({ title: $r('app.string.call_settings'), scroller: this.scroller }) {
      Scroll(this.scroller) {
        Column({ space: $r('app.float.settings_group_gap') }) {
          SettingsGroup({ title: $r('app.string.settings_section_privacy_interaction') }) {
            SettingsRow({ grouped: true, label: $r('app.string.privacy_calls'), controlId: 'wharmony_call_settings_privacy', onAction: this.onPrivacy })
            SettingsDivider()
            SettingsRow({ grouped: true, label: $r('app.string.privacy_blocked'), controlId: 'wharmony_call_settings_blocked', onAction: this.onBlocked })
          }
          SettingsFootnote({ text: $r('app.string.call_settings_account_scope'), controlId: 'wharmony_call_settings_scope' })
          SettingsFootnote({ text: $r('app.string.calls_unavailable'), controlId: 'wharmony_call_settings_unavailable' })
        }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
          .padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
      }.id('wharmony_call_settings_page').width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
    }
  }
}
