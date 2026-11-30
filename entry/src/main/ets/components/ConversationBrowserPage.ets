import { common } from '@kit.AbilityKit';
import { Conversation, ChatMessage, MessagePage, EMPTY_CONVERSATION, calendarDate, shortTime, messagePlaceholder } from '../models/ChatModels';
import { conversationLinks } from '../models/ConversationToolsModels';
import { contentSummary } from '../models/ChatContentModels';
import { conversationToolsService } from '../services/ConversationToolsService';
import { settingsFailure } from '../services/AccountSettingsService';
import { SettingsDestination } from './SettingsDestination';
import { SettingsFootnote } from './SettingsPrimitives';
import { SnapshotDataSource } from '../utils/SnapshotDataSource';
import { APP_ACCENT_KEY, accentColor, accentTint } from '../theme/AccentColors';
import { ChromeMetrics } from '../theme/WharmonyChrome';
import { INTERFACE_HABIT_KEY } from '../services/InterfaceStyleStore';
import { messageActionService } from '../services/MessageActionService';

@Component
export struct ConversationBrowserPage {
  @Prop @Watch('sourceChanged') chat: Conversation = EMPTY_CONVERSATION;
  @Prop @Watch('categoryChanged') category: string = 'search';
  @Prop connected: boolean = false;
  @Prop allChats: boolean = false;
  @Prop @Watch('sourceChanged') readable: boolean = true;
  onMessage: (message: ChatMessage) => void = (): void => {};
  onMedia: (message: ChatMessage) => void = (): void => {};
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp(INTERFACE_HABIT_KEY) interfaceHabit: string = 'android';
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State mode: string = 'search';
  @State query: string = '';
  @State count: number = 0;
  @State busy: boolean = false;
  @State loaded: boolean = false;
  @State more: boolean = false;
  @State hasError: boolean = false;
  @State errorText: Resource = $r('app.string.settings_request_failed');
  @State changing: boolean = false;
  private alive: boolean = false;
  private visible: boolean = false;
  private generation: number = 0;
  private timer: number = -1;
  private cursor: string = '';
  private revision: string = '';
  private data: SnapshotDataSource<ChatMessage> = new SnapshotDataSource<ChatMessage>((row: ChatMessage): string => row.rowId.toString());
  private scroller: Scroller = new Scroller();
  private metrics: ChromeMetrics = new ChromeMetrics();

  aboutToAppear(): void { this.alive = true; this.mode = this.safeCategory(this.category); this.metrics.load(this.getUIContext()); }
  aboutToDisappear(): void { this.alive = false; this.generation++; clearTimeout(this.timer); this.query = ''; }
  private safeCategory(category: string): string {
    return ['search', 'media', 'links', 'documents', 'starred'].indexOf(category) >= 0 ? category : 'search';
  }
  private sourceChanged(): void { this.reset(); }
  private categoryChanged(): void { this.mode = this.safeCategory(this.category); this.query = ''; this.reset(); }
  private reset(): void {
    this.generation++; this.busy = false; this.loaded = false; this.more = false;
    this.cursor = ''; this.revision = ''; this.data.replace([]); this.count = 0;
    this.hasError = false; clearTimeout(this.timer); this.load();
  }
  private valid(generation: number, chat: string, query: string, mode: string): boolean {
    return this.alive && this.visible && generation === this.generation && chat === this.chat.id && query === this.query && mode === this.mode;
  }
  private search(value: string): void {
    this.query = value; this.generation++; this.busy = false; this.more = false;
    clearTimeout(this.timer);
    this.timer = setTimeout((): void => { this.reset(); }, 250);
  }
  private select(mode: string): void {
    if (mode === this.mode || this.changing) { return; }
    this.mode = mode; this.query = ''; this.reset();
  }
  private async load(append: boolean = false): Promise<void> {
    if (!this.alive || !this.visible || this.busy || (!this.allChats && this.chat.id.length === 0) || this.changing || !this.readable) { return; }
    const generation = ++this.generation;
    const address = this.chat.id;
    const query = this.query;
    const mode = this.mode;
    this.busy = true; this.hasError = false;
    try {
      let page: MessagePage = this.allChats ? await messageActionService.starred(query, append ? this.cursor : '') : await conversationToolsService.messages(address, query, mode, append ? this.cursor : '');
      if (!this.valid(generation, address, query, mode)) { return; }
      let replace = !append;
      // A cursor from a different committed snapshot must not be appended to
      // the visible result, including after deletion, identity merges or stars.
      if (append && this.revision !== page.revision) {
        page = this.allChats ? await messageActionService.starred(query, '') : await conversationToolsService.messages(address, query, mode, '');
        if (!this.valid(generation, address, query, mode)) { return; }
        replace = true;
      }
      const rows = new Map<number, ChatMessage>();
      if (!replace) { this.data.values().forEach((row: ChatMessage): void => { rows.set(row.rowId, row); }); }
      page.items.forEach((row: ChatMessage): void => { rows.set(row.rowId, row); });
      const values: ChatMessage[] = [];
      rows.forEach((row: ChatMessage): void => { values.push(row); });
      values.sort((first: ChatMessage, second: ChatMessage): number => second.timestamp - first.timestamp || second.rowId - first.rowId);
      this.data.replace(values); this.count = values.length; this.cursor = page.nextCursor;
      this.revision = page.revision; this.more = page.nextCursor.length > 0; this.loaded = true; this.hasError = false;
    } catch (error) {
      if (this.valid(generation, address, query, mode)) { this.hasError = true; this.errorText = settingsFailure(error as Error); }
    } finally { if (this.valid(generation, address, query, mode)) { this.busy = false; } }
  }
  private async toggleStar(message: ChatMessage): Promise<void> {
    if (this.busy || this.changing || !this.connected) { return; }
    const generation = ++this.generation;
    const address = this.chat.id;
    const query = this.query;
    const mode = this.mode;
    this.changing = true;
    try {
      await conversationToolsService.star(message.chatId, message.rowId, message.starred !== 1);
      if (!this.valid(generation, address, query, mode)) { return; }
      this.hasError = false;
    } catch (error) {
      if (this.valid(generation, address, query, mode)) { this.hasError = true; this.errorText = settingsFailure(error as Error); }
    } finally {
      this.changing = false;
      if (this.valid(generation, address, query, mode) && !this.hasError) { this.reset(); }
      else if (this.alive && this.visible && generation !== this.generation) { this.load(); }
    }
  }
  private summary(message: ChatMessage): ResourceStr {
    if (message.kind === 'text') { return message.body; }
    const summary = contentSummary(message.kind, message.content);
    return summary.length > 0 ? summary : messagePlaceholder(message.kind);
  }
  private media(message: ChatMessage): boolean {
    return ['image', 'video', 'audio', 'document', 'sticker'].indexOf(message.kind) >= 0;
  }
  private symbol(message: ChatMessage): Resource {
    if (message.kind === 'video') { return $r('sys.symbol.video'); }
    if (message.kind === 'audio') { return $r('sys.symbol.waveform'); }
    if (message.kind === 'document') { return $r('sys.symbol.doc'); }
    return $r('sys.symbol.rectangle_stack');
  }
  private async openLink(url: string): Promise<void> {
    if (conversationLinks(url).indexOf(url) < 0) { return; }
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await context.startAbility({ action: 'ohos.want.action.viewData', uri: url });
    } catch (error) { this.hasError = true; this.errorText = $r('app.string.external_link_failed'); }
  }
  private title(): Resource {
    if (this.mode === 'starred') { return $r('app.string.starred_messages'); }
    if (this.mode === 'search') { return $r('app.string.chat_menu_search'); }
    return $r('app.string.chat_menu_media_links_docs');
  }
  @Builder private filter(label: Resource, category: string) {
    Button(label).id('wharmony_browser_category_' + category)
      .fontSize($r('app.float.settings_caption_size')).fontColor(this.mode === category ? accentColor(this.accentTheme) : $r('app.color.text_secondary'))
      .backgroundColor(this.mode === category ? accentTint(this.accentTheme) : $r('app.color.settings_surface'))
      .borderRadius($r('app.float.chat_bubble_radius')).enabled(!this.changing)
      .onClick((): void => { this.select(category); })
  }
  @Builder private messageRow(message: ChatMessage) {
    Column({ space: $r('app.float.settings_caption_gap') }) {
      Row({ space: $r('app.float.chat_item_gap') }) {
        Text(message.fromMe === 1 ? $r('app.string.conversation_from_me') : message.senderName.length > 0 ? message.senderName : message.sender.split('@')[0])
          .fontSize($r('app.float.settings_caption_size')).fontColor(accentColor(this.accentTheme)).layoutWeight(1)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(calendarDate(message.timestamp) + ' ' + shortTime(message.timestamp)).fontSize($r('app.float.chat_meta_size')).fontColor($r('app.color.text_secondary'))
      }.width('100%')
      if (this.media(message)) {
        Button({ type: ButtonType.Normal }) {
          Row({ space: $r('app.float.chat_item_gap') }) {
            SymbolGlyph(this.symbol(message)).fontSize($r('app.float.conversation_media_icon')).fontColor([accentColor(this.accentTheme)])
            Text(this.summary(message)).fontSize($r('app.float.chat_message_size')).fontColor($r('app.color.text_primary'))
              .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          }.width('100%')
        }.id('wharmony_browser_media_' + message.rowId.toString()).width('100%').padding($r('app.float.chat_small_gap'))
          .backgroundColor(Color.Transparent).onClick((): void => { this.onMedia(message); })
      } else {
        Text(this.summary(message)).fontSize($r('app.float.chat_message_size')).fontColor($r('app.color.text_primary'))
          .copyOption(CopyOptions.LocalDevice).wordBreak(WordBreak.BREAK_WORD).width('100%').maxLines(8).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      if (this.mode === 'links') {
        ForEach(conversationLinks(message.body), (url: string) => {
          Button(url).fontSize($r('app.float.settings_caption_size')).fontColor(accentColor(this.accentTheme))
            .backgroundColor(Color.Transparent).width('100%').onClick((): void => { this.openLink(url); })
        }, (url: string): string => url)
      }
      Row({ space: $r('app.float.chat_item_gap') }) {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph(message.starred === 1 ? $r('sys.symbol.star_fill') : $r('sys.symbol.star'))
            .fontSize($r('app.float.chat_icon_size')).fontColor([accentColor(this.accentTheme)])
        }.id('wharmony_browser_star_' + message.rowId.toString()).backgroundColor(Color.Transparent)
          .width($r('app.float.chat_action_height')).height($r('app.float.chat_action_height'))
          .accessibilityText(message.starred === 1 ? $r('app.string.conversation_unstar_message') : $r('app.string.conversation_star_message'))
          .enabled(!this.busy && !this.changing && this.connected).onClick((): void => { this.toggleStar(message); })
        Blank().layoutWeight(1)
        Button($r('app.string.conversation_show_in_chat')).id('wharmony_browser_jump_' + message.rowId.toString())
          .fontSize($r('app.float.settings_caption_size')).fontColor(accentColor(this.accentTheme)).backgroundColor(Color.Transparent)
          .enabled(!this.changing).onClick((): void => { this.onMessage(message); })
      }.width('100%')
    }.width('100%').alignItems(HorizontalAlign.Start).padding($r('app.float.settings_row_inset'))
      .backgroundColor($r('app.color.settings_surface')).borderRadius($r('app.float.settings_group_radius'))
      .id('wharmony_browser_message_' + message.rowId.toString())
  }
  build() {
    SettingsDestination({ title: this.title(), scroller: this.scroller, wallpaper: true,
      onVisible: (): void => { this.visible = true; this.busy = false; this.load(); },
      onInvisible: (): void => { this.visible = false; this.generation++; this.busy = false; clearTimeout(this.timer); } }) {
      List({ scroller: this.scroller, space: this.metrics.contentGap }) {
        ListItem() { Column() {} }.height(this.topInset + this.metrics.titleHeight + this.metrics.formGap).accessibilityLevel('no')
        ListItem() {
          Column({ space: $r('app.float.chat_item_gap') }) {
            if (this.mode !== 'starred') {
              Scroll() {
                Row({ space: $r('app.float.chat_small_gap') }) {
                  this.filter($r('app.string.chat_menu_search'), 'search')
                  this.filter($r('app.string.conversation_media_tab'), 'media')
                  this.filter($r('app.string.conversation_links_tab'), 'links')
                  this.filter($r('app.string.conversation_documents_tab'), 'documents')
                }
              }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
            }
            Search({ value: this.query, placeholder: $r('app.string.conversation_search_placeholder') })
              .id('wharmony_conversation_search').width('100%').maxLength(256).fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.settings_surface')).enabled(!this.changing && this.readable)
              .onChange((value: string): void => { this.search(value); })
            SettingsFootnote({ text: !this.readable ? $r('app.string.message_starred_account_required') : this.allChats ? $r('app.string.message_starred_scope') : $r('app.string.conversation_browser_scope') })
            if (this.hasError) {
              SettingsFootnote({ text: this.errorText, error: true, controlId: 'wharmony_browser_error' })
              Button($r('app.string.settings_refresh')).fontColor(accentColor(this.accentTheme)).backgroundColor(Color.Transparent)
                .enabled(!this.busy && !this.changing).onClick((): void => { this.load(); })
            }
            if (this.busy && this.count === 0) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
            if (this.loaded && !this.busy && this.count === 0 && !this.hasError) {
              SettingsFootnote({ text: $r('app.string.conversation_browser_empty'), controlId: 'wharmony_browser_empty' })
            }
          }.width('100%').alignItems(HorizontalAlign.Start)
        }
        LazyForEach(this.data, (message: ChatMessage) => {
          ListItem() { this.messageRow(message) }
        }, (message: ChatMessage): string => message.rowId.toString())
        if (this.more) {
          ListItem() {
            Button(this.busy ? $r('app.string.loading_messages') : $r('app.string.chat_lists_load_more'))
              .id('wharmony_browser_load_more').width('100%').fontColor(accentColor(this.accentTheme)).backgroundColor(Color.Transparent)
              .enabled(!this.busy && !this.changing).onClick((): void => { this.load(true); })
          }
        }
        ListItem() { Column() {} }
          .height(this.bottomInset + this.metrics.sectionGap + (this.interfaceHabit === 'ios' ? this.metrics.rootBarHeight + this.metrics.rootBarGap : 0)).accessibilityLevel('no')
      }.id('wharmony_conversation_browser').width('100%').height('100%').scrollBar(BarState.Off)
        .padding({ left: $r('app.float.settings_page_margin'), right: $r('app.float.settings_page_margin') })
        .maintainVisibleContentPosition(true)
    }
  }
}
