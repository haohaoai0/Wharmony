import { getConversationPrivacy, setConversationPrivacy, reportConversation } from 'wa_native';
import { Conversation, EMPTY_CONVERSATION } from '../models/ChatModels';
import { SettingsDestination } from './SettingsDestination';
import { SettingsGroup, SettingsDivider, SettingsFootnote, SettingsSwitchRow, SettingsValueRow } from './SettingsPrimitives';
import { SettingsRow } from './SettingsRow';
import { ChromeMetrics } from '../theme/WharmonyChrome';
import { settingsPagePadding } from '../theme/PresentationTheme';
import { settingsFailure } from '../services/AccountSettingsService';

interface ConversationPrivacy {
  locked: boolean | null;
  ephemeral: number | null;
  advanced: boolean | null;
  state: string;
  pendingEphemeral: number | null;
  pendingAdvanced: boolean | null;
}
interface ReportResult { state: string; submitted: number; total: number; }
@Component
export struct ConversationPrivacyPage {
  @Prop chat: Conversation = EMPTY_CONVERSATION;
  @Prop connected: boolean = false;
  @Prop page: string = 'disappearing';
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State privacy: ConversationPrivacy = { locked: null, ephemeral: null, advanced: null, state: 'unknown', pendingEphemeral: null, pendingAdvanced: null };
  @State busy: boolean = false;
  @State error: ResourceStr = '';
  @State result: ResourceStr = '';
  @State consent: boolean = false;
  private alive: boolean = false;
  private epoch: number = 0;
  private scroller: Scroller = new Scroller();
  private metrics: ChromeMetrics = new ChromeMetrics();
  aboutToAppear(): void { this.alive = true; this.metrics.load(this.getUIContext()); this.load(); }
  aboutToDisappear(): void { this.alive = false; this.epoch++; }
  private title(): Resource {
    if (this.page === 'lock') { return $r('app.string.chat_privacy_lock'); }
    if (this.page === 'advancedPrivacy') { return $r('app.string.chat_privacy_advanced'); }
    if (this.page === 'report') { return $r('app.string.chat_report_title'); }
    if (this.page === 'encryption') { return $r('app.string.chat_privacy_encryption'); }
    if (this.page === 'savePhotos') { return $r('app.string.chat_save_photos'); }
    return $r('app.string.chat_menu_disappearing');
  }
  private async load(): Promise<void> {
    if (this.page === 'report' || this.page === 'encryption' || this.page === 'savePhotos' || this.busy) { return; }
    const epoch = ++this.epoch; this.busy = true;
    try { const value = JSON.parse(await getConversationPrivacy(this.chat.id)) as ConversationPrivacy;
      if (this.alive && epoch === this.epoch) { this.privacy = value; this.error = ''; }
    } catch (error) { if (this.alive && epoch === this.epoch) { this.error = settingsFailure(error as Error); } }
    finally { if (this.alive && epoch === this.epoch) { this.busy = false; } }
  }
  private async change(setting: string, value: string): Promise<void> {
    if (this.busy || !this.connected) { return; } const epoch = ++this.epoch; this.busy = true; this.error = ''; this.result = '';
    try {
      const result = JSON.parse(await setConversationPrivacy(this.chat.id, setting, value)) as ConversationPrivacy;
      if (!this.alive || epoch !== this.epoch) { return; } this.privacy = result;
      this.result = result.state === 'pending' ? $r('app.string.chat_setting_pending') : $r('app.string.settings_server_saved');
    } catch (error) { if (this.alive && epoch === this.epoch) { this.error = settingsFailure(error as Error); } }
    finally { if (this.alive && epoch === this.epoch) { this.busy = false; } }
  }
  private async report(): Promise<void> {
    if (this.busy || !this.connected || !this.consent) { return; } const epoch = ++this.epoch; this.busy = true; this.error = '';
    try {
      const result = JSON.parse(await reportConversation(this.chat.id)) as ReportResult;
      if (!this.alive || epoch !== this.epoch) { return; }
      this.result = $r('app.string.chat_report_result', result.submitted, result.total); this.consent = false;
    } catch (error) { if (this.alive && epoch === this.epoch) { this.error = (error as Error).message.indexOf('NO_REPORTABLE') >= 0 ?
      $r('app.string.chat_report_no_messages') : settingsFailure(error as Error); } }
    finally { if (this.alive && epoch === this.epoch) { this.busy = false; } }
  }
  @Builder private timerChoice(value: number, label: Resource) {
    SettingsRow({ grouped: true, label: label, selected: this.privacy.ephemeral === value, showChevron: false,
      interactable: this.connected && !this.busy, onAction: (): void => { this.change('ephemeral', value.toString()); } })
  }
  build() {
    SettingsDestination({ title: this.title(), scroller: this.scroller }) {
      Scroll(this.scroller) {
        Column({ space: $r('app.float.settings_group_gap') }) {
          if (this.busy) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
          if (this.error !== '') { SettingsFootnote({ text: this.error, error: true, controlId: 'wharmony_conversation_privacy_error' }) }
          if (this.result !== '') { SettingsFootnote({ text: this.result, controlId: 'wharmony_conversation_privacy_result' }) }
          if (this.page === 'disappearing') {
            SettingsFootnote({ text: $r('app.string.chat_ephemeral_scope') })
            if (this.privacy.ephemeral === null) { SettingsFootnote({ text: $r('app.string.chat_setting_unobserved') }) }
            SettingsGroup() {
              this.timerChoice(86400, $r('app.string.chat_timer_day')); SettingsDivider()
              this.timerChoice(604800, $r('app.string.chat_timer_week')); SettingsDivider()
              this.timerChoice(7776000, $r('app.string.chat_timer_quarter')); SettingsDivider()
              this.timerChoice(0, $r('app.string.chat_timer_off'))
            }
          } else if (this.page === 'lock') {
            SettingsFootnote({ text: $r('app.string.chat_lock_scope') })
            if (this.privacy.locked === null) { SettingsFootnote({ text: $r('app.string.chat_setting_unobserved') }) }
            SettingsGroup() {
              SettingsRow({ grouped: true, label: $r('app.string.chat_lock_enable'), selected: this.privacy.locked === true, showChevron: false,
                interactable: !this.busy && this.connected, onAction: (): void => { this.change('locked', 'true'); } })
              SettingsDivider()
              SettingsRow({ grouped: true, label: $r('app.string.chat_lock_disable'), selected: this.privacy.locked === false, showChevron: false,
                interactable: !this.busy && this.connected, onAction: (): void => { this.change('locked', 'false'); } })
            }
          } else if (this.page === 'advancedPrivacy') {
            SettingsFootnote({ text: $r('app.string.chat_advanced_scope') })
            if (this.privacy.advanced === null) { SettingsFootnote({ text: $r('app.string.chat_setting_unobserved') }) }
            SettingsGroup() {
              SettingsRow({ grouped: true, label: $r('app.string.chat_advanced_enable'), selected: this.privacy.advanced === true, showChevron: false,
                interactable: !this.busy && this.connected, onAction: (): void => { this.change('advanced', 'true'); } })
              SettingsDivider()
              SettingsRow({ grouped: true, label: $r('app.string.chat_advanced_disable'), selected: this.privacy.advanced === false, showChevron: false,
                interactable: !this.busy && this.connected, onAction: (): void => { this.change('advanced', 'false'); } })
            }
          } else if (this.page === 'report') {
            SettingsFootnote({ text: $r('app.string.chat_report_consent') })
            SettingsGroup() { SettingsSwitchRow({ label: $r('app.string.chat_report_allow'), controlId: 'wharmony_report_consent', isOn: this.consent,
              interactable: !this.busy && this.connected, onToggle: (value: boolean): boolean => { this.consent = value; return value; } }) }
            Button($r('app.string.chat_report_title')).id('wharmony_report_submit').enabled(this.consent && this.connected && !this.busy)
              .fontColor($r('app.color.text_error')).onClick((): void => { this.report(); })
          } else if (this.page === 'savePhotos') {
            SettingsFootnote({ text: $r('app.string.chat_save_photos_scope') })
          } else if (this.page === 'encryption') {
            SettingsFootnote({ text: $r('app.string.chat_encryption_scope') })
          }
          if (this.page !== 'report' && this.page !== 'savePhotos' && this.page !== 'encryption') {
            SettingsGroup() { SettingsRow({ grouped: true, label: $r('app.string.settings_refresh'), controlId: 'wharmony_conversation_privacy_refresh',
              interactable: !this.busy, onAction: (): void => { this.load(); } }) }
          }
        }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
          .padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
      }.id('wharmony_conversation_privacy_page').width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
    }
  }
}
