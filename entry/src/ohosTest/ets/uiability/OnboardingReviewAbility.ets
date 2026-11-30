import EntryAbility from '../../../main/ets/entryability/EntryAbility';

// Isolated test module: no Rust initialize/connect/pair/shutdown calls.
export default class OnboardingReviewAbility extends EntryAbility {
  protected previewMode(): boolean { return true; }
  protected contentPage(): string { return 'pages/OnboardingReview'; }
}
