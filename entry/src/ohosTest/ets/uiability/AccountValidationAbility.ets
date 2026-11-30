import EntryAbility from '../../../main/ets/entryability/EntryAbility';

// Actual native account storage lifecycle, always in a separate test directory.
// Does not connect, pair a number, register an identity or touch production data.
export default class AccountValidationAbility extends EntryAbility {
  protected previewMode(): boolean { return true; }
  protected contentPage(): string { return 'pages/AccountValidation'; }
}
