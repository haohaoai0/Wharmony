import { APP_ACCENT_KEY, accentColor, accentTint } from '../theme/AccentColors';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { INTERFACE_HABIT_KEY } from '../services/InterfaceStyleStore';
import { cardSurfaceBlur } from '../theme/SystemMaterial';

@Component
export struct SettingsGroup {
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @StorageProp(INTERFACE_HABIT_KEY) interfaceHabit: string = 'android';
  @StorageProp('wharmony.dark_appearance') dark: boolean = false;
  @Prop title: ResourceStr = '';
  @Prop footer: ResourceStr = '';
  @BuilderParam groupContent: () => void = this.empty;
  @Builder private empty() {}
  build() {
    Column({ space: $r('app.float.settings_caption_gap') }) {
      if (this.title !== '') {
        Text(this.title).fontSize($r('app.float.settings_caption_size')).fontColor($r('app.color.text_secondary'))
          .width('100%').padding({ left: $r('app.float.settings_row_inset'), right: $r('app.float.settings_row_inset') })
      }
      Column() { this.groupContent() }.width('100%').alignItems(HorizontalAlign.Start)
        .backgroundColor(this.interfaceHabit === 'ios' ? Color.Transparent : $r('app.color.settings_surface'))
        .backgroundBlurStyle(this.interfaceHabit === 'ios' ? cardSurfaceBlur(this.materialRevision) : BlurStyle.NONE,
          { colorMode: this.dark ? ThemeColorMode.DARK : ThemeColorMode.LIGHT })
        .borderRadius($r('app.float.settings_group_radius')).clip(true)
      if (this.footer !== '') { SettingsFootnote({ text: this.footer }) }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

@Component
export struct SettingsDivider {
  build() {
    Divider().color($r('app.color.settings_separator'))
      .margin({ left: $r('app.float.settings_row_inset') }).accessibilityLevel('no')
  }
}

@Component
export struct SettingsFootnote {
  @Prop text: ResourceStr = '';
  @Prop controlId: string = '';
  @Prop error: boolean = false;
  build() {
    Text(this.text).id(this.controlId).fontSize($r('app.float.settings_caption_size'))
      .fontColor(this.error ? $r('app.color.text_error') : $r('app.color.text_secondary')).width('100%')
      .padding({ left: $r('app.float.settings_row_inset'), right: $r('app.float.settings_row_inset') })
  }
}

@Component
export struct SettingsValueRow {
  @Prop label: ResourceStr = '';
  @Prop value: ResourceStr = '';
  build() {
    Row({ space: $r('app.float.settings_row_gap') }) {
      Text(this.label).fontSize($r('app.float.settings_row_text_size')).fontColor($r('app.color.text_primary')).layoutWeight(1)
      Text(this.value).fontSize($r('app.float.settings_value_size')).fontColor($r('app.color.text_secondary'))
        .maxLines(2).textAlign(TextAlign.End).constraintSize({ maxWidth: '60%' }).copyOption(CopyOptions.LocalDevice)
    }.width('100%').constraintSize({ minHeight: $r('app.float.settings_row_height') })
      .padding($r('app.float.settings_row_inset'))
  }
}

@Component
export struct SettingsSwitchRow {
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @Prop label: Resource = $r('app.string.settings_notifications');
  @Prop @Watch('sourceChanged') isOn: boolean = false;
  @Prop interactable: boolean = true;
  @Prop controlId: string = '';
  @State checked: boolean = false;
  onToggle: (value: boolean) => boolean = (value: boolean): boolean => value;
  aboutToAppear(): void { this.checked = this.isOn; }
  private sourceChanged(): void { this.checked = this.isOn; }
  build() {
    Row({ space: $r('app.float.settings_row_gap') }) {
      Text(this.label).fontSize($r('app.float.settings_row_text_size')).fontColor($r('app.color.text_primary'))
        .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.checked }).id(this.controlId).enabled(this.interactable)
        .selectedColor(accentColor(this.accentTheme)).accessibilityText(this.label)
        .onChange((value: boolean): void => {
          if (value === this.checked) { return; }
          this.checked = value; this.checked = this.onToggle(value);
        })
    }.width('100%').constraintSize({ minHeight: $r('app.float.settings_row_height') })
      .padding({ left: $r('app.float.settings_row_inset'), right: $r('app.float.settings_row_inset'),
        top: $r('app.float.settings_row_vertical_inset'), bottom: $r('app.float.settings_row_vertical_inset') })
  }
}

@Component
export struct SettingsHero {
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @Prop symbol: Resource = $r('sys.symbol.message');
  @Prop title: ResourceStr = '';
  @Prop caption: ResourceStr = '';
  build() {
    Column({ space: $r('app.float.settings_hero_gap') }) {
      Stack() {
        Circle().width($r('app.float.settings_hero_disc')).height($r('app.float.settings_hero_disc')).fill(accentTint(this.accentTheme))
        SymbolGlyph(this.symbol).fontSize($r('app.float.settings_hero_icon')).fontColor([accentColor(this.accentTheme)])
      }
      if (this.title !== '') {
        Text(this.title).fontSize($r('app.float.settings_hero_title_size')).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).textAlign(TextAlign.Center)
      }
      if (this.caption !== '') {
        Text(this.caption).fontSize($r('app.float.settings_caption_size')).fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
      }
    }.width('100%').padding($r('app.float.settings_hero_inset'))
  }
}
