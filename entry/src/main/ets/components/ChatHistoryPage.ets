import { SettingsDestination } from './SettingsDestination';
import { SettingsGroup, SettingsDivider, SettingsFootnote } from './SettingsPrimitives';
import { settingsPagePadding } from '../theme/PresentationTheme';
import { chatSettingsService, ChatStatistics } from '../services/ChatSettingsService';
import { chatService } from '../services/ChatService';
import { Conversation } from '../models/ChatModels';
import { ConversationSnapshot, readConversationSnapshot, extendConversationSnapshot } from '../services/ConversationSnapshotReader';
import { settingsFailure } from '../services/AccountSettingsService';
import { ChromeMetrics } from '../theme/WharmonyChrome';
import { APP_ACCENT_KEY } from '../theme/AccentColors';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { SettingsRow } from './SettingsRow';

@Component
export struct ChatHistoryPage {
  @Prop preview: boolean = false;
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp('wharmony.dark_appearance') darkAppearance: boolean = false;
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State stats: ChatStatistics = { conversations: 0, messages: 0, textBytes: 0, pending: 0 };
  @State loaded: boolean = false;
  @State busy: boolean = false;
  @State hasError: boolean = false;
  @State errorText: Resource = $r('app.string.settings_request_failed');
  @State chats: Conversation[] = [];
  @State selected: string = '';
  @State more: boolean = false;
  @State result: ResourceStr = '';
  private alive: boolean = false;
  private epoch: number = 0;
  private scroller: Scroller = new Scroller();
  private metrics: ChromeMetrics = new ChromeMetrics();
  private snapshot: ConversationSnapshot = { items: [], nextCursor: '', revision: '', pages: 1 };
  aboutToAppear(): void { this.alive = true; this.metrics.load(this.getUIContext()); this.load(); }
  aboutToDisappear(): void { this.alive = false; this.epoch++; }
  private async load(append: boolean = false): Promise<void> {
    if (!this.alive || this.busy) { return; }
    if (this.preview) { this.hasError = true; this.errorText = $r('app.string.settings_account_required'); return; }
    const epoch = ++this.epoch; this.busy = true; this.hasError = false;
    try {
      const stats = await chatSettingsService.statistics();
      const snapshot = append ? await extendConversationSnapshot(chatService, '', 'all', this.snapshot) :
        await readConversationSnapshot(chatService, '', 'all', 1);
      if (!this.alive || epoch !== this.epoch) { return; }
      this.stats = stats; this.snapshot = snapshot; this.chats = snapshot.items; this.more = snapshot.nextCursor.length > 0;
      this.loaded = true;
    } catch (error) { if (this.alive && epoch === this.epoch) { this.hasError = true; this.errorText = settingsFailure(error as Error); } }
    finally { if (this.alive && epoch === this.epoch) { this.busy = false; } }
  }
  private async exportSelected(): Promise<void> {
    if (this.busy || this.selected.length === 0 || !this.loaded || this.preview) { return; }
    const epoch = ++this.epoch; this.busy = true; this.result = '';
    try {
      const context = this.getUIContext().getHostContext();
      if (context === undefined) { throw new Error('NO_CONTEXT'); }
      const exported = await chatSettingsService.export(context, this.selected, (): boolean => this.alive && epoch === this.epoch);
      if (this.alive && epoch === this.epoch) { this.result = exported ? $r('app.string.chat_history_exported') : $r('app.string.chat_history_cancelled'); }
    } catch (error) {
      if (this.alive && epoch === this.epoch) { this.result = (error as Error).message.indexOf('CHAT_EXPORT_TOO_LARGE') >= 0 ?
        $r('app.string.chat_history_too_large') : $r('app.string.chat_history_export_failed'); }
    } finally { if (this.alive && epoch === this.epoch) { this.busy = false; } }
  }
  build() {
    SettingsDestination({ title: $r('app.string.chat_history_title'), scroller: this.scroller }) {
      Scroll(this.scroller) {
        Column({ space: $r('app.float.settings_group_gap') }) {
          if (this.busy) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
          if (this.hasError) { SettingsFootnote({ text: this.errorText, controlId: 'wharmony_history_error', error: true }) }
          if (this.loaded) {
            SettingsFootnote({ text: $r('app.string.chat_history_statistics', this.stats.conversations, this.stats.messages, this.stats.textBytes, this.stats.pending), controlId: 'wharmony_history_statistics' })
            if (this.chats.length > 0) {
              SettingsGroup({ title: $r('app.string.settings_section_chat') }) {
                ForEach(this.chats, (chat: Conversation, index: number) => {
                  if (index > 0) { SettingsDivider() }
                  SettingsRow({ grouped: true, label: chat.title.length > 0 ? chat.title : chat.id, selected: this.selected === chat.id,
                    showChevron: false, interactable: !this.busy, onAction: (): void => { this.selected = chat.id; this.result = ''; } })
                }, (chat: Conversation): string => chat.id)
                if (this.more) {
                  SettingsDivider()
                  SettingsRow({ grouped: true, accent: true, label: $r('app.string.chat_lists_load_more'), showChevron: false,
                    interactable: !this.busy, onAction: (): void => { this.load(true); } })
                }
              }
            } else { SettingsFootnote({ text: $r('app.string.chat_lists_no_chats') }) }
          }
          SettingsGroup({ footer: $r('app.string.chat_history_export_scope') }) {
            SettingsRow({ grouped: true, accent: true, label: $r('app.string.chat_history_export'), controlId: 'wharmony_history_export',
              interactable: !this.busy && this.loaded && this.selected.length > 0, onAction: (): void => { this.exportSelected(); } })
          }
          if (this.result !== '') { SettingsFootnote({ text: this.result, controlId: 'wharmony_history_result' }) }
          SettingsGroup() {
            SettingsRow({ grouped: true, accent: true, label: $r('app.string.settings_refresh'), controlId: 'wharmony_history_refresh', showChevron: false,
              interactable: !this.busy && !this.preview, onAction: (): void => { this.load(); } })
          }
        }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
          .padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
      }.id('wharmony_history_page').width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
    }
  }
}
