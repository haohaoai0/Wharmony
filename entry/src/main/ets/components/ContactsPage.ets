import { APP_ACCENT_KEY, accentColor, accentTint } from '../theme/AccentColors';
import { BottomBuilderShowType, HdsNavigationTitleBarOptions, HdsNavDestination, HdsNavDestinationTitleMode } from '@kit.UIDesignKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { Conversation, displayName } from '../models/ChatModels';
import { chatService } from '../services/ChatService';
import { ConversationSnapshot, readConversationSnapshot, extendConversationSnapshot } from '../services/ConversationSnapshotReader';
import { chromeTitleStyle, chromeSystemBarStyle, ChromeMetrics } from '../theme/WharmonyChrome';
import { ControlMaterialCache, materialSurfaceColor } from '../theme/SystemMaterial';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { ConversationAvatar } from './ConversationAvatar';
import { SettingsRow } from './SettingsRow';
import { applicationPageBackground } from './ApplicationPageBackground';

@Component
export struct ContactsPage {
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp('wharmony.dark_appearance') darkAppearance: boolean = false;
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @Prop forCall: boolean = false;
  @Prop preview: boolean = false;
  @Prop asSheet: boolean = false;
  @Prop allowNewGroup: boolean = false;
  @Prop selectMembers: boolean = false;
  @Prop selectedMembers: Conversation[] = [];
  onClose: () => void = (): void => {};
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State query: string = '';
  @State contacts: Conversation[] = [];
  @State loading: boolean = false;
  @State error: boolean = false;
  @State hasMore: boolean = false;
  onSelect: (chat: Conversation) => void = (): void => {};
  onNumber: () => void = (): void => {};
  onNewGroup: () => void = (): void => {};
  onUnavailable: (message: Resource) => void = (): void => {};
  private scroller: Scroller = new Scroller();
  private snapshot: ConversationSnapshot = { items: [], nextCursor: '', revision: '', pages: 1 };
  private generation: number = 0;
  private debounce: number = -1;
  private alive: boolean = false;
  private searchMaterial: ControlMaterialCache = new ControlMaterialCache();
  private searchBuilder: CustomBuilder = (): void => { this.searchHeader(); };

  private metrics: ChromeMetrics = new ChromeMetrics();
  aboutToAppear(): void { this.metrics.load(this.getUIContext()); this.alive = true; this.load(false); }
  aboutToDisappear(): void {
    this.alive = false;
    this.generation++;
    if (this.debounce >= 0) { clearTimeout(this.debounce); }
  }
  private async load(append: boolean): Promise<void> {
    if (this.preview) { this.loading = false; return; }
    const generation = ++this.generation;
    this.loading = true;
    this.error = false;
    try {
      const query = this.query;
      const filter: string = this.selectMembers ? 'contacts' : 'all';
      const snapshot = append ? await extendConversationSnapshot(chatService, query, filter, this.snapshot) :
        await readConversationSnapshot(chatService, query, filter, 1);
      if (!this.alive || generation !== this.generation) { return; }
      this.snapshot = snapshot;
      this.contacts = snapshot.items.filter((chat: Conversation): boolean => chat.kind === 'direct');
      this.hasMore = snapshot.nextCursor.length > 0;
    } catch (error) { if (this.alive && generation === this.generation) { this.error = true; } }
    finally { if (this.alive && generation === this.generation) { this.loading = false; } }
  }
  private search(value: string): void {
    this.query = value;
    this.generation++;
    this.hasMore = false;
    if (this.selectMembers) { this.contacts = []; this.loading = true; this.error = false; }
    if (this.debounce >= 0) { clearTimeout(this.debounce); }
    this.debounce = setTimeout((): void => { this.load(false); }, 200);
  }

  private memberSelected(id: string): boolean {
    return this.selectMembers && this.selectedMembers.some((chat: Conversation): boolean => chat.id === id);
  }

  private emptyLabel(): Resource {
    if (!this.selectMembers) { return $r('app.string.contacts_empty'); }
    return this.query.trim().length > 0 ? $r('app.string.group_members_no_match') : $r('app.string.group_members_empty');
  }

  @Builder
  private searchHeader() {
    Search({ value: this.query, placeholder: $r('app.string.search_contacts') })
      .id('wharmony_contact_search').height($r('app.float.chat_action_height'))
      .backgroundColor(materialSurfaceColor($r('app.color.input_background')))
      .attributeModifier(this.searchMaterial.control(this.materialRevision))
      .margin({ left: $r('app.float.chrome_page_margin'), right: $r('app.float.chrome_page_margin') })
      .onChange((value: string): void => { this.search(value); })
  }
  private titleOptions(): HdsNavigationTitleBarOptions {
    const options: HdsNavigationTitleBarOptions = { avoidLayoutSafeArea: true, style: chromeTitleStyle(false, this.materialRevision),
      content: { title: { mainTitle: this.forCall ? $r('app.string.select_call_contact') : $r('app.string.select_contacts') },
        bottomBuilder: { builder: this.searchBuilder, height: this.metrics.searchToolsHeight, showType: BottomBuilderShowType.DIRECTLY_SHOW },
        menu: { value: [{ content: { icon: $r('sys.symbol.qrcode'), label: $r('app.string.scan_contact'),
          action: (): void => { this.onUnavailable($r('app.string.contacts_unavailable')); } } }] } } };
    if (deviceInfo.apiAvailable('26.0.0')) {
      if (options.content?.bottomBuilder !== undefined) { options.content.bottomBuilder.builderContent = { builder: this.searchBuilder, updated: false }; }
    }
    return options;
  }

  @Builder
  private contactList() {
      List({ scroller: this.scroller }) {
        ListItem() { Column() {} }
          .height(this.asSheet ? this.metrics.contentGap : this.topInset + this.metrics.titleHeight + this.metrics.searchToolsHeight + this.metrics.contentGap)
          .accessibilityLevel('no')
        if (!this.selectMembers) {
          ListItem() {
            Column({ space: $r('app.float.content_gap') }) {
              if (this.forCall) {
                SettingsRow({ label: $r('app.string.create_call_link'), subtitle: $r('app.string.calls_unavailable'), symbol: $r('sys.symbol.link'), accent: true, interactable: false,
                  onAction: (): void => { this.onUnavailable($r('app.string.calls_unavailable')); } })
                SettingsRow({ label: $r('app.string.dial_number'), symbol: $r('sys.symbol.grid'), accent: true, interactable: false,
                  onAction: (): void => { this.onUnavailable($r('app.string.calls_unavailable')); } })
              } else if (this.allowNewGroup) {
                SettingsRow({ label: $r('app.string.new_group'), symbol: $r('sys.symbol.person_2'), accent: true,
                  controlId: 'wharmony_contact_new_group', onAction: this.onNewGroup })
              }
              SettingsRow({ label: $r('app.string.add_contact'), symbol: $r('sys.symbol.person_badge_plus'), accent: true,
                controlId: 'wharmony_add_contact', interactable: !this.forCall, onAction: (): void => { this.onNumber(); } })
              SettingsRow({ label: this.forCall ? $r('app.string.schedule_call') : $r('app.string.new_community'),
                symbol: this.forCall ? $r('sys.symbol.calendar') : $r('sys.symbol.person_2'), accent: true, interactable: false,
                onAction: (): void => { this.onUnavailable(this.forCall ? $r('app.string.calls_unavailable') : $r('app.string.community_unavailable')); } })
              Text($r('app.string.recent_contacts')).width('100%').fontSize($r('app.float.body_size'))
                .fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary'))
              Text($r('app.string.contacts_source_caption')).width('100%').fontSize($r('app.float.caption_size'))
                .fontColor($r('app.color.text_secondary'))
            }.width('100%').padding({ bottom: $r('app.float.content_gap') })
          }
        }
        ForEach(this.contacts, (chat: Conversation, index: number) => {
          ListItem() {
            Button({ type: ButtonType.Normal, stateEffect: true }) {
              Row({ space: $r('app.float.chat_row_gap') }) {
                ConversationAvatar({ title: displayName(chat) })
                Column({ space: $r('app.float.chat_small_gap') }) {
                  Text(displayName(chat)).fontSize($r('app.float.chat_title_size')).fontColor($r('app.color.text_primary'))
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text((this.selectMembers ? '+' : '') + chat.id.split('@')[0])
                    .fontSize($r('app.float.body_size')).fontColor($r('app.color.text_secondary'))
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                if (this.memberSelected(chat.id)) {
                  SymbolGlyph($r('sys.symbol.checkmark')).fontSize($r('app.float.settings_check_size'))
                    .fontColor([accentColor(this.accentTheme)]).accessibilityLevel('no')
                }
              }.width('100%').padding($r('app.float.chat_row_padding'))
            }.id('wharmony_contact_' + index).width('100%').padding(0).backgroundColor(Color.Transparent)
              .borderRadius($r('app.float.chat_bubble_radius')).accessibilitySelected(this.memberSelected(chat.id))
              .onClick((): void => { this.onSelect(chat); })
          }
        }, (chat: Conversation): string => chat.id)
        if (this.loading) {
          ListItem() { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
        } else if (this.error) {
          ListItem() {
            Button($r('app.string.contacts_load_failed')).fontColor($r('app.color.text_error')).backgroundColor(Color.Transparent)
              .onClick((): void => { this.load(false); })
          }
        } else if (this.contacts.length === 0 && !this.hasMore) {
          ListItem() {
            Text(this.emptyLabel()).width('100%').fontSize($r('app.float.body_size'))
              .fontColor($r('app.color.text_secondary')).padding($r('app.float.card_gap'))
          }
        }
        if (this.hasMore) {
          ListItem() {
            Button($r('app.string.load_more_contacts')).width('100%').enabled(!this.loading)
              .fontColor(accentColor(this.accentTheme)).backgroundColor(Color.Transparent)
              .onClick((): void => { this.load(true); })
          }
        }
        ListItem() { Column() {} }.height(this.bottomInset + this.metrics.cardGap).accessibilityLevel('no')
      }.id('wharmony_contacts_list').width('100%').height('100%').layoutWeight(this.asSheet ? 1 : 0)
        .padding({ left: $r('app.float.chat_page_padding'), right: $r('app.float.chat_page_padding') })
        .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true }).clipContent(ContentClipMode.SAFE_AREA).clip(false)
  }
  build() {
    if (this.selectMembers) {
      Column({ space: $r('app.float.chat_item_gap') }) {
        this.searchHeader()
        Row() {
          Text($r('app.string.group_members_selected', this.selectedMembers.length))
            .fontSize($r('app.float.body_size')).fontColor($r('app.color.text_secondary')).layoutWeight(1)
          Button($r('app.string.group_members_done')).id('wharmony_group_members_done').onClick(this.onClose)
        }.width('100%').padding({ left: $r('app.float.chrome_page_margin'), right: $r('app.float.chrome_page_margin') })
        this.contactList()
      }.id('wharmony_group_member_picker').width('100%').height('100%')
    } else if (this.asSheet) {
      Column({ space: $r('app.float.chat_item_gap') }) {
        Row() {
          Text(this.forCall ? $r('app.string.select_call_contact') : $r('app.string.new_conversation'))
            .fontSize($r('app.float.ios_compact_title_size')).fontWeight(FontWeight.Bold).fontColor($r('app.color.ios_ink')).layoutWeight(1)
          Button({ type: ButtonType.Circle }) { SymbolGlyph($r('sys.symbol.xmark')).fontSize($r('app.float.chat_icon_size')).fontColor([$r('app.color.ios_ink')]) }
            .id('wharmony_ios_contacts_close').width($r('app.float.ios_header_control')).height($r('app.float.ios_header_control'))
            .backgroundColor($r('app.color.ios_control_surface')).accessibilityText($r('app.string.cancel_action')).onClick(this.onClose)
        }.width('100%').padding({ left: $r('app.float.ios_group_margin'), right: $r('app.float.ios_group_margin') })
        this.searchHeader()
        this.contactList()
      }.id('wharmony_ios_contacts_sheet').width('100%').height('100%').padding({ top: $r('app.float.card_gap') })
        .backgroundColor(Color.Transparent)
    } else {
    HdsNavDestination() {
      Stack({ alignContent: Alignment.TopStart }) { applicationPageBackground(); this.contactList(); }.width('100%').height('100%')
    }.titleMode(HdsNavDestinationTitleMode.MINI).hideBackButton(false)
      .titleBar(this.titleOptions())
      .bindToScrollable([this.scroller]).backgroundColor(Color.Transparent)
      .systemBarStyle(chromeSystemBarStyle(this.darkAppearance), chromeSystemBarStyle(this.darkAppearance))
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
    }
  }
}
