import { accessibility } from '@kit.AccessibilityKit';
import { UIContext } from '@kit.ArkUI';

export const GUIDE_MOTION_REDUCED_KEY: string = 'wharmony.guide_motion_reduced';
export const GUIDE_MOTION_ACTIVE_KEY: string = 'wharmony.guide_motion_active';

// Presentation lifecycle only. No account, preference or protocol work is done.
class OnboardingMotionSettings {
  private listening: boolean = false;
  private reductionChanged = (enabled: boolean): void => {
    AppStorage.setOrCreate(GUIDE_MOTION_REDUCED_KEY, enabled);
  };

  initialize(): void {
    this.refresh();
    if (this.listening) { return; }
    try {
      accessibility.onAnimationReduceStateChange(this.reductionChanged);
      this.listening = true;
    } catch (error) { /* Keep the synchronous system setting if listening is unavailable. */ }
  }

  foreground(active: boolean): void {
    if (active) { this.refresh(); }
    AppStorage.setOrCreate(GUIDE_MOTION_ACTIVE_KEY, active);
  }

  release(): void {
    this.foreground(false);
    if (!this.listening) { return; }
    try { accessibility.offAnimationReduceStateChange(this.reductionChanged); }
    catch (error) { /* The stable callback is never replaced or duplicated. */ }
    this.listening = false;
  }

  private refresh(): void {
    try { this.reductionChanged(accessibility.isAnimationReduceEnabledSync()); }
    catch (error) { /* Leave the last known system preference intact. */ }
  }
}

export class GuideMotionMetrics {
  enterMs: number = 420;
  cycleMs: number = 2200;
  signalMs: number = 820;
  pageMs: number = 320;
  slideVp: number = 36;
  swipeVp: number = 64;
  liftVp: number = 8;
  orbitVp: number = 44;

  load(context: UIContext): void {
    this.enterMs = this.number(context, $r('app.float.onboarding_motion_enter_ms'), this.enterMs, false);
    this.cycleMs = this.number(context, $r('app.float.onboarding_motion_cycle_ms'), this.cycleMs, false);
    this.signalMs = this.number(context, $r('app.float.onboarding_motion_signal_ms'), this.signalMs, false);
    this.pageMs = this.number(context, $r('app.float.onboarding_motion_page_ms'), this.pageMs, false);
    this.slideVp = this.number(context, $r('app.float.onboarding_motion_slide_vp'), this.slideVp, true);
    this.swipeVp = this.number(context, $r('app.float.onboarding_motion_swipe_vp'), this.swipeVp, true);
    this.liftVp = this.number(context, $r('app.float.onboarding_motion_lift_vp'), this.liftVp, true);
    this.orbitVp = this.number(context, $r('app.float.onboarding_illustration_offset_vp'), this.orbitVp, true);
  }

  private number(context: UIContext, resource: Resource, fallback: number, distance: boolean): number {
    try {
      const manager = context.getHostContext()?.resourceManager;
      if (manager !== undefined) {
        const value: number = manager.getNumber(resource.id);
        if (value > 0) { return distance ? context.px2vp(value) : value; }
      }
    } catch (error) { /* Keep valid transform/timing defaults when detached. */ }
    return fallback;
  }
}

export const onboardingMotion: OnboardingMotionSettings = new OnboardingMotionSettings();
