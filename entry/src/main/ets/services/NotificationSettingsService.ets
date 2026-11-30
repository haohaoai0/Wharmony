import { common, wantAgent } from '@kit.AbilityKit';
import { notificationManager } from '@kit.NotificationKit';
import { preferences } from '@kit.ArkData';
import { getNotificationEvents, acknowledgeNotifications } from 'wa_native';
import { deviceInfo } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import { notificationAvatar } from './NotificationAvatarService';
import { messagePlaceholder } from '../models/ChatModels';

export interface NotificationPreferences {
  version: number;
  enabled: boolean;
  preview: boolean;
  direct: boolean;
  groups: boolean;
}
interface PendingNotification {
  id: string;
  chatId: string;
  title: string;
  body: string;
  kind: string;
  timestamp: number;
  aliases?: string;
}
function defaults(): NotificationPreferences { return { version: 2, enabled: true, preview: true, direct: true, groups: true }; }
function copy(value: NotificationPreferences): NotificationPreferences {
  return { version: 2, enabled: value.enabled, preview: value.preview, direct: value.direct, groups: value.groups };
}
function valid(value: NotificationPreferences): boolean {
  return (value.version === 1 || value.version === 2) && typeof value.enabled === 'boolean' && typeof value.preview === 'boolean' &&
    typeof value.direct === 'boolean' && typeof value.groups === 'boolean';
}

export class NotificationSettingsService {
  private context: common.UIAbilityContext | null = null;
  private current: NotificationPreferences = defaults();
  private timer: number = -1;
  private linked: boolean = false;
  private activeChat: string = '';
  private busy: boolean = false;
  private epoch: number = 0;

  initialize(context: common.UIAbilityContext, pump: boolean = false): void {
    if (this.context !== null) { return; }
    this.context = context;
    try {
      const store = preferences.getPreferencesSync(context, { name: 'wharmony_notifications' });
      const parsed = JSON.parse(store.getSync('settings', JSON.stringify(defaults())) as string) as NotificationPreferences;
      this.current = valid(parsed) ? copy(parsed) : defaults();
      // v1 silently defaulted previews off. Migrate once to the requested visible
      // message behavior; every subsequent explicit privacy choice is stored as v2.
      if (valid(parsed) && parsed.version === 1) { this.current.preview = true; }
    } catch (error) { this.current = defaults(); }
    if (pump) { this.timer = setInterval((): void => { this.deliver(); }, 2000); }
  }
  stop(): void {
    this.epoch++; clearInterval(this.timer); this.timer = -1;
    this.linked = false; this.activeChat = ''; this.context = null;
  }
  setLinked(value: boolean): void { if (value !== this.linked) { this.epoch++; this.linked = value; } }
  setActiveChat(value: string): void { this.activeChat = value; }
  async resetAccount(): Promise<void> {
    this.epoch++; this.linked = false; this.activeChat = '';
    await notificationManager.cancelAll();
  }
  snapshot(): NotificationPreferences { return copy(this.current); }
  save(value: NotificationPreferences): void {
    if (this.context === null || !valid(value)) { throw new Error('INVALID_NOTIFICATION_SETTINGS'); }
    const previous = this.snapshot(); const next = copy(value);
    const store = preferences.getPreferencesSync(this.context, { name: 'wharmony_notifications' });
    try { store.putSync('settings', JSON.stringify(next)); store.flushSync(); }
    catch (error) {
      try { store.putSync('settings', JSON.stringify(previous)); store.flushSync(); }
      catch (rollback) { throw new Error('NOTIFICATION_SETTINGS_RECOVERY_REQUIRED'); }
      throw new Error('NOTIFICATION_SETTINGS_SAVE_FAILED');
    }
    this.current = next; this.epoch++;
  }
  async permitted(): Promise<boolean> { return notificationManager.isNotificationEnabled(); }
  async requestPermission(): Promise<boolean> {
    if (this.context === null) { throw new Error('NOTIFICATION_SETTINGS_NOT_READY'); }
    await notificationManager.requestEnableNotification(this.context);
    return this.permitted();
  }
  async openSystemSettings(): Promise<boolean> {
    if (this.context === null) { throw new Error('NOTIFICATION_SETTINGS_NOT_READY'); }
    if (deviceInfo.apiAvailable('26.0.0')) { await notificationManager.openNotificationSettingsWithResult(this.context); }
    else { await notificationManager.openNotificationSettings(this.context); }
    return this.permitted();
  }
  async testNotification(): Promise<void> {
    if (!await this.permitted()) { throw new Error('NOTIFICATION_PERMISSION_REQUIRED'); }
    await this.publish(2147483000, this.text($r('app.string.brand_name')), this.text($r('app.string.notification_test_body')));
  }
  private text(resource: Resource): string {
    if (this.context === null) { throw new Error('NOTIFICATION_SETTINGS_NOT_READY'); }
    return this.context.resourceManager.getStringSync(resource.id);
  }
  private isActive(chatId: string, aliases: string = ''): boolean {
    return this.activeChat.length > 0 && (chatId === this.activeChat || aliases.split(',').indexOf(this.activeChat) >= 0);
  }
  private async publish(id: number, title: string, body: string, epoch: number = -1,
    avatarChatId: string = '', aliases: string = '', deliveryChatId: string = avatarChatId): Promise<void> {
    if (this.context === null) { throw new Error('NOTIFICATION_SETTINGS_NOT_READY'); }
    const target = await wantAgent.getWantAgent({ wants: [{ bundleName: this.context.abilityInfo.bundleName, abilityName: 'EntryAbility' }],
      actionType: wantAgent.OperationType.START_ABILITY, requestCode: 0, actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG] });
    if (this.context === null || (epoch >= 0 && epoch !== this.epoch)) { throw new Error('NOTIFICATION_DELIVERY_CHANGED'); }
    let avatar: image.PixelMap | null = null;
    try {
      if (avatarChatId.length > 0) {
        // Missing/hidden photos and transient network errors never suppress text.
        try { avatar = await notificationAvatar(avatarChatId); } catch (error) { avatar = null; }
      }
      if (this.context === null || (epoch >= 0 && epoch !== this.epoch) ||
        this.isActive(deliveryChatId, aliases)) { throw new Error('NOTIFICATION_DELIVERY_CHANGED'); }
      const request: notificationManager.NotificationRequest = {
        id: id, notificationSlotType: notificationManager.SlotType.SOCIAL_COMMUNICATION, isAlertOnce: true, wantAgent: target, tapDismissed: true,
        content: { notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: { title: title, text: body } }
      };
      if (avatar !== null) { request.largeIcon = avatar; }
      await notificationManager.publish(request);
    } finally {
      if (avatar !== null) { try { await avatar.release(); } catch (error) { /* Publication already completed. */ } }
    }
  }
  // The Rust queue is created in the inbound transaction. History, duplicate
  // replay and outgoing messages never enter it. Publish before acknowledging;
  // a failed publish is retried with the same system notification ID.
  async deliver(): Promise<void> {
    if (this.context === null || !this.linked || this.busy) { return; }
    this.busy = true; const epoch = this.epoch;
    try {
      const rows = JSON.parse(await getNotificationEvents()) as PendingNotification[];
      if (this.context === null || epoch !== this.epoch) { return; }
      const permitted = await this.permitted();
      if (this.context === null || epoch !== this.epoch) { return; }
      const options = this.snapshot();
      for (const row of rows) {
        if (this.context === null || epoch !== this.epoch) { return; }
        const group = row.chatId.endsWith('@g.us');
        const aliases = row.aliases === undefined ? '' : row.aliases;
        if (permitted && options.enabled && (group ? options.groups : options.direct) && !this.isActive(row.chatId, aliases)) {
          const title = options.preview && row.title.length > 0 ? (row.title === row.chatId ? row.title.split('@')[0] : row.title) : this.text($r('app.string.brand_name'));
          const body = options.preview ? (row.kind === 'text' && row.body.length > 0 ? row.body :
            this.text(messagePlaceholder(row.kind))) : this.text($r('app.string.notification_new_message'));
          const eventId = Number(row.id);
          if (!Number.isSafeInteger(eventId) || eventId <= 0) { throw new Error('INVALID_NOTIFICATION_ID'); }
          const id = (eventId - 1) % 2000000000 + 1;
          await this.publish(id, title, body, epoch, options.preview ? row.chatId : '', aliases, row.chatId);
        }
        if (this.context === null || epoch !== this.epoch) { return; }
        // A disabled category/permission or open conversation intentionally
        // consumes the event, so enabling alerts never replays old notifications.
        await acknowledgeNotifications(JSON.stringify([row.id]));
      }
    } catch (error) { /* Keep unacknowledged events. Never log native errors or message contents. */ }
    finally { this.busy = false; }
  }
}
export const notificationSettingsService: NotificationSettingsService = new NotificationSettingsService();
