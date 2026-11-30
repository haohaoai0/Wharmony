import { SettingsDestination } from './SettingsDestination';
import { SettingsGroup, SettingsDivider, SettingsFootnote } from './SettingsPrimitives';
import { settingsPagePadding } from '../theme/PresentationTheme';
import { common } from '@kit.AbilityKit';
import { MATERIAL_REVISION_KEY, MaterialSettings, materialSettingsStore } from '../services/MaterialSettingsStore';
import { ChromeMetrics } from '../theme/WharmonyChrome';
import { ControlMaterialCache } from '../theme/SystemMaterial';
import { MaterialSettingSwitch, MaterialSettingSelect } from './MaterialSettingControls';

@Component
export struct MaterialSettingsPage {
  @StorageProp('wharmony.dark_appearance') darkAppearance: boolean = false;
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State saveFailed: boolean = false;
  private scroller: Scroller = new Scroller();
  private pageMaterial: ControlMaterialCache = new ControlMaterialCache();
  private metrics: ChromeMetrics = new ChromeMetrics();

  aboutToAppear(): void { this.metrics.load(this.getUIContext()); }

  private settings(_revision: number): MaterialSettings { return materialSettingsStore.snapshot(); }
  private save(settings: MaterialSettings): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.saveFailed = !materialSettingsStore.save(context, settings);
  }
  private toggle(key: string, enabled: boolean): void {
    const settings = materialSettingsStore.snapshot();
    if (key === 'title') { settings.titleImmersive = enabled; }
    else if (key === 'overlays') { settings.overlaysEnabled = enabled; }
    else if (key === 'profile-status') { settings.profileStatusEnabled = enabled; }
    else if (key === 'fab') { settings.fabTint = enabled; }
    else { settings.gradientMask = enabled; }
    this.save(settings);
  }
  private level(key: string, index: number): void {
    const settings = materialSettingsStore.snapshot();
    if (key === 'tabs') { settings.tabsLevel = [0, 1, 2, 10][index]; }
    else if (key === 'controls') { settings.controlsLevel = index; }
    else if (key === 'profile-status') { settings.profileStatusLevel = index; }
    else { settings.overlaysLevel = index; }
    this.save(settings);
  }
  @Builder
  private toggleRow(label: Resource, key: string) {
    Row({ space: $r('app.float.card_gap') }) {
      Text(label).layoutWeight(1).fontSize($r('app.float.chat_message_size')).fontColor($r('app.color.text_primary'))
      MaterialSettingSwitch({ settingKey: key, label: label, controlId: 'wharmony_material_' + key,
        onValueChanged: (enabled: boolean): void => { this.toggle(key, enabled); } })
    }.width('100%').constraintSize({ minHeight: $r('app.float.settings_row_height') }).padding($r('app.float.settings_row_inset'))
  }
  @Builder
  private thicknessRow(label: Resource, key: string) {
    Row({ space: $r('app.float.card_gap') }) {
      Text(label).layoutWeight(1).fontSize($r('app.float.chat_message_size')).fontColor($r('app.color.text_primary'))
      MaterialSettingSelect({ options: [{ value: $r('app.string.material_ultra_thin') }, { value: $r('app.string.material_thin') },
        { value: $r('app.string.material_regular') }, { value: $r('app.string.material_thick') },
        { value: $r('app.string.material_ultra_thick') }],
        controlId: 'wharmony_material_' + key + '_level', settingKey: key, label: label,
        onValueChanged: (index: number): void => { this.level(key, index); } })
    }.width('100%').constraintSize({ minHeight: $r('app.float.settings_row_height') }).padding($r('app.float.settings_row_inset'))
  }
  build() {
    SettingsDestination({ title: $r('app.string.material_settings_title'), scroller: this.scroller }) {
      Scroll(this.scroller) {
        Column({ space: $r('app.float.settings_group_gap') }) {
          SettingsGroup({ title: $r('app.string.settings_section_material_navigation') }) {
            this.toggleRow($r('app.string.material_title'), 'title')
            SettingsDivider()
            Row({ space: $r('app.float.settings_row_gap') }) {
              Text($r('app.string.material_tabs')).layoutWeight(1).fontSize($r('app.float.settings_row_text_size')).fontColor($r('app.color.text_primary'))
              MaterialSettingSelect({ options: [{ value: $r('app.string.material_exquisite') }, { value: $r('app.string.material_gentle') },
                { value: $r('app.string.material_smooth') }, { value: $r('app.string.material_adaptive') }],
                controlId: 'wharmony_material_tabs_level', settingKey: 'tabs', label: $r('app.string.material_tabs'),
                onValueChanged: (index: number): void => { this.level('tabs', index); } })
            }.width('100%').constraintSize({ minHeight: $r('app.float.settings_row_height') }).padding($r('app.float.settings_row_inset'))
            SettingsDivider()
            this.toggleRow($r('app.string.material_gradient'), 'gradient')
          }
          SettingsGroup({ title: $r('app.string.settings_section_material_surfaces'), footer: $r('app.string.material_settings_description') }) {
            this.thicknessRow($r('app.string.material_controls'), 'controls')
            SettingsDivider()
            this.toggleRow($r('app.string.material_profile_status'), 'profile-status')
            if (this.settings(this.materialRevision).profileStatusEnabled) {
              SettingsDivider()
              this.thicknessRow($r('app.string.material_profile_status_thickness'), 'profile-status')
            }
            SettingsDivider()
            this.toggleRow($r('app.string.material_overlays'), 'overlays')
            if (this.settings(this.materialRevision).overlaysEnabled) {
              SettingsDivider()
              this.thicknessRow($r('app.string.material_overlay_thickness'), 'overlays')
            }
            SettingsDivider()
            this.toggleRow($r('app.string.material_fab_tint'), 'fab')
          }
          if (this.saveFailed) { SettingsFootnote({ text: $r('app.string.material_save_failed'), error: true }) }
        }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
          .padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
      }.id('wharmony_material_settings').width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
    }
  }
}
