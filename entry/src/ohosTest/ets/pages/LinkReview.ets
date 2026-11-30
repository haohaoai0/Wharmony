import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { LinkAccountScreen } from '../../../main/ets/components/LinkAccountScreen';
import { ChromeIconButton } from '../../../main/ets/components/ChromeIconButton';
import { MATERIAL_REVISION_KEY, materialSettingsStore } from '../../../main/ets/services/MaterialSettingsStore';
import { OverlayMaterialCache, SystemMaterialUtil } from '../../../main/ets/theme/SystemMaterial';

@Entry
@Component
struct LinkReview {
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @State phoneMode: boolean = false;
  @State phone: string = '';
  @State phase: string = 'idle';
  @State error: string = '';
  @State initializing: boolean = false;
  @State available: boolean = true;
  @State foreground: boolean = true;
  @State countdown: number = 0;
  @State closed: boolean = false;
  @State modesVisible: boolean = false;
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  private menuMaterial: OverlayMaterialCache = new OverlayMaterialCache();
  @State originalControls: number = 1;
  @State materialSaved: boolean = true;
  aboutToAppear(): void { this.originalControls = materialSettingsStore.snapshot().controlsLevel; }
  private controls(level: number): void {
    this.modesVisible = false;
    const value = materialSettingsStore.snapshot(); value.controlsLevel = level;
    this.materialSaved = materialSettingsStore.save(this.getUIContext().getHostContext() as common.Context, value);
  }
  private materialState(_revision: number): Resource {
    return $r('app.string.link_review_material_state', materialSettingsStore.snapshot().controlsLevel,
      this.originalControls, SystemMaterialUtil.supported() ? 1 : 0, this.materialSaved ? 1 : 0);
  }
  private reset(): void {
    this.modesVisible = false;
    this.phoneMode = false; this.phone = ''; this.phase = 'idle'; this.error = '';
    this.initializing = false; this.available = true; this.foreground = true; this.countdown = 0; this.closed = false;
  }
  private appearance(dark: boolean): void {
    this.modesVisible = false;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    context.getApplicationContext().setColorMode(dark ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK : ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
  }
  private method(phone: boolean): void { this.phase = 'idle'; this.error = ''; this.phone = ''; this.phoneMode = phone; }
  @Builder
  private modes() {
    Menu() {
      MenuItem({ content: $r('app.string.link_review_ready') }).id('wharmony_link_review_ready').onClick((): void => { this.reset(); })
      MenuItem({ content: $r('app.string.link_review_loading') }).id('wharmony_link_review_loading').onClick((): void => { this.reset(); this.initializing = true; })
      MenuItem({ content: $r('app.string.link_review_error') }).id('wharmony_link_review_error').onClick((): void => { this.reset(); this.error = 'CONNECTION_FAILED'; })
      MenuItem({ content: $r('app.string.link_review_countdown') }).id('wharmony_link_review_countdown').onClick((): void => { this.reset(); this.error = 'CONNECTION_FAILED'; this.countdown = 30; })
      MenuItem({ content: $r('app.string.link_review_paused') }).id('wharmony_link_review_paused').onClick((): void => { this.reset(); this.foreground = false; })
      MenuItem({ content: $r('app.string.link_review_unavailable') }).id('wharmony_link_review_unavailable').onClick((): void => { this.reset(); this.available = false; })
      MenuItem({ content: $r('app.string.link_review_material_thin') }).id('wharmony_link_review_thin').onClick((): void => { this.controls(0); })
      MenuItem({ content: $r('app.string.link_review_material_thick') }).id('wharmony_link_review_thick').onClick((): void => { this.controls(4); })
      MenuItem({ content: $r('app.string.link_review_material_restore') }).id('wharmony_link_review_restore').onClick((): void => { this.controls(this.originalControls); })
      MenuItem({ content: $r('app.string.ui_preview_dark') }).id('wharmony_link_review_dark').onClick((): void => { this.appearance(true); })
      MenuItem({ content: $r('app.string.ui_preview_system') }).id('wharmony_link_review_system').onClick((): void => { this.appearance(false); })
    }
  }
  build() {
    Stack() {
      if (this.closed) {
        Column() {
          Text($r('app.string.link_review_closed')).id('wharmony_link_review_closed').fontSize($r('app.float.body_size'))
          Button($r('app.string.link_review_ready')).onClick((): void => { this.reset(); })
        }.width('100%').height('100%').justifyContent(FlexAlign.Center)
      } else {
        LinkAccountScreen({ onboarding: true, initializing: this.initializing, initialized: !this.initializing, available: this.available,
          snapshotReady: !this.initializing, phoneMode: this.phoneMode, phoneNumber: this.phone, phase: this.phase,
          foreground: this.foreground, retrySeconds: this.countdown, errorCode: this.error,
          errorLabel: this.error === 'INVALID_PHONE_NUMBER' ? $r('app.string.error_phone_number') : $r('app.string.error_connection'),
          statusLabel: this.initializing ? $r('app.string.link_preparing') : $r('app.string.status_connecting'),
          onPhone: (): void => { this.method(true); }, onQrMode: (): void => { this.method(false); },
          onPhoneChange: (value: string): void => { this.phone = value; this.error = ''; },
          onStartQr: (): void => { this.phase = 'connecting'; }, onSubmitPhone: (): void => { this.error = 'INVALID_PHONE_NUMBER'; },
          onCancel: (): void => { this.reset(); }, onRetry: (): void => { this.reset(); }, onBack: (): void => { this.closed = true; } })
        ChromeIconButton({ icon: $r('sys.symbol.gearshape'), controlId: 'wharmony_link_review_modes', label: $r('app.string.ui_preview_label'),
          onAction: (): void => { this.modesVisible = !this.modesVisible; } })
          .position({ right: $r('app.float.onboarding_page_gutter_vp'), top: this.topInset }).margin({ top: $r('app.float.onboarding_header_top_vp') })
          .bindMenu(this.modesVisible, this.modes(), this.menuMaterial.menu({ placement: Placement.BottomRight,
            onDisappear: (): void => { this.modesVisible = false; } }, this.materialRevision))
      }
    }.id('wharmony_link_review').width('100%').height('100%').backgroundColor($r('app.color.onboarding_background'))
      .accessibilityDescription(this.materialState(this.materialRevision))
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
