import { APP_ACCENT_KEY, accentColor, accentTint } from '../theme/AccentColors';
import { ChatAttachmentSheet } from './ChatAttachmentSheet';
import { ChatVoiceComposer } from './ChatVoiceComposer';
import { conversationToolsService } from '../services/ConversationToolsService';
import { ChatMessage, Conversation, EMPTY_CONVERSATION, calendarDate, displayName } from '../models/ChatModels';
import { chatService } from '../services/ChatService';
import { waEngineService } from '../services/WaEngineService';
import { SnapshotDataSource } from '../utils/SnapshotDataSource';
import { ControlMaterialCache, OverlayMaterialCache, SystemMaterialUtil, materialSurfaceColor } from '../theme/SystemMaterial';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { MessageBubble } from './MessageBubble';
import { chatAppearanceStore, chatPalette } from '../services/ChatAppearanceStore';
import { ChatWallpaper } from './ChatWallpaper';
import { ChromeMetrics } from '../theme/WharmonyChrome';
import { ENTER_SENDS_KEY } from '../services/ClientSettingsStore';
import { INTERFACE_HABIT_KEY } from '../services/InterfaceStyleStore';
import { MessageActionSheet } from './MessageActionSheet';
import { messageActionService } from '../services/MessageActionService';
import { curves } from '@kit.ArkUI';
import { ChromeIconButton } from './ChromeIconButton';
import { MaterialSurfaceHost } from './MaterialSurfaceHost';

@Component
export struct ChatThread {
  @StorageProp(INTERFACE_HABIT_KEY) interfaceHabit: string = 'android';
  onBack: () => void = (): void => {};
  @StorageProp(ENTER_SENDS_KEY) enterSends: boolean = false;
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @Prop @Watch('onChatChanged') chat: Conversation = EMPTY_CONVERSATION;
  @Prop @Watch('onRevisionChanged') revision: string = '';
  @Prop connected: boolean = false;
  @Prop @Watch('onActiveChanged') active: boolean = true;
  @Prop @Watch('resetMessages') reset: number = 0;
  @Prop @Watch('seekMessage') jumpRow: number = 0;
  @Prop @Watch('shareContactChanged') shareContact: string = '';
  onOpenMedia: (message: ChatMessage) => void = (): void => {};
  onOpenContent: (message: ChatMessage) => void = (): void => {};
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('keyboardHeightVp') @Watch('keyboardChanged') keyboardHeight: number = 0;
  @StorageProp('lastKeyboardHeightVp') lastKeyboardHeight: number = 0;
  @StorageProp('windowHeightVp') windowHeight: number = 0;
  @Link @Watch('attachmentPanelChanged') attachmentPanelOpen: boolean;
  @State keyboardHandoff: boolean = false;
  @State attachmentMenuVisible: boolean = false;
  @State attachmentLift: number = 0;
  @State foreground: boolean = true;
  @State draft: string = '';
  @State loading: boolean = false;
  @State loadingOlder: boolean = false;
  @State sending: boolean = false;
  @State error: boolean = false;
  @State draftError: boolean = false;
  @State count: number = 0;
  @State hasOlder: boolean = false;
  @State composerHeight: number = 88;
  @State editorWidth: number = 1;
  @State editorHeight: number = 44;
  @State atBottom: boolean = true;
  @State showNewMessage: boolean = false;
  @State itemGap: number = 8;
  @State attachmentKind: string = 'menu';
  @State attachmentRequest: number = 0;
  @State attachmentBusy: boolean = false;
  @State voiceVisible: boolean = false;
  @State emojiVisible: boolean = false;
  @State replyTo: ChatMessage | null = null;
  @State actionMessage: ChatMessage | null = null;
  @State messageAction: string = '';
  @State actionVisible: boolean = false;
  private seeking: boolean = false;
  private data: SnapshotDataSource<ChatMessage> = new SnapshotDataSource<ChatMessage>(
    (row: ChatMessage): string => row.rowId.toString());
  scroller: Scroller = new Scroller();
  private currentChat: string = '';
  private request: number = 0;
  private alive: boolean = false;
  private cursor: string = '';
  private draftTimer: number = -1;
  private foregroundObserver: number = -1;
  private refreshBusy: boolean = false;
  private refreshAgain: boolean = false;
  private operation: string = '';
  private inputMaterial: ControlMaterialCache = new ControlMaterialCache();
  private sendMaterial: ControlMaterialCache = new ControlMaterialCache();
  private sendExtent: number = 40;
  private attachmentMaterial: OverlayMaterialCache = new OverlayMaterialCache();
  private actionMaterial: OverlayMaterialCache = new OverlayMaterialCache();
  private attachmentPaths: NavPathStack = new NavPathStack();
  private draftWrites: Promise<void> = Promise.resolve();
  private minimumBottom: number = 12;
  private defaultPanelHeight: number = 300;
  private keyboardHandoffTimer: number = -1;
  private metrics: ChromeMetrics = new ChromeMetrics();

  aboutToAppear(): void {
    this.metrics.load(this.getUIContext());
    try {
      const manager = this.getUIContext().getHostContext()?.resourceManager;
      if (manager !== undefined) {
        this.itemGap = this.getUIContext().px2vp(manager.getNumber($r('app.float.chat_item_gap').id));
        this.minimumBottom = this.getUIContext().px2vp(manager.getNumber($r('app.float.chat_input_padding').id));
        this.defaultPanelHeight = this.getUIContext().px2vp(manager.getNumber($r('app.float.chat_attachment_panel_height').id));
        this.sendExtent = this.getUIContext().px2vp(manager.getNumber($r('app.float.chat_send_size').id));
        this.editorHeight = this.getUIContext().px2vp(manager.getNumber($r('app.float.chat_composer_min_height').id));
      }
    } catch (error) { this.itemGap = 8; }
    this.alive = true;
    this.foreground = waEngineService.isForeground();
    this.foregroundObserver = waEngineService.observeForeground((foreground: boolean): void => {
      this.foreground = foreground;
      if (foreground && this.active) { this.refresh(); } else { this.persistDraft(); }
    });
    this.onChatChanged();
  }
  aboutToDisappear(): void {
    this.persistDraft();
    this.alive = false;
    this.closeAttachmentPanel();
    this.request++;
    waEngineService.removeForegroundObserver(this.foregroundObserver);
  }
  private onChatChanged(): void {
    if (this.currentChat === this.chat.id) { return; }
    this.persistDraft();
    this.request++;
    this.currentChat = this.chat.id;
    this.closeAttachmentPanel();
    this.draft = this.chat.draft;
    this.operation = '';
    this.replyTo = null; this.actionMessage = null; this.actionVisible = false;
    this.data.replace([]);
    this.count = 0;
    this.cursor = '';
    this.hasOlder = false;
    this.loadingOlder = false;
    this.atBottom = true;
    this.showNewMessage = false;
    this.error = false;
    this.draftError = false;
    this.refresh();
  }
  private onRevisionChanged(): void { this.refresh(); }
  private onActiveChanged(): void {
    if (this.active) {
      if (this.attachmentPanelOpen) { this.attachmentPanelChanged(); }
      this.refresh(); this.seekMessage();
    } else {
      this.persistDraft();
      // A system media/permission picker temporarily hides this destination.
      // Keep its owning sheet alive so the real result can return to it.
      if (!this.attachmentBusy) { this.closeAttachmentPanel(); }
      this.emojiVisible = false; this.actionVisible = false;
    }
  }
  private resetMessages(): void {
    this.replyTo = null; this.actionVisible = false;
    this.request++; this.data.replace([]); this.count = 0; this.cursor = ''; this.hasOlder = false;
    this.atBottom = true; this.showNewMessage = false; this.refresh();
  }
  private shareContactChanged(): void {
    if (this.shareContact.length > 0 && this.active) { this.openAttachment('contact'); }
  }
  private closeAttachmentPanel(): void {
    if (this.keyboardHandoffTimer >= 0) { clearTimeout(this.keyboardHandoffTimer); this.keyboardHandoffTimer = -1; }
    this.keyboardHandoff = false;
    if (this.attachmentPanelOpen) { this.attachmentPanelOpen = false; }
    this.attachmentMenuVisible = false;
    this.moveAttachmentComposer(0);
  }
  private moveAttachmentComposer(height: number): void {
    if (!this.alive) { this.attachmentLift = height; return; }
    this.getUIContext().animateTo({ curve: curves.springMotion() }, (): void => { this.attachmentLift = height; });
  }
  private attachmentPanelChanged(): void {
    if (!this.attachmentPanelOpen) { this.closeAttachmentPanel(); return; }
    if (this.keyboardHeight === 0 && !this.keyboardHandoff) {
      this.attachmentMenuVisible = true; this.moveAttachmentComposer(this.attachmentSheetHeight());
    }
  }
  private attachmentMenuDisappeared(): void {
    if (!this.attachmentMenuVisible && !this.keyboardHandoff) { this.closeAttachmentPanel(); }
    this.attachmentBusy = false;
  }
  private toggleAttachmentPanel(): void {
    if (this.attachmentBusy) { return; }
    if (this.attachmentPanelOpen) { this.closeAttachmentPanel(); return; }
    this.attachmentKind = 'menu';
    this.keyboardHandoff = false;
    this.attachmentPanelOpen = true;
    this.emojiVisible = false;
    this.getUIContext().getFocusController().clearFocus();
    this.attachmentPanelChanged();
    if (this.atBottom) { this.scrollToLatest(); }
  }
  private editorFocused(): void {
    if (!this.attachmentPanelOpen) { return; }
    // Keep the occupied area until RESIZE takes over. Otherwise the composer
    // drops to the bottom for a frame when switching back to the system IME.
    this.keyboardHandoff = true;
    this.attachmentMenuVisible = false;
    if (this.keyboardHeight > 0) { this.closeAttachmentPanel(); return; }
    this.keyboardHandoffTimer = setTimeout((): void => {
      this.keyboardHandoffTimer = -1;
      if (this.alive && this.keyboardHandoff) { this.closeAttachmentPanel(); }
    }, 500);
  }
  private keyboardChanged(): void {
    if (this.keyboardHeight > 0 && this.keyboardHandoff) { this.closeAttachmentPanel(); }
    else if (this.attachmentPanelOpen) { this.attachmentPanelChanged(); }
    if (this.atBottom) { this.scrollToLatest(); }
  }
  private attachmentSheetHeight(): number {
    const requested = this.lastKeyboardHeight > 0 ? this.lastKeyboardHeight : this.defaultPanelHeight;
    const available = this.windowHeight > 0 ? Math.max(0, this.windowHeight - this.topInset - this.metrics.titleHeight - this.minimumBottom * 6) : requested;
    return Math.min(requested, available);
  }
  private attachmentPanelHeight(): number {
    return Math.max(0, this.attachmentSheetHeight() - this.keyboardHeight);
  }
  private openAttachment(kind: string): void {
    if (this.attachmentBusy) { return; }
    this.attachmentKind = kind;
    this.attachmentRequest++;
    this.getUIContext().getFocusController().clearFocus();
    this.attachmentPanelOpen = true;
    this.keyboardHandoff = false;
    this.attachmentPanelChanged();
  }
  private composerLift(): number {
    return this.attachmentMenuVisible ? this.attachmentLift : Math.max(0, this.attachmentLift - this.keyboardHeight);
  }
  private async seekMessage(): Promise<void> {
    if (this.jumpRow <= 0 || !this.active || !this.alive || this.seeking) { return; }
    this.seeking = true; const chat = this.currentChat; const request = this.request;
    try {
      for (let page = 0; page < 200 && this.valid(request, chat) && this.active; page++) {
        const index = this.data.values().findIndex((row: ChatMessage): boolean => row.rowId === this.jumpRow);
        if (index >= 0) { this.atBottom = false; this.scroller.scrollToIndex(index + 2, false, ScrollAlign.CENTER); return; }
        if (this.loading || this.refreshBusy) { await new Promise<void>((resolve): void => { setTimeout(resolve, 50); }); continue; }
        if (!this.hasOlder || this.loadingOlder) { return; } await this.older();
      }
    } finally { this.seeking = false; }
  }
  private async star(message: ChatMessage): Promise<void> {
    if (!this.connected) { return; }
    try { await conversationToolsService.star(message.chatId, message.rowId, message.starred !== 1); await this.refresh(); }
    catch (error) { this.error = true; }
  }
  private valid(request: number, chat: string): boolean {
    return this.alive && this.request === request && this.currentChat === chat;
  }
  private persistDraft(): Promise<void> {
    if (this.draftTimer >= 0) { clearTimeout(this.draftTimer); this.draftTimer = -1; }
    const chat = this.currentChat;
    const text = this.draft;
    if (chat.length === 0) { return this.draftWrites; }
    this.draftWrites = this.draftWrites.catch((): void => {}).then(async (): Promise<void> => {
      try {
        await chatService.draft(chat, text);
        if (this.alive && this.currentChat === chat && this.draft === text) { this.draftError = false; }
      } catch (error) {
        if (this.alive && this.currentChat === chat) { this.draftError = true; }
        throw new Error('DRAFT_SAVE_FAILED');
      }
    });
    // Observe failure even when this component has already disappeared.
    this.draftWrites.catch((): void => {});
    return this.draftWrites;
  }
  private draftChanged(text: string): void {
    this.draft = text;
    this.operation = '';
    if (this.draftTimer >= 0) { clearTimeout(this.draftTimer); }
    this.draftTimer = setTimeout((): void => { this.persistDraft(); }, 400);
  }
  private async refresh(): Promise<void> {
    if (!this.alive || !this.active || !this.foreground || this.currentChat.length === 0) { return; }
    if (this.refreshBusy) { this.refreshAgain = true; return; }
    this.refreshBusy = true;
    this.loading = this.count === 0;
    const chat = this.currentChat;
    const request = this.request;
    const wasAtBottom = this.atBottom;
    try {
      const page = await chatService.messages(chat, '', 100);
      if (!this.valid(request, chat)) { return; }
      // Refresh older loaded rows too: an edit, revoke, star or identity merge can
      // change a message outside the newest page. Missing rows were really deleted.
      const ids = this.data.values().map((row: ChatMessage): number => row.rowId);
      const rows: ChatMessage[] = ids.length === 0 ? [] : await messageActionService.refresh(chat, ids);
      if (!this.valid(request, chat)) { return; }
      const known = new Map<number, ChatMessage>();
      rows.forEach((row: ChatMessage): void => { known.set(row.rowId, row); });
      page.items.forEach((row: ChatMessage): void => { known.set(row.rowId, row); });
      const merged: ChatMessage[] = [];
      known.forEach((row: ChatMessage): void => { merged.push(row); });
      merged.sort((a: ChatMessage, b: ChatMessage): number => a.timestamp - b.timestamp || a.rowId - b.rowId);
      const increased = merged.length > this.count;
      this.data.replace(merged);
      if (this.actionMessage !== null) {
        const actionRow = merged.find((row: ChatMessage): boolean => row.rowId === this.actionMessage?.rowId);
        if (actionRow !== undefined) { this.actionMessage = actionRow; }
      }
      if (this.count === 0) { this.cursor = page.nextCursor; this.hasOlder = this.cursor.length > 0; }
      this.count = merged.length;
      this.error = false;
      if (wasAtBottom && increased) { this.scrollToLatest(); }
      if (!wasAtBottom && increased) { this.showNewMessage = true; }
      if (this.active && this.foreground) { await chatService.readLocally(chat); }
    } catch (error) {
      if (this.valid(request, chat)) { this.error = true; }
    } finally {
      if (this.valid(request, chat)) { this.loading = false; }
      this.refreshBusy = false;
      if (this.valid(request, chat) && this.jumpRow > 0 && !this.seeking) { this.seekMessage(); }
      if (this.refreshAgain) { this.refreshAgain = false; this.refresh(); }
    }
  }
  private async older(): Promise<void> {
    if (this.loadingOlder || !this.hasOlder) { return; }
    const chat = this.currentChat;
    const request = this.request;
    this.loadingOlder = true;
    try {
      const page = await chatService.messages(chat, this.cursor);
      if (!this.valid(request, chat)) { return; }
      const unique = new Map<number, ChatMessage>();
      page.items.concat(this.data.values()).forEach((row: ChatMessage): void => { unique.set(row.rowId, row); });
      const merged: ChatMessage[] = [];
      unique.forEach((row: ChatMessage): void => { merged.push(row); });
      merged.sort((a: ChatMessage, b: ChatMessage): number => a.timestamp - b.timestamp || a.rowId - b.rowId);
      this.data.replace(merged);
      this.count = merged.length;
      this.cursor = page.nextCursor;
      this.hasOlder = this.cursor.length > 0;
      this.error = false;
    } catch (error) { if (this.valid(request, chat)) { this.error = true; } }
    finally { if (this.valid(request, chat)) { this.loadingOlder = false; } }
  }
  private scrollToLatest(): void {
    this.showNewMessage = false;
    setTimeout((): void => {
      if (this.alive && this.active) { this.scroller.scrollEdge(Edge.Bottom); }
    }, 30);
  }
  private async send(): Promise<void> {
    if (this.sending || this.draft.trim().length === 0) { return; }
    const chat = this.currentChat;
    const request = this.request;
    const text = this.draft;
    const reply = this.replyTo;
    if (this.operation.length === 0) {
      this.operation = `w-${Date.now()}-${Math.floor(Math.random() * 1000000000)}`;
    }
    const operation = this.operation;
    this.sending = true;
    try {
      await this.persistDraft();
      if (reply === null) { await chatService.send(chat, text, operation); }
      else { await messageActionService.reply(reply, text, operation); }
      if (!this.valid(request, chat)) { return; }
      this.draft = '';
      this.operation = '';
      this.replyTo = null;
      this.error = false;
      this.atBottom = true;
      await this.refresh();
      this.scrollToLatest();
    } catch (error) { if (this.valid(request, chat)) { this.error = true; } }
    finally { this.sending = false; }
  }
  private async retry(message: ChatMessage): Promise<void> {
    try { await chatService.retry(message.chatId, message.messageId); await this.refresh(); }
    catch (error) { this.error = true; }
  }
  private reply(message: ChatMessage): void { if (this.sending) { return; } this.closeAttachmentPanel(); this.replyTo = message; this.operation = ''; this.voiceVisible = false; }
  private openMessageAction(message: ChatMessage, action: string): void {
    this.actionMessage = message; this.messageAction = action; this.actionVisible = true;
  }
  private showDay(index: number, message: ChatMessage): boolean {
    return index === 0 || calendarDate(this.data.getData(index - 1).timestamp) !== calendarDate(message.timestamp);
  }

  @Builder
  private messageEditor() {
    TextArea({ text: this.draft, placeholder: $r('app.string.message_input_placeholder') })
      .id('wharmony_message_input').layoutWeight(1).minLines(1).maxLines(5).maxLength(4000)
      .enterKeyType(this.enterSends ? EnterKeyType.Send : EnterKeyType.NEW_LINE)
      .fontSize($r('app.float.chat_message_size')).fontColor($r('app.color.text_primary')).backgroundColor(Color.Transparent)
      .padding($r('app.float.chat_input_padding')).enabled(!this.sending && !this.attachmentBusy)
      .onChange((value: string): void => { this.draftChanged(value); })
      .onAreaChange((oldArea: Area, newArea: Area): void => {
        const height = Number(newArea.height);
        if (height > 0 && Math.abs(this.editorHeight - height) > 0.5) { this.editorHeight = height; }
      })
      .onFocus((): void => { this.editorFocused(); })
      .onSubmit((key: EnterKeyType, event?: SubmitEvent): void => {
        if (this.enterSends && key === EnterKeyType.Send && this.foreground && this.active) { event?.keepEditableState(); this.send(); }
      })
  }
  @Builder
  private sendButtonSurface() {
    Button({ type: ButtonType.Circle, stateEffect: true }) {
      if (this.sending) { LoadingProgress().width($r('app.float.chat_icon_size')).height($r('app.float.chat_icon_size')).color($r('app.color.text_on_accent')) }
      else { SymbolGlyph($r('sys.symbol.arrow_up')).fontSize($r('app.float.chat_icon_size')).fontColor([$r('app.color.text_on_accent')]) }
    }.id('wharmony_send_message').width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size'))
      .backgroundColor(materialSurfaceColor(accentColor(this.accentTheme)))
      .attributeModifier(this.sendMaterial.toolbar(this.materialRevision, true, this.accentTheme))
      .accessibilityText($r('app.string.send_message'))
      .enabled(!this.sending && !this.attachmentBusy && this.draft.trim().length > 0 && this.foreground && this.active).onClick((): void => { this.send(); })
  }
  @Builder private sendButton() {
    if (SystemMaterialUtil.supported()) {
      MaterialSurfaceHost({ surfaceWidth: this.sendExtent, surfaceHeight: this.sendExtent,
        surfaceContent: (): void => { this.sendButtonSurface(); } })
    } else { this.sendButtonSurface() }
  }
  @Builder private inputSurface() {
    Row() { this.messageEditor() }.width('100%').backgroundColor(materialSurfaceColor($r('app.color.surface')))
      .borderRadius($r('app.float.ios_input_radius')).attributeModifier(this.inputMaterial.input(this.materialRevision))
  }
  @Builder private composerInput() {
    Stack() {
      if (SystemMaterialUtil.supported()) {
        MaterialSurfaceHost({ surfaceWidth: this.editorWidth, surfaceHeight: this.editorHeight,
          surfaceContent: (): void => { this.inputSurface(); } })
      } else { this.inputSurface() }
    }.layoutWeight(1).height(this.editorHeight).clip(false)
      .onAreaChange((oldArea: Area, newArea: Area): void => {
        const width = Number(newArea.width);
        if (width > 0 && Math.abs(this.editorWidth - width) > 0.5) { this.editorWidth = width; }
      })
  }
  @Builder private attachmentButton(id: string) {
    ChromeIconButton({ icon: $r('sys.symbol.plus'), label: $r('app.string.chat_attachment_title'), controlId: id,
      ink: $r('app.color.text_primary'), fallback: $r('app.color.surface'), glyphSize: $r('app.float.ios_composer_icon'),
      interactable: this.active && this.foreground && !this.sending && !this.attachmentBusy && this.replyTo === null,
      onAction: (): void => { this.toggleAttachmentPanel(); } })
  }
  @Builder
  private composer() {
    if (this.voiceVisible) {
      ChatVoiceComposer({ address: this.chat.id, active: this.active && this.foreground,
        onClose: (): void => { this.voiceVisible = false; }, onSent: (): void => { this.atBottom = true; this.refresh(); } })
    } else {
    if (this.interfaceHabit === 'ios') {
      Row({ space: $r('app.float.chat_item_gap') }) {
        this.attachmentButton('wharmony_ios_attachment')
        this.composerInput()
        this.composerActions()
      }.alignItems(VerticalAlign.Bottom).width('100%').constraintSize({ maxWidth: $r('app.float.chat_thread_max_width') })
    } else {
      Row({ space: $r('app.float.chat_small_gap') }) {
        this.attachmentButton('wharmony_android_attachment')
        this.composerInput(); this.composerActions();
      }
        .alignItems(VerticalAlign.Bottom).padding($r('app.float.chat_small_gap'))
        .width('100%').constraintSize({ maxWidth: $r('app.float.chat_thread_max_width') })
    }
    }
  }
  @Builder private composerActions() {
    if (this.draft.trim().length > 0 || this.sending) { this.sendButton() }
    else {
      ChromeIconButton({ icon: $r('sys.symbol.camera'), label: $r('app.string.chat_attach_camera'), controlId: 'wharmony_chat_camera',
        ink: accentColor(this.accentTheme), fallback: $r('app.color.surface'), glyphSize: $r('app.float.chat_icon_size'),
        interactable: this.active && this.foreground && !this.attachmentBusy && this.replyTo === null,
        onAction: (): void => { this.openAttachment('camera'); } })
      ChromeIconButton({ icon: $r('sys.symbol.mic'), label: $r('app.string.chat_voice_record'), controlId: 'wharmony_chat_voice',
        emphasized: true, glyphSize: $r('app.float.chat_icon_size'),
        interactable: this.active && this.foreground && !this.attachmentBusy && this.replyTo === null,
        onAction: (): void => { this.closeAttachmentPanel(); this.getUIContext().getFocusController().clearFocus(); this.voiceVisible = true; this.emojiVisible = false; } })
    }
  }
  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      ChatWallpaper({ chatId: this.chat.id })
      List({ space: this.itemGap, scroller: this.scroller }) {
        ListItem() { Column() {} }
          .height(this.topInset + this.metrics.titleHeight + this.metrics.contentGap).accessibilityLevel('no')
        ListItem() {
          Column({ space: $r('app.float.chat_small_gap') }) {
            if (!this.connected) {
              Text($r('app.string.thread_offline'))
                .fontSize($r('app.float.chat_meta_size')).fontColor($r('app.color.text_error'))
            }
            if (this.hasOlder) {
              Button(this.loadingOlder ? $r('app.string.loading_messages') : $r('app.string.load_older_messages'))
                .backgroundColor(Color.Transparent)
                .fontColor(accentColor(this.accentTheme))
                .enabled(!this.loadingOlder)
                .onClick((): void => { this.older(); })
            }
            if (this.loading) {
              LoadingProgress().width($r('app.float.chat_icon_size')).height($r('app.float.chat_icon_size'))
            } else if (this.count === 0 && !this.error) {
              Text($r('app.string.thread_empty'))
                .fontSize($r('app.float.body_size'))
                .fontColor($r('app.color.text_secondary'))
                .textAlign(TextAlign.Center)
                .margin({ top: $r('app.float.chat_empty_padding') })
            }
          }.width('100%')
        }
        LazyForEach(this.data, (message: ChatMessage, index: number) => {
          ListItem() {
            MessageBubble({ message: message, group: this.chat.kind === 'group',
              showDay: this.showDay(index, message), connected: this.connected, active: this.active && this.foreground,
              onOpenMedia: this.onOpenMedia, onOpenContent: this.onOpenContent,
              onMediaReady: (): void => { if (this.atBottom) { this.scrollToLatest(); } },
              onStar: (row: ChatMessage): void => { this.star(row); },
              onReply: (row: ChatMessage): void => { this.reply(row); },
              onAction: (row: ChatMessage, action: string): void => { this.openMessageAction(row, action); },
              onRetry: (row: ChatMessage): void => { this.retry(row); } })
          }
        }, (message: ChatMessage): string => message.rowId.toString())
        ListItem() { Column() {} }.height(this.composerHeight + (this.attachmentPanelOpen ? this.attachmentSheetHeight() : 0)).accessibilityLevel('no')
      }
      .id('wharmony_message_list')
      .width('100%')
      .height('100%')
      .padding({ left: $r('app.float.chat_page_padding'), right: $r('app.float.chat_page_padding') })
      .maintainVisibleContentPosition(true)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true }).clipContent(ContentClipMode.SAFE_AREA).clip(false)
      .onTouch((event: TouchEvent): void => { if (event.type === TouchType.Down && this.attachmentPanelOpen && !this.attachmentBusy) { this.closeAttachmentPanel(); } })
      // Header spacer + status row precede messages; the final spacer clears the composer.
      .onScrollIndex((first: number, last: number): void => { this.atBottom = last >= this.count + 1; })
      Column() {
      Column({ space: $r('app.float.chat_small_gap') }) {
        if (this.error || this.draftError) {
          Button(this.draftError ? $r('app.string.draft_save_failed') : $r('app.string.chat_operation_failed'))
            .fontSize($r('app.float.chat_meta_size'))
            .fontColor($r('app.color.text_error'))
            .backgroundColor($r('app.color.surface'))
            .onClick((): void => { this.persistDraft(); this.refresh(); })
        }
        if (this.showNewMessage) {
          Button($r('app.string.jump_to_latest'))
            .backgroundColor($r('app.color.surface'))
            .fontColor(accentColor(this.accentTheme))
            .onClick((): void => { this.scrollToLatest(); })
        }
        if (this.replyTo !== null) {
          Row({ space: $r('app.float.chat_item_gap') }) {
            Column({ space: $r('app.float.chat_small_gap') }) {
              Text($r('app.string.message_action_reply')).fontSize($r('app.float.chat_meta_size')).fontWeight(FontWeight.Medium).fontColor(accentColor(this.accentTheme))
              Text(this.replyTo?.kind === 'text' ? this.replyTo?.body ?? '' : $r('app.string.message_action_reply_content'))
                .fontSize($r('app.float.body_size')).fontColor($r('app.color.text_secondary')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            Button($r('app.string.cancel_action')).id('wharmony_cancel_reply').backgroundColor(Color.Transparent).fontColor(accentColor(this.accentTheme))
              .onClick((): void => { this.replyTo = null; this.operation = ''; })
          }.id('wharmony_reply_composer').padding($r('app.float.chat_bubble_padding')).width('100%').backgroundColor($r('app.color.surface')).borderRadius($r('app.float.chat_bubble_radius'))
        }
        this.composer()
      }
      .width('100%')
      .padding({ left: $r('app.float.chat_page_padding'), right: $r('app.float.chat_page_padding'),
        top: $r('app.float.chat_small_gap'), bottom: this.attachmentPanelOpen || this.keyboardHeight > 0 ? this.itemGap : Math.max(this.bottomInset, this.minimumBottom) })
      }
      .id('wharmony_composer_dock').width('100%')
      .translate({ y: -this.composerLift() }).renderGroup(true)
      .onAreaChange((oldArea: Area, newArea: Area): void => { this.composerHeight = Number(newArea.height) + this.itemGap; })
      .bindSheet($$this.attachmentMenuVisible, this.attachmentMenu(), this.attachmentMaterial.sheetSurface({ height: this.attachmentSheetHeight(),
        detents: [this.attachmentSheetHeight()], preferType: SheetType.BOTTOM, mode: SheetMode.EMBEDDED, showClose: false, dragBar: true,
        enableOutsideInteractive: true, maskColor: Color.Transparent,
        radius: { topLeft: $r('app.float.chat_attachment_panel_radius'), topRight: $r('app.float.chat_attachment_panel_radius') },
        onHeightDidChange: (height: number): void => {
          if (this.attachmentPanelOpen && !this.keyboardHandoff) { this.attachmentLift = this.getUIContext().px2vp(height); }
        },
        onWillDismiss: (action: DismissSheetAction): void => {
          if (this.attachmentBusy) { return; }
          if (action.reason === DismissReason.PRESS_BACK && this.attachmentPaths.size() > 0) { this.attachmentPaths.pop(); return; }
          this.closeAttachmentPanel(); action.dismiss();
        },
        onDisappear: (): void => { this.attachmentMenuDisappeared(); } }, this.materialRevision))
    }
    .width('100%')
    .height('100%')
    .backgroundColor(chatPalette(chatAppearanceStore.wallpaperForChat(this.chat.id).wallpaper).background)
    .bindSheet($$this.actionVisible, this.messageActionSheet(), this.actionMaterial.sheet({ height: SheetSize.LARGE, showClose: false,
      dragBar: true, onDisappear: (): void => { this.actionVisible = false; this.actionMessage = null; } }, this.materialRevision))
  }
  @Builder private attachmentMenu() {
    Column() {
    ChatAttachmentSheet({ chat: this.chat, connected: this.connected, initialKind: this.attachmentKind, request: this.attachmentRequest,
      ownerActive: this.active && this.foreground,
      paths: this.attachmentPaths,
      onBusyChanged: (busy: boolean): void => { this.attachmentBusy = busy; },
      onClose: (): void => { this.closeAttachmentPanel(); }, onSent: (): void => { this.atBottom = true; this.refresh(); this.scrollToLatest(); } })
    }.id('wharmony_attachment_panel').width('100%').height('100%').padding({ bottom: this.bottomInset })
  }
  @Builder private messageActionSheet() {
    if (this.actionMessage !== null) {
      MessageActionSheet({ message: this.actionMessage, action: this.messageAction, connected: this.connected,
        onClose: (): void => { this.actionVisible = false; }, onChanged: (): void => { this.refresh(); } })
    }
  }
}
