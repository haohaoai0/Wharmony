import { SettingsDestination } from './SettingsDestination';
import { SettingsGroup, SettingsDivider, SettingsFootnote } from './SettingsPrimitives';
import { settingsPagePadding } from '../theme/PresentationTheme';
import { PrivacyCategoryRow, PrivacyChoice, PrivacyRow } from '../models/AccountSettingsModels';
import { accountSettingsService, settingsFailure } from '../services/AccountSettingsService';
import { APP_ACCENT_KEY } from '../theme/AccentColors';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { ChromeMetrics } from '../theme/WharmonyChrome';
import { SettingsRow } from './SettingsRow';

@Component
export struct PrivacySettingsPage {
  @Prop category: string = '';
  @Prop preview: boolean = false;
  @Prop @Watch('connectionChanged') connected: boolean = false;
  onCategory: (category: string) => void = (): void => {};
  onBlocked: () => void = (): void => {};
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp('wharmony.dark_appearance') darkAppearance: boolean = false;
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State rows: PrivacyRow[] = [];
  @State loading: boolean = false;
  @State saving: boolean = false;
  @State refreshRequired: boolean = false;
  @State hasError: boolean = false;
  @State errorMessage: Resource = $r('app.string.settings_request_failed');
  @State saved: boolean = false;
  private alive: boolean = false;
  private visible: boolean = false;
  private reloadPending: boolean = false;
  private generation: number = 0;
  private scroller: Scroller = new Scroller();
  private metrics: ChromeMetrics = new ChromeMetrics();
  private categories: PrivacyCategoryRow[] = [
    { id: 'last', label: $r('app.string.privacy_last_seen') },
    { id: 'online', label: $r('app.string.privacy_online') },
    { id: 'profile', label: $r('app.string.profile_photo') },
    { id: 'status', label: $r('app.string.profile_about') },
    { id: 'groupadd', label: $r('app.string.privacy_groups') },
    { id: 'readreceipts', label: $r('app.string.privacy_read_receipts') },
    { id: 'calladd', label: $r('app.string.privacy_calls') },
    { id: 'messages', label: $r('app.string.privacy_messages') },
    { id: 'defense', label: $r('app.string.privacy_defense') }
  ];

  aboutToAppear(): void { this.alive = true; this.metrics.load(this.getUIContext()); }
  aboutToDisappear(): void { this.alive = false; this.generation++; }
  private connectionChanged(): void {
    if (!this.alive) { return; }
    this.generation++; this.rows = []; this.saved = false;
    this.load();
  }
  private finish(write: boolean): void {
    if (write) { this.saving = false; } else { this.loading = false; }
    if (this.alive && this.visible && this.reloadPending) { this.reloadPending = false; this.load(); }
  }
  private async load(): Promise<void> {
    if (!this.alive || !this.visible) { return; }
    if (this.loading || this.saving) { this.reloadPending = true; return; }
    this.reloadPending = false;
    if (this.preview || !this.connected) {
      this.hasError = true;
      this.errorMessage = this.preview ? $r('app.string.settings_account_required') : $r('app.string.settings_account_offline');
      return;
    }
    const generation = ++this.generation;
    this.loading = true;
    try {
      const rows = await accountSettingsService.privacy();
      if (!this.alive || !this.visible || generation !== this.generation) { return; }
      this.rows = rows; this.hasError = false; this.refreshRequired = false;
    } catch (error) {
      if (this.alive && this.visible && generation === this.generation) { this.hasError = true; this.errorMessage = settingsFailure(error as Error); }
    } finally { this.finish(false); }
  }
  private current(category: string): string {
    const row = this.rows.find((entry: PrivacyRow): boolean => entry.category === category);
    return row === undefined ? '' : row.value;
  }
  private categoryLabel(): Resource {
    const category = this.categories.find((entry: PrivacyCategoryRow): boolean => entry.id === this.category);
    return category === undefined ? $r('app.string.settings_privacy') : category.label;
  }
  private label(value: string, category: string): Resource {
    if (value === 'all') { return category === 'readreceipts' ? $r('app.string.settings_on') : $r('app.string.privacy_everyone'); }
    if (value === 'contacts') { return $r('app.string.privacy_contacts'); }
    if (value === 'none') { return category === 'readreceipts' ? $r('app.string.settings_off') : $r('app.string.privacy_nobody'); }
    if (value === 'match_last_seen') { return $r('app.string.privacy_match_last'); }
    if (value === 'known') { return $r('app.string.privacy_known'); }
    if (value === 'contact_blacklist') { return $r('app.string.privacy_contacts_except'); }
    if (value === 'on_standard') { return $r('app.string.settings_on'); }
    if (value === 'off') { return $r('app.string.settings_off'); }
    return $r('app.string.settings_not_loaded');
  }
  private choices(): PrivacyChoice[] {
    let ids: string[] = ['all', 'contacts', 'none'];
    if (this.category === 'online') { ids = ['all', 'match_last_seen']; }
    else if (this.category === 'readreceipts') { ids = ['all', 'none']; }
    else if (this.category === 'calladd') { ids = ['all', 'known', 'contacts']; }
    else if (this.category === 'messages') { ids = ['all', 'contacts']; }
    else if (this.category === 'defense') { ids = ['off', 'on_standard']; }
    return ids.map((id: string): PrivacyChoice => { return { id: id, label: this.label(id, this.category) }; });
  }
  private async save(value: string): Promise<void> {
    if (this.saving || this.loading || this.refreshRequired || this.preview || !this.connected || this.current(this.category).length === 0) { return; }
    const generation = ++this.generation;
    this.saving = true; this.saved = false; this.hasError = false;
    try {
      const rows = await accountSettingsService.savePrivacy(this.category, value);
      if (!this.alive || !this.visible || generation !== this.generation) { return; }
      this.rows = rows; this.saved = true;
    } catch (error) {
      if (this.alive && this.visible && generation === this.generation) {
        const message = (error as Error).message;
        this.refreshRequired = message.indexOf('SETTINGS_SAVED_REFRESH_FAILED') >= 0 || message.indexOf('SETTINGS_SAVE_NOT_CONFIRMED') >= 0 || message.indexOf('SETTINGS_OPERATION_PENDING') >= 0;
        this.errorMessage = settingsFailure(error as Error); this.hasError = true;
      }
    } finally { this.finish(true); }
  }
  build() {
    SettingsDestination({ title: this.categoryLabel(), scroller: this.scroller,
      onVisible: (): void => { this.visible = true; this.load(); },
      onInvisible: (): void => { this.visible = false; this.generation++; this.reloadPending = true; } }) {
      Scroll(this.scroller) {
        Column({ space: $r('app.float.settings_group_gap') }) {
          if (this.hasError) { SettingsFootnote({ text: this.errorMessage, controlId: 'wharmony_privacy_error', error: true }) }
          if (this.loading || this.saving) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
          if (this.category.length === 0) {
            SettingsGroup({ title: $r('app.string.settings_section_privacy_visibility') }) {
              ForEach(this.categories.slice(0, 5), (category: PrivacyCategoryRow, index: number) => {
                if (index > 0) { SettingsDivider() }
                SettingsRow({ grouped: true, label: category.label, value: this.label(this.current(category.id), category.id),
                  interactable: !this.loading && !this.saving && this.connected && !this.preview && this.current(category.id).length > 0,
                  controlId: 'wharmony_privacy_' + category.id, onAction: (): void => { this.onCategory(category.id); } })
              }, (category: PrivacyCategoryRow): string => category.id)
            }
            SettingsGroup({ title: $r('app.string.settings_section_privacy_interaction') }) {
              SettingsRow({ grouped: true, label: $r('app.string.privacy_read_receipts'), value: this.label(this.current('readreceipts'), 'readreceipts'),
                interactable: !this.loading && !this.saving && this.connected && !this.preview && this.current('readreceipts').length > 0,
                controlId: 'wharmony_privacy_readreceipts', onAction: (): void => { this.onCategory('readreceipts'); } })
              ForEach(this.categories.slice(6, 8), (category: PrivacyCategoryRow) => {
                SettingsDivider()
                SettingsRow({ grouped: true, label: category.label, value: this.label(this.current(category.id), category.id),
                  interactable: !this.loading && !this.saving && this.connected && !this.preview && this.current(category.id).length > 0,
                  controlId: 'wharmony_privacy_' + category.id, onAction: (): void => { this.onCategory(category.id); } })
              }, (category: PrivacyCategoryRow): string => category.id)
            }
            SettingsGroup() {
              SettingsRow({ grouped: true, label: $r('app.string.privacy_blocked'), controlId: 'wharmony_open_blocked', onAction: this.onBlocked })
              SettingsDivider()
              SettingsRow({ grouped: true, label: $r('app.string.privacy_defense'), value: this.label(this.current('defense'), 'defense'),
                interactable: !this.loading && !this.saving && this.connected && !this.preview && this.current('defense').length > 0,
                controlId: 'wharmony_privacy_defense', onAction: (): void => { this.onCategory('defense'); } })
            }
          } else {
            SettingsGroup({ footer: $r('app.string.settings_server_scope') }) {
              ForEach(this.choices(), (choice: PrivacyChoice, index: number) => {
                if (index > 0) { SettingsDivider() }
                SettingsRow({ grouped: true, label: choice.label, selected: this.current(this.category) === choice.id, showChevron: false,
                  controlId: 'wharmony_privacy_choice_' + choice.id,
                  interactable: !this.loading && !this.saving && !this.refreshRequired && this.connected && !this.preview && this.current(this.category).length > 0,
                  onAction: (): void => { this.save(choice.id); } })
              }, (choice: PrivacyChoice): string => choice.id)
            }
          }
          if (this.saved) { SettingsFootnote({ text: $r('app.string.settings_server_saved'), controlId: 'wharmony_privacy_saved' }) }
          SettingsGroup() {
            SettingsRow({ grouped: true, accent: true, label: $r('app.string.settings_refresh'), showChevron: false,
              controlId: 'wharmony_privacy_refresh', interactable: !this.loading && !this.saving && this.connected && !this.preview,
              onAction: (): void => { this.saved = false; this.load(); } })
          }
        }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
          .padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
      }.id('wharmony_privacy_page').width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
    }
  }
}
