import { HomeActionResult, HomeFeed, HomeItem, emptyHomeOptions } from '../../../main/ets/models/HomeFeedModels';
import { homeFeedService } from '../../../main/ets/services/HomeFeedService';

export interface SelfValidationResult {
  channel: string;
  community: string;
  directory: string;
  channelMessages: number;
  directoryRows: number;
  cleanupFailures: number;
  postAttempts: number;
  steps: string[];
}

// Real operations on newly created, empty resources only. No existing group is
// selected, no contact is invited, and no status audience is changed.
export class ThreeTabsSelfValidation {
  private run: string = 'validation-' + Date.now().toString() + '-' + Math.floor(Math.random() * 1000000).toString();
  private report: SelfValidationResult = { channel: 'ready', community: 'ready', directory: 'ready',
    channelMessages: 0, directoryRows: 0, cleanupFailures: 0, postAttempts: 0, steps: [] };
  private stage: (value: string) => void;
  constructor(stage: (value: string) => void) { this.stage = stage; }
  private require(value: boolean, code: string): void { if (!value) { throw new Error(code); } }
  private code(error: Error): string {
    const found = error.message.match(/\b[A-Z][A-Z0-9_]{2,79}\b/);
    return found === null ? 'VALIDATION_FAILED' : found[0];
  }
  private pass(step: string): void { this.report.steps.push(step + '=pass'); }
  private accepted(result: HomeActionResult): void {
    this.require(result.state === 'confirmed' && result.errorCode.length === 0,
      result.errorCode.length > 0 ? result.errorCode : 'ACTION_NOT_CONFIRMED');
  }
  private async action(action: string, target: string, body: string, key: string = ''): Promise<HomeActionResult> {
    this.stage(action);
    return await homeFeedService.action(action, target, body, emptyHomeOptions(), this.run + '-' + (key.length > 0 ? key : action));
  }
  private async feed(scope: string, parent: string = ''): Promise<HomeFeed> {
    const feed = await homeFeedService.feed(scope, parent, '', true);
    this.require(feed.errorCode.length === 0, feed.errorCode.length > 0 ? feed.errorCode : 'FEED_FAILED');
    return feed;
  }
  private async recover(scope: string, name: string, before: string[]): Promise<string> {
    const feed = await this.feed(scope);
    const created = feed.items.filter((row: HomeItem): boolean => row.title === name && !before.includes(row.id));
    this.require(created.length <= 1, 'TEST_RESOURCE_AMBIGUOUS');
    if (created.length === 0) { return ''; }
    const row = created[0];
    if (scope === 'communities') { await this.verifyCommunityAdmin(row.id, name); }
    else { this.require(row.role === 'owner', 'TEST_CHANNEL_OWNER_UNCONFIRMED'); }
    return row.id;
  }
  private async verifyCommunityAdmin(id: string, name: string): Promise<void> {
    const info = (await this.feed('community_info', id)).items[0];
    this.require(info !== undefined && info.title === name && (info.role === 'owner' || info.role === 'admin'),
      'TEST_COMMUNITY_ADMIN_UNCONFIRMED');
  }
  private async rememberJoinedSubgroups(id: string, children: string[]): Promise<void> {
    const feed = await this.feed('subgroups', id);
    for (const row of feed.items) {
      if (row.state === 'joined' && row.parent === id && row.id !== id && row.id.endsWith('@g.us') &&
        (row.count === null || row.count <= 1) && !children.includes(row.id)) {
        children.push(row.id);
      }
    }
  }
  private cleanupFailure(step: string, error: Error): void {
    this.report.cleanupFailures++;
    this.report.steps.push(step + '=failed:' + this.code(error));
  }
  private async cleanupCommunity(id: string, children: string[]): Promise<void> {
    try { await this.rememberJoinedSubgroups(id, children); }
    catch (error) { this.cleanupFailure('community-cleanup-discovery', error as Error); }
    this.accepted(await this.action('community_deactivate', id, ''));
    this.pass('community-deactivate');
    if (children.length > 0) {
      const remaining = (await this.feed('groups_linkable')).items;
      for (let i = 0; i < children.length; i++) {
        const child = children[i];
        if (remaining.some((row: HomeItem): boolean => row.id === child)) {
          try { this.accepted(await this.action('community_leave', child, '', 'child-leave-' + i.toString())); }
          catch (error) { this.cleanupFailure('subgroup-leave', error as Error); }
        }
      }
      this.require(!(await this.feed('groups_linkable')).items.some((row: HomeItem): boolean => children.includes(row.id)),
        'SUBGROUP_CLEANUP_NOT_OBSERVED');
      this.pass('subgroup-cleanup');
    }
    if ((await this.feed('communities')).items.some((row: HomeItem): boolean => row.id === id)) {
      this.accepted(await this.action('community_leave', id, '', 'parent-leave'));
    }
    this.require(!(await this.feed('communities')).items.some((row: HomeItem): boolean => row.id === id), 'COMMUNITY_CLEANUP_NOT_OBSERVED');
    this.pass('community-cleanup');
  }
  private async channel(): Promise<void> {
    const name = 'Wharmony validation ' + this.run;
    let id = ''; let before: string[] = []; let attempted = false;
    try {
      before = (await this.feed('channels')).items.map((row: HomeItem): string => row.id);
      attempted = true;
      const created = await this.action('channel_create', '', name); id = created.resourceId;
      this.accepted(created); this.require(id.endsWith('@newsletter') && !before.includes(id), 'TEST_CHANNEL_ID_INVALID'); this.pass('channel-create');
      const metadata = (await this.feed('channel_info', id)).items[0];
      this.require(metadata !== undefined && metadata.role === 'owner' && metadata.title === name, 'TEST_CHANNEL_OWNER_UNCONFIRMED'); this.pass('channel-metadata');
      this.accepted(await this.action('channel_update', id, name + ' edited'));
      const edited = (await this.feed('channel_info', id)).items[0];
      this.require(edited !== undefined && edited.title === name + ' edited', 'CHANNEL_EDIT_NOT_OBSERVED'); this.pass('channel-edit');
      // Publishing is limited to the newly created channel with no followers.
      this.require(edited.count === 0, 'TEST_CHANNEL_AUDIENCE_UNCONFIRMED');
      const body = 'Wharmony automatic validation'; this.report.postAttempts++;
      const posted = await this.action('channel_post', id, body);
      this.require(posted.state === 'submitted' && posted.errorCode.length === 0, 'CHANNEL_POST_NOT_SUBMITTED');
      let observed = false;
      for (let attempt = 0; attempt < 8 && !observed; attempt++) {
        const history = await this.feed('channel_messages', id); this.report.channelMessages = history.items.length;
        observed = history.items.some((row: HomeItem): boolean => row.body === body && row.messageId === posted.resourceId);
        if (!observed) { await new Promise<void>((resolve): void => { setTimeout(resolve, 500); }); }
      }
      this.require(observed, 'CHANNEL_POST_NOT_OBSERVED'); this.pass('channel-post-history'); this.report.channel = 'pass';
    } catch (error) { this.report.channel = 'failed:' + this.code(error as Error); }
    finally {
      if (attempted) {
        try {
          if (id.length === 0) { id = await this.recover('channels', name, before); }
          if (id.length > 0) {
            this.require(!before.includes(id), 'TEST_RESOURCE_GUARD'); this.accepted(await this.action('channel_delete', id, ''));
            this.require(!(await this.feed('channels')).items.some((row: HomeItem): boolean => row.id === id), 'CHANNEL_DELETE_NOT_OBSERVED'); this.pass('channel-cleanup');
          }
        } catch (error) { this.report.cleanupFailures++; this.report.steps.push('channel-cleanup=failed:' + this.code(error as Error)); }
      }
    }
  }
  private async community(): Promise<void> {
    const name = 'Wharmony QA ' + this.run.slice(-6);
    let id = ''; let before: string[] = []; let attempted = false;
    const children: string[] = [];
    try {
      const existing = await this.feed('communities');
      this.require(existing.nextCursor.length === 0, 'COMMUNITY_TEST_BASELINE_INCOMPLETE');
      before = existing.items.map((row: HomeItem): string => row.id);
      attempted = true; const created = await this.action('community_create', '', name); id = created.resourceId;
      this.accepted(created); this.require(id.endsWith('@g.us') && !before.includes(id), 'TEST_COMMUNITY_ID_INVALID'); this.pass('community-create');
      await this.verifyCommunityAdmin(id, name); this.pass('community-metadata');
      await this.rememberJoinedSubgroups(id, children);
      const description = 'Wharmony automatic validation'; this.accepted(await this.action('community_description', id, description));
      this.require((await this.feed('community_info', id)).items[0]?.body === description, 'COMMUNITY_EDIT_NOT_OBSERVED'); this.pass('community-edit');
      const group = await this.action('community_create_group', id, name + ' child'); const child = group.resourceId;
      this.accepted(group); this.require(child.endsWith('@g.us') && child !== id, 'TEST_SUBGROUP_ID_INVALID');
      if (!children.includes(child)) { children.push(child); }
      this.require((await this.feed('subgroups', id)).items.some((row: HomeItem): boolean => row.id === child), 'SUBGROUP_CREATE_NOT_OBSERVED'); this.pass('community-subgroup');
      this.accepted(await this.action('community_unlink_group', id, child));
      this.require(!(await this.feed('subgroups', id)).items.some((row: HomeItem): boolean => row.id === child), 'SUBGROUP_UNLINK_NOT_OBSERVED'); this.pass('community-unlink');
      this.accepted(await this.action('community_link_group', id, child));
      this.require((await this.feed('subgroups', id)).items.some((row: HomeItem): boolean => row.id === child), 'SUBGROUP_LINK_NOT_OBSERVED'); this.pass('community-link'); this.report.community = 'pass';
    } catch (error) { this.report.community = 'failed:' + this.code(error as Error); }
    finally {
      if (attempted) {
        try {
          if (id.length === 0) { id = await this.recover('communities', name, before); }
          if (id.length > 0) {
            this.require(id.endsWith('@g.us') && !before.includes(id), 'TEST_RESOURCE_GUARD');
            await this.cleanupCommunity(id, children);
          }
        } catch (error) { this.cleanupFailure('community-cleanup', error as Error); }
      }
    }
  }
  async runValidation(communityOnly: boolean = false): Promise<SelfValidationResult> {
    if (communityOnly) {
      this.report.channel = 'not-run'; this.report.directory = 'not-run';
      await this.community(); this.stage('finished'); return this.report;
    }
    try {
      this.stage('channel-directory'); const directory = await homeFeedService.searchChannels('WhatsApp');
      this.require(directory.errorCode.length === 0, directory.errorCode.length > 0 ? directory.errorCode : 'DIRECTORY_FAILED');
      this.report.directoryRows = directory.items.length; this.report.directory = 'pass'; this.pass('channel-directory');
    } catch (error) { this.report.directory = 'failed:' + this.code(error as Error); }
    await this.channel(); await this.community(); this.stage('finished'); return this.report;
  }
}
