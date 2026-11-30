import { SettingsValueRow } from './SettingsPrimitives';
import { SettingsDestination } from './SettingsDestination';
import { SettingsGroup, SettingsDivider, SettingsFootnote } from './SettingsPrimitives';
import { settingsPagePadding } from '../theme/PresentationTheme';
import { StatusAudience, StatusAudienceList } from '../models/AccountSettingsModels';
import { Conversation } from '../models/ChatModels';
import { accountSettingsService, settingsFailure } from '../services/AccountSettingsService';
import { chatService } from '../services/ChatService';
import { ConversationSnapshot, readConversationSnapshot, extendConversationSnapshot } from '../services/ConversationSnapshotReader';
import { APP_ACCENT_KEY, accentColor } from '../theme/AccentColors';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { ChromeMetrics } from '../theme/WharmonyChrome';
import { SettingsRow } from './SettingsRow';

@Component
export struct StatusPrivacyPage {
  @Prop preview: boolean = false;
  @Prop @Watch('connectionChanged') connected: boolean = false;
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp('wharmony.dark_appearance') darkAppearance: boolean = false;
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State value: StatusAudience = { observed: false, mode: -1, users: [], lists: [], editable: false, token: '' };
  @State selectedMode: number = -1;
  @State users: string[] = [];
  @State chats: Conversation[] = [];
  @State more: boolean = false;
  @State busy: boolean = false;
  @State saved: boolean = false;
  @State refreshRequired: boolean = false;
  @State hasError: boolean = false;
  @State errorText: Resource = $r('app.string.settings_request_failed');
  private alive: boolean = false;
  private visible: boolean = false;
  private generation: number = 0;
  private reloadPending: boolean = false;
  private scroller: Scroller = new Scroller();
  private metrics: ChromeMetrics = new ChromeMetrics();
  private snapshot: ConversationSnapshot = { items: [], nextCursor: '', revision: '', pages: 1 };
  aboutToAppear(): void { this.alive = true; this.metrics.load(this.getUIContext()); }
  aboutToDisappear(): void { this.alive = false; this.generation++; }
  private connectionChanged(): void { this.generation++; if (this.alive) { this.load(false); } }
  private active(generation: number): boolean { return this.alive && this.visible && generation === this.generation; }
  private finish(): void {
    this.busy = false;
    if (this.alive && this.visible && this.reloadPending) { this.reloadPending = false; this.load(false); }
  }
  private accept(value: StatusAudience): void {
    this.value = value; this.selectedMode = value.mode; this.users = value.users.slice(); this.refreshRequired = false;
  }
  private async load(refresh: boolean): Promise<void> {
    if (!this.alive || !this.visible) { return; }
    if (this.busy) { this.reloadPending = true; return; }
    if (this.preview || !this.connected) {
      this.hasError = true; this.errorText = this.preview ? $r('app.string.settings_account_required') : $r('app.string.settings_account_offline'); return;
    }
    this.busy = true; this.saved = false; const generation = ++this.generation;
    try {
      const value = await accountSettingsService.audience(refresh);
      if (!this.active(generation)) { return; }
      this.accept(value); this.hasError = false;
      if (value.editable) {
        const snapshot = await readConversationSnapshot(chatService, '', 'all', 1);
        if (!this.active(generation)) { return; }
        this.snapshot = snapshot; this.chats = snapshot.items.filter((chat: Conversation): boolean => chat.kind === 'direct');
        this.more = snapshot.nextCursor.length > 0;
      }
    } catch (error) { if (this.active(generation)) { this.hasError = true; this.errorText = settingsFailure(error as Error); } }
    finally { this.finish(); }
  }
  private canEdit(): boolean { return this.alive && this.visible && !this.busy && !this.refreshRequired && !this.preview && this.connected && this.value.editable; }
  private toggle(user: string): void {
    if (!this.canEdit()) { return; }
    if (this.users.indexOf(user) >= 0) { this.users = this.users.filter((row: string): boolean => row !== user); }
    else if (this.users.length < 1000) { this.users = this.users.concat([user]); }
    else { this.hasError = true; this.errorText = $r('app.string.status_audience_limit'); }
    this.saved = false;
  }
  private async moreChats(): Promise<void> {
    if (!this.canEdit() || !this.more) { return; }
    this.busy = true; const generation = ++this.generation;
    try {
      const snapshot = await extendConversationSnapshot(chatService, '', 'all', this.snapshot);
      if (!this.active(generation)) { return; }
      this.snapshot = snapshot; this.chats = snapshot.items.filter((chat: Conversation): boolean => chat.kind === 'direct');
      this.more = snapshot.nextCursor.length > 0;
    } catch (error) { if (this.active(generation)) { this.hasError = true; this.errorText = settingsFailure(error as Error); } }
    finally { this.finish(); }
  }
  private async save(): Promise<void> {
    if (!this.canEdit() || this.selectedMode < 0 || this.selectedMode > 2) { return; }
    const mode = this.selectedMode === 0 ? 'only' : this.selectedMode === 1 ? 'except' : 'contacts';
    this.busy = true; this.saved = false; this.hasError = false; const generation = ++this.generation;
    try {
      const value = await accountSettingsService.saveAudience(this.value.token, mode, this.users);
      if (!this.active(generation)) { return; }
      this.accept(value); this.saved = true;
    } catch (error) {
      if (this.active(generation)) {
        this.hasError = true; this.errorText = settingsFailure(error as Error);
        // A later server/read verdict must be observed before another mutation.
        this.refreshRequired = true;
      }
    } finally { this.finish(); }
  }
  private modeLabel(mode: number): Resource {
    if (mode === 0) { return $r('app.string.status_audience_only'); }
    if (mode === 1) { return $r('app.string.status_audience_except'); }
    if (mode === 2) { return $r('app.string.privacy_contacts'); }
    if (mode === 3) { return $r('app.string.status_audience_close_friends'); }
    if (mode === 4) { return $r('app.string.status_audience_custom'); }
    return $r('app.string.status_audience_unknown');
  }
  build() {
    SettingsDestination({ title: $r('app.string.status_privacy'), scroller: this.scroller,
      onVisible: (): void => { this.visible = true; this.load(false); },
      onInvisible: (): void => { this.visible = false; this.generation++; this.reloadPending = true; } }) {
      Scroll(this.scroller) {
        Column({ space: $r('app.float.settings_group_gap') }) {
          if (this.busy) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
          if (this.hasError) { SettingsFootnote({ text: this.errorText, controlId: 'wharmony_status_privacy_error', error: true }) }
          if (this.saved) { SettingsFootnote({ text: $r('app.string.settings_server_saved'), controlId: 'wharmony_status_privacy_saved' }) }
          if (!this.value.observed) {
            SettingsFootnote({ text: $r('app.string.status_audience_not_observed'), controlId: 'wharmony_status_privacy_unknown' })
          } else if (!this.value.editable) {
            SettingsGroup({ footer: $r('app.string.status_audience_advanced_scope') }) {
              SettingsValueRow({ label: $r('app.string.status_privacy'), value: this.modeLabel(this.value.mode) })
              ForEach(this.value.lists, (list: StatusAudienceList) => {
                SettingsDivider()
                Text($r('app.string.status_audience_list_summary', list.name.length > 0 ? list.name : list.id, list.users.length))
                  .fontSize($r('app.float.settings_row_text_size')).fontColor($r('app.color.text_primary')).width('100%').padding($r('app.float.settings_row_inset'))
              }, (list: StatusAudienceList): string => list.id)
            }
          } else {
            SettingsGroup({ footer: $r('app.string.status_audience_scope') }) {
              ForEach([2, 1, 0], (mode: number, index: number) => {
                if (index > 0) { SettingsDivider() }
                SettingsRow({ grouped: true, label: this.modeLabel(mode), selected: this.selectedMode === mode, showChevron: false,
                  controlId: 'wharmony_status_mode_' + mode, interactable: this.canEdit(), onAction: (): void => { this.selectedMode = mode; this.saved = false; } })
              }, (mode: number): string => mode.toString())
            }
            if (this.selectedMode !== 2) {
              SettingsGroup({ title: $r('app.string.settings_section_list_members'), footer: $r('app.string.status_audience_members_scope') }) {
                ForEach(this.users, (address: string, index: number) => {
                  if (index > 0) { SettingsDivider() }
                  SettingsRow({ grouped: true, label: address, value: $r('app.string.status_audience_remove'), interactable: this.canEdit(), showChevron: false,
                    onAction: (): void => { this.toggle(address); } })
                }, (address: string): string => address)
                ForEach(this.chats, (chat: Conversation) => {
                  SettingsDivider()
                  SettingsRow({ grouped: true, label: chat.title.length > 0 ? chat.title : chat.id, selected: this.users.indexOf(chat.id) >= 0,
                    showChevron: false, interactable: this.canEdit(), onAction: (): void => { this.toggle(chat.id); } })
                }, (chat: Conversation): string => chat.id)
                if (this.more) { SettingsRow({ grouped: true, accent: true, label: $r('app.string.chat_lists_load_more'),
                  interactable: this.canEdit(), onAction: (): void => { this.moreChats(); } }) }
              }
              SettingsFootnote({ text: $r('app.string.chat_list_selected_count', this.users.length) })
            }
          }
          Button($r('app.string.status_audience_save')).id('wharmony_status_privacy_save').enabled(this.canEdit())
            .width('100%').height($r('app.float.chat_action_height')).fontColor($r('app.color.text_on_accent')).backgroundColor(accentColor(this.accentTheme))
            .onClick((): void => { this.save(); })
          SettingsGroup() {
            SettingsRow({ grouped: true, accent: true, label: $r('app.string.settings_refresh'), controlId: 'wharmony_status_privacy_refresh', showChevron: false,
              interactable: !this.busy && this.connected && !this.preview, onAction: (): void => { this.load(true); } })
          }
        }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
          .padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
      }.id('wharmony_status_privacy_page').width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
    }
  }
}
