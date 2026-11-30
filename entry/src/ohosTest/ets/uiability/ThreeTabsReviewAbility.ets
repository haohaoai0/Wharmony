import EntryAbility from '../../../main/ets/entryability/EntryAbility';
export default class ThreeTabsReviewAbility extends EntryAbility {
  protected previewMode(): boolean { return true; }
  protected contentPage(): string { return 'pages/ThreeTabsReview'; }
}
