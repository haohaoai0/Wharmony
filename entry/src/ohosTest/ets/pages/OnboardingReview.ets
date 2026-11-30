import { FirstRunGuide } from '../../../main/ets/components/FirstRunGuide';
import { ChatShell } from '../../../main/ets/components/ChatShell';
import { ONBOARDING_DONE_KEY, interfaceStyleStore, onboardingPreviousStep } from '../../../main/ets/services/InterfaceStyleStore';
import { common, ConfigurationConstant } from '@kit.AbilityKit';

@Entry
@Component
struct OnboardingReview {
  @StorageProp(ONBOARDING_DONE_KEY) done: boolean = false;
  @State linkBlocked: boolean = false;
  private appearance(mode: string): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      context.getApplicationContext().setColorMode(mode === 'dark' ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK :
        mode === 'light' ? ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT : ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
    } catch (error) { /* No account data or native errors are logged. */ }
  }
  onBackPress(): boolean {
    if (this.done) { return false; }
    const step = interfaceStyleStore.snapshot().onboardingStep;
    if (step === 'welcome') { return false; }
    try { interfaceStyleStore.advance(onboardingPreviousStep(step, false)); }
    catch (error) { /* The guide keeps the durable state and recovery message. */ }
    return true;
  }
  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      if (this.done) { ChatShell({ preview: true, onPreviewAppearance: (mode: string): void => { this.appearance(mode); } }) }
      else {
        FirstRunGuide({ onLink: (): void => { this.linkBlocked = true; }, onComplete: (): void => {} })
        if (this.linkBlocked) {
          Text($r('app.string.onboarding_preview_caption')).id('wharmony_onboarding_review_account_guard')
            .fontSize($r('app.float.caption_size')).fontColor($r('app.color.text_secondary')).accessibilityLevel('yes')
        }
      }
    }.id('wharmony_onboarding_review').width('100%').height('100%')
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
