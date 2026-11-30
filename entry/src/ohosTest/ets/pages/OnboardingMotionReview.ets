import { FirstRunGuide } from '../../../main/ets/components/FirstRunGuide';

// Preview-only guide host for gesture and motion inspection. It does not
// initialize, link or persist a real account or onboarding decision.
@Entry
@Component
struct OnboardingMotionReview {
  build() {
    Stack() {
      FirstRunGuide({ preview: true, connected: true })
        .id('wharmony_onboarding_motion_review')
    }.width('100%').height('100%')
  }
}
