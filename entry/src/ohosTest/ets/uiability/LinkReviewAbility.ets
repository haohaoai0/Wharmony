import EntryAbility from '../../../main/ets/entryability/EntryAbility';

// Layout review only: never initializes, pairs, reconnects or shuts down Rust.
export default class LinkReviewAbility extends EntryAbility {
  protected previewMode(): boolean { return true; }
  protected contentPage(): string { return 'pages/LinkReview'; }
}
