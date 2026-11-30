import { SettingsDestination } from './SettingsDestination';
import { SettingsGroup, SettingsDivider, SettingsFootnote } from './SettingsPrimitives';
import { SettingsRow } from './SettingsRow';
import { ChromeMetrics } from '../theme/WharmonyChrome';
import { settingsPagePadding } from '../theme/PresentationTheme';
import { LocalAccount, LocalAccountCatalog } from '../models/LocalAccountModels';
import { waEngineService } from '../services/WaEngineService';

@Component
export struct LocalAccountsPage {
  @Prop preview: boolean = false;
  @State accounts: LocalAccount[] = [];
  @State activeId: string = '';
  @State loading: boolean = false;
  @State failed: boolean = false;
  @State cleanupPending: boolean = false;
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  onAction: (action: string, id: string) => void = (): void => {};
  private alive: boolean = false;
  private visible: boolean = false;
  private generation: number = 0;
  private scroller: Scroller = new Scroller();
  private metrics: ChromeMetrics = new ChromeMetrics();
  aboutToAppear(): void { this.alive = true; this.metrics.load(this.getUIContext()); }
  aboutToDisappear(): void { this.alive = false; this.generation++; this.accounts = []; }
  private async load(): Promise<void> {
    if (!this.alive || !this.visible || this.loading || this.preview) { return; }
    const generation = ++this.generation; this.loading = true; this.failed = false;
    try {
      const catalog: LocalAccountCatalog = await waEngineService.accounts();
      if (!this.alive || !this.visible || generation !== this.generation) { return; }
      this.accounts = catalog.accounts; this.activeId = catalog.activeId;
      this.cleanupPending = catalog.cleanupPending;
    } catch (error) { if (this.alive && this.visible && generation === this.generation) { this.failed = true; } }
    finally { this.loading = false; }
  }
  private label(account: LocalAccount): ResourceStr {
    return account.phone.length > 0 ? '+' + account.phone : $r('app.string.local_accounts_unlinked');
  }
  private currentLinked(): boolean {
    return this.accounts.some((account: LocalAccount): boolean => account.id === this.activeId && account.linked);
  }
  private logout(): void {
    if (this.preview || this.loading || this.activeId.length === 0) { return; }
    this.getUIContext().showAlertDialog({ title: $r('app.string.local_accounts_logout'),
      message: $r('app.string.local_accounts_logout_confirm'),
      primaryButton: { value: $r('app.string.cancel_action'), action: (): void => {} },
      secondaryButton: { value: $r('app.string.local_accounts_logout'), action: (): void => { this.onAction('logout', this.activeId); } } });
  }
  build() {
    SettingsDestination({ title: $r('app.string.local_accounts_title'), scroller: this.scroller,
      onVisible: (): void => { this.visible = true; this.load(); },
      onInvisible: (): void => { this.visible = false; this.generation++; } }) {
      Scroll(this.scroller) {
        Column({ space: $r('app.float.settings_group_gap') }) {
          SettingsFootnote({ text: $r('app.string.local_accounts_scope') })
          if (this.preview) { SettingsFootnote({ text: $r('app.string.settings_account_required') }) }
          if (this.loading) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
          if (this.cleanupPending) {
            SettingsFootnote({ text: $r('app.string.local_accounts_cleanup_failed'), error: true })
            SettingsRow({ label: $r('app.string.retry'), controlId: 'wharmony_accounts_cleanup',
              interactable: !this.loading, onAction: (): void => { this.load(); } })
          }
          if (this.failed) {
            SettingsFootnote({ text: $r('app.string.local_accounts_load_failed'), error: true })
            SettingsRow({ label: $r('app.string.retry'), controlId: 'wharmony_accounts_retry', onAction: (): void => { this.load(); } })
          }
          if (this.accounts.length > 0) {
            SettingsGroup({ title: $r('app.string.local_accounts_title') }) {
              ForEach(this.accounts, (account: LocalAccount, index: number) => {
                if (index > 0) { SettingsDivider() }
                SettingsRow({ grouped: true, label: this.label(account), selected: account.id === this.activeId,
                  value: account.id === this.activeId ? $r('app.string.local_accounts_current') : '',
                  subtitle: account.linked ? $r('app.string.local_accounts_saved') : $r('app.string.local_accounts_needs_link'),
                  controlId: 'wharmony_local_account_' + index.toString(), interactable: !this.loading && account.id !== this.activeId,
                  onAction: (): void => { this.onAction('switch', account.id); } })
              }, (account: LocalAccount): string => account.id)
            }
          }
          SettingsGroup() {
            SettingsRow({ grouped: true, accent: true, label: this.currentLinked() ? $r('app.string.local_accounts_add') : $r('app.string.onboarding_account_link'),
              controlId: 'wharmony_accounts_add', interactable: !this.preview && !this.loading && !this.failed && this.activeId.length > 0,
              onAction: (): void => { this.onAction('add', ''); } })
            SettingsDivider()
            SettingsRow({ grouped: true, label: $r('app.string.local_accounts_logout'), controlId: 'wharmony_accounts_logout',
              interactable: !this.preview && !this.loading && !this.failed && this.activeId.length > 0,
              onAction: (): void => { this.logout(); } })
          }
        }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
          .padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
      }.id('wharmony_local_accounts_page').width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
    }
  }
}
