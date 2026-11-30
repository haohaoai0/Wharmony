import EntryAbility from '../../../main/ets/entryability/EntryAbility';

// Isolated motion renderer. The inherited preview mode suppresses native
// account initialization while retaining the production guide component.
export default class OnboardingMotionReviewAbility extends EntryAbility {
  protected previewMode(): boolean { return true; }
  protected contentPage(): string { return 'pages/OnboardingMotionReview'; }
}
