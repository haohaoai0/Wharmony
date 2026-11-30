import { common } from '@kit.AbilityKit';
import { webview } from '@kit.ArkWeb';
import { ChatContent } from '../models/ChatContentModels';
import { Conversation, EMPTY_CONVERSATION, displayName } from '../models/ChatModels';
import { ChatAttachment, chooseChatAttachment, currentChatLocation, sendChatContent } from '../services/ChatContentService';
import { chatService } from '../services/ChatService';
import { ConversationSnapshot, readConversationSnapshot, extendConversationSnapshot } from '../services/ConversationSnapshotReader';
import { APP_ACCENT_KEY, accentColor } from '../theme/AccentColors';
import { SettingsGroup, SettingsDivider, SettingsFootnote, SettingsSwitchRow } from './SettingsPrimitives';
import { SettingsRow } from './SettingsRow';
import { ChatAttachmentMenu } from './ChatAttachmentMenu';
import { ChromeIconButton } from './ChromeIconButton';
import { curves } from '@kit.ArkUI';

function eventDate(value: Date): string {
  return value.getFullYear().toString() + '-' + (value.getMonth() + 1).toString().padStart(2, '0') + '-' +
    value.getDate().toString().padStart(2, '0') + ' ' + value.getHours().toString().padStart(2, '0') + ':' + value.getMinutes().toString().padStart(2, '0');
}

@Component
export struct ChatAttachmentSheet {
  @Prop chat: Conversation = EMPTY_CONVERSATION;
  @Prop connected: boolean = false;
  @Prop ownerActive: boolean = true;
  @Prop initialKind: string = 'menu';
  @Prop @Watch('initialKindChanged') request: number = 0;
  onClose: () => void = (): void => {};
  onSent: () => void = (): void => {};
  onBusyChanged: (busy: boolean) => void = (): void => {};
  paths: NavPathStack = new NavPathStack();
  @StorageProp(APP_ACCENT_KEY) accent: string = 'green';
  @State mode: string = 'menu';
  @State @Watch('busyChanged') busy: boolean = false;
  @State error: ResourceStr = '';
  @State title: string = '';
  @State description: string = '';
  @State caption: string = '';
  @State choices: string[] = ['', ''];
  @State multiple: boolean = true;
  @State start: string = eventDate(new Date(Date.now() + 1800000));
  @State end: string = '';
  @State hasEnd: boolean = false;
  @State guests: boolean = false;
  @State location: string = '';
  @State latitude: string = '';
  @State longitude: string = '';
  @State mapVisible: boolean = false;
  @State selectedContact: string = '';
  @State contacts: Conversation[] = [];
  @State contactsMore: boolean = false;
  @State contactQuery: string = '';
  @State fileName: string = '';
  @State fileUri: string = '';
  @State fileKind: string = '';
  private attachment: ChatAttachment | null = null;
  private alive: boolean = false;
  private epoch: number = 0;
  private operation: string = '';
  private map: webview.WebviewController = new webview.WebviewController();
  private snapshot: ConversationSnapshot = { items: [], nextCursor: '', revision: '', pages: 1 };
  aboutToAppear(): void { this.alive = true; this.changeMode(this.initialKind); }
  aboutToDisappear(): void { this.alive = false; this.epoch++; this.attachment = null; this.caption = ''; this.description = ''; this.onBusyChanged(false); }
  private initialKindChanged(): void { if (this.alive) { this.changeMode(this.initialKind); } }
  private busyChanged(): void { this.onBusyChanged(this.busy); }
  private valid(epoch: number): boolean { return this.alive && this.epoch === epoch; }
  private changeMode(mode: string): void {
    if (this.busy) { return; }
    this.showMode(mode); this.error = ''; this.operation = ''; this.title = ''; this.description = ''; this.caption = '';
    this.choices = ['', '']; this.multiple = true; this.start = eventDate(new Date(Date.now() + 1800000));
    this.end = ''; this.hasEnd = false; this.location = ''; this.latitude = ''; this.longitude = ''; this.mapVisible = false;
    this.selectedContact = ''; this.fileName = ''; this.fileUri = ''; this.fileKind = ''; this.attachment = null;
    if (mode === 'contact') { this.loadContacts(); }
    if (mode === 'photo' || mode === 'camera' || mode === 'document') { this.pick(mode); }
  }
  private showMode(mode: string): void {
    this.mode = mode;
    if (mode === 'menu') { this.paths.clear(); return; }
    const page: NavPathInfo = { name: mode };
    if (this.paths.size() > 0) { this.paths.replacePath(page); } else { this.paths.pushPath(page); }
  }
  private backToMenu(): void {
    if (this.busy) { return; }
    this.getUIContext().getFocusController().clearFocus(); this.paths.pop(); this.menuShown(true);
  }
  private menuShown(visible: boolean): void {
    if (visible && this.paths.size() === 0 && this.mode !== 'menu') {
      this.getUIContext().getFocusController().clearFocus(); this.mode = 'menu'; this.error = ''; this.attachment = null;
      this.caption = ''; this.operation = '';
    }
  }
  private modeTitle(): Resource {
    if (this.mode === 'poll') { return $r('app.string.chat_attach_poll'); }
    if (this.mode === 'event') { return $r('app.string.chat_attach_event'); }
    if (this.mode === 'location') { return $r('app.string.chat_attach_location'); }
    if (this.mode === 'contact') { return $r('app.string.chat_attach_contact'); }
    if (this.mode === 'document') { return $r('app.string.chat_attach_document'); }
    if (this.mode === 'camera') { return $r('app.string.chat_attach_camera'); }
    return $r('app.string.chat_attachment_title');
  }
  private async pick(kind: string): Promise<void> {
    if (this.busy) { return; }
    const context = this.getUIContext().getHostContext(); if (context === undefined) { return; }
    const epoch = ++this.epoch; this.busy = true; this.error = '';
    try {
      const picked = await chooseChatAttachment(context, kind);
      if (!this.valid(epoch)) { return; }
      if (picked === null) { this.showMode('menu'); return; }
      this.attachment = picked; this.fileName = picked.content.name; this.fileKind = picked.content.kind;
      this.fileUri = picked.content.kind === 'image' ? picked.uri : ''; this.showMode('preview'); this.operation = '';
    } catch (error) { if (this.valid(epoch)) { this.error = this.failure(error as Error); this.showMode('menu'); } }
    finally { if (this.valid(epoch)) { this.busy = false; } }
  }
  private async loadContacts(append: boolean = false): Promise<void> {
    if (this.busy) { return; } const epoch = ++this.epoch; this.busy = true; this.error = '';
    try {
      const snapshot = append ? await extendConversationSnapshot(chatService, this.contactQuery, 'all', this.snapshot) : await readConversationSnapshot(chatService, this.contactQuery, 'all', 1);
      if (!this.valid(epoch)) { return; }
      this.snapshot = snapshot; this.contacts = snapshot.items.filter((row: Conversation): boolean => row.kind !== 'group' && /^[1-9][0-9]{5,14}@s\.whatsapp\.net$/.test(row.id));
      this.contactsMore = snapshot.nextCursor.length > 0;
    } catch (error) { if (this.valid(epoch)) { this.error = this.failure(error as Error); } }
    finally { if (this.valid(epoch)) { this.busy = false; } }
  }
  private async locate(): Promise<void> {
    if (this.busy) { return; } const context = this.getUIContext().getHostContext(); if (context === undefined) { return; }
    const epoch = ++this.epoch; this.busy = true; this.error = '';
    try {
      const value = await currentChatLocation(context, (): boolean => this.valid(epoch));
      if (!this.valid(epoch)) { return; } this.latitude = value.latitude.toFixed(6); this.longitude = value.longitude.toFixed(6); this.mapVisible = true;
    } catch (error) { if (this.valid(epoch)) { this.error = this.failure(error as Error); } }
    finally { if (this.valid(epoch)) { this.busy = false; } }
  }
  private validLocation(): boolean {
    return this.latitude.trim().length > 0 && this.longitude.trim().length > 0 && Number.isFinite(Number(this.latitude)) &&
      Number.isFinite(Number(this.longitude)) && Math.abs(Number(this.latitude)) <= 90 && Math.abs(Number(this.longitude)) <= 180;
  }
  private mapUrl(): string {
    const lat = Number(this.latitude); const lon = Number(this.longitude);
    return 'https://www.openstreetmap.org/export/embed.html?bbox=' + encodeURIComponent([lon - 0.01, lat - 0.01, lon + 0.01, lat + 0.01].join(',')) +
      '&layer=mapnik&marker=' + encodeURIComponent(lat.toString() + ',' + lon.toString());
  }
  private allowed(): boolean {
    if (this.busy || !this.ownerActive) { return false; }
    if (this.mode === 'preview') { return this.attachment !== null; }
    if (this.mode === 'poll') { const options = this.choices.map((value: string): string => value.trim()).filter((value: string): boolean => value.length > 0);
      return this.title.trim().length > 0 && options.length >= 2 && new Set<string>(options).size === options.length; }
    if (this.mode === 'event') { const start = Date.parse(this.start.replace(' ', 'T')); const end = Date.parse(this.end.replace(' ', 'T'));
      return this.title.trim().length > 0 && Number.isFinite(start) && start > Date.now() && (!this.hasEnd || Number.isFinite(end) && end > start); }
    if (this.mode === 'location') { return this.validLocation(); }
    if (this.mode === 'contact') { return this.selectedContact.length > 0; }
    return false;
  }
  private failure(error: Error): Resource {
    if (error.message.indexOf('CAMERA_UNAVAILABLE') >= 0) { return $r('app.string.chat_camera_unavailable'); }
    if (error.message.indexOf('PERMISSION') >= 0) { return $r('app.string.chat_permission_denied'); }
    if (error.message.indexOf('SIZE') >= 0 || error.message.indexOf('LARGE') >= 0) { return $r('app.string.chat_attachment_size'); }
    return $r('app.string.chat_attachment_failed');
  }
  private async send(): Promise<void> {
    if (!this.allowed()) { return; }
    const content = new ChatContent(); content.kind = this.mode;
    let data = new ArrayBuffer(0);
    if (this.mode === 'preview' && this.attachment !== null) { content.kind = this.attachment.content.kind; content.mime = this.attachment.content.mime;
      content.name = this.attachment.content.name; content.size = this.attachment.data.byteLength; content.caption = this.caption; data = this.attachment.data; }
    else if (this.mode === 'poll') { content.name = this.title.trim(); content.options = this.choices.map((value: string): string => value.trim()).filter((value: string): boolean => value.length > 0); content.multiple = this.multiple; }
    else if (this.mode === 'event') { content.name = this.title.trim(); content.description = this.description; content.start = Date.parse(this.start.replace(' ', 'T'));
      content.end = this.hasEnd ? Date.parse(this.end.replace(' ', 'T')) : 0; content.location = this.location; }
    else if (this.mode === 'location') { content.name = this.title.trim(); content.latitude = Number(this.latitude); content.longitude = Number(this.longitude); }
    else if (this.mode === 'contact') { const person = this.contacts.find((row: Conversation): boolean => row.id === this.selectedContact); if (person === undefined) { return; }
      content.name = displayName(person); content.phone = person.id.split('@')[0]; }
    const epoch = ++this.epoch; const address = this.chat.id; this.busy = true; this.error = '';
    if (this.operation.length === 0) { this.operation = 'c-' + Date.now().toString() + '-' + Math.floor(Math.random() * 1000000000).toString(); }
    try { await sendChatContent(address, content, data, this.operation); if (this.valid(epoch)) { this.onSent(); this.onClose(); } }
    catch (error) { if (this.valid(epoch)) { this.error = this.failure(error as Error); } }
    finally { if (this.valid(epoch)) { this.busy = false; } }
  }
  @Builder private field(value: string, placeholder: Resource, id: string, changed: (value: string) => void) {
    TextInput({ text: value, placeholder: placeholder }).id(id).maxLength(255).fontSize($r('app.float.body_size'))
      .fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.settings_surface')).enabled(!this.busy)
      .onChange((text: string): void => { this.operation = ''; changed(text); })
  }
  @Builder private menu() {
    ChatAttachmentMenu({ busy: this.busy, onSelect: (kind: string): void => { this.changeMode(kind); } })
  }
  @Builder private form(kind: string) {
    if (kind === 'poll') {
      this.field(this.title, $r('app.string.chat_poll_question'), 'wharmony_poll_question', (value: string): void => { this.title = value; })
      ForEach(this.choices, (value: string, index: number) => {
        this.field(value, $r('app.string.chat_poll_option', index + 1), 'wharmony_poll_option_' + index.toString(), (text: string): void => {
          const next = this.choices.slice(); next[index] = text; this.choices = next;
        })
      }, (value: string, index: number): string => index.toString())
      if (this.choices.length < 12) { Button($r('app.string.chat_poll_add')).onClick((): void => { this.choices = this.choices.concat(['']); this.operation = ''; }) }
      SettingsGroup() { SettingsSwitchRow({ label: $r('app.string.chat_poll_multiple'), isOn: this.multiple, interactable: !this.busy,
        onToggle: (value: boolean): boolean => { this.multiple = value; this.operation = ''; return value; } }) }
    } else if (kind === 'event') {
      this.field(this.title, $r('app.string.chat_event_name'), 'wharmony_event_name', (value: string): void => { this.title = value; })
      TextArea({ text: this.description, placeholder: $r('app.string.chat_event_description') }).id('wharmony_event_description').maxLength(2048)
        .fontSize($r('app.float.body_size')).height($r('app.float.chat_event_description_height')).backgroundColor($r('app.color.settings_surface'))
        .enabled(!this.busy)
        .onChange((value: string): void => { this.description = value; this.operation = ''; })
      this.field(this.start, $r('app.string.chat_event_start'), 'wharmony_event_start', (value: string): void => { this.start = value; })
      SettingsGroup() { SettingsSwitchRow({ label: $r('app.string.chat_event_has_end'), isOn: this.hasEnd, interactable: !this.busy,
        onToggle: (value: boolean): boolean => { this.hasEnd = value; this.operation = ''; return value; } }) }
      if (this.hasEnd) { this.field(this.end, $r('app.string.chat_event_end'), 'wharmony_event_end', (value: string): void => { this.end = value; }) }
      this.field(this.location, $r('app.string.chat_event_location'), 'wharmony_event_location', (value: string): void => { this.location = value; })
      SettingsFootnote({ text: $r('app.string.chat_event_time_hint') })
    } else if (kind === 'location') {
      Button($r('app.string.chat_location_current')).id('wharmony_location_current').enabled(!this.busy).onClick((): void => { this.locate(); })
      this.field(this.title, $r('app.string.chat_location_name'), 'wharmony_location_name', (value: string): void => { this.title = value; })
      this.field(this.latitude, $r('app.string.chat_location_latitude'), 'wharmony_location_latitude', (value: string): void => { this.latitude = value; this.mapVisible = false; })
      this.field(this.longitude, $r('app.string.chat_location_longitude'), 'wharmony_location_longitude', (value: string): void => { this.longitude = value; this.mapVisible = false; })
      Button($r('app.string.chat_location_map')).enabled(this.validLocation() && !this.busy).onClick((): void => { this.mapVisible = true; })
      if (this.mapVisible && this.validLocation()) {
        Web({ src: this.mapUrl(), controller: this.map }).javaScriptAccess(false).domStorageAccess(false)
          .width('100%').height($r('app.float.chat_map_height')).id('wharmony_location_map')
      }
      SettingsFootnote({ text: $r('app.string.chat_location_scope') })
    } else if (kind === 'contact') {
      Search({ value: this.contactQuery, placeholder: this.getUIContext().getHostContext()?.resourceManager.getStringSync($r('app.string.chat_menu_search').id) })
        .id('wharmony_share_contact_search').onChange((value: string): void => { this.contactQuery = value; this.selectedContact = ''; })
        .onSubmit((): void => { this.loadContacts(); })
      SettingsGroup() {
        ForEach(this.contacts, (person: Conversation, index: number) => {
          if (index > 0) { SettingsDivider() }
          SettingsRow({ grouped: true, label: displayName(person), selected: this.selectedContact === person.id, showChevron: false, interactable: !this.busy,
            controlId: 'wharmony_attachment_contact_' + index.toString(),
            onAction: (): void => { this.selectedContact = person.id; this.operation = ''; } })
        }, (person: Conversation): string => person.id)
        if (this.contactsMore) { SettingsRow({ grouped: true, label: $r('app.string.chat_lists_load_more'), interactable: !this.busy,
          onAction: (): void => { this.loadContacts(true); } }) }
      }
      if (!this.busy && this.contacts.length === 0) { SettingsFootnote({ text: $r('app.string.chat_contact_empty') }) }
    } else if (kind === 'document') {
      SettingsGroup() {
        SettingsRow({ grouped: true, label: $r('app.string.chat_document_file'), onAction: (): void => { this.pick('document'); } })
        SettingsDivider()
        SettingsRow({ grouped: true, label: $r('app.string.chat_attach_photo'), onAction: (): void => { this.pick('photo'); } })
        SettingsDivider()
        SettingsRow({ grouped: true, label: $r('app.string.chat_document_camera'), onAction: (): void => { this.pick('camera'); } })
      }
    } else if (kind === 'preview') {
      if (this.fileUri.length > 0) { Image(this.fileUri).objectFit(ImageFit.Contain).width('100%').height($r('app.float.chat_media_preview_height')) }
      Text(this.fileName).fontSize($r('app.float.heading_size')).fontColor($r('app.color.text_primary')).maxLines(2)
      this.field(this.caption, $r('app.string.chat_attachment_caption'), 'wharmony_attachment_caption', (value: string): void => { this.caption = value; })
      SettingsFootnote({ text: $r('app.string.chat_attachment_preview_hint') })
    }
  }
  @Builder private titleBar() {
      Row({ space: $r('app.float.chat_item_gap') }) {
          ChromeIconButton({ icon: $r('sys.symbol.chevron_left'), label: $r('app.string.chat_attachment_back'),
            controlId: 'wharmony_attachment_back', ink: $r('app.color.text_primary'), fallback: $r('app.color.surface'),
            interactable: !this.busy, onAction: (): void => { this.backToMenu(); } })
            .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.6, y: 0.6 }))
              .animation({ curve: curves.responsiveSpringMotion(0.35, 0.8) }))
          Text(this.modeTitle()).id('wharmony_attachment_title').fontSize($r('app.float.chat_attachment_page_title'))
            .fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary')).layoutWeight(1).maxLines(1)
            .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ x: 20 }))
              .animation({ curve: curves.responsiveSpringMotion(0.35, 0.8) }))
        if (this.mode === 'preview' || this.mode === 'poll' || this.mode === 'event' || this.mode === 'location' || this.mode === 'contact') {
          ChromeIconButton({ icon: $r('sys.symbol.checkmark'), label: $r('app.string.send_message'),
            controlId: 'wharmony_attachment_send', emphasized: true, interactable: this.allowed(),
            onAction: (): void => { this.send(); } })
        }
        ChromeIconButton({ icon: $r('sys.symbol.xmark'), label: $r('app.string.cancel_action'),
          controlId: 'wharmony_attachment_close', ink: $r('app.color.text_primary'), fallback: $r('app.color.surface'),
          interactable: !this.busy, onAction: (): void => { this.onClose(); } })
      }.width('100%').height($r('app.float.chat_attachment_header_height'))
        .padding({ left: $r('app.float.chat_page_padding'), right: $r('app.float.chat_page_padding') })
        .backgroundColor(Color.Transparent).zIndex(10)
  }
  @Builder private page(kind: string) {
    Scroll() {
      Column({ space: $r('app.float.chat_item_gap') }) {
        if (this.busy) { LoadingProgress().id('wharmony_attachment_busy').width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
        if (this.error !== '') { SettingsFootnote({ text: this.error, error: true, controlId: 'wharmony_attachment_error' }) }
        if (kind === 'menu') { this.menu() } else {
          this.form(kind)
          SettingsFootnote({ text: this.connected ? $r('app.string.chat_attachment_size') : $r('app.string.chat_attachment_offline') })
        }
      }.width('100%').padding({ left: $r('app.float.chat_page_padding'), right: $r('app.float.chat_page_padding'),
        top: $r('app.float.chat_small_gap'), bottom: $r('app.float.chat_input_padding') })
    }.id('wharmony_attachment_mode_' + kind).width('100%').height('100%').scrollBar(BarState.Off)
      .padding({ top: kind === 'menu' ? 0 : $r('app.float.chat_attachment_header_height') })
  }
  @Builder private destination(name: string) {
    NavDestination() { this.page(name) }.hideTitleBar(true).backgroundColor(Color.Transparent)
      .onBackPressed((): boolean => { if (!this.busy) { this.backToMenu(); } return true; })
  }
  build() {
    Stack({ alignContent: Alignment.Top }) {
      Navigation(this.paths) { this.page('menu') }
        .mode(NavigationMode.Stack).hideTitleBar(true).hideBackButton(true).navDestination(this.destination)
        .onNavBarStateChange((visible: boolean): void => { this.menuShown(visible); })
        .width('100%').height('100%').backgroundColor(Color.Transparent)
      if (this.mode !== 'menu') { this.titleBar() }
    }.id('wharmony_attachment_sheet').width('100%').height('100%').backgroundColor(Color.Transparent)
  }
}
