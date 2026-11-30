import { SettingsValueRow } from './SettingsPrimitives';
import { SettingsDestination } from './SettingsDestination';
import { SettingsGroup, SettingsDivider, SettingsFootnote, SettingsHero } from './SettingsPrimitives';
import { settingsPagePadding } from '../theme/PresentationTheme';
import { ChatList, chatSettingsService } from '../services/ChatSettingsService';
import { chatService } from '../services/ChatService';
import { Conversation } from '../models/ChatModels';
import { ConversationSnapshot, readConversationSnapshot, extendConversationSnapshot } from '../services/ConversationSnapshotReader';
import { settingsFailure } from '../services/AccountSettingsService';
import { APP_ACCENT_KEY, accentColor } from '../theme/AccentColors';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { ChromeMetrics } from '../theme/WharmonyChrome';
import { SettingsRow } from './SettingsRow';

@Component
export struct ChatListsPage {
  @Prop editor: boolean = false;
  @Prop listId: string = '';
  @Prop preview: boolean = false;
  onEdit: (id: string) => void = (): void => {};
  onFilter: (id: string) => void = (): void => {};
  onSaved: () => void = (): void => {};
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp('wharmony.dark_appearance') darkAppearance: boolean = false;
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State lists: ChatList[] = [];
  @State chats: Conversation[] = [];
  @State members: string[] = [];
  @State name: string = '';
  @State loaded: boolean = false;
  @State busy: boolean = false;
  @State more: boolean = false;
  @State confirming: boolean = false;
  @State hasError: boolean = false;
  @State errorText: Resource = $r('app.string.settings_request_failed');
  private alive: boolean = false;
  private request: number = 0;
  private scroller: Scroller = new Scroller();
  private metrics: ChromeMetrics = new ChromeMetrics();
  private snapshot: ConversationSnapshot = { items: [], nextCursor: '', revision: '', pages: 1 };
  aboutToAppear(): void { this.alive = true; this.metrics.load(this.getUIContext()); }
  aboutToDisappear(): void { this.alive = false; this.request++; }
  private async load(append: boolean = false): Promise<void> {
    if (!this.alive || this.busy) { return; }
    if (this.preview) { this.hasError = true; this.errorText = $r('app.string.settings_account_required'); return; }
    const request = ++this.request; this.busy = true; this.hasError = false;
    try {
      const lists = await chatSettingsService.lists();
      if (!this.alive || request !== this.request) { return; }
      this.lists = lists;
      if (this.editor) {
        if (!this.loaded) {
          this.members = this.listId.length === 0 ? [] : await chatSettingsService.members(this.listId);
          const row = lists.find((item: ChatList): boolean => item.id === this.listId);
          if (this.listId.length > 0 && row === undefined) { throw new Error('LIST_REMOVED'); }
          this.name = row === undefined ? '' : row.name;
        }
        const snapshot = append ? await extendConversationSnapshot(chatService, '', 'all', this.snapshot) :
          await readConversationSnapshot(chatService, '', 'all', 1);
        if (!this.alive || request !== this.request) { return; }
        this.snapshot = snapshot; this.chats = snapshot.items; this.more = snapshot.nextCursor.length > 0;
      }
      this.loaded = true;
    } catch (error) { if (this.alive && request === this.request) { this.hasError = true; this.errorText = settingsFailure(error as Error); } }
    finally { if (this.alive && request === this.request) { this.busy = false; } }
  }
  private toggle(id: string): void {
    if (this.busy) { return; }
    this.members = this.members.indexOf(id) >= 0 ? this.members.filter((row: string): boolean => row !== id) : this.members.concat([id]);
  }
  private async persist(remove: boolean): Promise<void> {
    if (!this.loaded || this.busy || this.preview) { return; }
    const request = ++this.request; this.busy = true; this.hasError = false;
    try {
      if (remove) { if (!this.confirming) { return; } await chatSettingsService.remove(this.listId); }
      else { await chatSettingsService.save(this.listId, this.name, this.members); }
      if (this.alive && request === this.request) { this.onSaved(); }
    } catch (error) { if (this.alive && request === this.request) { this.hasError = true; this.errorText = settingsFailure(error as Error); } }
    finally { if (this.alive && request === this.request) { this.busy = false; this.confirming = false; } }
  }
  private title(list: ChatList): ResourceStr { return list.id === '1' ? $r('app.string.favorite_chats') : list.name; }
  build() {
    SettingsDestination({ title: $r('app.string.settings_lists'), scroller: this.scroller, onVisible: (): void => { this.load(); } }) {
      Scroll(this.scroller) {
        Column({ space: $r('app.float.settings_group_gap') }) {
          if (this.busy) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
          if (this.editor) {
            SettingsGroup({ title: $r('app.string.chat_list_name') }) {
              if (this.listId === '1') { SettingsValueRow({ label: $r('app.string.favorite_chats') }) }
              else {
                TextInput({ text: this.name, placeholder: $r('app.string.chat_list_name') }).id('wharmony_list_name').maxLength(30)
                  .height($r('app.float.settings_field_height')).fontColor($r('app.color.text_primary')).backgroundColor(Color.Transparent).enabled(!this.busy && this.loaded)
                  .onChange((value: string): void => { this.name = value; })
              }
            }
            SettingsGroup({ title: $r('app.string.settings_section_list_members'), footer: $r('app.string.chat_list_selected_count', this.members.length) }) {
              ForEach(this.chats, (chat: Conversation, index: number) => {
                if (index > 0) { SettingsDivider() }
                SettingsRow({ grouped: true, label: chat.title.length > 0 ? chat.title : chat.id, selected: this.members.indexOf(chat.id) >= 0,
                  showChevron: false, interactable: !this.busy, onAction: (): void => { this.toggle(chat.id); } })
              }, (chat: Conversation): string => chat.id)
              if (this.more) {
                SettingsRow({ grouped: true, accent: true, label: $r('app.string.chat_lists_load_more'), showChevron: false,
                  interactable: !this.busy, onAction: (): void => { this.load(true); } })
              }
              if (this.loaded && this.chats.length === 0) {
                Text($r('app.string.chat_lists_no_chats')).fontSize($r('app.float.settings_caption_size')).fontColor($r('app.color.text_secondary')).padding($r('app.float.settings_row_inset'))
              }
            }
            Button($r('app.string.chat_list_save')).id('wharmony_list_save').width('100%').height($r('app.float.chat_action_height'))
              .fontColor($r('app.color.text_on_accent')).backgroundColor(accentColor(this.accentTheme))
              .enabled(this.loaded && !this.busy && (this.listId === '1' || this.name.trim().length > 0)).onClick((): void => { this.persist(false); })
            if (this.listId.length > 0 && this.listId !== '1') {
              Button($r('app.string.chat_list_delete')).id('wharmony_list_delete').fontColor($r('app.color.text_error')).backgroundColor(Color.Transparent)
                .enabled(!this.busy && this.loaded).onClick((): void => { this.confirming = true; })
              if (this.confirming) {
                SettingsGroup() {
                  SettingsFootnote({ text: $r('app.string.chat_list_delete_confirm') })
                  Button($r('app.string.chat_list_delete')).enabled(!this.busy).fontColor($r('app.color.text_error')).backgroundColor(Color.Transparent).onClick((): void => { this.persist(true); })
                  Button($r('app.string.cancel_action')).enabled(!this.busy).fontColor(accentColor(this.accentTheme)).backgroundColor(Color.Transparent).onClick((): void => { this.confirming = false; })
                }
              }
            }
          } else {
            SettingsGroup() {
              SettingsHero({ symbol: $r('sys.symbol.list_square'), title: $r('app.string.settings_lists_hero_title'), caption: $r('app.string.chat_lists_local_scope') })
              SettingsRow({ grouped: true, accent: true, label: $r('app.string.create_chat_list'), controlId: 'wharmony_create_list',
                interactable: this.loaded && !this.busy, onAction: (): void => { this.onEdit(''); } })
            }
            if (this.lists.length > 0) {
              SettingsGroup({ title: $r('app.string.settings_section_your_lists') }) {
                ForEach(this.lists, (list: ChatList, index: number) => {
                  if (index > 0) { SettingsDivider() }
                  SettingsRow({ grouped: true, label: this.title(list), value: $r('app.string.chat_list_selected_count', list.count),
                    interactable: !this.busy, onAction: (): void => { this.onEdit(list.id); } })
                  SettingsRow({ grouped: true, accent: true, label: $r('app.string.chat_list_show'), showChevron: false,
                    interactable: !this.busy, onAction: (): void => { this.onFilter(list.id); } })
                }, (list: ChatList): string => list.id)
              }
            }
          }
          if (this.hasError) { SettingsFootnote({ text: this.errorText, controlId: 'wharmony_lists_error', error: true }) }
          SettingsGroup() {
            SettingsRow({ grouped: true, accent: true, label: $r('app.string.settings_refresh'), controlId: 'wharmony_lists_refresh', showChevron: false,
              interactable: !this.busy && !this.preview, onAction: (): void => { this.load(); } })
          }
        }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
          .padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
      }.id(this.editor ? 'wharmony_list_editor' : 'wharmony_lists_page').width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
    }
  }
}
