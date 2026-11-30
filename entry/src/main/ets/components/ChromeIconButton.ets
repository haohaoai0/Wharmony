import { APP_ACCENT_KEY, accentColor } from '../theme/AccentColors';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { ControlMaterialCache, materialSurfaceColor, SystemMaterialUtil } from '../theme/SystemMaterial';
import { MaterialSurfaceHost } from './MaterialSurfaceHost';

// Native Button plus the project's title host: material must live in a native
// title surface to render on API 26. The hit target remains the original size.
@Component
export struct ChromeIconButton {
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @Prop icon: Resource = $r('sys.symbol.chevron_left');
  @Prop label: Resource = $r('app.string.link_return');
  @Prop controlId: string = '';
  @Prop interactable: boolean = true;
  @Prop emphasized: boolean = false;
  @Prop ink: ResourceColor = $r('app.color.onboarding_text');
  @Prop fallback: ResourceColor = $r('app.color.onboarding_surface');
  @Prop glyphSize: Resource = $r('app.float.onboarding_back_icon_fp');
  @State extent: number = 40;
  private material: ControlMaterialCache = new ControlMaterialCache();
  aboutToAppear(): void {
    try {
      const ui = this.getUIContext();
      const manager = ui.getHostContext()?.resourceManager;
      if (manager !== undefined) { this.extent = ui.px2vp(manager.getNumber($r('app.float.onboarding_header_control_vp').id)); }
    } catch (error) { /* Keep the resource-aligned default hit target. */ }
  }
  @Builder
  private button() {
    Button({ type: ButtonType.Circle, stateEffect: true }) {
      SymbolGlyph(this.icon).fontSize(this.glyphSize).fontColor([this.emphasized ? $r('app.color.text_on_accent') : this.ink])
    }.id(this.controlId).width($r('app.float.onboarding_header_control_vp')).height($r('app.float.onboarding_header_control_vp'))
      .backgroundColor(materialSurfaceColor(this.emphasized ? accentColor(this.accentTheme) : this.fallback))
      .attributeModifier(this.material.toolbar(this.materialRevision, this.emphasized, this.accentTheme))
      .enabled(this.interactable).accessibilityText(this.label).onClick(this.onAction)
  }
  onAction: () => void = (): void => {};
  build() {
    Stack() {
      if (SystemMaterialUtil.supported()) {
        MaterialSurfaceHost({ surfaceWidth: this.extent, surfaceHeight: this.extent,
          surfaceContent: (): void => { this.button(); } })
      } else { this.button() }
    }.width($r('app.float.onboarding_header_control_vp')).height($r('app.float.onboarding_header_control_vp'))
      .clip(false).hitTestBehavior(HitTestMode.Transparent)
  }
}
