import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { ChatShell } from '../../../main/ets/components/ChatShell';
import { hilog } from '@kit.PerformanceAnalysisKit';

@Entry
@Component
struct UiReview {
  @StorageProp('windowWidthVp') @Watch('logMetrics') widthVp: number = 0;
  @StorageProp('windowHeightVp') @Watch('logMetrics') heightVp: number = 0;
  aboutToAppear(): void { this.logMetrics(); }
  private logMetrics(): void {
    if (this.widthVp > 0 && this.heightVp > 0) {
      hilog.info(0x0000, 'WharmonyUiReview', 'windowSizeVp %{public}s x %{public}s', this.widthVp.toFixed(2), this.heightVp.toFixed(2));
    }
  }
  private setAppearance(mode: string): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const colorMode = mode === 'dark' ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK :
      mode === 'light' ? ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT : ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
    try { context.getApplicationContext().setColorMode(colorMode); }
    catch (error) {
      this.getUIContext().getPromptAction().showToast({ message: $r('app.string.ui_preview_appearance_failed') });
    }
  }
  build() {
    Stack() {
      ChatShell({ preview: true, onPreviewAppearance: (mode: string): void => { this.setAppearance(mode); } })
    }.id('wharmony_review_canvas').width('100%').height('100%')
      .accessibilityDescription(`${this.widthVp.toFixed(2)}x${this.heightVp.toFixed(2)}`)
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
