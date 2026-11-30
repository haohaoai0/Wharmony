import { getHomeFeed, findChannel, searchChannels, performHomeAction, markStatusSeen, sendHomeMedia, getHomeMedia, getHomeEntry } from 'wa_native';
import { ChatAttachment } from './ChatContentService';
import { HomeItem, HomeFeed, HomeActionOptions, HomeActionResult } from '../models/HomeFeedModels';

export class HomeFeedService {
  async feed(section: string, address: string = '', cursor: string = '', refresh: boolean = false): Promise<HomeFeed> {
    return JSON.parse(await getHomeFeed(section, address, cursor, refresh)) as HomeFeed;
  }
  async findChannel(value: string): Promise<HomeItem> { return JSON.parse(await findChannel(value)) as HomeItem; }
  async searchChannels(query: string, cursor: string = ''): Promise<HomeFeed> { return JSON.parse(await searchChannels(query, cursor)) as HomeFeed; }
  async action(action: string, target: string, body: string, options: HomeActionOptions, operation: string): Promise<HomeActionResult> {
    return JSON.parse(await performHomeAction(action, target, body, JSON.stringify(options), operation)) as HomeActionResult;
  }
  async seen(id: string): Promise<void> { await markStatusSeen(id); }
  async sendMedia(action: string, target: string, body: string, options: HomeActionOptions, attachment: ChatAttachment, operation: string): Promise<HomeActionResult> {
    return JSON.parse(await sendHomeMedia(action, target, body, JSON.stringify(options), JSON.stringify(attachment.content), attachment.data, operation)) as HomeActionResult;
  }
  async media(item: HomeItem): Promise<ArrayBuffer> { return await getHomeMedia(item.expiresAt > 0 ? 'status' : 'channel_messages', item.id, item.parent); }
  async entry(item: HomeItem): Promise<HomeItem | null> { return JSON.parse(await getHomeEntry(item.expiresAt > 0 ? 'status' : 'channel_messages', item.id, item.parent)) as HomeItem | null; }
  operation(): string { return 'home-' + Date.now().toString() + '-' + Math.floor(Math.random() * 1000000000).toString(); }
}
export function homeFailure(code: string): Resource {
  if (code.includes('GROUP_CREATE_MEMBERS_PARTIAL')) { return $r('app.string.group_create_members_partial'); }
  if (code.includes('GROUP_CREATE_MEMBERS_UNVERIFIED')) { return $r('app.string.group_create_members_unverified'); }
  if (code.includes('INVALID_GROUP_MEMBER_IDENTITY')) { return $r('app.string.group_member_identity_missing'); }
  if (code.includes('INVALID_GROUP_SELF_MEMBER')) { return $r('app.string.group_member_self'); }
  if (code.indexOf('ACCOUNT_NOT_LINKED') >= 0 || code.indexOf('ENGINE_NOT_INITIALIZED') >= 0) { return $r('app.string.settings_account_required'); }
  if (code.indexOf('ACCOUNT_OFFLINE') >= 0) { return $r('app.string.settings_account_offline'); }
  if (code.indexOf('STATUS_AUDIENCE') >= 0 || code.indexOf('STATUS_RECIPIENT') >= 0 || code.indexOf('STATUS_CUSTOM_AUDIENCE') >= 0) { return $r('app.string.home_status_audience_error'); }
  if (code.indexOf('PENDING') >= 0 || code.indexOf('UNCONFIRMED') >= 0) { return $r('app.string.home_result_unconfirmed'); }
  if (code.indexOf('ADMIN_REQUIRED') >= 0) { return $r('app.string.home_admin_required'); }
  if (code.indexOf('INVALID_') >= 0) { return $r('app.string.home_invalid_input'); }
  if (code.indexOf('PARTIAL') >= 0) { return $r('app.string.home_partial_action'); }
  if (code.indexOf('CHANNEL_') >= 0) { return $r('app.string.home_channel_request_failed'); }
  return $r('app.string.home_request_failed');
}
export const homeFeedService: HomeFeedService = new HomeFeedService();
export function homeStatusLabel(state: string): ResourceStr {
  if (state === 'pending') { return $r('app.string.home_status_pending'); }
  if (state === 'submitted') { return $r('app.string.home_status_submitted'); }
  if (state === 'acknowledged') { return $r('app.string.home_status_acknowledged'); }
  if (state === 'synced') { return $r('app.string.home_status_synced'); }
  if (state === 'failed') { return $r('app.string.home_status_failed'); }
  if (state === 'deleting') { return $r('app.string.home_status_deleting'); }
  if (state === 'delete_failed') { return $r('app.string.home_status_delete_failed'); }
  if (state === 'unknown') { return $r('app.string.home_result_unconfirmed'); }
  return '';
}
