import { accountSettingsService } from '../services/AccountSettingsService';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { APP_ACCENT_KEY, accentColor, accentTint } from '../theme/AccentColors';
import { cardSurfaceBlur } from '../theme/SystemMaterial';

interface IosSetting { route: string; label: Resource; icon: Resource; available: boolean; }

@Component
export struct IosSettingsHome {
  @Prop preview: boolean = false;
  @Prop @Watch('connectionChanged') connected: boolean = false;
  @Prop linked: boolean = true;
  @Prop query: string = '';
  @Prop topPadding: number = 0;
  @Prop bottomPadding: number = 0;
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @StorageProp('wharmony.dark_appearance') dark: boolean = false;
  @State profileName: string = '';
  @State profileAbout: string = '';
  @State photoUrl: string = '';
  @State loading: boolean = false;
  @State failed: boolean = false;
  scroller: Scroller = new Scroller();
  onOpen: (route: string) => void = (): void => {};
  onLink: () => void = (): void => {};
  onName: (name: string) => void = (): void => {};
  onCollapsed: (collapsed: boolean) => void = (): void => {};
  private alive: boolean = false;
  private generation: number = 0;
  private reloadPending: boolean = false;
  private groupOne: IosSetting[] = [
    { route: 'ChatLists', label: $r('app.string.settings_lists'), icon: $r('sys.symbol.list_square'), available: true },
    { route: 'StarredMessages', label: $r('app.string.starred_messages'), icon: $r('sys.symbol.star'), available: true },
    { route: '', label: $r('app.string.new_broadcast'), icon: $r('sys.symbol.speaker_wave_2'), available: false },
    { route: 'LinkedDevices', label: $r('app.string.linked_devices'), icon: $r('sys.symbol.computer'), available: true }
  ];
  private groupTwo: IosSetting[] = [
    { route: 'AccountSettings', label: $r('app.string.settings_account'), icon: $r('sys.symbol.key'), available: true },
    { route: 'PrivacySettings', label: $r('app.string.settings_privacy'), icon: $r('sys.symbol.lock'), available: true },
    { route: 'ChatSettings', label: $r('app.string.settings_chats'), icon: $r('sys.symbol.message'), available: true },
    { route: 'NotificationSettings', label: $r('app.string.settings_notifications'), icon: $r('sys.symbol.bell'), available: true },
    { route: 'StorageSettings', label: $r('app.string.settings_storage'), icon: $r('sys.symbol.circle_dashed'), available: true },
    { route: 'ParentalSettings', label: $r('app.string.settings_parental'), icon: $r('sys.symbol.person_shield'), available: true }
  ];
  private groupThree: IosSetting[] = [
    { route: 'InterfaceHabit', label: $r('app.string.interface_habit_title'), icon: $r('sys.symbol.square_grid_2x2'), available: true },
    { route: 'LanguageSettings', label: $r('app.string.settings_language'), icon: $r('sys.symbol.worldclock'), available: true },
    { route: 'AccessibilitySettings', label: $r('app.string.settings_accessibility'), icon: $r('sys.symbol.visual_accessibility'), available: true },
    { route: 'HelpSettings', label: $r('app.string.settings_help'), icon: $r('sys.symbol.questionmark_circle'), available: true },
    { route: 'InviteFriends', label: $r('app.string.invite_friends'), icon: $r('sys.symbol.person_2'), available: true },
    { route: 'MetaAccountSettings', label: $r('app.string.settings_account_center'), icon: $r('sys.symbol.link'), available: true }
  ];
  aboutToAppear(): void { this.alive = true; this.load(); }
  aboutToDisappear(): void { this.alive = false; this.generation++; }
  private connectionChanged(): void {
    this.generation++; this.reloadPending = true;
    if (!this.connected) { this.profileName = ''; this.profileAbout = ''; this.photoUrl = ''; this.onName(''); }
    if (this.alive && !this.loading) { this.load(); }
  }
  private async load(): Promise<void> {
    if (this.preview || !this.connected || this.loading) { return; }
    this.reloadPending = false; this.loading = true; const generation = ++this.generation;
    try {
      const profile = await accountSettingsService.profile();
      if (!this.alive || generation !== this.generation) { return; }
      this.profileName = profile.name; this.profileAbout = profile.about ?? ''; this.failed = false; this.onName(profile.name);
      const photo = await accountSettingsService.photo();
      if (this.alive && generation === this.generation) { this.photoUrl = photo.state === 'found' ? photo.url : ''; }
    } catch (error) { if (this.alive && generation === this.generation) { this.failed = true; } }
    finally { this.loading = false; if (this.alive && this.connected && this.reloadPending) { this.load(); } }
  }
  private matches(row: IosSetting): boolean {
    if (this.query.trim().length === 0) { return true; }
    try {
      const text = this.getUIContext().getHostContext()?.resourceManager.getStringSync(row.label.id) ?? '';
      return text.toLowerCase().includes(this.query.trim().toLowerCase());
    } catch (error) { return false; }
  }
  private items(group: number): IosSetting[] {
    const source = group === 1 ? this.groupOne : group === 2 ? this.groupTwo : this.groupThree;
    return source.filter((row: IosSetting): boolean => this.matches(row));
  }
  @Builder
  private profile() {
    Column({ space: $r('app.float.ios_profile_gap') }) {
      Button(this.profileAbout.length > 0 ? this.profileAbout : $r('app.string.set_about'))
        .id('wharmony_ios_about').fontSize($r('app.float.ios_profile_about_size')).fontColor($r('app.color.ios_ink'))
        .backgroundColor(Color.Transparent)
        .backgroundBlurStyle(cardSurfaceBlur(this.materialRevision), { colorMode: this.dark ? ThemeColorMode.DARK : ThemeColorMode.LIGHT })
        .padding({ left: $r('app.float.ios_group_margin'), right: $r('app.float.ios_group_margin') })
        .borderRadius($r('app.float.ios_group_radius')).onClick((): void => { this.onOpen('Profile'); })
      Button({ type: ButtonType.Circle, stateEffect: true }) {
        if (this.photoUrl.length > 0) { Image(this.photoUrl).width('100%').height('100%').objectFit(ImageFit.Cover) }
        else if (this.profileName.length > 0) {
          Text(this.profileName.slice(0, 1)).fontSize($r('app.float.ios_profile_initial_size')).fontWeight(FontWeight.Medium).fontColor(accentColor(this.accentTheme))
        } else { SymbolGlyph($r('sys.symbol.person_fill')).fontSize($r('app.float.ios_profile_initial_size')).fontColor([accentColor(this.accentTheme)]) }
      }.id('wharmony_ios_profile').width($r('app.float.ios_profile_avatar_size')).height($r('app.float.ios_profile_avatar_size'))
        .backgroundColor(accentTint(this.accentTheme)).clip(true).onClick((): void => { this.onOpen('Profile'); })
      Text(this.profileName.length > 0 ? this.profileName : $r('app.string.ios_self_title')).id('wharmony_ios_profile_name')
        .fontSize($r('app.float.ios_profile_name_size')).fontWeight(FontWeight.Bold).fontColor($r('app.color.ios_ink'))
      if (!this.preview && !this.linked) {
        Button($r('app.string.onboarding_account_link')).id('wharmony_ios_link_account').fontColor(accentColor(this.accentTheme))
          .backgroundColor(accentTint(this.accentTheme)).onClick(this.onLink)
      }
      if (this.loading) { LoadingProgress().width($r('app.float.chat_icon_size')).height($r('app.float.chat_icon_size')) }
      if (this.failed) {
        Button($r('app.string.settings_refresh')).fontColor(accentColor(this.accentTheme)).backgroundColor(Color.Transparent)
          .onClick((): void => { this.load(); })
      }
    }.width('100%').padding({ top: $r('app.float.ios_profile_top_gap'), bottom: $r('app.float.ios_group_gap') })
  }
  @Builder
  private group(group: number) {
    if (this.items(group).length > 0) {
      Column() {
        ForEach(this.items(group), (item: IosSetting, index: number) => {
          Button({ type: ButtonType.Normal, stateEffect: true }) {
            Row({ space: $r('app.float.ios_settings_icon_gap') }) {
              SymbolGlyph(item.icon).fontSize($r('app.float.ios_settings_icon_size')).fontColor([$r('app.color.ios_ink')])
                .width($r('app.float.ios_settings_icon_width'))
              Column({ space: $r('app.float.chrome_label_gap') }) {
                Text(item.label).fontSize($r('app.float.ios_settings_text_size')).fontColor($r('app.color.ios_ink'))
                if (!item.available) { Text($r('app.string.ios_feature_not_implemented')).fontSize($r('app.float.caption_size')).fontColor($r('app.color.text_secondary')) }
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              SymbolGlyph($r('sys.symbol.chevron_right')).fontSize($r('app.float.caption_size')).fontColor([$r('app.color.ios_separator_ink')])
            }.width('100%').constraintSize({ minHeight: $r('app.float.ios_settings_row_height') })
              .padding({ left: $r('app.float.ios_group_margin'), right: $r('app.float.ios_group_margin'),
                top: $r('app.float.ios_settings_row_gap'), bottom: $r('app.float.ios_settings_row_gap') })
          }.id('wharmony_ios_setting_' + (item.route.length > 0 ? item.route : group + '_' + index)).width('100%').padding(0)
            .backgroundColor(Color.Transparent).enabled(item.available).onClick((): void => { this.onOpen(item.route); })
          if (index < this.items(group).length - 1) {
            Divider().color($r('app.color.ios_separator')).margin({ left: $r('app.float.ios_settings_divider_inset') })
          }
        }, (item: IosSetting): string => item.label.id.toString())
      }.width('100%').backgroundColor(Color.Transparent)
        .backgroundBlurStyle(cardSurfaceBlur(this.materialRevision), { colorMode: this.dark ? ThemeColorMode.DARK : ThemeColorMode.LIGHT })
        .borderRadius($r('app.float.ios_group_radius')).clip(true)
    }
  }
  build() {
    Scroll(this.scroller) {
      Column({ space: $r('app.float.ios_group_gap') }) {
        if (this.query.trim().length === 0) { this.profile() }
        this.group(1)
        this.group(2)
        this.group(3)
      }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
        .padding({ left: $r('app.float.ios_group_margin'), right: $r('app.float.ios_group_margin'), top: this.topPadding, bottom: this.bottomPadding })
    }.id('wharmony_ios_settings_home').width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
      .backgroundColor(Color.Transparent)
      .onDidScroll((): void => { this.onCollapsed(this.scroller.currentOffset().yOffset > 120); })
  }
}
