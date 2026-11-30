import { SettingsRow } from './SettingsRow';
import { SettingsDestination } from './SettingsDestination';
import { SettingsGroup, SettingsDivider, SettingsFootnote, SettingsSwitchRow } from './SettingsPrimitives';
import { settingsPagePadding } from '../theme/PresentationTheme';
import { CLIENT_SETTINGS_REVISION, ClientSettings, clientSettingsStore } from '../services/ClientSettingsStore';
import { APP_ACCENT_KEY } from '../theme/AccentColors';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { ChromeMetrics } from '../theme/WharmonyChrome';

@Component
export struct ClientPreferencesPage {
  @Prop page: string = 'language';
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp('wharmony.dark_appearance') darkAppearance: boolean = false;
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @StorageProp(CLIENT_SETTINGS_REVISION) @Watch('refresh') revision: number = 0;
  @StorageProp('wharmony.client_settings_recovery') recoveryRequired: boolean = false;
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State value: ClientSettings = clientSettingsStore.snapshot();
  @State result: number = 0;
  private scroller: Scroller = new Scroller();
  private metrics: ChromeMetrics = new ChromeMetrics();

  aboutToAppear(): void { this.metrics.load(this.getUIContext()); this.refresh(); }
  private refresh(): void { this.value = clientSettingsStore.snapshot(); }
  private commit(next: ClientSettings): void {
    try { clientSettingsStore.save(next); this.refresh(); this.result = 1; }
    catch (error) { this.refresh(); this.result = (error as Error).message === 'CLIENT_SETTINGS_RECOVERY_REQUIRED' ? 3 : 2; }
  }
  private language(id: string): void {
    const next = clientSettingsStore.snapshot(); next.language = id; this.commit(next);
  }
  private font(scale: number): void {
    const next = clientSettingsStore.snapshot(); next.fontScale = scale; this.commit(next);
  }
  private toggle(id: string, enabled: boolean): boolean {
    const next = clientSettingsStore.snapshot();
    const current = id === 'motion' ? next.reduceMotion : next.enterSends;
    if (current === enabled) { return current; }
    if (id === 'motion') { next.reduceMotion = enabled; }
    else { next.enterSends = enabled; }
    this.commit(next);
    const saved = clientSettingsStore.snapshot();
    return id === 'motion' ? saved.reduceMotion : saved.enterSends;
  }
  private title(): Resource {
    return this.page === 'language' ? $r('app.string.settings_language') : this.page === 'accessibility' ?
      $r('app.string.settings_accessibility') : $r('app.string.settings_chat_input');
  }
  build() {
    SettingsDestination({ title: this.title(), scroller: this.scroller }) {
      Scroll(this.scroller) {
        Column({ space: $r('app.float.settings_group_gap') }) {
          if (this.page === 'language') {
            SettingsGroup({ footer: $r('app.string.settings_local_scope') }) {
              SettingsRow({ grouped: true, label: $r('app.string.settings_follow_system'), selected: this.value.language === 'system', showChevron: false,
                controlId: 'wharmony_language_system', onAction: (): void => { this.language('system'); } })
              SettingsDivider()
              SettingsRow({ grouped: true, label: $r('app.string.settings_language_chinese'), selected: this.value.language === 'zh-Hans', showChevron: false,
                controlId: 'wharmony_language_chinese', onAction: (): void => { this.language('zh-Hans'); } })
              SettingsDivider()
              SettingsRow({ grouped: true, label: $r('app.string.settings_language_english'), selected: this.value.language === 'en-US', showChevron: false,
                controlId: 'wharmony_language_english', onAction: (): void => { this.language('en-US'); } })
            }
          } else if (this.page === 'accessibility') {
            SettingsGroup({ title: $r('app.string.settings_font_title') }) {
              SettingsRow({ grouped: true, label: $r('app.string.settings_follow_system'), selected: this.value.fontScale === 0, showChevron: false,
                controlId: 'wharmony_font_system', onAction: (): void => { this.font(0); } })
              SettingsDivider()
              SettingsRow({ grouped: true, label: $r('app.string.settings_font_standard'), selected: this.value.fontScale === 1, showChevron: false,
                controlId: 'wharmony_font_standard', onAction: (): void => { this.font(1); } })
              SettingsDivider()
              SettingsRow({ grouped: true, label: $r('app.string.settings_font_large'), selected: this.value.fontScale === 1.15, showChevron: false,
                controlId: 'wharmony_font_large', onAction: (): void => { this.font(1.15); } })
              SettingsDivider()
              SettingsRow({ grouped: true, label: $r('app.string.settings_font_largest'), selected: this.value.fontScale === 1.3, showChevron: false,
                controlId: 'wharmony_font_largest', onAction: (): void => { this.font(1.3); } })
            }
            SettingsGroup() {
              Text($r('app.string.settings_font_sample')).id('wharmony_font_sample').fontSize($r('app.float.settings_row_text_size'))
                .fontColor($r('app.color.text_primary')).width('100%').padding($r('app.float.settings_row_inset'))
            }
            SettingsGroup({ footer: $r('app.string.settings_reduce_motion_caption') }) {
              SettingsSwitchRow({ label: $r('app.string.settings_reduce_motion'), isOn: this.value.reduceMotion, controlId: 'wharmony_reduce_motion',
                onToggle: (enabled: boolean): boolean => this.toggle('motion', enabled) })
            }
          } else {
            SettingsGroup({ footer: $r('app.string.settings_enter_sends_caption') }) {
              SettingsSwitchRow({ label: $r('app.string.settings_enter_sends'), isOn: this.value.enterSends, controlId: 'wharmony_enter_sends',
                onToggle: (enabled: boolean): boolean => this.toggle('enter', enabled) })
            }
          }
          if (this.result !== 0 || this.recoveryRequired) {
            SettingsFootnote({ text: this.recoveryRequired || this.result === 3 ? $r('app.string.settings_recovery_required') : this.result === 1 ? $r('app.string.settings_saved') : $r('app.string.settings_save_failed'),
              controlId: 'wharmony_client_settings_result', error: this.recoveryRequired || this.result > 1 })
          }
        }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
          .padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
      }.id('wharmony_client_' + this.page).width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
    }
  }
}
