import { APP_ACCENT_KEY, accentColor, accentTint } from '../theme/AccentColors';
import { surfaceLight } from '../theme/WharmonyChrome';
import { ControlMaterialCache, SystemMaterialUtil } from '../theme/SystemMaterial';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { INTERFACE_HABIT_KEY } from '../services/InterfaceStyleStore';

@Component
export struct SettingsRow {
  @StorageProp(INTERFACE_HABIT_KEY) interfaceHabit: string = 'android';
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @Prop label: ResourceStr = $r('app.string.settings_title');
  @Prop subtitle: ResourceStr = '';
  @Prop value: ResourceStr = '';
  @Prop symbol: Resource = $r('sys.symbol.gearshape');
  @Prop controlId: string = '';
  @Prop accent: boolean = false;
  @Prop material: boolean = false;
  @Prop showChevron: boolean = true;
  @Prop officialStyle: boolean = false;
  @Prop interactable: boolean = true;
  @Prop grouped: boolean = false;
  @Prop selected: boolean = false;
  onAction: () => void = (): void => {};
  private materialCache: ControlMaterialCache = new ControlMaterialCache();
  private selectionDescription(): string {
    if (!this.selected) { return ''; }
    try { return this.getUIContext().getHostContext()?.resourceManager.getStringSync($r('app.string.settings_selected').id) ?? ''; }
    catch (error) { return ''; }
  }

  build() {
    Stack() {
    if (!this.grouped && this.material && SystemMaterialUtil.supported()) {
      Toggle({ type: ToggleType.Button, isOn: false })
        .width(LayoutPolicy.matchParent).height(LayoutPolicy.matchParent)
        .borderRadius($r('app.float.card_radius')).backgroundColor(Color.Transparent)
        .focusable(false).accessibilityLevel('no').hitTestBehavior(HitTestMode.None)
        .attributeModifier(this.materialCache.settingsControl(this.materialRevision))
    }
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Row({ space: $r('app.float.chat_row_gap') }) {
        if (!this.grouped) {
          SymbolGlyph(this.symbol).fontSize($r('app.float.chat_icon_size'))
          .fontColor([this.accent ? accentColor(this.accentTheme) : $r('app.color.text_secondary')])
          .width($r('app.float.chrome_row_icon_width'))
        }
        Column({ space: $r('app.float.chrome_label_gap') }) {
          Text(this.label).fontSize(this.grouped ? $r('app.float.settings_row_text_size') : $r('app.float.chat_message_size'))
            .fontColor(this.grouped && this.accent ? accentColor(this.accentTheme) : $r('app.color.text_primary'))
          if (this.subtitle !== '') {
            Text(this.subtitle).fontSize($r('app.float.caption_size')).fontColor($r('app.color.text_secondary'))
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (this.value !== '') {
          Text(this.value).fontSize($r('app.float.settings_value_size')).fontColor($r('app.color.text_secondary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: '45%' })
        }
        if (this.selected) {
          SymbolGlyph($r('sys.symbol.checkmark')).fontSize($r('app.float.settings_check_size')).fontColor([accentColor(this.accentTheme)])
        } else if (this.showChevron) {
          SymbolGlyph($r('sys.symbol.chevron_right')).fontSize($r('app.float.caption_size'))
            .fontColor([$r('app.color.text_secondary')])
        }
      }.width('100%').padding(this.grouped ? { left: $r('app.float.settings_row_inset'), right: $r('app.float.settings_row_inset'),
        top: $r('app.float.settings_row_vertical_inset'), bottom: $r('app.float.settings_row_vertical_inset') } : $r('app.float.chat_row_padding'))
        .constraintSize({ minHeight: this.grouped ? $r('app.float.settings_row_height') : this.officialStyle ? $r('app.float.settings_official_row_height') : $r('app.float.chrome_settings_row_height') })
    }
    .id(this.controlId).width('100%').padding(0)
    .enabled(this.interactable)
    .backgroundColor(this.grouped ? Color.Transparent : this.interfaceHabit === 'ios' ? $r('app.color.ios_group_surface') : this.material && !SystemMaterialUtil.supported() ? $r('app.color.surface') : Color.Transparent)
    .borderRadius(this.grouped ? 0 : $r('app.float.card_radius'))
    .accessibilityDescription(this.selectionDescription())
    .onClick((): void => { this.onAction(); })
    }.width('100%').borderRadius(this.grouped ? 0 : $r('app.float.card_radius')).clip(false)
  }
}
