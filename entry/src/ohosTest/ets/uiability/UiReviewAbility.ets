import EntryAbility from '../../../main/ets/entryability/EntryAbility';

// Separate test target: never initializes, reconnects, pairs or shuts down an account.
export default class UiReviewAbility extends EntryAbility {
  protected previewMode(): boolean { return true; }
  protected contentPage(): string { return 'pages/UiReview'; }
}
