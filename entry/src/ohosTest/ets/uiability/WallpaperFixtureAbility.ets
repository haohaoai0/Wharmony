import EntryAbility from '../../../main/ets/entryability/EntryAbility';

// Test target only. Uses a known packaged bitmap; never initializes an account.
export default class WallpaperFixtureAbility extends EntryAbility {
  protected previewMode(): boolean { return true; }
  protected contentPage(): string { return 'pages/WallpaperFixture'; }
}
