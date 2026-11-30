import { APP_ACCENT_KEY, accentColor, accentTint } from '../theme/AccentColors';
import { ControlMaterialCache, SystemMaterialUtil, materialSurfaceColor } from '../theme/SystemMaterial';
import { MATERIAL_REVISION_KEY, materialSettingsStore } from '../services/MaterialSettingsStore';
import { surfaceLight } from '../theme/WharmonyChrome';
import { MaterialSurfaceHost } from './MaterialSurfaceHost';
import { KeyCode } from '@kit.InputKit';

@Component
export struct FloatingActionButton {
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @Prop @Watch('clampAfterResize') viewportWidth: number = 0;
  @Prop @Watch('clampAfterResize') viewportHeight: number = 0;
  @Prop @Watch('clampAfterResize') topClearance: number = 0;
  @Prop @Watch('clampAfterResize') bottomClearance: number = 0;
  @Prop symbol: Resource = $r('sys.symbol.square_and_pencil');
  @Prop label: Resource = $r('app.string.new_conversation');
  @Prop controlId: string = 'wharmony_floating_action';
  onAction: () => void = (): void => {};
  @State pressed: boolean = false;
  @State dragging: boolean = false;
  @State dragX: number = 0;
  @State dragY: number = 0;
  private startX: number = 0;
  private startY: number = 0;
  private suppressClickUntil: number = 0;
  private buttonSize: number = 56;
  private sideMargin: number = 16;
  private materialCache: ControlMaterialCache = new ControlMaterialCache();

  private foreground(_revision: number): ResourceColor {
    return materialSettingsStore.snapshot().fabTint || !SystemMaterialUtil.supported() ?
      $r('app.color.text_on_accent') : accentColor(this.accentTheme);
  }

  private clampX(value: number): number {
    return Math.min(0, Math.max(value, -Math.max(0, this.viewportWidth - this.buttonSize - this.sideMargin * 2)));
  }
  private clampY(value: number): number {
    return Math.min(0, Math.max(value, -Math.max(0, this.viewportHeight - this.bottomClearance - this.buttonSize - this.topClearance)));
  }
  private clampAfterResize(): void {
    this.dragX = this.clampX(this.dragX);
    this.dragY = this.clampY(this.dragY);
  }
  private endDrag(): void {
    this.dragging = false;
    this.pressed = false;
    this.suppressClickUntil = Date.now() + 120;
  }
  private activateKey(event: KeyEvent): boolean {
    if (event.getModifierKeyState?.(['Ctrl']) === true || event.getModifierKeyState?.(['Alt']) === true ||
      event.getModifierKeyState?.(['Shift']) === true || event.metaKey === 1 ||
      (event.keyCode !== KeyCode.KEYCODE_ENTER && event.keyCode !== KeyCode.KEYCODE_NUMPAD_ENTER &&
        event.keyCode !== KeyCode.KEYCODE_SPACE)) { return false; }
    if (event.type === KeyType.Up) { this.onAction(); }
    return true;
  }

  @Builder
  private actionButton() {
    // Same foreground surface as HarmonyX's HdsButton. A native Button's
    // pressed/drag decoration must not wrap the moving material surface.
    Stack({ alignContent: Alignment.Center }) {
      SymbolGlyph(this.symbol).fontSize($r('app.float.chrome_fab_icon'))
        .fontColor([this.foreground(this.materialRevision)])
        .draggable(false).hitTestBehavior(HitTestMode.None)
    }
    .id(this.controlId).width($r('app.float.chrome_fab_size')).height($r('app.float.chrome_fab_size'))
    .padding(0).backgroundColor(materialSurfaceColor(accentColor(this.accentTheme)))
    .borderRadius($r('app.float.chrome_fab_radius')).borderWidth(0).draggable(false)
    .focusable(true).focusOnTouch(false).hoverEffect(HoverEffect.None)
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .onKeyEvent((event: KeyEvent): boolean => this.activateKey(event))
    .attributeModifier(this.materialCache.floating(this.materialRevision))
    .accessibilityText(this.label)
    .onTouch((event: TouchEvent): void => {
      this.pressed = event.type === TouchType.Down || event.type === TouchType.Move;
    })
    .onClick((): void => { if (Date.now() >= this.suppressClickUntil) { this.onAction(); } })
    .gesture(PanGesture({ fingers: 1, direction: PanDirection.All })
      .onActionStart((): void => { this.dragging = true; this.startX = this.dragX; this.startY = this.dragY; })
      .onActionUpdate((event: GestureEvent): void => {
        this.dragX = this.clampX(this.startX + event.offsetX);
        this.dragY = this.clampY(this.startY + event.offsetY);
      })
      .onActionEnd((): void => { this.endDrag(); })
      .onActionCancel((): void => { this.endDrag(); }))
  }
  build() {
    Stack() {
      if (SystemMaterialUtil.supported()) {
        MaterialSurfaceHost({ surfaceContent: (): void => { this.actionButton(); } })
          .borderRadius($r('app.float.chrome_fab_radius')).backgroundColor(Color.Transparent).clip(false)
      } else { this.actionButton() }
    }.width($r('app.float.chrome_fab_size')).height($r('app.float.chrome_fab_size')).clip(false)
      .borderRadius($r('app.float.chrome_fab_radius')).backgroundColor(Color.Transparent).draggable(false)
      .hitTestBehavior(HitTestMode.Transparent)
      .visualEffect(surfaceLight(this.pressed || this.dragging))
      .translate({ x: this.dragX, y: this.dragY })
      .scale({ x: this.dragging ? 1.08 : this.pressed ? 0.94 : 1,
        y: this.dragging ? 1.08 : this.pressed ? 0.94 : 1 })
      .animation({ duration: this.dragging ? 0 : 180, curve: Curve.EaseOut })
  }
}
