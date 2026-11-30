import { SettingsDestination } from './SettingsDestination';
import { SettingsGroup, SettingsDivider, SettingsFootnote, SettingsHero } from './SettingsPrimitives';
import { settingsPagePadding } from '../theme/PresentationTheme';
import { common } from '@kit.AbilityKit';
import { systemShare } from '@kit.ShareKit';
import { accountSettingsService } from '../services/AccountSettingsService';
import { ChromeMetrics } from '../theme/WharmonyChrome';
import { APP_ACCENT_KEY } from '../theme/AccentColors';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { SettingsRow } from './SettingsRow';

@Component
export struct AccountControlPage {
  @Prop page: string = 'account';
  @Prop preview: boolean = false;
  @Prop connected: boolean = false;
  onOpen: (route: string) => void = (): void => {};
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp('wharmony.dark_appearance') darkAppearance: boolean = false;
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State busy: boolean = false;
  @State failed: boolean = false;
  @State invite: string = 'https://www.whatsapp.com/download';
  private alive: boolean = false;
  private scroller: Scroller = new Scroller();
  private metrics: ChromeMetrics = new ChromeMetrics();
  aboutToAppear(): void { this.alive = true; this.metrics.load(this.getUIContext()); }
  aboutToDisappear(): void { this.alive = false; }
  private title(): Resource {
    if (this.page === 'help') { return $r('app.string.settings_help'); }
    if (this.page === 'invite') { return $r('app.string.invite_friends'); }
    if (this.page === 'parental') { return $r('app.string.settings_parental'); }
    if (this.page === 'meta') { return $r('app.string.settings_account_center'); }
    return $r('app.string.settings_account');
  }
  private async external(url: string): Promise<void> {
    if (this.busy) { return; } this.busy = true; this.failed = false;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await context.startAbility({ action: 'ohos.want.action.viewData', uri: url });
    } catch (error) { if (this.alive) { this.failed = true; } }
    finally { if (this.alive) { this.busy = false; } }
  }
  private async share(contact: boolean): Promise<void> {
    if (this.busy) { return; } this.busy = true; this.failed = false;
    try {
      let url = 'https://www.whatsapp.com/download';
      if (contact) {
        if (this.preview || !this.connected) { throw new Error('ACCOUNT_NOT_LINKED'); }
        const profile = await accountSettingsService.profile();
        if (!/^[1-9][0-9]{5,14}$/.test(profile.phone)) { throw new Error('INVALID_OWN_PHONE'); }
        url = 'https://wa.me/' + profile.phone;
      }
      if (!this.alive) { return; }
      this.invite = url;
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const data = new systemShare.SharedData({ utd: 'general.hyperlink', content: url });
      const options: systemShare.ShareControllerOptions = {};
      await new systemShare.ShareController(data).show(context, options);
    } catch (error) { if (this.alive) { this.failed = true; } }
    finally { if (this.alive) { this.busy = false; } }
  }
  build() {
    SettingsDestination({ title: this.title(), scroller: this.scroller }) {
      Scroll(this.scroller) {
        Column({ space: $r('app.float.settings_group_gap') }) {
          if (this.page === 'account') {
            SettingsGroup({ title: $r('app.string.settings_section_account'), footer: $r('app.string.account_client_scope') }) {
              SettingsRow({ grouped: true, label: $r('app.string.local_accounts_title'), controlId: 'wharmony_account_manage',
                onAction: (): void => { this.onOpen('LocalAccounts'); } })
              SettingsDivider()
              SettingsRow({ grouped: true, label: $r('app.string.profile_title'), controlId: 'wharmony_account_profile', onAction: (): void => { this.onOpen('Profile'); } })
              SettingsDivider()
              SettingsRow({ grouped: true, label: $r('app.string.settings_privacy'), controlId: 'wharmony_account_privacy', onAction: (): void => { this.onOpen('PrivacySettings'); } })
              SettingsDivider()
              SettingsRow({ grouped: true, label: $r('app.string.linked_devices'), controlId: 'wharmony_account_devices', onAction: (): void => { this.onOpen('LinkedDevices'); } })
              SettingsDivider()
              SettingsRow({ grouped: true, label: $r('app.string.privacy_blocked'), controlId: 'wharmony_account_blocked', onAction: (): void => { this.onOpen('BlockedContacts'); } })
            }
            SettingsFootnote({ text: this.preview ? $r('app.string.settings_account_required') : this.connected ? $r('app.string.chat_connected') : $r('app.string.chat_offline'), controlId: 'wharmony_account_connection' })
          } else if (this.page === 'invite') {
            SettingsHero({ symbol: $r('sys.symbol.person_2'), title: $r('app.string.invite_friends'), caption: $r('app.string.invite_share_scope') })
            SettingsGroup() {
              SettingsRow({ grouped: true, accent: true, label: $r('app.string.invite_share_download'), controlId: 'wharmony_invite_share',
                interactable: !this.busy, onAction: (): void => { this.share(false); } })
              SettingsDivider()
              SettingsRow({ grouped: true, label: $r('app.string.invite_share_contact'), controlId: 'wharmony_invite_contact',
                interactable: !this.busy && !this.preview && this.connected, onAction: (): void => { this.share(true); } })
            }
            SettingsFootnote({ text: this.invite, controlId: 'wharmony_invite_link' })
          } else {
            if (this.page === 'parental' || this.page === 'meta') {
              SettingsHero({ symbol: this.page === 'parental' ? $r('sys.symbol.person_shield') : $r('sys.symbol.link'), title: this.title() })
              SettingsFootnote({ text: this.page === 'parental' ? $r('app.string.parental_client_scope') : $r('app.string.meta_client_scope'),
                controlId: 'wharmony_official_management_scope' })
            } else {
              SettingsHero({ symbol: $r('sys.symbol.questionmark_circle'), title: $r('app.string.brand_name') })
            }
            SettingsGroup() {
              SettingsRow({ grouped: true, label: $r('app.string.help_official_center'), controlId: 'wharmony_help_faq', interactable: !this.busy,
                onAction: (): void => { this.external('https://faq.whatsapp.com/'); } })
              SettingsDivider()
              SettingsRow({ grouped: true, label: $r('app.string.help_privacy_policy'), controlId: 'wharmony_help_privacy', interactable: !this.busy,
                onAction: (): void => { this.external('https://www.whatsapp.com/legal/privacy-policy'); } })
            }
            SettingsGroup() {
              SettingsRow({ grouped: true, label: $r('app.string.account_and_about'), controlId: 'wharmony_help_about', interactable: !this.busy,
                onAction: (): void => { this.onOpen('About'); } })
            }
          }
          if (this.busy) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
          if (this.failed) { SettingsFootnote({ text: $r('app.string.settings_external_failed'), controlId: 'wharmony_account_action_error', error: true }) }
        }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
          .padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
      }.id('wharmony_account_' + this.page + '_page').width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
    }
  }
}
