import { APP_ACCENT_KEY, accentColor, accentTint } from '../theme/AccentColors';
import { ControlMaterialCache, SelectionMaterialCache } from '../theme/SystemMaterial';
import { MATERIAL_REVISION_KEY, materialSettingsStore } from '../services/MaterialSettingsStore';

@Component
export struct MaterialSettingSwitch {
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @Prop settingKey: string = '';
  @Prop label: Resource = $r('app.string.material_title');
  @Prop controlId: string = '';
  onValueChanged: (value: boolean) => void = (): void => {};
  private material: ControlMaterialCache = new ControlMaterialCache();
  private checked(_revision: number): boolean {
    const settings = materialSettingsStore.snapshot();
    if (this.settingKey === 'title') { return settings.titleImmersive; }
    if (this.settingKey === 'overlays') { return settings.overlaysEnabled; }
    if (this.settingKey === 'profile-status') { return settings.profileStatusEnabled; }
    if (this.settingKey === 'fab') { return settings.fabTint; }
    return settings.gradientMask;
  }
  build() {
    Toggle({ type: ToggleType.Switch, isOn: this.checked(this.materialRevision) }).id(this.controlId)
      .selectedColor(accentColor(this.accentTheme)).accessibilityText(this.label)
      .attributeModifier(this.material.settingsControl(this.materialRevision))
      .onChange((value: boolean): void => { this.onValueChanged(value); })
  }
}

@Component
export struct MaterialSettingSelect {
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @Prop options: SelectOption[] = [];
  @Prop settingKey: string = '';
  @Prop label: Resource = $r('app.string.material_controls');
  @Prop controlId: string = '';
  onValueChanged: (index: number) => void = (): void => {};
  private material: SelectionMaterialCache = new SelectionMaterialCache();
  private selectedIndex(_revision: number): number {
    const settings = materialSettingsStore.snapshot();
    if (this.settingKey === 'tabs') { return [0, 1, 2, 10].indexOf(settings.tabsLevel); }
    if (this.settingKey === 'controls') { return settings.controlsLevel; }
    return this.settingKey === 'profile-status' ? settings.profileStatusLevel : settings.overlaysLevel;
  }
  private selectedLabel(revision: number): ResourceStr {
    const index = this.selectedIndex(revision);
    return index >= 0 && index < this.options.length ? this.options[index].value : '';
  }
  build() {
    Select(this.options).id(this.controlId).selected(this.selectedIndex(this.materialRevision)).value(this.selectedLabel(this.materialRevision))
      .font({ size: $r('app.float.body_size') }).fontColor($r('app.color.text_primary'))
      .optionFontColor($r('app.color.text_primary')).selectedOptionFontColor(accentColor(this.accentTheme))
      .selectedOptionBgColor(accentTint(this.accentTheme)).accessibilityText(this.label)
      .attributeModifier(this.material.attribute(this.materialRevision))
      .onSelect((index: number): void => { this.onValueChanged(index); })
  }
}
