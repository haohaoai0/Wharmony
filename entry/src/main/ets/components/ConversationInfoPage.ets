import { Conversation, EMPTY_CONVERSATION, displayName } from '../models/ChatModels';
import { ConversationDetails, EMPTY_CONVERSATION_DETAILS, readableBytes } from '../models/ConversationToolsModels';
import { BlockedContact } from '../models/AccountSettingsModels';
import { conversationToolsService } from '../services/ConversationToolsService';
import { accountSettingsService, settingsFailure } from '../services/AccountSettingsService';
import { chatSettingsService } from '../services/ChatSettingsService';
import { SettingsDestination } from './SettingsDestination';
import { SettingsRow } from './SettingsRow';
import { SettingsGroup, SettingsDivider, SettingsFootnote, SettingsValueRow, SettingsSwitchRow } from './SettingsPrimitives';
import { ConversationAvatar } from './ConversationAvatar';
import { APP_ACCENT_KEY, accentColor } from '../theme/AccentColors';
import { ChromeMetrics } from '../theme/WharmonyChrome';
import { settingsPagePadding } from '../theme/PresentationTheme';

@Component
export struct ConversationInfoPage {
  @Prop @Watch('sourceChanged') chat: Conversation = EMPTY_CONVERSATION;
  @Prop @Watch('connectionChanged') connected: boolean = false;
  @Prop preview: boolean = false;
  onOpen: (route: string) => void = (): void => {};
  onChanged: (chat: Conversation) => void = (): void => {};
  onCleared: () => void = (): void => {};
  onShare: () => void = (): void => {};
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State details: ConversationDetails = EMPTY_CONVERSATION_DETAILS;
  @State current: Conversation = EMPTY_CONVERSATION;
  @State loaded: boolean = false;
  @State busy: boolean = false;
  @State hasError: boolean = false;
  @State errorText: Resource = $r('app.string.settings_request_failed');
  @State editing: boolean = false;
  @State editedName: string = '';
  @State muteChoice: boolean = false;
  @State clearing: boolean = false;
  @State keepStarred: boolean = true;
  @State blockChoice: boolean = false;
  @State blocked: boolean = false;
  @State blockedKnown: boolean = false;
  @State result: ResourceStr = '';
  private alive: boolean = false;
  private visible: boolean = false;
  private generation: number = 0;
  private mutation: boolean = false;
  private scroller: Scroller = new Scroller();
  private metrics: ChromeMetrics = new ChromeMetrics();

  aboutToAppear(): void { this.alive = true; this.current = this.chat; this.metrics.load(this.getUIContext()); }
  aboutToDisappear(): void { this.alive = false; this.generation++; this.editedName = ''; }
  private sourceChanged(): void {
    if (this.current.id === this.chat.id) { this.current = this.chat; return; }
    this.generation++; this.current = this.chat; this.loaded = false; this.editing = false;
    this.busy = this.mutation; this.blockedKnown = false; this.result = ''; this.load();
  }
  private connectionChanged(): void { if (this.alive && this.visible && !this.busy) { this.load(); } }
  private valid(generation: number, address: string): boolean {
    return this.alive && this.visible && generation === this.generation && address === this.chat.id;
  }
  private async load(): Promise<void> {
    if (!this.alive || !this.visible || this.busy || this.mutation) { return; }
    if (this.preview || this.chat.id.length === 0) {
      this.hasError = true; this.errorText = $r('app.string.settings_account_required'); return;
    }
    const generation = ++this.generation;
    const address = this.chat.id;
    this.busy = true;
    try {
      const details = await conversationToolsService.details(address);
      if (!this.valid(generation, address)) { return; }
      this.details = details; this.current = details.chat; this.loaded = true; this.hasError = false;
      if (this.connected && this.current.kind !== 'group') {
        try {
          const blocked = await accountSettingsService.blocked();
          if (!this.valid(generation, address)) { return; }
          const aliases = this.current.aliases ?? '';
          this.blocked = blocked.some((contact: BlockedContact): boolean => contact.address === address || aliases.split(',').indexOf(contact.address) >= 0);
          this.blockedKnown = true;
        } catch (error) { if (this.valid(generation, address)) { this.blockedKnown = false; } }
      }
    } catch (error) {
      if (this.valid(generation, address)) { this.hasError = true; this.errorText = settingsFailure(error as Error); }
    } finally { if (this.valid(generation, address)) { this.busy = false; } }
  }
  private editAllowed(): boolean {
    return this.loaded && this.connected && this.current.kind !== 'group' && /^[1-9][0-9]{5,14}$/.test(this.details.phone);
  }
  private finishMutation(generation: number, address: string): void {
    this.mutation = false;
    if (!this.alive) { return; }
    this.busy = false;
    // A native mutation may finish while another destination covers this page.
    // Read the committed result on return instead of publishing an old response.
    if (this.visible && (generation !== this.generation || address !== this.chat.id)) { this.load(); }
  }
  private edit(): void {
    if (this.editing) { this.saveName(); return; }
    if (!this.editAllowed() || this.busy) { return; }
    this.editedName = displayName(this.current); this.editing = true; this.result = '';
  }
  private async saveName(): Promise<void> {
    if (!this.editAllowed() || this.busy || this.editedName.trim().length === 0) { return; }
    const generation = ++this.generation;
    const address = this.chat.id;
    this.busy = true; this.mutation = true; this.result = '';
    try {
      const chat = await conversationToolsService.rename(address, this.editedName.trim());
      if (!this.valid(generation, address)) { return; }
      this.current = chat; this.editing = false; this.hasError = false;
      this.result = $r('app.string.settings_server_saved'); this.onChanged(chat);
    } catch (error) {
      if (this.valid(generation, address)) { this.hasError = true; this.errorText = settingsFailure(error as Error); }
    } finally { this.finishMutation(generation, address); }
  }
  private async changeMute(duration: number): Promise<void> {
    if (!this.loaded || !this.connected || this.busy) { return; }
    const generation = ++this.generation;
    const address = this.chat.id;
    this.busy = true; this.mutation = true; this.result = '';
    try {
      const until = duration === 0 ? 0 : duration < 0 ? 253402300799000 : Date.now() + duration;
      await conversationToolsService.mute(address, until);
      const details = await conversationToolsService.details(address);
      if (!this.valid(generation, address)) { return; }
      this.details = details; this.muteChoice = false; this.hasError = false;
      this.result = $r('app.string.settings_server_saved');
    } catch (error) {
      if (this.valid(generation, address)) { this.hasError = true; this.errorText = settingsFailure(error as Error); }
    } finally { this.finishMutation(generation, address); }
  }
  private async changeFavorite(): Promise<void> {
    if (!this.loaded || this.busy) { return; }
    const generation = ++this.generation;
    const address = this.chat.id;
    this.busy = true; this.mutation = true;
    try {
      await conversationToolsService.favorite(address, !this.details.favorite);
      const details = await conversationToolsService.details(address);
      if (!this.valid(generation, address)) { return; }
      this.details = details; this.hasError = false;
    } catch (error) {
      if (this.valid(generation, address)) { this.hasError = true; this.errorText = settingsFailure(error as Error); }
    } finally { this.finishMutation(generation, address); }
  }
  private async exportChat(): Promise<void> {
    if (!this.loaded || this.busy) { return; }
    const context = this.getUIContext().getHostContext();
    if (context === undefined) { return; }
    const generation = ++this.generation;
    const address = this.chat.id;
    this.busy = true; this.mutation = true; this.result = '';
    try {
      const saved = await chatSettingsService.export(context, address, (): boolean => this.valid(generation, address));
      if (!this.valid(generation, address)) { return; }
      this.result = saved ? $r('app.string.chat_history_exported') : $r('app.string.chat_history_cancelled');
      this.hasError = false;
    } catch (error) {
      if (this.valid(generation, address)) { this.hasError = true; this.errorText = $r('app.string.chat_history_export_failed'); }
    } finally { this.finishMutation(generation, address); }
  }
  private async clearChat(): Promise<void> {
    if (!this.loaded || !this.clearing || this.busy) { return; }
    const generation = ++this.generation;
    const address = this.chat.id;
    this.busy = true; this.mutation = true; this.result = '';
    try {
      await conversationToolsService.clear(address, this.keepStarred);
      const details = await conversationToolsService.details(address);
      if (!this.valid(generation, address)) { return; }
      this.details = details; this.current = details.chat; this.clearing = false; this.hasError = false;
      this.result = $r('app.string.conversation_cleared'); this.onChanged(details.chat); this.onCleared();
    } catch (error) {
      if (this.valid(generation, address)) {
        this.hasError = true;
        this.errorText = (error as Error).message.indexOf('PENDING') >= 0 ? $r('app.string.conversation_clear_pending') : settingsFailure(error as Error);
      }
    } finally { this.finishMutation(generation, address); }
  }
  private async changeBlock(): Promise<void> {
    if (!this.loaded || !this.connected || this.busy || !this.blockedKnown) { return; }
    const generation = ++this.generation;
    const address = this.chat.id;
    this.busy = true; this.mutation = true; this.result = '';
    try {
      const blocked = await accountSettingsService.block(address, !this.blocked);
      if (!this.valid(generation, address)) { return; }
      const aliases = this.current.aliases ?? '';
      this.blocked = blocked.some((contact: BlockedContact): boolean => contact.address === address || aliases.split(',').indexOf(contact.address) >= 0);
      this.blockChoice = false; this.hasError = false; this.result = $r('app.string.settings_server_saved');
    } catch (error) {
      if (this.valid(generation, address)) { this.hasError = true; this.errorText = settingsFailure(error as Error); }
    } finally { this.finishMutation(generation, address); }
  }
  private rowEnabled(): boolean { return this.loaded && !this.busy && !this.editing; }

  @Builder private actionTile(label: Resource, symbol: Resource, route: string) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: $r('app.float.settings_caption_gap') }) {
        SymbolGlyph(symbol).fontSize($r('app.float.chat_icon_size')).fontColor([accentColor(this.accentTheme)])
        Text(label).fontSize($r('app.float.settings_caption_size')).fontColor($r('app.color.text_primary'))
      }.width('100%').padding($r('app.float.settings_row_inset'))
    }.id('wharmony_info_' + route).layoutWeight(1).padding(0).backgroundColor($r('app.color.settings_surface'))
      .borderRadius($r('app.float.settings_group_radius')).enabled(this.rowEnabled())
      .onClick((): void => { this.onOpen(route); })
  }
  @Builder private routeRow(label: Resource, route: string, value: ResourceStr = '') {
    SettingsRow({ grouped: true, label: label, value: value, controlId: 'wharmony_info_' + route,
      interactable: this.rowEnabled(), onAction: (): void => { this.onOpen(route); } })
  }
  @Builder private editor() {
    SettingsGroup({ title: $r('app.string.conversation_edit_name'), footer: $r('app.string.conversation_edit_scope') }) {
      TextInput({ text: this.editedName, placeholder: $r('app.string.conversation_edit_name') })
        .id('wharmony_contact_edit_name').maxLength(100).fontSize($r('app.float.settings_row_text_size'))
        .fontColor($r('app.color.text_primary')).backgroundColor(Color.Transparent)
        .height($r('app.float.settings_field_height')).enabled(!this.busy)
        .onChange((value: string): void => { this.editedName = value; })
      SettingsDivider()
      SettingsValueRow({ label: $r('app.string.conversation_phone'), value: this.details.phone.length > 0 ? '+' + this.details.phone : $r('app.string.conversation_phone_private') })
    }
    Button($r('app.string.conversation_save_contact')).id('wharmony_contact_edit_save').width('100%')
      .height($r('app.float.chat_action_height')).backgroundColor(accentColor(this.accentTheme)).fontColor($r('app.color.text_on_accent'))
      .enabled(!this.busy && this.editAllowed() && this.editedName.trim().length > 0).onClick((): void => { this.saveName(); })
    Button($r('app.string.cancel_action')).fontColor(accentColor(this.accentTheme)).backgroundColor(Color.Transparent)
      .enabled(!this.busy).onClick((): void => { this.editing = false; this.editedName = ''; })
  }
  @Builder private confirmations() {
    if (this.muteChoice) {
      SettingsGroup({ title: $r('app.string.conversation_mute_title'), footer: $r('app.string.conversation_mute_scope') }) {
        SettingsRow({ grouped: true, label: $r('app.string.conversation_mute_8h'), showChevron: false, interactable: !this.busy && this.connected, onAction: (): void => { this.changeMute(8 * 60 * 60 * 1000); } })
        SettingsDivider()
        SettingsRow({ grouped: true, label: $r('app.string.conversation_mute_week'), showChevron: false, interactable: !this.busy && this.connected, onAction: (): void => { this.changeMute(7 * 24 * 60 * 60 * 1000); } })
        SettingsDivider()
        SettingsRow({ grouped: true, label: $r('app.string.conversation_mute_forever'), showChevron: false, interactable: !this.busy && this.connected, onAction: (): void => { this.changeMute(-1); } })
        SettingsDivider()
        SettingsRow({ grouped: true, label: $r('app.string.conversation_unmute'), showChevron: false, interactable: !this.busy && this.connected, onAction: (): void => { this.changeMute(0); } })
        SettingsDivider()
        SettingsRow({ grouped: true, label: $r('app.string.cancel_action'), showChevron: false, interactable: !this.busy, onAction: (): void => { this.muteChoice = false; } })
      }
    }
    if (this.clearing) {
      SettingsGroup({ title: $r('app.string.conversation_clear_local'), footer: $r('app.string.conversation_clear_scope') }) {
        SettingsSwitchRow({ label: $r('app.string.conversation_keep_starred'), isOn: this.keepStarred, interactable: !this.busy,
          controlId: 'wharmony_clear_keep_starred', onToggle: (value: boolean): boolean => { this.keepStarred = value; return value; } })
        Button($r('app.string.conversation_confirm_clear')).id('wharmony_clear_confirm').fontColor($r('app.color.text_error'))
          .backgroundColor(Color.Transparent).enabled(!this.busy).onClick((): void => { this.clearChat(); })
        Button($r('app.string.cancel_action')).fontColor(accentColor(this.accentTheme)).backgroundColor(Color.Transparent)
          .enabled(!this.busy).onClick((): void => { this.clearing = false; })
      }
    }
    if (this.blockChoice) {
      SettingsGroup({ title: this.blocked ? $r('app.string.settings_unblock_contact') : $r('app.string.settings_block_contact'), footer: $r('app.string.conversation_block_scope') }) {
        Button(this.blocked ? $r('app.string.settings_unblock_contact') : $r('app.string.settings_block_contact'))
          .id('wharmony_contact_block_confirm').fontColor($r('app.color.text_error')).backgroundColor(Color.Transparent)
          .enabled(!this.busy && this.connected).onClick((): void => { this.changeBlock(); })
        Button($r('app.string.cancel_action')).fontColor(accentColor(this.accentTheme)).backgroundColor(Color.Transparent)
          .enabled(!this.busy).onClick((): void => { this.blockChoice = false; })
      }
    }
  }
  @Builder private information() {
    Column({ space: $r('app.float.settings_caption_gap') }) {
      ConversationAvatar({ title: displayName(this.current), group: this.current.kind === 'group', chatId: this.current.id,
        connected: this.connected, loadRemote: true, avatarSize: $r('app.float.conversation_info_avatar') })
      Text(displayName(this.current)).id('wharmony_contact_info_name').fontSize($r('app.float.settings_hero_title_size'))
        .fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).textAlign(TextAlign.Center).width('100%')
      if (this.loaded) {
        Text(this.details.phone.length > 0 ? '+' + this.details.phone : this.current.kind === 'group' ? $r('app.string.group_chats') : $r('app.string.conversation_phone_private'))
          .id('wharmony_contact_info_phone').fontSize($r('app.float.settings_caption_size')).fontColor($r('app.color.text_secondary'))
          .copyOption(CopyOptions.LocalDevice)
      }
    }.width('100%').padding($r('app.float.settings_hero_inset'))
    Row({ space: $r('app.float.chat_item_gap') }) {
      this.actionTile($r('app.string.conversation_voice_call'), $r('sys.symbol.phone'), 'callVoice')
      this.actionTile($r('app.string.conversation_video_call'), $r('sys.symbol.video'), 'callVideo')
      this.actionTile($r('app.string.chat_menu_search'), $r('sys.symbol.magnifyingglass'), 'search')
    }.width('100%')
    SettingsGroup() {
      this.routeRow($r('app.string.chat_menu_media_links_docs'), 'media', this.loaded ? (this.details.media + this.details.links + this.details.documents).toString() : '')
      SettingsDivider()
      this.routeRow($r('app.string.conversation_storage'), 'storage', this.loaded ? readableBytes(this.details.bytes) : '')
      SettingsDivider()
      this.routeRow($r('app.string.starred_messages'), 'starred', this.loaded ? this.details.starred.toString() : '')
    }
    SettingsGroup() {
      SettingsRow({ grouped: true, label: $r('app.string.settings_notifications'), value: this.loaded ? (this.details.mutedUntil > Date.now() ? $r('app.string.conversation_muted') : $r('app.string.conversation_unmuted')) : '',
        controlId: 'wharmony_info_notifications', interactable: this.rowEnabled() && this.connected,
        onAction: (): void => { this.muteChoice = !this.muteChoice; this.clearing = false; this.blockChoice = false; } })
      SettingsDivider()
      this.routeRow($r('app.string.chat_themes_title'), 'theme')
      SettingsDivider()
      this.routeRow($r('app.string.conversation_save_photos'), 'savePhotos')
    }
    SettingsGroup() {
      this.routeRow($r('app.string.chat_menu_disappearing'), 'disappearing')
      SettingsDivider()
      this.routeRow($r('app.string.conversation_lock'), 'lock')
      SettingsDivider()
      this.routeRow($r('app.string.conversation_advanced_privacy'), 'advancedPrivacy')
      SettingsDivider()
      this.routeRow($r('app.string.conversation_encryption'), 'encryption')
    }
    SettingsGroup() { this.routeRow($r('app.string.conversation_contact_details'), 'contact') }
    this.confirmations()
    SettingsGroup() {
      SettingsRow({ grouped: true, accent: true, label: $r('app.string.conversation_share_contact'), controlId: 'wharmony_info_share',
        interactable: this.rowEnabled() && this.details.phone.length > 0, onAction: (): void => { this.onShare(); } })
      SettingsDivider()
      SettingsRow({ grouped: true, accent: true, label: this.details.favorite ? $r('app.string.conversation_remove_favorite') : $r('app.string.conversation_add_favorite'),
        controlId: 'wharmony_info_favorite', interactable: this.rowEnabled(), onAction: (): void => { this.changeFavorite(); } })
      SettingsDivider()
      this.routeRow($r('app.string.conversation_add_list'), 'lists')
      SettingsDivider()
      SettingsRow({ grouped: true, accent: true, label: $r('app.string.chat_history_export'), controlId: 'wharmony_info_export',
        interactable: this.rowEnabled(), onAction: (): void => { this.exportChat(); } })
      SettingsDivider()
      SettingsRow({ grouped: true, label: $r('app.string.conversation_clear_local'), controlId: 'wharmony_info_clear',
        interactable: this.rowEnabled(), onAction: (): void => { this.clearing = !this.clearing; this.muteChoice = false; this.blockChoice = false; } })
    }
    if (this.current.kind !== 'group') {
      SettingsGroup() {
        SettingsRow({ grouped: true, label: this.blocked ? $r('app.string.settings_unblock_contact') : $r('app.string.settings_block_contact'),
          controlId: 'wharmony_info_block', interactable: this.rowEnabled() && this.connected && this.blockedKnown,
          onAction: (): void => { this.blockChoice = !this.blockChoice; this.clearing = false; this.muteChoice = false; } })
        SettingsDivider()
        this.routeRow($r('app.string.conversation_report'), 'report')
      }
    }
    if (!this.connected) { SettingsFootnote({ text: $r('app.string.settings_account_offline') }) }
  }
  build() {
    SettingsDestination({ title: $r('app.string.chat_menu_contact_info'), scroller: this.scroller, wallpaper: true,
      actionId: this.editAllowed() ? 'wharmony_contact_info_edit' : '', actionIcon: this.editing ? $r('sys.symbol.checkmark') : $r('sys.symbol.square_and_pencil'),
      actionLabel: this.editing ? $r('app.string.conversation_save_contact') : $r('app.string.conversation_edit_contact'),
      actionEnabled: !this.busy, onAction: (): void => { this.edit(); },
      onVisible: (): void => { this.visible = true; this.busy = this.mutation; this.load(); },
      onInvisible: (): void => { this.visible = false; this.generation++; this.busy = this.mutation; },
      onBack: (): boolean => {
        if (this.busy) { return true; }
        if (this.editing) { this.editing = false; this.editedName = ''; return true; }
        if (this.clearing || this.blockChoice || this.muteChoice) { this.clearing = false; this.blockChoice = false; this.muteChoice = false; return true; }
        return false;
      } }) {
      Scroll(this.scroller) {
        Column({ space: $r('app.float.settings_group_gap') }) {
          if (this.busy) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
          if (this.hasError) {
            SettingsFootnote({ text: this.errorText, error: true, controlId: 'wharmony_contact_info_error' })
            Button($r('app.string.settings_refresh')).backgroundColor(Color.Transparent).fontColor(accentColor(this.accentTheme))
              .enabled(!this.busy).onClick((): void => { this.load(); })
          }
          if (this.result !== '') { SettingsFootnote({ text: this.result, controlId: 'wharmony_contact_info_result' }) }
          if (this.editing) { this.editor() } else { this.information() }
        }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
          .padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
      }.id('wharmony_contact_info_page').width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
    }
  }
}
