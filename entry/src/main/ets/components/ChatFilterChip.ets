import { APP_ACCENT_KEY, accentColor, accentTint } from '../theme/AccentColors';
import { ControlMaterialCache, materialSurfaceColor } from '../theme/SystemMaterial';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { surfaceLight } from '../theme/WharmonyChrome';

@Component
export struct ChatFilterChip {
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @Prop label: ResourceStr = $r('app.string.all_chats');
  @Prop value: string = 'all';
  @Prop selected: boolean = false;
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  onSelect: () => void = (): void => {};
  private materialCache: ControlMaterialCache = new ControlMaterialCache();

  build() {
    Button(this.label).id('wharmony_filter_' + this.value).height($r('app.float.chrome_filter_height'))
      .fontSize($r('app.float.body_size')).fontWeight(this.selected ? FontWeight.Medium : FontWeight.Regular)
      .fontColor(this.selected ? accentColor(this.accentTheme) : $r('app.color.text_secondary'))
      .backgroundColor(materialSurfaceColor(this.selected ? accentTint(this.accentTheme) : $r('app.color.input_background')))
      .attributeModifier(this.materialCache.control(this.materialRevision, this.selected)).visualEffect(surfaceLight())
      .accessibilityDescription(this.selected ? $r('app.string.theme_selected') : $r('app.string.theme_not_selected'))
      .onClick((): void => { this.onSelect(); })
  }
}
