import { HomeItem, HomeActionResult, emptyHomeItem, emptyHomeOptions } from '../models/HomeFeedModels';
import { homeFeedService, homeFailure, homeStatusLabel } from '../services/HomeFeedService';
import { HomeFeedPanel } from './HomeFeedPanel';
import { SettingsDestination } from './SettingsDestination';
import { SettingsRow } from './SettingsRow';
import { SettingsFootnote } from './SettingsPrimitives';
import { ChromeMetrics } from '../theme/WharmonyChrome';
import { settingsPagePadding } from '../theme/PresentationTheme';
import { messagePlaceholder } from '../models/ChatModels';
import { HomeMediaView } from './HomeMediaView';
import { waEngineService } from '../services/WaEngineService';
import { ConversationAvatar } from './ConversationAvatar';
import { readChatContent } from '../models/ChatContentModels';

interface HomeReaction { code: string; count: number; }

@Component
export struct HomeDetailPage {
  @Prop item: HomeItem = emptyHomeItem();
  @Prop preview: boolean = false;
  @Prop linked: boolean = false;
  onOpen: (item: HomeItem) => void = (): void => {};
  onEdit: (action: string, target: string) => void = (): void => {};
  onChat: (address: string) => void = (): void => {};
  onChanged: () => void = (): void => {};
  onClosed: () => void = (): void => {};
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State busy: boolean = false;
  @State errorCode: string = '';
  @State resultState: string = '';
  @State visible: boolean = false;
  @State gone: boolean = false;
  @State viewers: boolean = false;
  @State selectedPollId: string = '';
  @State selectedPollOptions: number[] = [];
  @State submittedAction: string = '';
  @State submittedItemId: string = '';
  private timer: number = -1;
  private observer: number = -1;
  private refreshing: boolean = false;
  private lastInfo: number = 0;
  private alive: boolean = false;
  private generation: number = 0;
  private operation: string = '';
  private operationAction: string = '';
  private operationBody: string = '';
  private scroller: Scroller = new Scroller();
  private metrics: ChromeMetrics = new ChromeMetrics();
  aboutToAppear(): void {
    this.alive = true; this.metrics.load(this.getUIContext());
    this.observer = waEngineService.observeForeground((foreground: boolean): void => {
      if (!foreground) { this.generation++; this.refreshing = false; }
      else if (this.visible) { this.refreshInfo(); }
    });
  }
  aboutToDisappear(): void { this.alive = false; this.generation++; this.refreshing = false; clearInterval(this.timer); waEngineService.removeForegroundObserver(this.observer); }
  private async refreshInfo(): Promise<void> {
    if (this.preview || !this.linked || !this.visible || !waEngineService.isForeground() || this.refreshing || this.gone) { return; }
    if (this.item.expiresAt > 0 && this.item.expiresAt <= Date.now()) { this.gone = true; this.item = emptyHomeItem(); return; }
    const generation = this.generation; this.refreshing = true;
    try {
      if (this.item.kind === 'community' || this.item.kind === 'channel') {
        if (Date.now() - this.lastInfo < 15000) { return; }
        this.lastInfo = Date.now();
        const result = await homeFeedService.feed(this.item.kind === 'community' ? 'community_info' : 'channel_info', this.item.id, '', true);
        if (!this.alive || !this.visible || generation !== this.generation) { return; }
        if (result.items.length > 0) { this.item = result.items[0]; }
        this.errorCode = result.errorCode;
      } else if (this.item.expiresAt > 0 || this.item.parent.endsWith('@newsletter')) {
        const item = await homeFeedService.entry(this.item);
        if (!this.alive || !this.visible || generation !== this.generation) { return; }
        if (item === null || item.state === 'revoked' || item.kind === 'revoked') { this.gone = true; this.item = emptyHomeItem(); }
        else { this.item = item; }
      }
    } catch (error) {
      if (this.alive && this.visible && generation === this.generation) { this.errorCode = (error as Error).message; }
    } finally { if (generation === this.generation) { this.refreshing = false; } }
  }
  private reactions(): string {
    try { const rows = JSON.parse(this.item.reactions ?? '[]') as HomeReaction[]; return rows.map((row: HomeReaction): string => row.code + ' ' + row.count.toString()).join('  '); }
    catch (error) { return ''; }
  }
  private pollVotes(): number[] {
    try { const values = JSON.parse(this.item.pollVotes) as number[]; return values; }
    catch (error) { return []; }
  }
  private pollSelection(): number[] {
    if (this.selectedPollId === this.item.id) { return this.selectedPollOptions; }
    try { const values = JSON.parse(this.item.pollSelection) as number[]; return values; }
    catch (error) { return []; }
  }
  private hasSavedPollSelection(): boolean {
    try { const values = JSON.parse(this.item.pollSelection) as number[]; return values.length > 0; }
    catch (error) { return false; }
  }
  private pollPercent(index: number): number {
    const values = this.pollVotes();
    let total: number = 0;
    for (let i = 0; i < values.length; i++) { total += values[i]; }
    if (total === 0) { return 0; }
    return Math.round((values[index] ?? 0) * 100 / total);
  }
  private selectPollOption(index: number, multiple: boolean): void {
    const selected = this.pollSelection();
    let next: number[] = [];
    if (multiple) {
      for (let i = 0; i < selected.length; i++) { if (selected[i] !== index) { next.push(selected[i]); } }
      if (next.length === selected.length) { next.push(index); }
    } else if (selected.length === 0 || selected[0] !== index) { next.push(index); }
    this.selectedPollId = this.item.id; this.selectedPollOptions = next;
  }
  private async submitPollVote(): Promise<void> {
    const content = readChatContent(this.item.content);
    const selected = this.pollSelection();
    const names: string[] = [];
    for (let i = 0; i < selected.length; i++) {
      const index = selected[i];
      if (index >= 0 && index < content.options.length) { names.push(content.options[index]); }
    }
    await this.action('channel_poll_vote', JSON.stringify(names));
    if (this.resultState === 'submitted') { this.selectedPollId = ''; this.selectedPollOptions = []; }
  }
  private async refreshChannelMessage(): Promise<boolean> {
    const generation = this.generation;
    const result = await homeFeedService.feed('channel_messages', this.item.parent, '', true);
    if (!this.alive || !this.visible || generation !== this.generation) { return false; }
    const refreshed = result.items.find((row: HomeItem): boolean => row.id === this.item.id);
    if (refreshed !== undefined) { this.item = refreshed; }
    this.errorCode = result.errorCode;
    return refreshed !== undefined && result.errorCode.length === 0;
  }
  private pollVoteMatches(body: string): boolean {
    if (!this.item.pollSelectionKnown) { return false; }
    try {
      const requested = JSON.parse(body) as string[];
      const content = readChatContent(this.item.content);
      const selected = JSON.parse(this.item.pollSelection) as number[];
      if (requested.length !== selected.length) { return false; }
      for (let i = 0; i < requested.length; i++) {
        const index = content.options.indexOf(requested[i]);
        if (index < 0 || !selected.includes(index)) { return false; }
      }
      return true;
    } catch (error) { return false; }
  }
  private async checkChannelResult(): Promise<void> {
    if (this.item.kind !== 'channel' || this.preview || !this.linked || this.busy || this.operationAction.length === 0) { return; }
    const action = this.operationAction;
    const body = this.operationBody;
    const generation = this.generation;
    this.busy = true;
    this.errorCode = '';
    try {
      if (action === 'channel_react') {
        await this.refreshChannelMessage();
      } else if (action === 'channel_poll_vote') {
        const refreshed = await this.refreshChannelMessage();
        if (refreshed && this.pollVoteMatches(body)) {
          this.resultState = 'confirmed';
          this.operationAction = '';
          this.operationBody = '';
          this.operation = '';
          this.onChanged();
        }
      } else {
        const result = await homeFeedService.feed('channel_info', this.item.id, '', true);
        if (!this.alive || !this.visible || generation !== this.generation) { return; }
        if (result.items.length > 0) {
          const refreshed = result.items[0];
          this.item = refreshed;
          const confirmed = action === 'channel_follow' ? refreshed.role !== 'guest' && refreshed.role !== 'unknown' :
            action === 'channel_unfollow' ? refreshed.role === 'guest' :
            action === 'channel_mute' ? refreshed.state === (body === 'true' ? 'muted' : 'active') : false;
          if (confirmed) {
            this.resultState = 'confirmed';
            this.operationAction = '';
            this.operationBody = '';
            this.operation = '';
            this.onChanged();
          }
        }
        this.errorCode = result.errorCode;
      }
    } catch (error) {
      if (this.alive && this.visible && generation === this.generation) { this.errorCode = (error as Error).message; }
    } finally {
      if (this.alive && generation === this.generation) { this.busy = false; }
    }
  }
  private async action(action: string, body: string = '', checkUnknown: boolean = false): Promise<void> {
    if (this.preview || !this.linked || this.busy || (this.resultState === 'unknown' && (!checkUnknown || this.operationAction !== action))) { return; }
    if (this.operationAction !== action) { this.operation = homeFeedService.operation(); this.operationAction = action; this.operationBody = body; }
    const options = emptyHomeOptions(); options.parent = this.item.parent; options.serverId = this.item.id;
    const generation = this.generation; this.busy = true; this.errorCode = '';
    try {
      const messageAction = action === 'channel_react' || action === 'channel_poll_vote';
      const result: HomeActionResult = await homeFeedService.action(action, messageAction ? this.item.parent : this.item.id, body, options, this.operation);
      if (!this.alive || !this.visible || generation !== this.generation) { return; }
      this.resultState = result.state; this.errorCode = result.errorCode;
      if (result.state === 'submitted') { this.submittedAction = action; this.submittedItemId = this.item.id; }
      if (result.state === 'confirmed' || result.state === 'submitted') {
        this.operationAction = ''; this.operation = ''; this.operationBody = '';
        if (action === 'channel_delete') { this.onClosed(); }
        else if (action === 'community_join') { this.onChat(result.resourceId); }
        else if (action === 'channel_react' || action === 'channel_poll_vote') {
          this.onChanged();
          await this.refreshChannelMessage();
        }
        else { this.onChanged(); this.lastInfo = 0; await this.refreshInfo(); }
      } else if (result.state === 'rejected') {
        this.operationAction = ''; this.operation = ''; this.operationBody = '';
      }
    } catch (error) { if (this.alive && this.visible && generation === this.generation) { this.errorCode = (error as Error).message; if (this.errorCode.includes('PENDING')) { this.resultState = 'unknown'; } } }
    finally { this.busy = false; }
  }
  private confirm(action: string): void {
    const title = action === 'channel_delete' ? $r('app.string.home_delete_channel') : $r('app.string.home_confirm_action');
    const message = action === 'channel_delete' ? $r('app.string.home_delete_channel_confirm') : $r('app.string.home_confirm_description');
    this.getUIContext().showAlertDialog({ title: title, message: message,
      primaryButton: { value: $r('app.string.cancel_action'), action: (): void => {} },
      secondaryButton: { value: action === 'channel_delete' ? $r('app.string.home_delete_channel') : $r('app.string.home_continue'),
        action: (): void => { this.action(action); } } });
  }
  private shown(): void {
    this.visible = true;
    this.lastInfo = 0;
    this.refreshInfo(); clearInterval(this.timer); this.timer = setInterval((): void => { this.refreshInfo(); }, 3000);
    if (!this.preview && this.item.expiresAt > Date.now()) {
      homeFeedService.seen(this.item.id).catch((): void => {});
    }
  }
  build() {
    SettingsDestination({ title: this.item.title.length > 0 ? this.item.title : this.item.kind === 'channel' ? $r('app.string.channels_section') : $r('app.string.home_update_detail'),
      scroller: this.scroller, onVisible: (): void => { this.shown(); },
      onInvisible: (): void => { this.visible = false; this.generation++; this.refreshing = false; clearInterval(this.timer); },
      onBack: (): boolean => { if (this.viewers) { this.viewers = false; return true; } return false; } }) {
      if (this.gone) {
        Column() { SettingsFootnote({ text: $r('app.string.home_expired') }) }.padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
      } else if (this.viewers) {
        HomeFeedPanel({ section: 'status_viewers', address: this.item.id, active: this.visible, linked: this.linked, preview: this.preview, showCreate: false,
          topInset: this.topInset + this.metrics.titleHeight, bottomInset: this.bottomInset })
      } else if (this.item.kind === 'community' || this.item.kind === 'channel') {
        Column() {
          if (this.item.kind === 'channel') {
            if (!this.linked) { SettingsFootnote({ text: $r('app.string.settings_account_required'), error: true }) }
            Row({ space: $r('app.float.chat_row_gap') }) {
              ConversationAvatar({ title: this.item.title, photoUrl: this.item.photoUrl,
                avatarSize: $r('app.float.chat_avatar_size') })
              Column({ space: $r('app.float.chat_small_gap') }) {
                if (this.item.count !== null && this.item.count > 0) {
                  Text($r('app.string.home_channel_subscriber_count', this.item.count))
                    .fontSize($r('app.float.body_size')).fontColor($r('app.color.text_secondary'))
                }
                Text(this.item.role === 'guest' ? $r('app.string.home_channel_unfollowed') :
                  this.item.role === 'unknown' ? $r('app.string.home_channel_membership_unknown') : $r('app.string.home_channel_followed'))
                  .fontSize($r('app.float.caption_size')).fontColor($r('app.color.text_secondary'))
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            }.width('100%').padding({ top: $r('app.float.chat_item_gap'), bottom: $r('app.float.chat_item_gap') })
            if (this.item.body.length > 0) {
              Text(this.item.body).width('100%').fontSize($r('app.float.body_size'))
                .fontColor($r('app.color.text_secondary'))
            }
          }
          if (this.item.kind === 'community') {
            SettingsRow({ label: $r('app.string.home_manage_community'), controlId: 'wharmony_home_manage_community', interactable: !this.preview && this.linked,
              onAction: (): void => { this.onEdit('community_manage', this.item.id); } })
          }
          if (this.item.kind === 'channel') {
            SettingsRow({ label: this.item.role === 'guest' ? $r('app.string.home_follow') :
              this.item.role === 'unknown' ? $r('app.string.home_channel_membership_unknown') : $r('app.string.home_unfollow'),
              interactable: !this.busy && !this.preview && this.linked && this.item.role !== 'unknown',
              onAction: (): void => { if (this.item.role === 'guest') { this.action('channel_follow'); } else { this.confirm('channel_unfollow'); } } })
          }
          if (this.item.kind === 'channel' && this.item.role !== 'guest' && this.item.role !== 'unknown') {
            SettingsRow({ label: this.item.state === 'muted' ? $r('app.string.home_unmute_channel') : $r('app.string.home_mute_channel'), interactable: !this.busy && !this.preview && this.linked,
              onAction: (): void => { this.action('channel_mute', this.item.state === 'muted' ? 'false' : 'true'); } })
            if (this.item.role === 'owner' || this.item.role === 'admin') {
              SettingsRow({ label: $r('app.string.home_edit_channel'), interactable: !this.busy && !this.preview && this.linked,
                onAction: (): void => { this.onEdit('channel_update', this.item.id); } })
            }
            if (this.item.role === 'owner') {
              SettingsRow({ label: $r('app.string.home_delete_channel'), interactable: !this.busy && !this.preview && this.linked,
                onAction: (): void => { this.confirm('channel_delete'); } })
            }
          }
          if (this.errorCode.length > 0) { SettingsFootnote({ text: homeFailure(this.errorCode), error: true }) }
          if (this.resultState === 'unknown' && this.operationAction.length > 0) {
            SettingsFootnote({ text: $r('app.string.home_result_unconfirmed'), error: true })
            Button($r('app.string.home_check_result')).enabled(!this.busy)
              .onClick((): void => {
                if (this.item.kind === 'channel') { this.checkChannelResult(); }
                else { this.action(this.operationAction, this.operationBody, true); }
              })
          }
          Column() { HomeFeedPanel({ section: this.item.kind === 'community' ? 'subgroups' : 'channel_messages', address: this.item.id,
            active: this.visible, linked: this.linked, preview: this.preview, scroller: this.scroller,
            topInset: 0, bottomInset: this.bottomInset,
            createLabel: this.item.kind === 'community' ? $r('app.string.home_create_group') : $r('app.string.home_channel_post'),
            showCreate: this.item.kind === 'community' || this.item.role === 'owner' || this.item.role === 'admin',
            onCreate: (): void => { this.onEdit(this.item.kind === 'community' ? 'community_create_group' : 'channel_post', this.item.id); }, onOpen: this.onOpen }) }.layoutWeight(1).width('100%')
        }.width('100%').height('100%').padding({ top: this.topInset + this.metrics.titleHeight, left: $r('app.float.chrome_page_margin'), right: $r('app.float.chrome_page_margin') })
      } else {
        Scroll(this.scroller) {
          Column({ space: $r('app.float.settings_group_gap') }) {
            if (this.item.kind === 'image' || this.item.kind === 'video' || this.item.kind === 'sticker') {
              HomeMediaView({ item: this.item, active: this.visible, readable: this.linked && !this.preview })
            }
            if (this.errorCode.length > 0) { SettingsFootnote({ text: homeFailure(this.errorCode), error: true }) }
            if (this.item.expiresAt > 0 && this.item.fromMe) { SettingsFootnote({ text: homeStatusLabel(this.item.state), error: this.item.state === 'failed' || this.item.state === 'unknown' || this.item.state === 'delete_failed' }) }
            if (this.item.body.length > 0) { Text(this.item.body).width('100%').fontSize($r('app.float.heading_size')).fontColor($r('app.color.text_primary')) }
            else { Text(messagePlaceholder(this.item.kind)).fontColor($r('app.color.text_secondary')) }
            if (this.item.parent.endsWith('@newsletter') && this.item.kind === 'poll') {
              Column({ space: $r('app.float.settings_row_gap') }) {
                Text($r('app.string.home_poll_options')).fontSize($r('app.float.body_size')).fontColor($r('app.color.text_secondary'))
                ForEach(readChatContent(this.item.content).options, (option: string, index: number) => {
                  Row({ space: $r('app.float.chat_row_gap') }) {
                    Text(option).fontSize($r('app.float.body_size')).fontColor($r('app.color.text_primary')).layoutWeight(1)
                    Text((this.pollVotes()[index] ?? 0).toString()).fontSize($r('app.float.body_size')).fontColor($r('app.color.text_secondary'))
                    Text(this.pollPercent(index).toString() + '%').fontSize($r('app.float.caption_size')).fontColor($r('app.color.text_secondary'))
                    if (this.pollSelection().includes(index)) { Text('✓').fontColor($r('app.color.text_primary')) }
                  }.width('100%').padding($r('app.float.chat_item_gap'))
                    .backgroundColor(this.pollSelection().includes(index) ? $r('app.color.input_background') : $r('app.color.settings_surface'))
                    .borderRadius($r('app.float.settings_group_radius'))
                    .onClick((): void => { if (!this.busy && !this.preview && this.linked) { this.selectPollOption(index, readChatContent(this.item.content).multiple); } })
                }, (option: string, index: number): string => this.item.id + '_poll_' + index.toString())
                if (!this.item.pollSelectionKnown) { SettingsFootnote({ text: $r('app.string.home_poll_vote_status_unknown') }) }
                if (this.resultState === 'submitted' && this.submittedAction === 'channel_poll_vote' && this.submittedItemId === this.item.id) {
                  SettingsFootnote({ text: $r('app.string.home_poll_vote_submitted') })
                }
                Button(this.pollSelection().length === 0 && this.hasSavedPollSelection() ? $r('app.string.home_poll_remove_vote') : $r('app.string.home_poll_submit'))
                  .enabled(!this.preview && this.linked && !this.busy && (this.pollSelection().length > 0 || (this.item.pollSelectionKnown && this.hasSavedPollSelection())))
                  .onClick((): void => { this.submitPollVote(); })
              }.width('100%').padding($r('app.float.chat_item_gap'))
                .backgroundColor($r('app.color.settings_surface')).borderRadius($r('app.float.settings_group_radius'))
            }
            if (this.item.kind === 'subgroup') {
              Button(this.item.state === 'joined' ? $r('app.string.home_open_chat') : $r('app.string.home_join_group'))
                .enabled(!this.preview && !this.busy && this.resultState.length === 0)
                .onClick((): void => { if (this.item.state === 'joined') { this.onChat(this.item.id); } else { this.action('community_join'); } })
            }
            if (this.resultState === 'pending_approval') { SettingsFootnote({ text: $r('app.string.home_join_pending') }) }
            if (this.resultState === 'unknown') { SettingsFootnote({ text: $r('app.string.home_result_unconfirmed'), error: true }) }
            if (this.item.parent.endsWith('@newsletter') && this.resultState === 'submitted' && this.submittedAction === 'channel_react' && this.submittedItemId === this.item.id) {
              SettingsFootnote({ text: $r('app.string.home_reaction_submitted') })
            }
            if (this.item.expiresAt > 0 && this.item.fromMe) {
              Button($r('app.string.home_status_viewers')).enabled(!this.preview).onClick((): void => { this.viewers = true; })
              Button($r('app.string.home_delete_status')).enabled(!this.preview && !this.busy).onClick((): void => { this.confirm('status_delete'); })
            }
            if (this.item.parent.endsWith('@newsletter')) {
              if (this.reactions().length > 0) { Text(this.reactions()).fontColor($r('app.color.text_secondary')).fontSize($r('app.float.body_size')) }
              Button($r('app.string.home_react_heart')).enabled(!this.preview && !this.busy && !(this.resultState === 'submitted' && this.submittedAction === 'channel_react' && this.submittedItemId === this.item.id))
                .onClick((): void => { this.action('channel_react', '❤️'); })
            }
            if (this.busy) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
          }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') }).padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
        }.id('wharmony_home_detail').width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
      }
    }
  }
}
