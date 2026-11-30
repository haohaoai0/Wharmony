import { SettingsRow } from './SettingsRow';
import { SettingsDestination } from './SettingsDestination';
import { SettingsGroup, SettingsDivider, SettingsFootnote, SettingsHero } from './SettingsPrimitives';
import { settingsPagePadding } from '../theme/PresentationTheme';
import { BlockedContact } from '../models/AccountSettingsModels';
import { accountSettingsService, settingsFailure } from '../services/AccountSettingsService';
import { APP_ACCENT_KEY } from '../theme/AccentColors';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { ChromeMetrics } from '../theme/WharmonyChrome';

@Component
export struct AccountDirectoryPage {
  @Prop page: string = 'devices';
  @Prop preview: boolean = false;
  @Prop @Watch('connectionChanged') connected: boolean = false;
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp('wharmony.dark_appearance') darkAppearance: boolean = false;
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State blocked: BlockedContact[] = [];
  @State devices: string[] = [];
  @State phone: string = '';
  @State loading: boolean = false;
  @State changing: boolean = false;
  @State loaded: boolean = false;
  @State hasError: boolean = false;
  @State errorMessage: Resource = $r('app.string.settings_request_failed');
  @State saved: boolean = false;
  @State refreshRequired: boolean = false;
  private alive: boolean = false;
  private visible: boolean = false;
  private reloadPending: boolean = false;
  private generation: number = 0;
  private scroller: Scroller = new Scroller();
  private metrics: ChromeMetrics = new ChromeMetrics();

  aboutToAppear(): void { this.alive = true; this.metrics.load(this.getUIContext()); }
  aboutToDisappear(): void { this.alive = false; this.generation++; this.phone = ''; }
  private connectionChanged(): void {
    if (!this.alive) { return; }
    this.generation++; this.loaded = false; this.load();
  }
  private finish(write: boolean): void {
    if (write) { this.changing = false; } else { this.loading = false; }
    if (this.alive && this.visible && this.reloadPending) { this.reloadPending = false; this.load(); }
  }
  private async load(): Promise<void> {
    if (!this.alive || !this.visible) { return; }
    if (this.loading || this.changing) { this.reloadPending = true; return; }
    this.reloadPending = false;
    if (this.preview || !this.connected) {
      this.hasError = true;
      this.errorMessage = this.preview ? $r('app.string.settings_account_required') : $r('app.string.settings_account_offline');
      return;
    }
    const generation = ++this.generation; this.loading = true;
    try {
      if (this.page === 'devices') {
        const devices = await accountSettingsService.devices();
        if (!this.alive || !this.visible || generation !== this.generation) { return; }
        this.devices = devices;
      } else {
        const blocked = await accountSettingsService.blocked();
        if (!this.alive || !this.visible || generation !== this.generation) { return; }
        this.blocked = blocked;
      }
      this.loaded = true; this.hasError = false; this.refreshRequired = false;
    } catch (error) {
      if (this.alive && this.visible && generation === this.generation) { this.hasError = true; this.errorMessage = settingsFailure(error as Error); }
    } finally { this.finish(false); }
  }
  private async change(address: string, blocked: boolean): Promise<void> {
    if (this.preview || !this.connected || this.loading || this.changing || this.refreshRequired) { return; }
    const generation = ++this.generation; this.changing = true; this.saved = false;
    try {
      const rows = await accountSettingsService.block(address, blocked);
      if (!this.alive || !this.visible || generation !== this.generation) { return; }
      this.blocked = rows; this.loaded = true; this.hasError = false; this.saved = true; this.phone = '';
    } catch (error) {
      if (this.alive && this.visible && generation === this.generation) {
        const message = (error as Error).message;
        this.refreshRequired = message.indexOf('SETTINGS_SAVED_REFRESH_FAILED') >= 0 || message.indexOf('SETTINGS_SAVE_NOT_CONFIRMED') >= 0 || message.indexOf('SETTINGS_OPERATION_PENDING') >= 0;
        this.hasError = true; this.errorMessage = settingsFailure(error as Error);
      }
    } finally { this.finish(true); }
  }
  private newAddress(): string {
    const compact = this.phone.replace(/[\s()+-]/g, '');
    return /^[1-9][0-9]{5,14}$/.test(compact) ? compact + '@s.whatsapp.net' : '';
  }
  build() {
    SettingsDestination({ title: this.page === 'devices' ? $r('app.string.linked_devices') : $r('app.string.privacy_blocked'), scroller: this.scroller,
      onVisible: (): void => { this.visible = true; this.load(); },
      onInvisible: (): void => { this.visible = false; this.generation++; this.reloadPending = true; } }) {
      Scroll(this.scroller) {
        Column({ space: $r('app.float.settings_group_gap') }) {
          if (this.page === 'devices') {
            SettingsGroup() {
              SettingsHero({ symbol: $r('sys.symbol.computer'), title: $r('app.string.settings_devices_hero_title'), caption: $r('app.string.settings_devices_scope') })
            }
          }
          if (this.hasError) { SettingsFootnote({ text: this.errorMessage, controlId: 'wharmony_account_directory_error', error: true }) }
          if (this.saved) { SettingsFootnote({ text: $r('app.string.settings_server_saved'), controlId: 'wharmony_account_directory_saved' }) }
          if (this.loading || this.changing) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
          if (this.page === 'devices') {
            if (this.devices.length > 0) {
              SettingsGroup({ title: $r('app.string.linked_devices'), footer: $r('app.string.settings_devices_scope') }) {
                ForEach(this.devices, (address: string, index: number) => {
                  if (index > 0) { SettingsDivider() }
                  Column({ space: $r('app.float.settings_caption_gap') }) {
                    Text($r('app.string.settings_device_identifier')).fontSize($r('app.float.settings_row_text_size')).fontColor($r('app.color.text_primary'))
                    Text(address).fontSize($r('app.float.settings_caption_size')).fontColor($r('app.color.text_secondary')).wordBreak(WordBreak.BREAK_ALL)
                  }.width('100%').alignItems(HorizontalAlign.Start).padding($r('app.float.settings_row_inset'))
                }, (address: string): string => address)
              }
            }
            if (this.loaded && this.devices.length === 0) { SettingsFootnote({ text: $r('app.string.settings_devices_empty') }) }
          } else {
            SettingsGroup({ footer: $r('app.string.settings_server_scope') }) {
              TextInput({ text: this.phone, placeholder: $r('app.string.new_chat_phone_placeholder') }).id('wharmony_block_phone')
                .type(InputType.PhoneNumber).maxLength(24).fontColor($r('app.color.text_primary')).backgroundColor(Color.Transparent)
                .height($r('app.float.settings_field_height')).padding({ left: $r('app.float.settings_row_inset'), right: $r('app.float.settings_row_inset') })
                .enabled(!this.loading && !this.changing && !this.preview && this.connected).onChange((value: string): void => { this.phone = value; })
              SettingsDivider()
              SettingsRow({ grouped: true, accent: true, label: $r('app.string.settings_block_contact'), controlId: 'wharmony_block_contact', showChevron: false,
                interactable: !this.loading && !this.changing && !this.refreshRequired && !this.preview && this.connected && this.newAddress().length > 0,
                onAction: (): void => { this.change(this.newAddress(), true); } })
            }
            if (this.blocked.length > 0) {
              SettingsGroup({ title: $r('app.string.privacy_blocked') }) {
                ForEach(this.blocked, (contact: BlockedContact, index: number) => {
                  if (index > 0) { SettingsDivider() }
                  SettingsRow({ grouped: true, label: contact.address.split('@')[0], value: $r('app.string.settings_unblock_contact'),
                    controlId: 'wharmony_unblock_' + index, showChevron: false,
                    interactable: !this.loading && !this.changing && !this.refreshRequired && !this.preview && this.connected,
                    onAction: (): void => { this.change(contact.address, false); } })
                }, (contact: BlockedContact): string => contact.address)
              }
            }
            if (this.loaded && this.blocked.length === 0) { SettingsFootnote({ text: $r('app.string.settings_blocked_empty') }) }
          }
          SettingsGroup() {
            SettingsRow({ grouped: true, accent: true, label: $r('app.string.settings_refresh'), controlId: 'wharmony_directory_refresh', showChevron: false,
              interactable: !this.loading && !this.changing && this.connected && !this.preview, onAction: (): void => { this.load(); } })
          }
        }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
          .padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
      }.id('wharmony_directory_' + this.page).width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
    }
  }
}
