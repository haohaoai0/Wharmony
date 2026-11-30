import { common } from '@kit.AbilityKit';
import { getOwnProfile, getStatusAudience, getHomeEntry } from 'wa_native';
import { OwnProfile, StatusAudience } from '../../../main/ets/models/AccountSettingsModels';
import { ChatContent } from '../../../main/ets/models/ChatContentModels';
import { HomeActionResult, HomeItem, emptyHomeOptions } from '../../../main/ets/models/HomeFeedModels';
import { homeFeedService } from '../../../main/ets/services/HomeFeedService';
import { ChatAttachment } from '../../../main/ets/services/ChatContentService';

export interface StatusValidationResult {
  state: string;
  postAttempts: number;
  acknowledgedPosts: number;
  imageRoundTrip: boolean;
  cleanupFailures: number;
  steps: string[];
}

// The sole recipient is the current account's PN, fetched from the authenticated
// client. The existing Contacts privacy must be observed; it is never changed.
export class ThreeTabsStatusValidation {
  private run: string = 'status-validation-' + Date.now().toString();
  private own: string = '';
  private report: StatusValidationResult = { state: 'ready', postAttempts: 0, acknowledgedPosts: 0,
    imageRoundTrip: false, cleanupFailures: 0, steps: [] };
  private require(value: boolean, code: string): void { if (!value) { throw new Error(code); } }
  private code(error: Error): string {
    const match = error.message.match(/\b[A-Z][A-Z0-9_]{2,79}\b/); return match === null ? 'VALIDATION_FAILED' : match[0];
  }
  private async waitEntry(id: string, removed: boolean): Promise<HomeItem | null> {
    for (let attempt = 0; attempt < 40; attempt++) {
      const item = JSON.parse(await getHomeEntry('status', id, this.own)) as HomeItem | null;
      if (removed ? item === null : item !== null && (item.state === 'acknowledged' || item.state === 'synced')) { return item; }
      await new Promise<void>((resolve): void => { setTimeout(resolve, 250); });
    }
    throw new Error(removed ? 'STATUS_DELETE_ACK_NOT_OBSERVED' : 'STATUS_POST_ACK_NOT_OBSERVED');
  }
  private async post(context: common.UIAbilityContext, image: boolean, token: string): Promise<void> {
    const operation = this.run + (image ? '-image' : '-text'); let id = '';
    try {
      const options = emptyHomeOptions(); options.recipients = [this.own]; options.audienceToken = token;
      let result: HomeActionResult = { state: '', resourceId: '', errorCode: '' };
      this.report.postAttempts++;
      let original = new Uint8Array(0);
      if (image) {
        original = context.resourceManager.getMediaContentSync($r('app.media.foreground').id);
        const content = new ChatContent(); content.kind = 'image'; content.mime = 'image/png'; content.name = 'Wharmony-validation.png'; content.size = original.byteLength;
        const attachment = new ChatAttachment(); attachment.content = content; attachment.data = new ArrayBuffer(original.byteLength);
        new Uint8Array(attachment.data).set(original);
        result = await homeFeedService.sendMedia('', 'Wharmony automatic image validation', options, attachment, operation);
      } else { result = await homeFeedService.action('status_post', '', 'Wharmony automatic text validation', options, operation); }
      this.require(result.state === 'submitted' && result.errorCode.length === 0 && result.resourceId.length > 0, result.errorCode.length > 0 ? result.errorCode : 'STATUS_NOT_SUBMITTED');
      id = this.own + '|' + result.resourceId;
      const row = await this.waitEntry(id, false); this.require(row !== null, 'STATUS_ENTRY_MISSING');
      this.report.acknowledgedPosts++; this.report.steps.push((image ? 'image' : 'text') + '-ack=pass');
      if (image && row !== null) {
        const downloaded = new Uint8Array(await homeFeedService.media(row));
        this.require(downloaded.byteLength === original.byteLength, 'STATUS_MEDIA_SIZE_MISMATCH');
        for (let n = 0; n < downloaded.length; n++) { this.require(downloaded[n] === original[n], 'STATUS_MEDIA_BYTES_MISMATCH'); }
        this.report.imageRoundTrip = true; this.report.steps.push('image-round-trip=pass');
      }
    } finally {
      try {
        if (id.length === 0) {
          const feed = await homeFeedService.feed('updates'); this.require(feed.errorCode.length === 0, 'STATUS_RECOVERY_READ_FAILED');
          const found = feed.items.find((row: HomeItem): boolean => row.fromMe && row.operation === operation && row.parent === this.own);
          if (found !== undefined) { id = found.id; }
        }
        if (id.length > 0) {
          const removed = await homeFeedService.action('status_delete', id, '', emptyHomeOptions(), operation + '-delete');
          this.require(removed.state === 'submitted' && removed.errorCode.length === 0, 'STATUS_DELETE_NOT_SUBMITTED');
          await this.waitEntry(id, true); this.report.steps.push((image ? 'image' : 'text') + '-cleanup=pass');
        }
      } catch (error) { this.report.cleanupFailures++; this.report.steps.push('status-cleanup=failed:' + this.code(error as Error)); }
    }
  }
  async runValidation(context: common.UIAbilityContext): Promise<StatusValidationResult> {
    try {
      const profile = JSON.parse(await getOwnProfile()) as OwnProfile;
      this.require(/^[1-9][0-9]{5,14}$/.test(profile.phone), 'OWN_PROFILE_UNAVAILABLE'); this.own = profile.phone + '@s.whatsapp.net';
      const audience = JSON.parse(await getStatusAudience(true)) as StatusAudience;
      if (!audience.observed || !audience.editable || audience.mode !== 2 || audience.lists.length > 0 || audience.token.length === 0) {
        this.report.state = 'blocked:STATUS_SELF_AUDIENCE_UNAVAILABLE'; return this.report;
      }
      await this.post(context, false, audience.token); await this.post(context, true, audience.token);
      this.report.state = this.report.cleanupFailures === 0 ? 'pass' : 'failed:STATUS_CLEANUP_INCOMPLETE';
    } catch (error) { this.report.state = 'failed:' + this.code(error as Error); }
    return this.report;
  }
}
