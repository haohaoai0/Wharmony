import { APP_ACCENT_KEY, accentColor, accentTint } from '../theme/AccentColors';
import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { SymbolGlyphModifier } from '@kit.ArkUI';
import { BottomBuilderShowType, DividerShowType, HdsNavigation, HdsNavigationTitleBarOptions,
  HdsNavigationTitleMode, HdsNavDestination, HdsNavDestinationTitleMode, HdsSideBar,
  HdsTabs, HdsTabsController } from '@kit.UIDesignKit';
import { ChatThread } from './ChatThread';
import { ConversationInfoPage } from './ConversationInfoPage';
import { ConversationBrowserPage } from './ConversationBrowserPage';
import { ConversationPrivacyPage } from './ConversationPrivacyPage';
import { ChatMediaViewer } from './ChatMediaViewer';
import { ConversationAvatar } from './ConversationAvatar';
import { ChatMessage, Conversation, EMPTY_CONVERSATION, displayName, messagePlaceholder, shortTime } from '../models/ChatModels';
import { readChatContent } from '../models/ChatContentModels';
import { chatService } from '../services/ChatService';
import { ConversationSnapshot, readConversationSnapshot, extendConversationSnapshot } from '../services/ConversationSnapshotReader';
import { waEngineService } from '../services/WaEngineService';
import { SnapshotDataSource } from '../utils/SnapshotDataSource';
import { ControlMaterialCache, OverlayMaterialCache, materialSurfaceColor, cardSurfaceBlur } from '../theme/SystemMaterial';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { ChromeMetrics,
  chromeTitleStyle, chromeSystemBarStyle, rootFloatingStyle, rootTabStyle, surfaceLight } from '../theme/WharmonyChrome';
import { FloatingActionButton } from './FloatingActionButton';
import { UpdatesPage, CommunityPage, CallsPage } from './LiveHomeSections';
import { ChannelIntroSheet } from './UpdateSheets';
import { ContactsPage } from './ContactsPage';
import { AccountPages } from './AccountPages';
import { ChatThemesPage } from './ChatThemesPage';
import { ChatPalettePage } from './ChatPalettePage';
import { BuiltinWallpapersPage } from './BuiltinWallpapersPage';
import { MaterialSettingsPage } from './MaterialSettingsPage';
import { ChatFilterChip } from './ChatFilterChip';
import { AppThemePage } from './AppThemePage';
import { ClientPreferencesPage } from './ClientPreferencesPage';
import { PrivacySettingsPage } from './PrivacySettingsPage';
import { AccountDirectoryPage } from './AccountDirectoryPage';
import { AccountProfilePage } from './AccountProfilePage';
import { notificationSettingsService } from '../services/NotificationSettingsService';
import { StatusPrivacyPage } from './StatusPrivacyPage';
import { CallSettingsPage } from './CallSettingsPage';
import { AccountControlPage } from './AccountControlPage';
import { ChatHistoryPage } from './ChatHistoryPage';
import { ChatListsPage } from './ChatListsPage';
import { StorageSettingsPage } from './StorageSettingsPage';
import { ChatList, chatSettingsService } from '../services/ChatSettingsService';
import { NotificationSettingsPage } from './NotificationSettingsPage';
import { REDUCE_MOTION_KEY } from '../services/ClientSettingsStore';
import { INTERFACE_HABIT_KEY } from '../services/InterfaceStyleStore';
import { InterfaceHabitPage } from './InterfaceHabitPage';
import { IosSettingsHome } from './IosSettingsHome';
import { chatAvatarStore } from '../services/ChatAvatarStore';
import { conversationToolsService } from '../services/ConversationToolsService';
import { mediaPlayback } from '../services/InlineMediaService';
import { applicationPageBackground } from './ApplicationPageBackground';
import { LocalAccountsPage } from './LocalAccountsPage';
import { HomeItem, HomeEditorRoute, HomeActionResult, emptyHomeItem } from '../models/HomeFeedModels';
import { callService, callFailure } from '../services/CallService';
import { HomeDetailPage } from './HomeDetailPage';
import { HomeManagePage } from './HomeManagePage';
import { HomeEditorPage } from './HomeEditorPage';
import { ChannelFindPage } from './ChannelFindPage';

@Component
export struct ChatShell {
  @StorageProp(INTERFACE_HABIT_KEY) @Watch('habitChanged') interfaceHabit: string = 'android';
  @StorageProp(REDUCE_MOTION_KEY) reduceMotion: boolean = false;
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp('wharmony.dark_appearance') darkAppearance: boolean = false;
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @Prop connected: boolean = false;
  @Prop @Watch('onLinkedChanged') linked: boolean = true;
  onLink: () => void = (): void => {};
  onAccountAction: (action: string, id: string) => void = (): void => {};
  @Prop engineIssue: string = '';
  @Prop preview: boolean = false;
  onPreviewAppearance: (mode: string) => void = (): void => {};
  @StorageProp('windowWidthVp') @Watch('onWindowChanged') windowWidth: number = 0;
  @StorageProp('windowHeightVp') @Watch('onWindowChanged') windowHeight: number = 0;
  @State shortWindow: boolean = false;
  @State wide: boolean = false;
  @State embeddedSidebar: boolean = false;
  @StorageProp('avoidAreaRectHeight') @Watch('onWindowChanged') topInset: number = 0;
  @StorageProp('navigationRectHeight') @Watch('onWindowChanged') bottomInset: number = 0;
  @State sidebarVisible: boolean = false;
  @State searchVisible: boolean = false;
  @State selectedTab: number = 0;
  @State menuVisible: boolean = false;
  @State updatesQuery: string = '';
  @State channelsVisible: boolean = false;
  @State pendingChannelCreate: boolean = false;
  @State channelTermsAccepted: boolean = false;
  @State marking: boolean = false;
  @State contentWidth: number = 0;
  @State contentHeight: number = 0;
  @State query: string = '';
  @State filter: string = 'all';
  @State customLists: ChatList[] = [];
  @State editingList: string = '';
  @State revision: string = '';
  @State selected: Conversation = EMPTY_CONVERSATION;
  @State appearanceChatId: string = '';
  @State selectedPrivacyCategory: string = '';
  @State detailActive: boolean = false;
  @State count: number = 0;
  @State loading: boolean = true;
  @State error: boolean = false;
  @State more: boolean = false;
  @State newPhone: string = '';
  @State opening: boolean = false;
  @State invalidPhone: boolean = false;
  @State reconnecting: boolean = false;
  @State itemGap: number = 8;
  @State iosSettingsQuery: string = '';
  @State iosProfileName: string = '';
  @State iosContactsVisible: boolean = false;
  @State iosNavBarVisible: boolean = true;
  @State iosForCall: boolean = false;
  @State chatMenuVisible: boolean = false;
  @State browserCategory: string = 'search';
  @State conversationPage: string = 'disappearing';
  @State threadReset: number = 0;
  @State threadAttachmentOpen: boolean = false;
  @State jumpMessage: number = 0;
  @State sharedContact: string = '';
  @State mediaMessage: ChatMessage | null = null;
  private paths: NavPathStack = new NavPathStack();
  private sidebarPaths: NavPathStack = new NavPathStack();
  private scroller: Scroller = new Scroller();
  private threadScroller: Scroller = new Scroller();
  private updatesScroller: Scroller = new Scroller();
  private communityScroller: Scroller = new Scroller();
  private callsScroller: Scroller = new Scroller();
  private selfScroller: Scroller = new Scroller();
  private numberScroller: Scroller = new Scroller();
  private tabs: HdsTabsController = new HdsTabsController();
  private searchMaterial: ControlMaterialCache = new ControlMaterialCache();
  private updatesSearchMaterial: ControlMaterialCache = new ControlMaterialCache();
  private listActionMaterial: ControlMaterialCache = new ControlMaterialCache();
  private menuMaterial: OverlayMaterialCache = new OverlayMaterialCache();
  private channelMaterial: OverlayMaterialCache = new OverlayMaterialCache();
  private rootToolsBuilder: CustomBuilder = (): void => { this.headerTools(); };
  private data: SnapshotDataSource<Conversation> = new SnapshotDataSource<Conversation>(
    (row: Conversation): string => row.id);
  private alive: boolean = false;
  private foreground: boolean = true;
  private foregroundObserver: number = -1;
  private timer: number = -1;
  private searchTimer: number = -1;
  private request: number = 0;
  private busy: boolean = false;
  private cursor: string = '';
  private loadedPages: number = 1;
  private metrics: ChromeMetrics = new ChromeMetrics();

  aboutToAppear(): void {
    this.metrics.load(this.getUIContext());
    chatAvatarStore.clear();
    try {
      const manager = this.getUIContext().getHostContext()?.resourceManager;
      if (manager !== undefined) { this.itemGap = this.getUIContext().px2vp(manager.getNumber($r('app.float.chat_item_gap').id)); }
    } catch (error) { this.itemGap = 8; }
    this.alive = true;
    this.onWindowChanged();
    if (this.preview) { this.loading = false; return; }
    this.foreground = waEngineService.isForeground();
    this.foregroundObserver = waEngineService.observeForeground((foreground: boolean): void => {
      this.foreground = foreground;
      notificationSettingsService.setActiveChat(foreground && this.detailActive ? this.selected.id : '');
      if (foreground) { this.tick(); }
    });
    this.onLinkedChanged();
  }
  private onLinkedChanged(): void {
    if (!this.alive || this.preview) { return; }
    if (!this.linked) {
      clearInterval(this.timer); this.timer = -1;
      this.request++; this.data.replace([]); this.count = 0; this.loading = false;
      this.selected = EMPTY_CONVERSATION; this.detailActive = false;
      this.paths.clear(false); notificationSettingsService.setActiveChat('');
      return;
    }
    this.reload();
    if (this.timer < 0) { this.timer = setInterval((): void => { this.tick(); }, 1200); }
  }
  aboutToDisappear(): void {
    this.alive = false;
    this.request++;
    notificationSettingsService.setActiveChat('');
    clearInterval(this.timer);
    this.timer = -1;
    if (this.searchTimer >= 0) { clearTimeout(this.searchTimer); }
    waEngineService.removeForegroundObserver(this.foregroundObserver);
    this.foregroundObserver = -1;
    this.tabs.unbindScroller(this.scroller);
    this.tabs.unbindScroller(this.updatesScroller);
    this.tabs.unbindScroller(this.communityScroller);
    this.tabs.unbindScroller(this.callsScroller);
    this.tabs.unbindScroller(this.selfScroller);
  }
  private onWindowChanged(): void {
    // Retain a readable row between the full header and the floating action area.
    // This is a content-fit constraint derived from resources, not a new width breakpoint.
    const minimumHeight = this.topInset + this.bottomInset + this.metrics.titleHeight +
      this.metrics.chatToolsHeight + this.metrics.contentGap + this.metrics.rootBarHeight +
      this.metrics.rootBarGap + this.metrics.listBottomGap + this.metrics.chatRowHeight;
    this.shortWindow = this.windowHeight > 0 && this.windowHeight < minimumHeight;
    this.wide = this.windowWidth >= 840;
    const embedded = this.windowWidth >= 1200;
    if (embedded !== this.embeddedSidebar) { this.sidebarVisible = embedded && this.interfaceHabit !== 'ios'; }
    this.embeddedSidebar = embedded && this.interfaceHabit !== 'ios';
    if (!this.wide && this.paths.getAllPathName().indexOf('Welcome') >= 0) { this.paths.clear(false); }
    if (this.wide && this.selectedTab === 0 && this.paths.size() === 0) { this.paths.pushPathByName('Welcome', '', false); }
  }
  private habitChanged(): void {
    this.menuVisible = false; this.searchVisible = false;
    this.query = ''; this.updatesQuery = ''; this.iosSettingsQuery = ''; this.filter = 'all';
    this.detailActive = false; notificationSettingsService.setActiveChat('');
    this.paths.clear(false);
    if (this.interfaceHabit !== 'ios' && this.selectedTab > 3) { this.selectedTab = 0; }
    this.onWindowChanged();
    this.reload();
  }
  private async tick(): Promise<void> {
    if (this.preview || !this.linked || !this.alive || !this.foreground || this.busy) { return; }
    try {
      const revision = await chatService.revision();
      if (revision !== this.revision) {
        const lists = await chatSettingsService.lists();
        if (!this.alive) { return; }
        this.customLists = lists.filter((row: ChatList): boolean => row.id !== '1');
        if (this.filter.startsWith('list:') && !lists.some((row: ChatList): boolean => 'list:' + row.id === this.filter)) {
          this.selectFilter('all'); return;
        }
      }
      if (this.alive && this.foreground && (revision !== this.revision || this.error)) {
        await this.load(false);
      }
    } catch (error) { if (this.alive) { this.error = true; this.loading = false; } }
  }
  private reload(): void {
    this.request++;
    this.cursor = '';
    this.loadedPages = 1;
    this.more = false;
    this.data.replace([]);
    this.count = 0;
    this.loading = true;
    if (this.preview || !this.linked) { this.loading = false; return; }
    this.load(false);
  }
  private async load(append: boolean): Promise<void> {
    if (this.preview || !this.linked) { return; }
    const request = this.request;
    const query = this.query;
    const filter = this.filter;
    if (this.busy) { return; }
    this.busy = true;
    try {
      const previous: ConversationSnapshot = { items: this.data.values(), nextCursor: this.cursor,
        revision: this.revision, pages: this.loadedPages };
      const snapshot = append ? await extendConversationSnapshot(chatService, query, filter, previous) :
        await readConversationSnapshot(chatService, query, filter, this.loadedPages);
      const lists = await chatSettingsService.lists();
      if (!this.alive || this.request !== request) { return; }
      this.customLists = lists.filter((row: ChatList): boolean => row.id !== '1');
      const rows = snapshot.items;
      this.data.replace(rows);
      this.count = rows.length;
      this.cursor = snapshot.nextCursor;
      this.more = this.cursor.length > 0;
      this.loadedPages = snapshot.pages;
      this.revision = snapshot.revision;
      const selected = rows.find((row: Conversation): boolean => row.id === this.selected.id ||
        (row.aliases !== undefined && row.aliases.split(',').indexOf(this.selected.id) >= 0));
      if (selected !== undefined && (selected.title !== this.selected.title || selected.id !== this.selected.id)) {
        this.selected = selected;
        if (this.detailActive) { notificationSettingsService.setActiveChat(selected.id); }
      }
      this.error = false;
    } catch (error) { if (this.alive && this.request === request) { this.error = true; } }
    finally {
      this.busy = false;
      if (this.alive) {
        this.loading = false;
        if (this.request !== request) { this.load(false); }
      }
    }
  }
  private selectFilter(filter: string): void {
    this.filter = filter;
    if (!this.embeddedSidebar) { this.sidebarVisible = false; }
    this.reload();
  }
  private open(chat: Conversation): void {
    if (this.preview) { return; }
    if (this.paths.size() > 1) { this.paths.clear(false); }
    this.selected = chat;
    this.appearanceChatId = '';
    this.chatMenuVisible = false;
    notificationSettingsService.setActiveChat(chat.id);
    this.detailActive = true;
    if (this.paths.size() === 0) { this.paths.pushPathByName('Chat', chat.id); }
    else { this.paths.replacePathByName('Chat', chat.id); }
  }
  private beginHome(action: string, target: string = ''): void {
    if (!this.preview && !this.linked) { this.onLink(); return; }
    if (action === 'channel_create' && !this.channelTermsAccepted) {
      this.pendingChannelCreate = true;
      this.channelsVisible = true;
      return;
    }
    const route: HomeEditorRoute = { action: action, target: target };
    this.paths.pushPathByName(action === 'community_manage' ? 'HomeManage' : 'HomeEditor', route);
  }
  private openHome(item: HomeItem): void {
    if (item.kind === 'call') { this.chooseCall(item.parent, item.title); }
    else { this.paths.pushPathByName('HomeDetail', item); }
  }
  private chooseCall(peer: string, title: string): void {
    if (this.preview) { return; }
    if (!this.linked) { this.onLink(); return; }
    this.getUIContext().showAlertDialog({ title: title.length > 0 ? title : peer.split('@')[0], message: $r('app.string.call_choose_type'),
      primaryButton: { value: $r('app.string.call_audio'), action: (): void => { this.placeCall(peer, false); } },
      secondaryButton: { value: $r('app.string.call_video'), action: (): void => { this.placeCall(peer, true); } } });
  }
  private async placeCall(peer: string, video: boolean): Promise<void> {
    this.iosContactsVisible = false;
    try { await callService.place(peer, video); }
    catch (error) { if (this.alive) { this.notice(callFailure((error as Error).message)); } }
  }
  private async openHomeChat(address: string): Promise<void> {
    if (this.preview) { return; }
    try { const chat = await chatService.openAddress(address); if (this.alive) { this.open(chat); } }
    catch (error) { if (this.alive) { this.notice($r('app.string.home_request_failed')); } }
  }
  private async openCreatedGroup(address: string): Promise<void> {
    if (!this.linked || this.preview || address.length === 0 || this.opening) { return; }
    const index = this.paths.size() - 1;
    const editor = this.paths.getParamByIndex(index) as HomeEditorRoute;
    this.opening = true;
    try {
      const chat = await chatService.openAddress(address);
      if (this.alive && this.linked && this.paths.size() === index + 1 && (this.paths.getParamByIndex(index) as HomeEditorRoute) === editor) {
        this.open(chat);
      }
    } catch (error) {
      if (this.alive && this.paths.size() === index + 1 && (this.paths.getParamByIndex(index) as HomeEditorRoute) === editor) {
        this.notice($r('app.string.group_open_failed'));
      }
    } finally {
      this.opening = false;
    }
  }
  private homeSaved(result: HomeActionResult, route: HomeEditorRoute): void {
    if (route.action === 'group_create') { this.openCreatedGroup(result.resourceId); return; }
    this.paths.pop();
    if (result.state === 'needs_configuration') {
      this.notice($r('app.string.home_partial_created'));
      const item = emptyHomeItem(); item.id = result.resourceId; item.kind = 'community'; this.openHome(item); return;
    }
    if (route.action === 'community_create') { this.changeTab(2); }
    if (route.action === 'status_post' || route.action === 'channel_create') { this.changeTab(1); }
    if (route.action === 'channel_create') {
      const item = emptyHomeItem(); item.id = result.resourceId; item.kind = 'channel'; this.openHome(item);
    }
  }
  private async openStarredMessage(message: ChatMessage): Promise<void> {
    if (this.preview || !this.linked) { return; }
    try {
      const details = await conversationToolsService.details(message.chatId);
      if (!this.alive) { return; }
      this.jumpMessage = message.rowId; this.open(details.chat);
    } catch (error) { if (this.alive) { this.notice($r('app.string.chat_operation_failed')); } }
  }
  private newChat(): void {
    this.menuVisible = false;
    if (!this.preview && !this.linked) { this.onLink(); return; }
    if (this.interfaceHabit === 'ios') { this.iosForCall = false; this.iosContactsVisible = true; }
    else { this.paths.pushPathByName('Contacts', ''); }
  }
  private addNumber(): void {
    this.newPhone = '';
    this.invalidPhone = false;
    this.paths.pushPathByName('NewNumber', '');
  }
  private async createChat(): Promise<void> {
    if (this.preview) { this.notice($r('app.string.ui_preview_caption')); return; }
    if (this.opening) { return; }
    this.opening = true;
    this.invalidPhone = false;
    try {
      const chat = await chatService.open(this.newPhone);
      if (!this.alive) { return; }
      this.open(chat);
      this.newPhone = '';
      this.reload();
    } catch (error) { this.invalidPhone = true; }
    finally { this.opening = false; }
  }
  private account(): void {
    this.menuVisible = false;
    if (!this.embeddedSidebar) { this.sidebarVisible = false; }
    if (this.interfaceHabit === 'ios') { this.changeTab(4); }
    else { this.paths.pushPathByName('Settings', ''); }
  }
  private openChatThemes(chatId: string): void {
    this.appearanceChatId = chatId;
    AppStorage.setOrCreate('chatWallpaperApplyGlobally', true);
    this.paths.pushPathByName('ChatThemes', '');
  }
  private openGlobalChatThemes(): void { this.openChatThemes(''); }
  private async reconnect(): Promise<void> {
    if (this.preview) { this.notice($r('app.string.ui_preview_caption')); return; }
    if (this.reconnecting) { return; }
    this.reconnecting = true;
    try { await waEngineService.connect(); this.error = false; }
    catch (error) { this.error = true; }
    finally { this.reconnecting = false; }
  }

  private notice(message: Resource): void {
    try { this.getUIContext().getPromptAction().showToast({ message: message, duration: 3500 }); }
    catch (error) { /* The page may be disappearing; never print private state. */ }
  }
  private async external(url: string): Promise<void> {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await context.startAbility({ action: 'ohos.want.action.viewData', uri: url });
    } catch (error) { this.notice($r('app.string.external_link_failed')); }
  }
  private changeTab(index: number): void {
    if (index === this.selectedTab && this.paths.size() === 0) { return; }
    this.selectedTab = index;
    this.menuVisible = false;
    this.searchVisible = false;
    this.detailActive = false;
    this.chatMenuVisible = false;
    notificationSettingsService.setActiveChat('');
    if (this.interfaceHabit === 'ios') { this.paths.clear(false); }
    if (this.wide) {
      this.paths.clear(false);
      if (index === 0) {
        if (this.selected.id.length > 0) { this.paths.pushPathByName('Chat', this.selected.id, false); }
        else { this.paths.pushPathByName('Welcome', '', false); }
      }
    }
  }
  private primaryAction(): void {
    if (this.interfaceHabit === 'ios') {
      if (this.selectedTab === 0) { this.newChat(); }
      else if (this.selectedTab === 1) { this.beginHome('status_post'); }
      else if (this.selectedTab === 3) { this.iosForCall = true; this.iosContactsVisible = true; }
      else if (this.selectedTab === 4) { this.paths.pushPathByName('Profile', ''); }
      else { this.notice($r('app.string.community_unavailable')); }
      return;
    }
    if (this.selectedTab === 0) {
      if (this.shortWindow) { this.newChat(); }
      else { this.notice($r('app.string.camera_unavailable')); }
    }
    else if (this.selectedTab === 1) { this.searchVisible = !this.searchVisible; }
    else if (this.selectedTab === 3) { this.paths.pushPathByName('CallContacts', ''); }
    else { this.notice($r('app.string.community_unavailable')); }
  }
  private primaryIcon(): Resource {
    if (this.interfaceHabit === 'ios') {
      if (this.selectedTab === 1) { return $r('sys.symbol.square_and_pencil'); }
      if (this.selectedTab === 3) { return $r('sys.symbol.phone_badge_plus'); }
      if (this.selectedTab === 4) { return $r('sys.symbol.square_and_pencil'); }
      return $r('sys.symbol.message_badge_plus');
    }
    return this.selectedTab === 0 ? this.shortWindow ? $r('sys.symbol.message_badge_plus') : $r('sys.symbol.camera') :
      $r('sys.symbol.magnifyingglass');
  }
  private primaryLabel(): Resource {
    if (this.interfaceHabit === 'ios') {
      if (this.selectedTab === 1) { return $r('app.string.compose_status'); }
      if (this.selectedTab === 3) { return $r('app.string.new_call'); }
      if (this.selectedTab === 4) { return $r('app.string.open_my_profile'); }
      if (this.selectedTab === 0) { return $r('app.string.new_conversation'); }
      return $r('app.string.community_unavailable');
    }
    return this.selectedTab === 0 ? this.shortWindow ? $r('app.string.select_contacts') : $r('app.string.camera_action') :
      $r('app.string.search_action');
  }
  private rootTitleLabel(): Resource {
    if (this.interfaceHabit === 'ios' && this.selectedTab === 0) { return $r('app.string.chats_title'); }
    if (this.selectedTab === 1) { return $r('app.string.updates_title'); }
    if (this.selectedTab === 2) { return $r('app.string.communities_title'); }
    if (this.selectedTab === 3) { return $r('app.string.calls_title'); }
    if (this.selectedTab === 4) { return $r('app.string.ios_self_title'); }
    return $r('app.string.brand_name');
  }
  private toolsHeight(): number {
    if (this.interfaceHabit === 'ios') { return this.searchVisible ? this.metrics.searchToolsHeight : 0; }
    if (this.selectedTab === 0) {
      return this.shortWindow ? this.searchVisible ? this.metrics.searchToolsHeight : this.metrics.filterToolsHeight : this.metrics.chatToolsHeight;
    }
    return this.selectedTab === 1 && this.searchVisible ? this.metrics.searchToolsHeight : 0;
  }
  private contentTop(): number { return this.topInset + this.metrics.titleHeight + this.toolsHeight() + this.metrics.contentGap; }
  private contentBottom(): number {
    return this.bottomInset + this.metrics.rootBarHeight + this.metrics.rootBarGap + this.metrics.listBottomGap;
  }
  private bindTabs(): void {
    if (this.interfaceHabit === 'ios') {
      this.tabs.bindScroller(0, this.updatesScroller);
      this.tabs.bindScroller(1, this.callsScroller);
      this.tabs.bindScroller(2, this.communityScroller);
      this.tabs.bindScroller(3, this.scroller);
      this.tabs.bindScroller(4, this.selfScroller);
      return;
    }
    this.tabs.bindScroller(0, this.scroller);
    this.tabs.bindScroller(1, this.updatesScroller);
    this.tabs.bindScroller(2, this.communityScroller);
    this.tabs.bindScroller(3, this.callsScroller);
  }
  private iosTabPosition(id: number): number {
    if (id === 1) { return 0; }
    if (id === 3) { return 1; }
    if (id === 2) { return 2; }
    if (id === 4) { return 4; }
    return 3;
  }
  private iosTabId(position: number): number {
    if (position === 0) { return 1; }
    if (position === 1) { return 3; }
    if (position === 2) { return 2; }
    if (position === 4) { return 4; }
    return 0;
  }
  private queryChanged(value: string): void {
    this.query = value;
    if (this.searchTimer >= 0) { clearTimeout(this.searchTimer); }
    this.searchTimer = setTimeout((): void => { this.reload(); }, 200);
  }
  private async markAllRead(): Promise<void> {
    if (this.preview) { this.notice($r('app.string.ui_preview_caption')); return; }
    if (this.marking) { return; }
    this.marking = true;
    try {
      let cursor = '';
      do {
        const page = await chatService.conversations('', 'unread', cursor);
        for (const chat of page.items) { await chatService.readLocally(chat.id); }
        cursor = page.nextCursor;
      } while (cursor.length > 0 && this.alive);
      if (this.alive) { this.reload(); this.notice($r('app.string.all_read_done')); }
    } catch (error) { if (this.alive) { this.notice($r('app.string.chat_operation_failed')); } }
    finally { this.marking = false; }
  }
  private rootTitleOptions(): HdsNavigationTitleBarOptions {
    const options: HdsNavigationTitleBarOptions = {
      avoidLayoutSafeArea: true, style: chromeTitleStyle(true, this.materialRevision, true), content: {
        title: { mainTitle: this.rootTitleLabel(), mainTitleId: 'wharmony_root_title',
          subTitle: this.preview ? $r('app.string.ui_preview_label') : undefined },
        subIcon: this.wide ? { content: { icon: $r('sys.symbol.open_sidebar'), label: $r('app.string.open_sidebar'),
          action: (): void => { this.sidebarVisible = !this.sidebarVisible; } } } : undefined,
        menu: { maxCount: 2, value: [
          { content: { icon: this.primaryIcon(), label: this.primaryLabel(),
            componentId: 'wharmony_root_primary', action: (): void => { this.primaryAction(); } } },
          { content: { icon: $r('sys.symbol.more'), label: $r('app.string.more_actions'),
            componentId: 'wharmony_root_more', action: (): void => { this.menuVisible = !this.menuVisible; } } }
        ] },
        bottomBuilder: { builder: this.rootToolsBuilder, height: this.toolsHeight(), showType: BottomBuilderShowType.DIRECTLY_SHOW },
        divider: { showType: DividerShowType.OFF }
      }
    };
    if (deviceInfo.apiAvailable('26.0.0')) {
      if (options.content?.bottomBuilder !== undefined) {
        options.content.bottomBuilder.builderContent = { builder: this.rootToolsBuilder, updated: false };
      }
    }
    return options;
  }
  private rootScroller(): Scroller {
    if (this.selectedTab === 1) { return this.updatesScroller; }
    if (this.selectedTab === 2) { return this.communityScroller; }
    if (this.selectedTab === 3) { return this.callsScroller; }
    if (this.selectedTab === 4) { return this.selfScroller; }
    return this.scroller;
  }

  @Builder
  private filterChip(label: Resource, value: string) {
    ChatFilterChip({ label: label, value: value, selected: this.filter === (value === 'favorites' ? 'list:1' : value), onSelect: (): void => {
        this.selectFilter(value === 'favorites' ? 'list:1' : value);
      } })
  }
  @Builder
  private headerTools() {
    if (this.interfaceHabit === 'ios') {
      Column() {
        if (this.searchVisible) {
          Search({ value: this.selectedTab === 4 ? this.iosSettingsQuery : this.selectedTab === 1 ? this.updatesQuery : this.query,
            placeholder: this.selectedTab === 4 ? $r('app.string.search_settings') : this.selectedTab === 1 ?
              $r('app.string.search_channels') : $r('app.string.search_chats') })
            .id('wharmony_ios_search').height($r('app.float.ios_search_height')).width('100%')
            .backgroundColor(materialSurfaceColor($r('app.color.ios_control_surface')))
            .fontColor($r('app.color.ios_ink')).borderRadius($r('app.float.chat_composer_radius'))
            .onChange((value: string): void => { this.iosSearchChanged(value); })
        }
      }.width('100%').padding({ left: $r('app.float.ios_group_margin'), right: $r('app.float.ios_group_margin'),
        top: $r('app.float.chat_small_gap'), bottom: $r('app.float.chat_small_gap') })
    } else if (this.selectedTab === 0) {
      Column({ space: $r('app.float.content_gap') }) {
        if (!this.shortWindow || this.searchVisible) {
          Row({ space: $r('app.float.chat_small_gap') }) {
            Search({ value: this.query, placeholder: $r('app.string.search_chats') })
              .id('wharmony_chat_search').height($r('app.float.chat_action_height')).layoutWeight(1)
              .fontColor($r('app.color.text_primary')).backgroundColor(materialSurfaceColor($r('app.color.input_background')))
              .attributeModifier(this.searchMaterial.control(this.materialRevision)).borderRadius($r('app.float.card_radius')).visualEffect(surfaceLight())
              .onChange((value: string): void => { this.queryChanged(value); })
            if (this.shortWindow) {
              Button({ type: ButtonType.Circle }) {
                SymbolGlyph($r('sys.symbol.xmark')).fontSize($r('app.float.chat_icon_size')).fontColor([$r('app.color.text_secondary')])
              }.id('wharmony_compact_search_close').width($r('app.float.chrome_control_size')).height($r('app.float.chrome_control_size'))
                .backgroundColor(Color.Transparent).accessibilityText($r('app.string.cancel_action'))
                .onClick((): void => { this.searchVisible = false; this.queryChanged(''); })
            }
          }.width('100%')
        }
        if (!this.shortWindow || !this.searchVisible) {
        Scroll() {
          Row({ space: $r('app.float.chat_item_gap') }) {
            if (this.shortWindow) {
              Button({ type: ButtonType.Circle }) {
                SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize($r('app.float.chat_icon_size')).fontColor([accentColor(this.accentTheme)])
              }.id('wharmony_compact_search').width($r('app.float.chrome_filter_height')).height($r('app.float.chrome_filter_height'))
                .backgroundColor(materialSurfaceColor($r('app.color.input_background'))).accessibilityText($r('app.string.search_chats'))
                .onClick((): void => { this.searchVisible = true; })
            }
            this.filterChip($r('app.string.all_chats'), 'all')
            this.filterChip($r('app.string.unread_chats'), 'unread')
            this.filterChip($r('app.string.favorite_chats'), 'favorites')
            this.filterChip($r('app.string.group_chats'), 'group')
            ForEach(this.customLists, (list: ChatList) => {
              ChatFilterChip({ label: list.name, value: 'list:' + list.id, selected: this.filter === 'list:' + list.id,
                onSelect: (): void => { this.selectFilter('list:' + list.id); } })
            }, (list: ChatList): string => list.id)
            Button({ type: ButtonType.Circle }) {
              SymbolGlyph($r('sys.symbol.plus')).fontSize($r('app.float.body_size')).fontColor([$r('app.color.text_secondary')])
            }.width($r('app.float.chrome_filter_height')).height($r('app.float.chrome_filter_height'))
              .backgroundColor(materialSurfaceColor($r('app.color.input_background'))).attributeModifier(this.listActionMaterial.control(this.materialRevision))
              .accessibilityText($r('app.string.create_chat_list'))
              .id('wharmony_manage_lists').onClick((): void => { this.paths.pushPathByName('ChatLists', ''); })
          }
        }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
        }
      }.width('100%').padding({ left: $r('app.float.chrome_page_margin'), right: $r('app.float.chrome_page_margin'),
        top: $r('app.float.chat_small_gap'), bottom: this.shortWindow ? $r('app.float.chat_small_gap') : $r('app.float.chat_item_gap') })
    } else if (this.selectedTab === 1 && this.searchVisible) {
      Search({ value: this.updatesQuery, placeholder: $r('app.string.search_channels') })
        .id('wharmony_channel_search').height($r('app.float.chat_action_height'))
        .backgroundColor(materialSurfaceColor($r('app.color.input_background'))).attributeModifier(this.updatesSearchMaterial.control(this.materialRevision))
        .margin({ left: $r('app.float.chrome_page_margin'), right: $r('app.float.chrome_page_margin') })
        .onChange((value: string): void => { this.updatesQuery = value; })
    }
  }
  @Builder
  private rootMenu() {
    Menu() {
      if (this.interfaceHabit === 'ios' && (this.selectedTab === 0 || this.selectedTab === 1)) {
        MenuItem({ content: this.selectedTab === 0 ? $r('app.string.search_chats') : $r('app.string.search_channels') }).id('wharmony_ios_search_action')
          .onClick((): void => { this.menuVisible = false; this.searchVisible = !this.searchVisible; })
      }
      if (this.selectedTab === 0) {
        MenuItem({ content: $r('app.string.new_group') }).id('wharmony_new_group_menu')
          .onClick((): void => { this.menuVisible = false; this.beginHome('group_create'); })
        MenuItem({ content: $r('app.string.new_broadcast') }).onClick((): void => { this.notice($r('app.string.broadcast_unavailable')); })
        MenuItem({ content: $r('app.string.linked_devices') }).onClick((): void => { this.paths.pushPathByName('LinkedDevices', ''); })
        MenuItem({ content: $r('app.string.starred_messages') }).id('wharmony_global_starred').onClick((): void => { this.paths.pushPathByName('StarredMessages', ''); })
        MenuItem({ content: $r('app.string.mark_all_read') }).enabled(!this.preview && !this.marking).onClick((): void => { this.markAllRead(); })
      } else if (this.selectedTab === 1) {
        MenuItem({ content: $r('app.string.create_channel') }).onClick((): void => { this.menuVisible = false; this.beginHome('channel_create'); })
        MenuItem({ content: $r('app.string.status_privacy') }).id('wharmony_menu_status_privacy').onClick((): void => { this.menuVisible = false; this.paths.pushPathByName('StatusPrivacy', ''); })
        MenuItem({ content: $r('app.string.starred_messages') }).onClick((): void => { this.paths.pushPathByName('StarredMessages', ''); })
      } else if (this.selectedTab === 2) {
        MenuItem({ content: $r('app.string.new_community') }).onClick((): void => { this.notice($r('app.string.community_unavailable')); })
      } else {
        MenuItem({ content: $r('app.string.create_call_link') }).onClick((): void => { this.notice($r('app.string.calls_unavailable')); })
        MenuItem({ content: $r('app.string.call_settings') }).id('wharmony_menu_call_settings').onClick((): void => { this.menuVisible = false; this.paths.pushPathByName('CallSettings', ''); })
      }
      MenuItem({ content: $r('app.string.settings_title') }).id('wharmony_menu_settings').onClick((): void => { this.account(); })
      if (this.preview) {
        MenuItem({ content: $r('app.string.ui_preview_light') }).id('wharmony_preview_light')
          .onClick((): void => { this.menuVisible = false; this.onPreviewAppearance('light'); })
        MenuItem({ content: $r('app.string.ui_preview_dark') }).id('wharmony_preview_dark')
          .onClick((): void => { this.menuVisible = false; this.onPreviewAppearance('dark'); })
        MenuItem({ content: $r('app.string.ui_preview_system') }).id('wharmony_preview_system')
          .onClick((): void => { this.menuVisible = false; this.onPreviewAppearance('system'); })
      }
    }
  }

  @Builder
  private sidebarButton(label: Resource, symbol: Resource, filter: string) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Row({ space: $r('app.float.chat_item_gap') }) {
        SymbolGlyph(symbol).fontSize($r('app.float.chat_icon_size'))
          .fontColor([this.filter === filter ? accentColor(this.accentTheme) : $r('app.color.text_secondary')])
        Text(label).fontSize($r('app.float.body_size')).fontWeight(FontWeight.Medium)
      }.width('100%').padding($r('app.float.chat_row_padding'))
    }
    .width('100%')
    .fontColor(this.filter === filter ? accentColor(this.accentTheme) : $r('app.color.text_primary'))
    .backgroundColor(this.filter === filter ? accentTint(this.accentTheme) : Color.Transparent)
    .borderRadius($r('app.float.chat_bubble_radius'))
    .onClick((): void => { this.selectFilter(filter); })
  }
  @Builder
  private sidebar() {
    HdsNavigation(this.sidebarPaths) {
      Column({ space: $r('app.float.chat_item_gap') }) {
        Blank().height(this.topInset + 56)
        Row({ space: $r('app.float.chat_item_gap') }) {
          Image($r('app.media.wharmony_mark'))
            .width($r('app.float.chat_avatar_size')).height($r('app.float.chat_avatar_size'))
          Column({ space: $r('app.float.chat_small_gap') }) {
            Text($r('app.string.brand_name')).fontSize($r('app.float.heading_size')).fontWeight(FontWeight.Bold)
            Text(this.connected ? $r('app.string.chat_connected') : $r('app.string.chat_offline'))
              .fontSize($r('app.float.chat_meta_size')).fontColor($r('app.color.text_secondary'))
          }.alignItems(HorizontalAlign.Start)
        }.width('100%').padding({ bottom: $r('app.float.chat_item_gap') })
        this.sidebarButton($r('app.string.all_chats'), $r('sys.symbol.message'), 'all')
        this.sidebarButton($r('app.string.unread_chats'), $r('sys.symbol.envelope'), 'unread')
        this.sidebarButton($r('app.string.group_chats'), $r('sys.symbol.person_2'), 'group')
        Blank().layoutWeight(1)
        Button($r('app.string.account_and_about'))
          .id('wharmony_account_settings')
          .width('100%').height($r('app.float.chat_action_height'))
          .fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.input_background'))
          .onClick((): void => { this.account(); })
        Text($r('app.string.chat_development_badge'))
          .fontSize($r('app.float.chat_meta_size')).fontColor($r('app.color.text_secondary'))
      }
      .width('100%').height('100%').alignItems(HorizontalAlign.Start)
      .padding({ left: $r('app.float.chat_page_padding'), right: $r('app.float.chat_page_padding'),
        bottom: this.bottomInset + this.metrics.contentGap })
    }
    .titleMode(HdsNavigationTitleMode.MINI).hideBackButton(true)
    .titleBar({ avoidLayoutSafeArea: true, style: chromeTitleStyle(false, this.materialRevision, true), content: {
      title: { mainTitle: $r('app.string.brand_name') }, subIcon: { content: {
        icon: $r('sys.symbol.close_sidebar'), action: (): void => { this.sidebarVisible = false; }
      } }
    } })
    .width('100%').height('100%').backgroundColor(Color.Transparent)
    .systemBarStyle(chromeSystemBarStyle(this.darkAppearance), chromeSystemBarStyle(this.darkAppearance))
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.BOTTOM])
  }
  @Builder
  private conversationRow(chat: Conversation, index: number) {
    Row({ space: $r('app.float.chat_row_gap') }) {
      ConversationAvatar({ title: displayName(chat), group: chat.kind === 'group', chatId: chat.id,
        connected: this.connected, loadRemote: true })
      Column({ space: $r('app.float.chat_small_gap') }) {
        Row({ space: $r('app.float.chat_item_gap') }) {
          Text(displayName(chat)).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .fontSize($r('app.float.chat_title_size')).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          Text(shortTime(chat.activity)).fontSize($r('app.float.chat_meta_size'))
            .fontColor(chat.unread > 0 ? accentColor(this.accentTheme) : $r('app.color.text_secondary'))
        }.width('100%')
        Row({ space: $r('app.float.chat_item_gap') }) {
          if (chat.draft.length > 0) {
            Text($r('app.string.draft_prefix', chat.draft)).layoutWeight(1)
              .fontSize($r('app.float.body_size')).fontColor(accentColor(this.accentTheme))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          } else {
            Text(chat.previewKind === 'text' ? chat.preview : chat.previewKind.length > 0 ?
              messagePlaceholder(chat.previewKind) : $r('app.string.conversation_no_messages'))
              .layoutWeight(1).fontSize($r('app.float.body_size')).fontColor($r('app.color.text_secondary'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          if (chat.unread > 0) {
            Text(chat.unread > 99 ? $r('app.string.unread_many') : chat.unread.toString())
              .fontSize($r('app.float.chat_meta_size')).fontColor($r('app.color.text_on_accent'))
              .padding({ left: $r('app.float.chat_small_gap'), right: $r('app.float.chat_small_gap') })
              .constraintSize({ minWidth: $r('app.float.chat_badge_size') })
              .height($r('app.float.chat_badge_size')).textAlign(TextAlign.Center)
              .backgroundColor(accentColor(this.accentTheme)).borderRadius($r('app.float.chat_badge_size'))
          }
        }.width('100%')
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }
    .id(`wharmony_conversation_row_${index}`)
    .width('100%').padding($r('app.float.chat_row_padding'))
    .constraintSize({ minHeight: $r('app.float.chat_row_min_height') })
    .backgroundColor(this.wide && this.selected.id === chat.id ? accentTint(this.accentTheme) : Color.Transparent)
    .backgroundBlurStyle(cardSurfaceBlur(this.materialRevision), { colorMode: this.darkAppearance ? ThemeColorMode.DARK : ThemeColorMode.LIGHT })
    .borderRadius($r('app.float.card_radius')).clip(true)
    .onClick((): void => { this.open(chat); })
  }
  @Builder
  private conversations() {
    List({ scroller: this.scroller, space: this.itemGap }) {
      // List rejects combined content offsets larger than a short viewport.
      // Real scrollable spacers retain header/tab clearance at those sizes.
      ListItem() { Column() {} }.height(this.interfaceHabit === 'ios' ? this.iosContentTop() : this.contentTop()).accessibilityLevel('no')
      ListItem() {
        Column({ space: $r('app.float.chat_item_gap') }) {
          if (this.preview) {
            Text($r('app.string.ui_preview_caption')).id('wharmony_ui_preview')
              .fontSize($r('app.float.chat_meta_size')).fontColor($r('app.color.text_secondary'))
          } else if (!this.connected) {
            Text(!this.linked ? $r('app.string.onboarding_account_later_caption') : $r('app.string.chat_offline'))
              .id('wharmony_chat_connection').fontSize($r('app.float.chat_meta_size'))
              .fontColor(this.connected ? accentColor(this.accentTheme) : $r('app.color.text_secondary'))
          }
          if (!this.preview && !this.connected) {
            Button(!this.linked ? $r('app.string.onboarding_account_link') : this.reconnecting ? $r('app.string.chat_reconnecting') : $r('app.string.chat_reconnect'))
              .fontColor(accentColor(this.accentTheme)).backgroundColor(accentTint(this.accentTheme))
              .enabled(!this.reconnecting).onClick((): void => { if (!this.linked) { this.onLink(); } else { this.reconnect(); } })
          }
          if (this.engineIssue.length > 0) {
            Text($r('app.string.chat_sync_issue')).id('wharmony_chat_sync_issue')
              .fontSize($r('app.float.chat_meta_size')).fontColor($r('app.color.text_error'))
          }
          if (this.loading) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
          if (this.error) {
            Button($r('app.string.chat_load_failed')).fontColor($r('app.color.text_error'))
              .backgroundColor(Color.Transparent).onClick((): void => { this.reload(); })
          }
        }.width('100%')
      }
      LazyForEach(this.data, (chat: Conversation, index: number) => {
        ListItem() {
          this.conversationRow(chat, index)
        }
      }, (chat: Conversation): string => chat.id)
      if (this.count === 0 && !this.loading && !this.error) {
        ListItem() {
          Column({ space: $r('app.float.chat_row_gap') }) {
            SymbolGlyph($r('sys.symbol.message')).fontSize($r('app.float.chat_empty_icon_size'))
              .fontColor([accentColor(this.accentTheme)])
            Text(this.query.length > 0 || this.filter !== 'all' ? $r('app.string.no_matching_chats') : $r('app.string.chats_empty_title'))
              .fontSize($r('app.float.heading_size')).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary')).textAlign(TextAlign.Center)
            Text($r('app.string.chats_empty_description')).fontSize($r('app.float.body_size'))
              .fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
            Button($r('app.string.new_conversation')).id('wharmony_empty_new_chat')
              .fontColor($r('app.color.text_on_accent')).backgroundColor(accentColor(this.accentTheme))
              .onClick((): void => { this.newChat(); })
          }.width('100%').padding($r('app.float.chat_empty_padding'))
        }
      }
      if (this.more) {
        ListItem() {
          Button($r('app.string.load_more_chats')).width('100%')
            .backgroundColor(Color.Transparent).fontColor(accentColor(this.accentTheme))
            .onClick((): void => { this.load(true); })
        }
      }
      if (this.count > 0 && !this.error) {
        ListItem() {
          Row({ space: $r('app.float.chat_small_gap') }) {
            SymbolGlyph($r('sys.symbol.lock')).fontSize($r('app.float.chat_meta_size')).fontColor([$r('app.color.text_secondary')])
            Text($r('app.string.private_chats_footer')).fontSize($r('app.float.chat_meta_size')).fontColor($r('app.color.text_secondary'))
          }.width('100%').justifyContent(FlexAlign.Center).padding($r('app.float.card_gap'))
        }
      }
      ListItem() { Column() {} }.height(this.contentBottom()).accessibilityLevel('no')
    }
    .id('wharmony_conversation_list').width('100%').height('100%')
    .padding({ left: $r('app.float.chat_page_padding'), right: $r('app.float.chat_page_padding') })
    .maintainVisibleContentPosition(true).scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true }).clipContent(ContentClipMode.SAFE_AREA).clip(false)
  }

  @Builder
  private chatTitle() {
    Row({ space: $r('app.float.chat_small_gap') }) {
      ConversationAvatar({ title: displayName(this.selected), group: this.selected.kind === 'group',
        chatId: this.selected.id, connected: this.connected, loadRemote: true })
        .id('wharmony_chat_title_avatar')
        .onClick((): void => { this.openConversationTool('info'); })
      Column({ space: $r('app.float.chrome_label_gap') }) {
        Text(displayName(this.selected)).id('wharmony_chat_title_name')
          .fontSize($r('app.float.chat_title_size')).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        Text($r('app.string.chat_title_info_hint')).fontSize($r('app.float.chat_meta_size'))
          .fontColor($r('app.color.text_secondary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.id('wharmony_chat_title').width('100%').height($r('app.float.chat_action_height'))
      .padding({ left: $r('app.float.chat_title_leading_vp'), right: $r('app.float.chat_title_trailing_vp') })
      .alignItems(VerticalAlign.Center)
      .accessibilityText(displayName(this.selected))
  }

  private openConversationTool(route: string): void {
    this.chatMenuVisible = false;
    if (route === 'info' || route === 'contact') { this.paths.pushPathByName('ConversationInfo', this.selected.id); }
    else if (['search', 'media', 'links', 'documents', 'starred'].indexOf(route) >= 0) {
      this.browserCategory = route; this.paths.pushPathByName('ConversationBrowser', this.selected.id);
    } else if (route === 'theme') { this.openChatThemes(this.selected.id); }
    else if (route === 'storage') { this.paths.pushPathByName('StorageSettings', ''); }
    else if (route === 'lists') { this.paths.pushPathByName('ChatLists', ''); }
    else if (route === 'callVoice' || route === 'callVideo') { this.notice($r('app.string.calls_unavailable')); }
    else { this.conversationPage = route; this.paths.pushPathByName('ConversationPrivacy', this.selected.id); }
  }
  private viewMedia(message: ChatMessage): void { mediaPlayback.stopAll(); this.mediaMessage = message; this.paths.pushPathByName('MediaViewer', ''); }
  private openMessageContent(message: ChatMessage): void {
    const content = readChatContent(message.content);
    if (message.kind === 'location') {
      this.external('https://www.openstreetmap.org/?mlat=' + encodeURIComponent(content.latitude.toString()) + '&mlon=' + encodeURIComponent(content.longitude.toString()) + '#map=16/' + content.latitude.toString() + '/' + content.longitude.toString());
    } else if (message.kind === 'contact' && /^[1-9][0-9]{5,14}$/.test(content.phone)) {
      this.newPhone = content.phone; this.paths.pushPathByName('NewNumber', '');
    } else if (message.kind === 'poll' || message.kind === 'event') {
      this.browserCategory = 'search'; this.paths.pushPathByName('ConversationBrowser', this.selected.id);
    }
  }

  @Builder
  private chatMenu() {
    Menu() {
      MenuItem({ content: $r('app.string.chat_menu_contact_info'),
        symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.info_circle')) })
        .id('wharmony_chat_menu_contact_info').onClick((): void => { this.openConversationTool('info'); })
      MenuItem({ content: $r('app.string.chat_menu_search'),
        symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.magnifyingglass')) })
        .id('wharmony_chat_menu_search').onClick((): void => { this.openConversationTool('search'); })
      MenuItem({ content: $r('app.string.chat_menu_media_links_docs'),
        symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.rectangle_stack')) })
        .id('wharmony_chat_menu_media').onClick((): void => { this.openConversationTool('media'); })
      MenuItem({ content: $r('app.string.chat_themes_title'),
        symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.paintpalette')) })
        .id('wharmony_chat_menu_theme').onClick((): void => {
          this.chatMenuVisible = false;
          this.openChatThemes(this.selected.id);
        })
      MenuItem({ content: $r('app.string.chat_menu_disappearing'),
        symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.timer')) })
        .id('wharmony_chat_menu_disappearing').onClick((): void => { this.openConversationTool('disappearing'); })
      MenuItem({ content: $r('app.string.conversation_notifications'), symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.bell')) })
        .id('wharmony_chat_menu_mute').onClick((): void => { this.openConversationTool('info'); })
      MenuItem({ content: $r('app.string.chat_report_title'), symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.exclamationmark_circle')) })
        .id('wharmony_chat_menu_report').onClick((): void => { this.openConversationTool('report'); })
    }.id('wharmony_chat_menu')
  }

  @Builder
  private destination(name: string, param: Object) {
    if (name === 'Chat') {
      HdsNavDestination() {
        Stack({ alignContent: Alignment.Bottom }) {
          ChatThread({ chat: this.selected, revision: this.revision, connected: this.connected,
            attachmentPanelOpen: $threadAttachmentOpen,
            active: this.detailActive, reset: this.threadReset, jumpRow: this.jumpMessage, shareContact: this.sharedContact,
            onOpenMedia: (message: ChatMessage): void => { this.viewMedia(message); },
            onOpenContent: (message: ChatMessage): void => { this.openMessageContent(message); },
            scroller: this.threadScroller, onBack: (): void => { this.paths.pop(); } })
          Column().width(1).height(1).position({ right: $r('app.float.chrome_page_margin'), top: this.topInset + this.metrics.titleHeight })
            .bindMenu(this.chatMenuVisible, this.chatMenu(), this.menuMaterial.menu({ placement: Placement.BottomRight,
              onDisappear: (): void => { this.chatMenuVisible = false; } }, this.materialRevision))
        }.width('100%').height('100%')
      }
      .titleMode(HdsNavDestinationTitleMode.MINI).hideBackButton(this.wide)
      .titleBar({ avoidLayoutSafeArea: true, content: { stackBuilder: (): void => { this.chatTitle(); },
        menu: { maxCount: 1, value: [{ content: { icon: $r('sys.symbol.more'), label: $r('app.string.more_actions'),
          componentId: 'wharmony_chat_more', action: (): void => { this.chatMenuVisible = !this.chatMenuVisible; } } }] } },
        style: chromeTitleStyle(false, this.materialRevision) })
      .onShown((): void => {
        this.detailActive = true;
        notificationSettingsService.setActiveChat(this.selected.id);
      })
      .onHidden((): void => {
        this.detailActive = false;
        this.chatMenuVisible = false;
        notificationSettingsService.setActiveChat('');
      })
      .bindToScrollable([this.threadScroller])
      .systemBarStyle(chromeSystemBarStyle(this.darkAppearance), chromeSystemBarStyle(this.darkAppearance))
      .onBackPressed((): boolean => {
        if (this.threadAttachmentOpen) { this.threadAttachmentOpen = false; return true; }
        this.detailActive = false; return false;
      })
    } else if (name === 'MediaViewer') {
      HdsNavDestination() {
        Stack({ alignContent: Alignment.TopStart }) {
        applicationPageBackground()
        if (this.mediaMessage !== null) { ChatMediaViewer({ message: this.mediaMessage,
          onClose: (): void => { this.paths.pop(); } }) }
        }.width('100%').height('100%')
      }.id('wharmony_media_destination').hideTitleBar(true).backgroundColor(Color.Transparent)
        .onDisAppear((): void => { this.mediaMessage = null; })
    } else if (name === 'ConversationInfo') {
      ConversationInfoPage({ chat: this.selected, connected: this.connected, preview: this.preview,
        onOpen: (route: string): void => { this.openConversationTool(route); },
        onChanged: (chat: Conversation): void => { this.selected = chat; this.tick(); },
        onCleared: (): void => { this.threadReset++; this.tick(); },
        onShare: (): void => { this.paths.popToName('Chat'); this.sharedContact = this.selected.id + ':' + Date.now().toString(); } })
    } else if (name === 'ConversationBrowser') {
      ConversationBrowserPage({ chat: this.selected, category: this.browserCategory, connected: this.connected,
        onMedia: (message: ChatMessage): void => { this.viewMedia(message); },
        onMessage: (message: ChatMessage): void => { this.jumpMessage = message.rowId; this.paths.popToName('Chat'); } })
    } else if (name === 'StarredMessages') {
      ConversationBrowserPage({ allChats: true, readable: this.linked && !this.preview, category: 'starred', connected: this.connected,
        onMedia: (message: ChatMessage): void => { this.viewMedia(message); },
        onMessage: (message: ChatMessage): void => { this.openStarredMessage(message); } })
    } else if (name === 'ConversationPrivacy') {
      ConversationPrivacyPage({ chat: this.selected, connected: this.connected, page: this.conversationPage })
    } else if (name === 'Welcome') {
      HdsNavDestination() {
        Stack({ alignContent: Alignment.TopStart }) {
        applicationPageBackground()
        Column({ space: $r('app.float.chat_row_gap') }) {
          Image($r('app.media.wharmony_mark')).width($r('app.float.chat_empty_icon_size')).height($r('app.float.chat_empty_icon_size'))
          Text($r('app.string.brand_name')).fontSize($r('app.float.brand_size')).fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
          Text($r('app.string.choose_conversation')).fontSize($r('app.float.body_size'))
            .fontColor($r('app.color.text_secondary'))
          Button($r('app.string.new_conversation')).fontColor($r('app.color.text_on_accent'))
            .backgroundColor(accentColor(this.accentTheme)).onClick((): void => { this.newChat(); })
        }.width('100%').height('100%').justifyContent(FlexAlign.Center)
          .backgroundColor(Color.Transparent)
        }.width('100%').height('100%')
      }.hideTitleBar(true)
    } else if (name === 'Contacts' || name === 'CallContacts') {
      ContactsPage({ forCall: name === 'CallContacts', preview: this.preview, allowNewGroup: name === 'Contacts',
        onNewGroup: (): void => { this.beginHome('group_create'); },
        onNumber: (): void => {
          if (name === 'CallContacts') { this.notice($r('app.string.calls_unavailable')); }
          else { this.addNumber(); }
        },
        onSelect: (chat: Conversation): void => {
          if (name === 'CallContacts') { this.chooseCall(chat.id, displayName(chat)); }
          else { this.open(chat); }
        }, onUnavailable: (message: Resource): void => { this.notice(message); } })
    } else if (name === 'NewNumber') {
      HdsNavDestination() {
        Stack({ alignContent: Alignment.TopStart }) {
        applicationPageBackground()
        Scroll(this.numberScroller) {
          Column({ space: $r('app.float.chat_row_gap') }) {
            Text($r('app.string.new_chat_description')).id('wharmony_new_chat_description')
              .fontSize($r('app.float.body_size')).fontColor($r('app.color.text_primary'))
            TextInput({ text: this.newPhone, placeholder: $r('app.string.new_chat_phone_placeholder') })
              .id('wharmony_new_chat_phone').type(InputType.PhoneNumber).maxLength(24)
              .backgroundColor($r('app.color.input_background')).fontColor($r('app.color.text_primary'))
              .onChange((value: string): void => { this.newPhone = value; this.invalidPhone = false; })
            if (this.invalidPhone) {
              Text($r('app.string.new_chat_failed')).fontSize($r('app.float.body_size')).fontColor($r('app.color.text_error'))
            }
            Button($r('app.string.open_conversation')).id('wharmony_open_conversation')
              .width('100%').height($r('app.float.chat_action_height'))
              .fontColor($r('app.color.text_on_accent')).backgroundColor(accentColor(this.accentTheme))
              .enabled(!this.opening && this.newPhone.trim().length > 0)
              .onClick((): void => { this.createChat(); })
            Text($r('app.string.new_chat_no_send')).fontSize($r('app.float.chat_meta_size')).fontColor($r('app.color.text_secondary'))
          }
          .width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
          .padding({ left: $r('app.float.page_gutter'), right: $r('app.float.page_gutter'),
            top: this.topInset + this.metrics.titleHeight + this.metrics.formGap,
            bottom: this.bottomInset + this.metrics.cardGap })
        }.id('wharmony_new_number_form').width('100%').height('100%').scrollBar(BarState.Off)
        }.width('100%').height('100%')
      }.titleBar({ avoidLayoutSafeArea: true, style: chromeTitleStyle(false, this.materialRevision), content: { title: { mainTitle: $r('app.string.new_conversation') } } })
        .titleMode(HdsNavDestinationTitleMode.MINI)
        .bindToScrollable([this.numberScroller])
        .systemBarStyle(chromeSystemBarStyle(this.darkAppearance), chromeSystemBarStyle(this.darkAppearance))
    } else if (name === 'Profile' || name === 'ProfileQr') {
      AccountProfilePage({ qr: name === 'ProfileQr', preview: this.preview, connected: this.connected })
    } else if (name === 'Settings' || name === 'About' || name === 'ChatSettings') {
      AccountPages({ page: name === 'About' ? 'about' : name === 'ChatSettings' ? 'chats' : 'settings',
        paths: this.paths, connected: this.connected, preview: this.preview,
        onLink: (url: string): void => { this.external(url); },
        onReconnect: (): void => { this.reconnect(); },
        onChatThemes: (): void => { this.openGlobalChatThemes(); } })
    } else if (name === 'StatusPrivacy') {
      StatusPrivacyPage({ preview: this.preview, connected: this.connected })
    } else if (name === 'CallSettings') {
      CallSettingsPage({ onPrivacy: (): void => { this.selectedPrivacyCategory = 'calladd'; this.paths.pushPathByName('PrivacyChoice', 'calladd'); },
        onBlocked: (): void => { this.paths.pushPathByName('BlockedContacts', ''); } })
    } else if (name === 'HomeManage') {
      HomeManagePage({ address: (param as HomeEditorRoute).target, linked: this.linked, preview: this.preview,
        onEdit: (action: string, target: string): void => { this.beginHome(action, target); }, onChanged: (): void => { this.tick(); } })
    } else if (name === 'HomeDetail') {
      HomeDetailPage({ item: param as HomeItem, linked: this.linked, preview: this.preview,
        onOpen: (item: HomeItem): void => { this.openHome(item); },
        onEdit: (action: string, target: string): void => { this.beginHome(action, target); },
        onChat: (address: string): void => { this.openHomeChat(address); }, onChanged: (): void => { this.tick(); },
        onClosed: (): void => { this.paths.pop(); this.tick(); } })
    } else if (name === 'HomeEditor') {
      HomeEditorPage({ action: (param as HomeEditorRoute).action, target: (param as HomeEditorRoute).target, preview: this.preview,
        onPrivacy: (): void => { this.paths.pushPathByName('StatusPrivacy', ''); },
        onSaved: (result: HomeActionResult): void => { this.homeSaved(result, param as HomeEditorRoute); } })
    } else if (name === 'ChannelFind') {
      ChannelFindPage({ preview: this.preview, linked: this.linked, onOpen: (item: HomeItem): void => { this.openHome(item); },
        onCreate: (): void => { this.beginHome('channel_create'); } })
    } else if (name === 'LocalAccounts') {
      LocalAccountsPage({ preview: this.preview, onAction: this.onAccountAction })
    } else if (name === 'AccountSettings' || name === 'HelpSettings' || name === 'InviteFriends' || name === 'ParentalSettings' || name === 'MetaAccountSettings') {
      AccountControlPage({ page: name === 'HelpSettings' ? 'help' : name === 'InviteFriends' ? 'invite' : name === 'ParentalSettings' ? 'parental' : name === 'MetaAccountSettings' ? 'meta' : 'account',
        preview: this.preview, connected: this.connected, onOpen: (route: string): void => { this.paths.pushPathByName(route, ''); } })
    } else if (name === 'ChatHistory') {
      ChatHistoryPage({ preview: this.preview })
    } else if (name === 'StorageSettings') {
      StorageSettingsPage({ onManageWallpaper: (): void => { this.openGlobalChatThemes(); } })
    } else if (name === 'ChatLists' || name === 'ChatListEdit') {
      ChatListsPage({ editor: name === 'ChatListEdit', listId: this.editingList, preview: this.preview,
        onEdit: (id: string): void => { this.editingList = id; this.paths.pushPathByName('ChatListEdit', id); },
        onSaved: (): void => { this.paths.pop(); this.tick(); },
        onFilter: (id: string): void => { this.paths.clear(); this.selectFilter('list:' + id); } })
    } else if (name === 'NotificationSettings') {
      NotificationSettingsPage()
    } else if (name === 'AppTheme') {
      AppThemePage()
    } else if (name === 'InterfaceHabit') {
      InterfaceHabitPage()
    } else if (name === 'LanguageSettings' || name === 'AccessibilitySettings' || name === 'ChatInputSettings') {
      ClientPreferencesPage({ page: name === 'LanguageSettings' ? 'language' : name === 'AccessibilitySettings' ? 'accessibility' : 'input' })
    } else if (name === 'PrivacySettings' || name === 'PrivacyChoice') {
      PrivacySettingsPage({ category: name === 'PrivacyChoice' ? this.selectedPrivacyCategory : '', preview: this.preview,
        connected: this.connected, onCategory: (category: string): void => {
          this.selectedPrivacyCategory = category; this.paths.pushPathByName('PrivacyChoice', category);
        }, onBlocked: (): void => { this.paths.pushPathByName('BlockedContacts', ''); } })
    } else if (name === 'BlockedContacts' || name === 'LinkedDevices') {
      AccountDirectoryPage({ page: name === 'LinkedDevices' ? 'devices' : 'blocked', connected: this.connected, preview: this.preview })
    } else if (name === 'ChatThemes') {
      ChatThemesPage({ chatId: this.appearanceChatId,
        onPalette: (wallpaper: boolean): void => { this.paths.pushPathByName(wallpaper ? 'WallpaperPalette' : 'BubblePalette', ''); },
        onBuiltinWallpapers: (): void => { this.paths.pushPathByName('BuiltinWallpapers', ''); } })
    } else if (name === 'BubblePalette' || name === 'WallpaperPalette') {
      ChatPalettePage({ wallpaper: name === 'WallpaperPalette', chatId: this.appearanceChatId })
    } else if (name === 'BuiltinWallpapers') {
      BuiltinWallpapersPage({ chatId: this.appearanceChatId, onApplied: (): void => { this.paths.pop(); } })
    } else if (name === 'MaterialSettings') {
      MaterialSettingsPage()
    }
  }
  @Builder
  private content() {
    HdsNavigation(this.paths) {
      Stack({ alignContent: Alignment.BottomEnd }) {
        applicationPageBackground()
        HdsTabs({ controller: this.tabs, index: this.selectedTab }) {
          TabContent() { this.conversations() }
            .tabBar(rootTabStyle($r('sys.symbol.message'), $r('app.string.chats_title'), this.accentTheme))
          TabContent() {
            UpdatesPage({ topInset: this.contentTop(), bottomInset: this.contentBottom(), query: this.updatesQuery,
              preview: this.preview, linked: this.linked, active: this.selectedTab === 1 && this.iosNavBarVisible,
              scroller: this.updatesScroller, onCompose: (): void => { this.beginHome('status_post'); },
              onCreateChannel: (): void => { this.beginHome('channel_create'); },
              onChannels: (): void => { this.channelsVisible = true; },
              onOpen: (item: HomeItem): void => { this.openHome(item); } })
          }.tabBar(rootTabStyle($r('sys.symbol.circle_dashed'), $r('app.string.updates_title'), this.accentTheme))
          TabContent() {
            CommunityPage({ topInset: this.contentTop(), bottomInset: this.contentBottom(), scroller: this.communityScroller,
              preview: this.preview, linked: this.linked, active: this.selectedTab === 2 && this.iosNavBarVisible,
              onCreate: (): void => { this.beginHome('community_create'); }, onOpen: (item: HomeItem): void => { this.openHome(item); } })
          }.tabBar(rootTabStyle($r('sys.symbol.person_2'), $r('app.string.communities_title'), this.accentTheme))
          TabContent() {
            CallsPage({ topInset: this.contentTop(), bottomInset: this.contentBottom(), scroller: this.callsScroller,
              preview: this.preview, linked: this.linked, active: this.selectedTab === 3 && this.iosNavBarVisible,
              onOpen: (item: HomeItem): void => { this.chooseCall(item.parent, item.title); },
              onPick: (): void => { this.paths.pushPathByName('CallContacts', ''); } })
          }.tabBar(rootTabStyle($r('sys.symbol.phone'), $r('app.string.calls_title'), this.accentTheme))
        }.id('wharmony_root_tabs').width('100%').height('100%').barPosition(BarPosition.End)
          .barHeight(this.metrics.rootBarHeight).barOverlap(true).barBackgroundColor(Color.Transparent)
          .barBackgroundBlurStyle(BlurStyle.NONE).barFloatingStyle(rootFloatingStyle(this.bottomInset, this.materialRevision, this.metrics.rootBarGap))
          .scrollable(true).animationDuration(this.reduceMotion ? 0 : 220).onChange((index: number): void => { this.changeTab(index); })
          .onAppear((): void => { this.bindTabs(); })
        if (this.selectedTab !== 2 && !(this.shortWindow && this.selectedTab === 0)) {
          FloatingActionButton({
            viewportWidth: this.contentWidth, viewportHeight: this.contentHeight,
            topClearance: this.contentTop(), bottomClearance: this.bottomInset + this.metrics.rootBarHeight + this.metrics.rootBarGap + this.metrics.sectionGap,
            symbol: this.selectedTab === 0 ? $r('sys.symbol.message_badge_plus') : this.selectedTab === 1 ?
              $r('sys.symbol.square_and_pencil') : $r('sys.symbol.phone_badge_plus'),
            label: this.selectedTab === 0 ? $r('app.string.select_contacts') : this.selectedTab === 1 ?
              $r('app.string.compose_status') : $r('app.string.new_call'),
            controlId: 'wharmony_root_fab', onAction: (): void => {
              if (this.selectedTab === 0) { this.newChat(); }
              else if (this.selectedTab === 1) { this.beginHome('status_post'); }
              else { this.paths.pushPathByName('CallContacts', ''); }
            }
          }).margin({ right: $r('app.float.chrome_page_margin'), bottom: this.bottomInset + this.metrics.rootBarHeight + this.metrics.rootBarGap + this.metrics.sectionGap })
        }
        // HDS owns both title buttons. A controlled native menu is anchored below the more button.
        Column().width(1).height(1).position({ right: $r('app.float.chrome_page_margin'), top: this.topInset + this.metrics.titleHeight })
          .bindMenu(this.menuVisible, this.rootMenu(), this.menuMaterial.menu({ placement: Placement.BottomRight,
            onDisappear: (): void => { this.menuVisible = false; } }, this.materialRevision))
        Column().width(1).height(1).position({ x: 0, y: 0 })
          .bindSheet($$this.channelsVisible, this.channelSheet(), this.channelMaterial.sheet({ height: SheetSize.LARGE, preferType: SheetType.BOTTOM,
            showClose: true, dragBar: true, onDisappear: (): void => { this.pendingChannelCreate = false; } }, this.materialRevision))
      }.width('100%').height('100%')
        .onAreaChange((_old: Area, area: Area): void => {
          this.contentWidth = Number(area.width);
          this.contentHeight = Number(area.height);
        })
    }
      .mode(this.wide && this.selectedTab === 0 ? NavigationMode.Split : NavigationMode.Stack)
      .navBarWidth(320).navBarWidthRange({ minWidth: 280, maxWidth: 480 }).minContentWidth(360)
      .enableDragBar(true).titleMode(HdsNavigationTitleMode.MINI).hideBackButton(true)
      .titleBar(this.rootTitleOptions())
      .bindToScrollable([this.rootScroller()])
      .navDestination(this.destination)
      .onNavBarStateChange((visible: boolean): void => { this.iosNavBarVisible = visible; })
      .width('100%').height('100%').backgroundColor(Color.Transparent)
      .systemBarStyle(chromeSystemBarStyle(this.darkAppearance), chromeSystemBarStyle(this.darkAppearance))
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.BOTTOM])
  }
  @Builder
  private androidShell() {
    HdsSideBar({
      sideBarPanelBuilder: (): void => { this.sidebar(); }, contentPanelBuilder: (): void => { this.content(); },
      isShowSideBar: this.sidebarVisible, $isShowSideBar: (show: boolean): void => { this.sidebarVisible = show; },
      onChange: (show: boolean): void => { this.sidebarVisible = show; },
      sideBarWidth: 240, minContentWidth: this.embeddedSidebar ? 840 : 0,
      sideBarContainerType: this.embeddedSidebar ? SideBarContainerType.Embed : SideBarContainerType.Overlay,
      contentAreaMask: !this.embeddedSidebar, autoHide: !this.embeddedSidebar
    })
    .id('wharmony_chat_shell').width('100%').height('100%').backgroundColor(Color.Transparent)
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
  private iosContentTop(): number {
    return this.contentTop();
  }
  private iosSearchChanged(value: string): void {
    if (this.selectedTab === 4) { this.iosSettingsQuery = value; }
    else if (this.selectedTab === 1) { this.updatesQuery = value; }
    else { this.queryChanged(value); }
  }
  @Builder
  private iosRootTabs() {
    HdsTabs({ controller: this.tabs, index: this.iosTabPosition(this.selectedTab) }) {
      TabContent() {
        UpdatesPage({ topInset: this.iosContentTop(), bottomInset: this.contentBottom(), query: this.updatesQuery,
          preview: this.preview, linked: this.linked, active: this.selectedTab === 1 && this.iosNavBarVisible,
          scroller: this.updatesScroller, onCompose: (): void => { this.beginHome('status_post'); },
          onCreateChannel: (): void => { this.beginHome('channel_create'); },
          onChannels: (): void => { this.channelsVisible = true; }, onOpen: (item: HomeItem): void => { this.openHome(item); } })
      }.tabBar(rootTabStyle($r('sys.symbol.circle_dashed'), $r('app.string.updates_title'), this.accentTheme))
      TabContent() {
        CallsPage({ topInset: this.iosContentTop(), bottomInset: this.contentBottom(), scroller: this.callsScroller,
          preview: this.preview, linked: this.linked, active: this.selectedTab === 3 && this.iosNavBarVisible,
              onOpen: (item: HomeItem): void => { this.chooseCall(item.parent, item.title); },
          onPick: (): void => { this.iosForCall = true; this.iosContactsVisible = true; } })
      }.tabBar(rootTabStyle($r('sys.symbol.phone'), $r('app.string.calls_title'), this.accentTheme))
      TabContent() {
        CommunityPage({ topInset: this.iosContentTop(), bottomInset: this.contentBottom(), scroller: this.communityScroller,
          preview: this.preview, linked: this.linked, active: this.selectedTab === 2 && this.iosNavBarVisible,
          onCreate: (): void => { this.beginHome('community_create'); }, onOpen: (item: HomeItem): void => { this.openHome(item); } })
      }.tabBar(rootTabStyle($r('sys.symbol.person_2'), $r('app.string.communities_title'), this.accentTheme))
      TabContent() {
        this.conversations()
      }.tabBar(rootTabStyle($r('sys.symbol.message'), $r('app.string.chats_title'), this.accentTheme))
      TabContent() {
        IosSettingsHome({ preview: this.preview, connected: this.connected, linked: this.linked, onLink: this.onLink,
          query: this.iosSettingsQuery, topPadding: this.iosContentTop(), bottomPadding: this.contentBottom(),
          scroller: this.selfScroller,
          onOpen: (route: string): void => { this.paths.pushPathByName(route, ''); },
          onName: (name: string): void => { this.iosProfileName = name; },
          onCollapsed: (_collapsed: boolean): void => {} })
      }.tabBar(rootTabStyle($r('sys.symbol.person_crop_circle_fill'), $r('app.string.ios_self_title'), this.accentTheme))
    }.id('wharmony_ios_tabs').width('100%').height('100%').barPosition(BarPosition.End)
      .barHeight(this.metrics.rootBarHeight).barOverlap(true).barBackgroundColor(Color.Transparent)
      .barBackgroundBlurStyle(BlurStyle.NONE)
      .barFloatingStyle(rootFloatingStyle(this.bottomInset, this.materialRevision, this.metrics.rootBarGap))
      .scrollable(true).animationDuration(this.reduceMotion ? 0 : 220)
      .onChange((position: number): void => { this.changeTab(this.iosTabId(position)); })
      .onAppear((): void => { this.bindTabs(); })
  }
  @Builder
  private iosDestinationTabs() {
    HdsTabs({ index: this.iosTabPosition(this.selectedTab) }) {
      TabContent() {}.tabBar(rootTabStyle($r('sys.symbol.circle_dashed'), $r('app.string.updates_title'), this.accentTheme))
      TabContent() {}.tabBar(rootTabStyle($r('sys.symbol.phone'), $r('app.string.calls_title'), this.accentTheme))
      TabContent() {}.tabBar(rootTabStyle($r('sys.symbol.person_2'), $r('app.string.communities_title'), this.accentTheme))
      TabContent() {}.tabBar(rootTabStyle($r('sys.symbol.message'), $r('app.string.chats_title'), this.accentTheme))
      TabContent() {}.tabBar(rootTabStyle($r('sys.symbol.person_crop_circle_fill'), $r('app.string.ios_self_title'), this.accentTheme))
    }.id('wharmony_ios_subpage_tabs').width('100%').height(this.bottomInset + this.metrics.rootBarHeight + this.metrics.rootBarGap)
      .barPosition(BarPosition.End).barHeight(this.metrics.rootBarHeight).barOverlap(true)
      .barBackgroundColor(Color.Transparent).barBackgroundBlurStyle(BlurStyle.NONE)
      .barFloatingStyle(rootFloatingStyle(this.bottomInset, this.materialRevision, this.metrics.rootBarGap))
      .scrollable(false).animationDuration(0)
      .onTabBarClick((position: number): void => { this.changeTab(this.iosTabId(position)); })
  }
  @Builder
  private iosShell() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      HdsNavigation(this.paths) {
        Stack({ alignContent: Alignment.BottomEnd }) {
          applicationPageBackground()
          this.iosRootTabs()
          Column().width(1).height(1).position({ right: $r('app.float.ios_group_margin'), top: this.topInset + this.metrics.titleHeight })
            .bindMenu(this.menuVisible, this.rootMenu(), this.menuMaterial.menu({ placement: Placement.BottomRight,
              onDisappear: (): void => { this.menuVisible = false; } }, this.materialRevision))
          Column().width(1).height(1).position({ x: 0, y: 0 })
            .bindSheet($$this.channelsVisible, this.channelSheet(), this.channelMaterial.sheet({ height: SheetSize.LARGE,
              preferType: SheetType.BOTTOM, showClose: true, dragBar: true,
              onDisappear: (): void => { this.pendingChannelCreate = false; } }, this.materialRevision))
          Column().width(1).height(1).position({ x: 0, y: 0 })
            .bindSheet($$this.iosContactsVisible, this.iosContactsSheet(), this.channelMaterial.sheet({ height: SheetSize.LARGE,
              preferType: SheetType.BOTTOM, showClose: false, dragBar: true }, this.materialRevision))
        }.width('100%').height('100%')
      }
        .mode(this.wide && this.selectedTab === 0 ? NavigationMode.Split : NavigationMode.Stack)
        .navBarWidth(320).navBarWidthRange({ minWidth: 280, maxWidth: 480 }).minContentWidth(360)
        .enableDragBar(true).titleMode(HdsNavigationTitleMode.MINI).hideBackButton(true)
        .titleBar(this.rootTitleOptions())
        .bindToScrollable([this.rootScroller()])
        .navDestination(this.destination).width('100%').height('100%')
        .onNavBarStateChange((visible: boolean): void => { this.iosNavBarVisible = visible; })
        .backgroundColor(Color.Transparent)
        .systemBarStyle(chromeSystemBarStyle(this.darkAppearance), chromeSystemBarStyle(this.darkAppearance))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.BOTTOM])
      if (!this.iosNavBarVisible && this.selectedTab === 4) { this.iosDestinationTabs() }
    }.id('wharmony_ios_shell').width('100%').height('100%')
      .backgroundColor(Color.Transparent)
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
  build() {
    Stack() {
      if (this.interfaceHabit === 'ios') { this.iosShell() }
      else { this.androidShell() }
    }.width('100%').height('100%')
  }
  @Builder
  private iosContactsSheet() {
    ContactsPage({ asSheet: true, forCall: this.iosForCall, preview: this.preview, allowNewGroup: !this.iosForCall,
      onClose: (): void => { this.iosContactsVisible = false; },
      onNewGroup: (): void => { this.iosContactsVisible = false; this.beginHome('group_create'); },
      onNumber: (): void => { if (!this.iosForCall) { this.iosContactsVisible = false; this.addNumber(); } },
      onSelect: (chat: Conversation): void => { if (this.iosForCall) { this.chooseCall(chat.id, displayName(chat)); } else { this.iosContactsVisible = false; this.open(chat); } },
      onUnavailable: (message: Resource): void => { this.notice(message); } })
  }
  @Builder
  private channelSheet() {
    ChannelIntroSheet({ onContinue: (): void => {
      this.channelTermsAccepted = true;
      this.channelsVisible = false;
      if (this.pendingChannelCreate) {
        this.pendingChannelCreate = false;
        const route: HomeEditorRoute = { action: 'channel_create', target: '' };
        this.paths.pushPathByName('HomeEditor', route);
      } else { this.paths.pushPathByName('ChannelFind', ''); }
    },
      onLink: (url: string): void => { this.external(url); } })
  }
}
