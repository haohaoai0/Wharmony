import { SettingsDestination } from './SettingsDestination';
import { SettingsGroup, SettingsDivider, SettingsFootnote, SettingsSwitchRow } from './SettingsPrimitives';
import { settingsPagePadding } from '../theme/PresentationTheme';
import { common } from '@kit.AbilityKit';
import { NotificationPreferences, notificationSettingsService } from '../services/NotificationSettingsService';
import { ChromeMetrics } from '../theme/WharmonyChrome';
import { APP_ACCENT_KEY } from '../theme/AccentColors';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { SettingsRow } from './SettingsRow';

@Component
export struct NotificationSettingsPage {
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp('wharmony.dark_appearance') darkAppearance: boolean = false;
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State value: NotificationPreferences = { version: 2, enabled: true, preview: true, direct: true, groups: true };
  @State permission: boolean = false;
  @State permissionKnown: boolean = false;
  @State busy: boolean = false;
  @State status: string = '';
  private alive: boolean = false;
  private epoch: number = 0;
  private scroller: Scroller = new Scroller();
  private metrics: ChromeMetrics = new ChromeMetrics();
  aboutToAppear(): void {
    this.alive = true; this.metrics.load(this.getUIContext());
    notificationSettingsService.initialize(this.getUIContext().getHostContext() as common.UIAbilityContext);
    this.value = notificationSettingsService.snapshot();
  }
  aboutToDisappear(): void { this.alive = false; this.epoch++; }
  private async system(action: string): Promise<void> {
    if (this.busy) { return; }
    this.busy = true; const epoch = ++this.epoch; this.status = '';
    try {
      if (action === 'test') { await notificationSettingsService.testNotification(); this.status = 'tested'; }
      const permission = action === 'request' ? await notificationSettingsService.requestPermission() :
        action === 'settings' ? await notificationSettingsService.openSystemSettings() : await notificationSettingsService.permitted();
      if (this.alive && epoch === this.epoch) { this.permission = permission; this.permissionKnown = true; }
    } catch (error) { if (this.alive && epoch === this.epoch) { this.status = 'error'; } }
    finally { if (this.alive && epoch === this.epoch) { this.busy = false; } }
  }
  private change(key: string, enabled: boolean): boolean {
    const next = notificationSettingsService.snapshot();
    const previous = key === 'enabled' ? next.enabled : key === 'direct' ? next.direct : key === 'groups' ? next.groups : next.preview;
    if (this.busy || previous === enabled) { return previous; }
    if (key === 'enabled') { next.enabled = enabled; }
    else if (key === 'preview') { next.preview = enabled; }
    else if (key === 'direct') { next.direct = enabled; }
    else if (key === 'groups') { next.groups = enabled; }
    else { return previous; }
    try { notificationSettingsService.save(next); this.value = notificationSettingsService.snapshot(); this.status = 'saved'; }
    catch (error) {
      this.value = notificationSettingsService.snapshot();
      this.status = (error as Error).message.indexOf('RECOVERY_REQUIRED') >= 0 ? 'recovery' : 'error';
    }
    return key === 'enabled' ? this.value.enabled : key === 'direct' ? this.value.direct : key === 'groups' ? this.value.groups : this.value.preview;
  }
  build() {
    SettingsDestination({ title: $r('app.string.settings_notifications'), scroller: this.scroller,
      onVisible: (): void => { this.system('read'); } }) {
      Scroll(this.scroller) {
        Column({ space: $r('app.float.settings_group_gap') }) {
          SettingsGroup({ title: $r('app.string.settings_section_system') }) {
            SettingsRow({ grouped: true, label: $r('app.string.notifications_system_settings'), controlId: 'wharmony_notification_system', interactable: !this.busy,
              onAction: (): void => { this.system('settings'); } })
            if (this.permissionKnown && !this.permission) {
              SettingsDivider()
              SettingsRow({ grouped: true, label: $r('app.string.notifications_permission'), accent: true,
                controlId: 'wharmony_notification_request', interactable: !this.busy, onAction: (): void => { this.system('request'); } })
            }
          }
          SettingsFootnote({ text: this.permissionKnown ? (this.permission ? $r('app.string.notifications_system_on') : $r('app.string.notifications_system_off')) : $r('app.string.settings_not_loaded'),
            controlId: 'wharmony_notification_permission' })
          SettingsGroup() {
            SettingsSwitchRow({ label: $r('app.string.notifications_enable'), isOn: this.value.enabled, interactable: !this.busy,
              controlId: 'wharmony_notification_enabled', onToggle: (value: boolean): boolean => this.change('enabled', value) })
          }
          SettingsGroup({ title: $r('app.string.settings_section_message_notifications') }) {
            SettingsSwitchRow({ label: $r('app.string.settings_notification_show'), isOn: this.value.direct, interactable: !this.busy && this.value.enabled,
              controlId: 'wharmony_notification_direct', onToggle: (value: boolean): boolean => this.change('direct', value) })
          }
          SettingsGroup({ title: $r('app.string.settings_section_group_notifications') }) {
            SettingsSwitchRow({ label: $r('app.string.settings_notification_show'), isOn: this.value.groups, interactable: !this.busy && this.value.enabled,
              controlId: 'wharmony_notification_groups', onToggle: (value: boolean): boolean => this.change('groups', value) })
          }
          SettingsGroup({ title: $r('app.string.settings_section_preview'), footer: $r('app.string.settings_notification_preview_caption') }) {
            SettingsSwitchRow({ label: $r('app.string.notifications_preview'), isOn: this.value.preview, interactable: !this.busy && this.value.enabled,
              controlId: 'wharmony_notification_preview', onToggle: (value: boolean): boolean => this.change('preview', value) })
          }
          SettingsGroup({ footer: $r('app.string.notifications_process_scope') }) {
            SettingsRow({ grouped: true, label: $r('app.string.notifications_test'), controlId: 'wharmony_notification_test',
              interactable: !this.busy && this.permission, onAction: (): void => { this.system('test'); } })
          }
          if (this.busy) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
          if (this.status.length > 0) {
            SettingsFootnote({ text: this.status === 'saved' ? $r('app.string.settings_saved') : this.status === 'tested' ? $r('app.string.notifications_test_sent') :
              this.status === 'recovery' ? $r('app.string.settings_recovery_required') : $r('app.string.notifications_action_failed'),
              controlId: 'wharmony_notification_result', error: this.status === 'error' || this.status === 'recovery' })
          }
        }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
          .padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
      }.id('wharmony_notifications_page').width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
    }
  }
}
