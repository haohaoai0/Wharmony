import { SettingsDestination } from './SettingsDestination';
import { SettingsGroup, SettingsDivider, SettingsFootnote } from './SettingsPrimitives';
import { settingsCanvas, settingsPagePadding } from '../theme/PresentationTheme';
import { APP_ACCENT_KEY, APP_ACCENTS, AccentOption, accentColor, accentTint } from '../theme/AccentColors';
import { BottomBuilderShowType, HdsNavigationTitleBarOptions, HdsNavDestination, HdsNavDestinationTitleMode } from '@kit.UIDesignKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { chromeTitleStyle, chromeSystemBarStyle, ChromeMetrics, surfaceLight } from '../theme/WharmonyChrome';
import { SettingsRow } from './SettingsRow';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { ControlMaterialCache, materialSurfaceColor, OverlayMaterialCache, SystemMaterialUtil } from '../theme/SystemMaterial';
import { accountSettingsService } from '../services/AccountSettingsService';
import { accountHeaderStore, AccountHeaderData } from '../services/AccountHeaderStore';
import { materialSettingsStore } from '../services/MaterialSettingsStore';
import { OwnProfile } from '../models/AccountSettingsModels';
import { OwnPhoto } from '../services/ProfilePhotoService';
import { ConversationAvatar } from './ConversationAvatar';

interface AccountSettingsItem {
  id: string;
  label: Resource;
  caption: ResourceStr;
  icon: Resource;
}

@Component
export struct AccountPages {
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp('wharmony.dark_appearance') darkAppearance: boolean = false;
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @Prop page: string = 'settings';
  @Prop @Watch('connectionChanged') connected: boolean = false;
  @Prop preview: boolean = false;
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State searchVisible: boolean = false;
  @State query: string = '';
  @State headerCollapsed: boolean = false;
  @State profileName: string = '';
  @State profileAbout: string = '';
  @State profilePhotoUrl: string = '';
  @State profileLoaded: boolean = false;
  @State heroPullOffset: number = 0;
  @State heroRefreshing: boolean = false;
  @State statusMenuVisible: boolean = false;
  @State statusSaving: boolean = false;
  paths: NavPathStack = new NavPathStack();
  onReconnect: () => void = (): void => {};
  onLink: (url: string) => void = (): void => {};
  onChatThemes: () => void = (): void => {};
  private scroller: Scroller = new Scroller();
  private searchMaterial: ControlMaterialCache = new ControlMaterialCache();
  private statusMaterial: ControlMaterialCache = new ControlMaterialCache();
  private menuMaterial: OverlayMaterialCache = new OverlayMaterialCache();
  private searchBuilder: CustomBuilder = (): void => { this.searchHeader(); };
  private coverContentHeight: number = 120;
  private avatarSize: number = 128;
  private bubbleHeight: number = 40;
  private bubbleGap: number = 8;
  private metrics: ChromeMetrics = new ChromeMetrics();
  private profileVisible: boolean = false;
  private profileGeneration: number = 0;
  private entries: AccountSettingsItem[] = [
    { id: 'habit', label: $r('app.string.interface_habit_title'), caption: $r('app.string.interface_habit_caption'), icon: $r('sys.symbol.square_grid_2x2') },
    { id: 'devices', label: $r('app.string.linked_devices'), caption: $r('app.string.linked_devices_caption'), icon: $r('sys.symbol.computer') },
    { id: 'account', label: $r('app.string.settings_account'), caption: $r('app.string.settings_account_caption'), icon: $r('sys.symbol.key') },
    { id: 'privacy', label: $r('app.string.settings_privacy'), caption: $r('app.string.settings_privacy_caption'), icon: $r('sys.symbol.lock') },
    { id: 'lists', label: $r('app.string.settings_lists'), caption: $r('app.string.settings_lists_caption'), icon: $r('sys.symbol.list_square') },
    { id: 'chats', label: $r('app.string.settings_chats'), caption: $r('app.string.settings_chats_caption'), icon: $r('sys.symbol.message') },
    { id: 'notifications', label: $r('app.string.settings_notifications'), caption: $r('app.string.settings_notifications_caption'), icon: $r('sys.symbol.bell') },
    { id: 'storage', label: $r('app.string.settings_storage'), caption: $r('app.string.settings_storage_caption'), icon: $r('sys.symbol.circle_dashed') },
    { id: 'parental', label: $r('app.string.settings_parental'), caption: $r('app.string.settings_parental_caption'), icon: $r('sys.symbol.person_shield') },
    { id: 'accessibility', label: $r('app.string.settings_accessibility'), caption: $r('app.string.settings_accessibility_caption'), icon: $r('sys.symbol.visual_accessibility') },
    { id: 'language', label: $r('app.string.settings_language'), caption: $r('app.string.settings_language_caption'), icon: $r('sys.symbol.worldclock') },
    { id: 'help', label: $r('app.string.settings_help'), caption: $r('app.string.settings_help_caption'), icon: $r('sys.symbol.questionmark_circle') },
    { id: 'invite', label: $r('app.string.invite_friends'), caption: '', icon: $r('sys.symbol.person_2') }
  ];

  aboutToAppear(): void {
    this.metrics.load(this.getUIContext());
    try {
      const manager = this.getUIContext().getHostContext()?.resourceManager;
      if (manager !== undefined) {
        this.coverContentHeight = this.getUIContext().px2vp(manager.getNumber($r('app.float.settings_cover_content_height').id));
        this.avatarSize = this.getUIContext().px2vp(manager.getNumber($r('app.float.settings_header_avatar').id));
        this.bubbleHeight = this.getUIContext().px2vp(manager.getNumber($r('app.float.settings_status_height').id));
        this.bubbleGap = this.getUIContext().px2vp(manager.getNumber($r('app.float.settings_status_gap').id));
      }
    } catch (error) { /* Resource defaults retain the same reference geometry. */ }
  }
  private connectionChanged(): void {
    if (this.connected && this.profileVisible && this.page === 'settings') { this.loadProfileHeader(); }
  }
  private async loadProfileHeader(): Promise<void> {
    if (!this.profileVisible || this.preview || !this.connected || this.page !== 'settings') { return; }
    const generation: number = ++this.profileGeneration;
    try {
      const header: AccountHeaderData = await accountHeaderStore.load();
      if (!this.profileVisible || generation !== this.profileGeneration) { return; }
      const profile: OwnProfile = header.profile;
      const photo: OwnPhoto = header.photo;
      this.profileName = profile.name;
      this.profileAbout = profile.about ?? '';
      this.profileLoaded = true;
      this.profilePhotoUrl = photo.state === 'found' ? photo.url : '';
    } catch (error) { /* The edit page exposes the detailed account error. */ }
  }
  private coverHeight(): number { return this.topInset + this.metrics.titleHeight + this.coverContentHeight; }
  private heroScale(): number {
    return 1 + Math.max(0, this.heroPullOffset) / Math.max(1, this.coverHeight());
  }
  private filteredItems(): AccountSettingsItem[] {
    const term = this.query.trim().toLowerCase();
    if (term.length === 0) { return this.entries; }
    return this.entries.filter((item: AccountSettingsItem): boolean => {
      try { return (this.getUIContext().getHostContext()?.resourceManager.getStringSync(item.label.id) ?? '').toLowerCase().includes(term); }
      catch (error) { return false; }
    });
  }
  private selectSetting(id: string): void {
    if (id === 'habit') { this.paths.pushPathByName('InterfaceHabit', ''); }
    else if (id === 'chats') { this.paths.pushPathByName('ChatSettings', ''); }
    else if (id === 'language') { this.paths.pushPathByName('LanguageSettings', ''); }
    else if (id === 'accessibility') { this.paths.pushPathByName('AccessibilitySettings', ''); }
    else if (id === 'privacy') { this.paths.pushPathByName('PrivacySettings', ''); }
    else if (id === 'lists') { this.paths.pushPathByName('ChatLists', ''); }
    else if (id === 'storage') { this.paths.pushPathByName('StorageSettings', ''); }
    else if (id === 'help') { this.paths.pushPathByName('HelpSettings', ''); }
    else if (id === 'invite') { this.paths.pushPathByName('InviteFriends', ''); }
    else if (id === 'devices') { this.paths.pushPathByName('LinkedDevices', ''); }
    else if (id === 'notifications') { this.paths.pushPathByName('NotificationSettings', ''); }
    else if (id === 'account') { this.paths.pushPathByName('AccountSettings', ''); }
    else if (id === 'parental') { this.paths.pushPathByName('ParentalSettings', ''); }
  }
  private accentLabel(_theme: string): Resource {
    const option = APP_ACCENTS.find((entry: AccentOption): boolean => entry.id === this.accentTheme);
    return option === undefined ? $r('app.string.accent_green') : option.label;
  }
  private statusMaterialEnabled(): boolean {
    return SystemMaterialUtil.supported() && materialSettingsStore.snapshot().profileStatusEnabled;
  }
  private text(value: Resource): string {
    try { return this.getUIContext().getHostContext()?.resourceManager.getStringSync(value.id) ?? ''; }
    catch (error) { return ''; }
  }
  private toast(message: Resource): void {
    try { this.getUIContext().getPromptAction().showToast({ message: message }); }
    catch (error) { /* The settings page may be leaving. */ }
  }
  private async updateStatus(value: string): Promise<void> {
    this.statusMenuVisible = false;
    if (this.statusSaving || value === this.profileAbout) { return; }
    this.statusSaving = true;
    try {
      const profile: OwnProfile = await accountSettingsService.about(value);
      this.profileAbout = profile.about ?? '';
      this.profileLoaded = true;
      this.toast($r('app.string.work_status_saved'));
    } catch (error) {
      this.toast($r('app.string.work_status_failed'));
    } finally {
      this.statusSaving = false;
    }
  }
  @Builder
  private statusMenu() {
    Menu() {
      MenuItem({ content: this.profileAbout.length > 0 ? this.profileAbout : $r('app.string.set_about') })
        .enabled(false)
      MenuItem({ content: $r('app.string.work_status_available') }).id('wharmony_work_status_available')
        .enabled(!this.statusSaving).onClick((): void => { this.updateStatus(this.text($r('app.string.work_status_available'))); })
      MenuItem({ content: $r('app.string.work_status_busy') }).id('wharmony_work_status_busy')
        .enabled(!this.statusSaving).onClick((): void => { this.updateStatus(this.text($r('app.string.work_status_busy'))); })
      MenuItem({ content: $r('app.string.work_status_meeting') }).id('wharmony_work_status_meeting')
        .enabled(!this.statusSaving).onClick((): void => { this.updateStatus(this.text($r('app.string.work_status_meeting'))); })
      MenuItem({ content: $r('app.string.work_status_focus') }).id('wharmony_work_status_focus')
        .enabled(!this.statusSaving).onClick((): void => { this.updateStatus(this.text($r('app.string.work_status_focus'))); })
      MenuItem({ content: $r('app.string.work_status_rest') }).id('wharmony_work_status_rest')
        .enabled(!this.statusSaving).onClick((): void => { this.updateStatus(this.text($r('app.string.work_status_rest'))); })
      MenuItem({ content: $r('app.string.work_status_custom') }).id('wharmony_work_status_custom')
        .enabled(!this.statusSaving).onClick((): void => {
          this.statusMenuVisible = false;
          this.paths.pushPathByName('Profile', '');
        })
      MenuItem({ content: $r('app.string.work_status_clear') }).id('wharmony_work_status_clear')
        .enabled(!this.statusSaving && this.profileAbout.length > 0).onClick((): void => { this.updateStatus(''); })
    }
  }
  @Builder
  private searchHeader() {
    Search({ value: this.query, placeholder: $r('app.string.search_settings') })
      .id('wharmony_settings_search_field').height($r('app.float.chat_action_height'))
      .fontColor($r('app.color.text_primary')).backgroundColor(materialSurfaceColor($r('app.color.input_background')))
      .attributeModifier(this.searchMaterial.control(this.materialRevision))
      .margin({ left: $r('app.float.chrome_page_margin'), right: $r('app.float.chrome_page_margin') })
      .onChange((value: string): void => { this.query = value; })
  }
  private titleOptions(): HdsNavigationTitleBarOptions {
    const settings = this.page === 'settings';
    const options: HdsNavigationTitleBarOptions = {
      avoidLayoutSafeArea: true, style: chromeTitleStyle(settings && !this.headerCollapsed && !this.searchVisible, this.materialRevision),
      content: {
        title: { mainTitle: settings ? (this.headerCollapsed || this.searchVisible ? $r('app.string.settings_title') : '') :
          this.page === 'profile' ? $r('app.string.profile_title') : this.page === 'chats' ? $r('app.string.settings_chats') : $r('app.string.account_and_about') },
        menu: settings ? { maxCount: 3, value: [
          { content: { icon: $r('sys.symbol.magnifyingglass'), label: $r('app.string.search_settings'), componentId: 'wharmony_settings_search',
            action: (): void => { this.searchVisible = !this.searchVisible; if (!this.searchVisible) { this.query = ''; } } } },
          { content: { icon: $r('sys.symbol.qrcode'), label: $r('app.string.profile_qr'), componentId: 'wharmony_settings_qr',
            action: (): void => { this.paths.pushPathByName('ProfileQr', ''); } } },
          { content: { icon: $r('sys.symbol.square_and_pencil'), label: $r('app.string.edit_profile'), componentId: 'wharmony_settings_edit',
            action: (): void => { this.paths.pushPathByName('Profile', ''); } } }
        ] } : undefined,
        bottomBuilder: settings && this.searchVisible ? { builder: this.searchBuilder, height: this.metrics.searchToolsHeight,
          showType: BottomBuilderShowType.DIRECTLY_SHOW } : undefined
      }
    };
    if (deviceInfo.apiAvailable('26.0.0')) {
      if (options.content?.bottomBuilder !== undefined) { options.content.bottomBuilder.builderContent = { builder: this.searchBuilder, updated: false }; }
    }
    return options;
  }
  @Builder
  private settingsRows() {
    ForEach(this.filteredItems(), (item: AccountSettingsItem) => {
      SettingsRow({ label: item.label, subtitle: item.caption, symbol: item.icon, showChevron: false, officialStyle: true,
        controlId: item.id === 'chats' ? 'wharmony_open_chats' : 'wharmony_setting_' + item.id,
        onAction: (): void => { this.selectSetting(item.id); } })
    }, (item: AccountSettingsItem): string => item.id)
  }
  @Builder
  private accountCenter() {
    Column() {
      Divider().color($r('app.color.chat_divider'))
      SettingsRow({ label: $r('app.string.settings_account_center'), subtitle: $r('app.string.settings_account_center_caption'),
        symbol: $r('sys.symbol.link'), showChevron: false, officialStyle: true,
        controlId: 'wharmony_account_center', onAction: (): void => { this.paths.pushPathByName('MetaAccountSettings', ''); } })
      Divider().color($r('app.color.chat_divider'))
    }.width('100%').margin({ top: $r('app.float.content_gap') })
  }
  @Builder
  private settingsBackdrop() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.profilePhotoUrl.length > 0) {
        Image(this.profilePhotoUrl).width('100%').height('100%').objectFit(ImageFit.Cover)
          .blur(30)
      } else {
        Column().width('100%').height('100%').linearGradient({ angle: 145,
          colors: [[accentTint(this.accentTheme), 0], [$r('app.color.settings_cover_background'), 1]] })
        Column().width($r('app.float.settings_placeholder_disc_vp')).height($r('app.float.settings_placeholder_disc_vp'))
          .borderRadius($r('app.float.settings_placeholder_disc_vp')).backgroundColor(accentColor(this.accentTheme))
          .opacity(0.28).blur(34)
        SymbolGlyph($r('sys.symbol.person_crop_circle_fill')).fontSize(this.coverContentHeight)
          .fontColor([accentColor(this.accentTheme)]).opacity(0.42).blur(20)
      }
      Column().width('100%').height('100%').linearGradient({ angle: 180,
        colors: [[Color.Transparent, 0], [$r('app.color.settings_hero_scrim'), 1]] })
    }.id('wharmony_settings_cover').width('100%').height(this.coverHeight() + this.avatarSize / 2)
      .backgroundColor($r('app.color.settings_cover_background'))
      .clip(true).renderGroup(true)
      .scale({ x: this.heroScale(), y: this.heroScale(), centerX: '50%', centerY: 0 })
      .hitTestBehavior(HitTestMode.None)
  }
  @Builder
  private settingsContent() {
    if (this.searchVisible) {
      Column() { this.settingsRows() }.width('100%')
        .padding({ left: $r('app.float.chrome_page_margin'), right: $r('app.float.chrome_page_margin'),
          top: this.topInset + this.metrics.titleHeight + this.metrics.searchToolsHeight + this.metrics.cardGap,
          bottom: this.bottomInset + this.metrics.sectionGap })
    } else {
      Stack({ alignContent: Alignment.Top }) {
        Column().width('100%').height(this.coverHeight() + this.avatarSize / 2)
          .backgroundColor(Color.Transparent).hitTestBehavior(HitTestMode.None)
        Column() {
          Blank().height(this.coverHeight())
          Column() {
            Blank().height(this.avatarSize / 2 + 12)
            Button({ type: ButtonType.Normal, stateEffect: true }) {
              Row({ space: $r('app.float.chat_item_gap') }) {
                Text(this.profileLoaded && this.profileName.length > 0 ? this.profileName : $r('app.string.my_profile'))
                  .fontSize($r('app.float.settings_account_name_size')).fontColor($r('app.color.text_primary'))
                SymbolGlyph($r('sys.symbol.chevron_right')).fontSize($r('app.float.body_size')).fontColor([$r('app.color.text_secondary')])
              }
            }.id('wharmony_manage_account').backgroundColor(Color.Transparent)
              .onClick((): void => { this.paths.pushPathByName('AccountSettings', ''); })
              .margin({ bottom: $r('app.float.section_gap') })
            Column() { this.settingsRows() }.width('100%')
              .padding({ left: $r('app.float.chrome_page_margin'), right: $r('app.float.chrome_page_margin') })
            this.accountCenter()
            Blank().height(this.bottomInset + 24)
          }.id('wharmony_settings_panel').width('100%').backgroundColor(settingsCanvas())
            .borderRadius({ topLeft: $r('app.float.card_radius'), topRight: $r('app.float.card_radius') })
        }.width('100%')
        Column() {
          Stack() {
            if (this.statusMaterialEnabled()) {
              Toggle({ type: ToggleType.Button, isOn: false })
                .width(LayoutPolicy.matchParent).height(LayoutPolicy.matchParent)
                .borderRadius($r('app.float.settings_status_height')).backgroundColor(Color.Transparent)
                .focusable(false).accessibilityLevel('no').hitTestBehavior(HitTestMode.None)
                .attributeModifier(this.statusMaterial.profileStatus(this.materialRevision))
            }
            Button(this.profileLoaded && this.profileAbout.length > 0 ? this.profileAbout : $r('app.string.set_about'))
              .id('wharmony_settings_status').height($r('app.float.settings_status_height'))
              .padding({ left: $r('app.float.chrome_page_margin'), right: $r('app.float.chrome_page_margin') })
              .backgroundColor(Color.Transparent)
              .fontColor($r('app.color.text_primary')).fontSize($r('app.float.body_size'))
              .visualEffect(surfaceLight())
              .enabled(!this.statusSaving)
              .onClick((): void => { this.statusMenuVisible = !this.statusMenuVisible; })
              .bindMenu(this.statusMenuVisible, this.statusMenu(), this.menuMaterial.menu({ placement: Placement.Bottom,
                onDisappear: (): void => { this.statusMenuVisible = false; } }, this.materialRevision))
          }.height($r('app.float.settings_status_height'))
            .backgroundColor(this.statusMaterialEnabled() ? Color.Transparent : $r('app.color.surface'))
            .borderRadius($r('app.float.settings_status_height')).clip(false)
          Blank().height($r('app.float.settings_status_gap'))
          Stack() {
            ConversationAvatar({ title: this.profileName, photoUrl: this.profilePhotoUrl,
              avatarSize: $r('app.float.settings_header_avatar') })
          }.id('wharmony_open_profile').width($r('app.float.settings_header_avatar')).height($r('app.float.settings_header_avatar'))
            .backgroundColor(accentTint(this.accentTheme))
            .border({ width: $r('app.float.settings_avatar_border'), color: $r('app.color.page_background') })
            .borderRadius($r('app.float.settings_header_avatar')).clip(true)
            .accessibilityText($r('app.string.open_my_profile'))
            .onClick((): void => { this.paths.pushPathByName('Profile', ''); })
        }.width('100%').position({ x: 0, y: this.coverHeight() - this.avatarSize / 2 - this.bubbleHeight - this.bubbleGap })
          .hitTestBehavior(HitTestMode.Transparent)
      }.width('100%')
    }
  }
  @Builder
  private chatSettingsContent() {
    Column({ space: $r('app.float.settings_group_gap') }) {
      SettingsGroup({ title: $r('app.string.settings_section_appearance') }) {
        SettingsRow({ grouped: true, label: $r('app.string.chat_themes_title'), controlId: 'wharmony_open_themes',
          onAction: this.onChatThemes })
        SettingsDivider()
        SettingsRow({ grouped: true, label: $r('app.string.app_accent_title'), value: this.accentLabel(this.accentTheme), controlId: 'wharmony_open_app_theme',
          onAction: (): void => { this.paths.pushPathByName('AppTheme', ''); } })
        SettingsDivider()
        SettingsRow({ grouped: true, label: $r('app.string.material_settings_title'), controlId: 'wharmony_open_materials',
          onAction: (): void => { this.paths.pushPathByName('MaterialSettings', ''); } })
      }
      SettingsGroup({ title: $r('app.string.settings_section_chat') }) {
        SettingsRow({ grouped: true, label: $r('app.string.settings_chat_input'), controlId: 'wharmony_open_chat_input',
          onAction: (): void => { this.paths.pushPathByName('ChatInputSettings', ''); } })
        SettingsDivider()
        SettingsRow({ grouped: true, label: $r('app.string.chat_history_title'), controlId: 'wharmony_open_history',
          onAction: (): void => { this.paths.pushPathByName('ChatHistory', ''); } })
      }
    }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
      .padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
  }
  @Builder
  private aboutContent() {
    Column({ space: $r('app.float.settings_group_gap') }) {
      Column({ space: $r('app.float.settings_hero_gap') }) {
        Image($r('app.media.wharmony_mark')).width($r('app.float.mark_size')).height($r('app.float.mark_size'))
        Text($r('app.string.brand_name')).fontSize($r('app.float.settings_hero_title_size')).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        Text(this.preview ? $r('app.string.ui_preview_caption') : this.connected ? $r('app.string.chat_connected') : $r('app.string.chat_offline'))
          .id('wharmony_linked_account_status').fontSize($r('app.float.settings_caption_size')).fontColor($r('app.color.text_secondary'))
      }.width('100%').padding($r('app.float.settings_hero_inset'))
      if (!this.preview && !this.connected) {
        SettingsGroup() {
          SettingsRow({ grouped: true, accent: true, label: $r('app.string.chat_reconnect'), onAction: this.onReconnect })
        }
      }
      SettingsFootnote({ text: $r('app.string.chat_text_scope') })
      SettingsFootnote({ text: $r('app.string.chat_read_scope') })
      SettingsFootnote({ text: $r('app.string.local_storage_development') })
      SettingsFootnote({ text: $r('app.string.process_delivery_caption') })
    }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
      .padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
  }
  build() {
    if (this.page !== 'settings') {
      SettingsDestination({ title: this.page === 'chats' ? $r('app.string.settings_chats') : $r('app.string.account_and_about'), scroller: this.scroller }) {
        Scroll(this.scroller) {
          if (this.page === 'chats') { this.chatSettingsContent() } else { this.aboutContent() }
        }.id('wharmony_' + this.page + '_page').width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
      }
    } else {
    HdsNavDestination() {
      Stack({ alignContent: Alignment.TopStart }) {
        if (this.page === 'settings' && !this.searchVisible) { this.settingsBackdrop() }
        Refresh({ refreshing: $$this.heroRefreshing }) {
          Scroll(this.scroller) {
            if (this.page === 'settings') { this.settingsContent() }
            else if (this.page === 'chats') { this.chatSettingsContent() }
            else if (this.page === 'about') { this.aboutContent() }
            else { this.aboutContent() }
          }.id('wharmony_' + this.page + '_page').width('100%').height('100%').scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true }).clipContent(ContentClipMode.SAFE_AREA).clip(false)
            .onDidScroll((): void => {
              if (this.page === 'settings') {
                const collapsed = this.scroller.currentOffset().yOffset > this.coverContentHeight;
                if (collapsed !== this.headerCollapsed) { this.headerCollapsed = collapsed; }
              }
            })
        }.width('100%').height('100%').refreshOffset(1000).pullDownRatio(1)
          .onOffsetChange((offset: number): void => {
            this.heroPullOffset = this.page === 'settings' && !this.searchVisible ? offset : 0;
          })
      }.width('100%').height('100%').backgroundColor(settingsCanvas())
    }.titleMode(HdsNavDestinationTitleMode.MINI).hideBackButton(false)
      .titleBar(this.titleOptions()).bindToScrollable([this.scroller]).backgroundColor(settingsCanvas())
      .systemBarStyle(chromeSystemBarStyle(this.darkAppearance), chromeSystemBarStyle(this.darkAppearance))
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
      .onShown((): void => {
        this.profileVisible = true;
        if (this.page === 'settings') { this.loadProfileHeader(); }
      })
      .onHidden((): void => {
        this.profileVisible = false;
        this.profileGeneration++;
        this.heroPullOffset = 0;
      })
    }
  }
}
