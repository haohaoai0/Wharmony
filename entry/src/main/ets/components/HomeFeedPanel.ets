import { HomeItem } from '../models/HomeFeedModels';
import { homeFeedService, homeFailure, homeStatusLabel } from '../services/HomeFeedService';
import { waEngineService } from '../services/WaEngineService';
import { SettingsRow } from './SettingsRow';
import { SettingsGroup, SettingsDivider, SettingsFootnote } from './SettingsPrimitives';
import { shortTime, messagePlaceholder } from '../models/ChatModels';
import { ChannelListRow } from './ChannelListRow';

@Component
export struct HomeFeedPanel {
  @Prop section: string = 'updates';
  @Prop address: string = '';
  @Prop query: string = '';
  @Prop preview: boolean = false;
  @Prop @Watch('changed') active: boolean = true;
  @Prop @Watch('changed') linked: boolean = false;
  @Prop topInset: number = 0;
  @Prop bottomInset: number = 0;
  @Prop createLabel: Resource = $r('app.string.home_create');
  @Prop showCreate: boolean = true;
  @Prop showDiscover: boolean = false;
  scroller: Scroller = new Scroller();
  onOpen: (item: HomeItem) => void = (): void => {};
  onCreate: () => void = (): void => {};
  onDiscover: () => void = (): void => {};
  onCreateChannel: () => void = (): void => {};
  @State items: HomeItem[] = [];
  @State channels: HomeItem[] = [];
  @State loading: boolean = false;
  @State errorCode: string = '';
  @State nextCursor: string = '';
  @State loaded: boolean = false;
  private alive: boolean = false;
  private generation: number = 0;
  private timer: number = -1;
  private observer: number = -1;
  private pending: boolean = false;
  aboutToAppear(): void {
    this.alive = true;
    this.observer = waEngineService.observeForeground((): void => { this.changed(); });
    this.changed();
  }
  aboutToDisappear(): void {
    this.alive = false; this.generation++; this.stop(); this.items = []; this.channels = [];
    waEngineService.removeForegroundObserver(this.observer);
  }
  private stop(): void { if (this.timer >= 0) { clearInterval(this.timer); this.timer = -1; } }
  private ready(): boolean { return this.alive && this.active && !this.preview && this.linked && waEngineService.isForeground(); }
  private changed(): void {
    this.generation++; this.stop();
    if (!this.linked) { this.items = []; this.channels = []; }
    if (!this.ready()) { return; }
    this.load(true);
    this.timer = setInterval((): void => { this.load(true); }, 15000);
  }
  private async load(refresh: boolean, more: boolean = false): Promise<void> {
    if (!this.ready()) { return; }
    if (this.loading) { this.pending = true; return; }
    const generation = this.generation; this.loading = true;
    try {
      const result = await homeFeedService.feed(this.section, this.address, more ? this.nextCursor : '', refresh);
      if (!this.ready() || generation !== this.generation) { return; }
      if (more) {
        const prior = this.items.slice();
        for (const row of result.items) { if (!prior.some((item: HomeItem): boolean => item.id === row.id)) { prior.push(row); } }
        this.items = prior;
      } else { this.items = result.items; }
      this.nextCursor = result.nextCursor; this.errorCode = result.errorCode; this.loaded = true;
      if (this.section === 'updates') {
        const channels = await homeFeedService.feed('channels', '', '', refresh);
        if (!this.ready() || generation !== this.generation) { return; }
        this.channels = channels.items;
        if (channels.errorCode.length > 0) { this.errorCode = channels.errorCode; }
      }
    } catch (error) { if (this.ready() && generation === this.generation) { this.errorCode = (error as Error).message; } }
    finally {
      this.loading = false;
      if (this.pending && this.ready()) { this.pending = false; this.load(true); }
    }
  }
  private filtered(items: HomeItem[]): HomeItem[] {
    const term = this.query.trim().toLowerCase();
    return items.filter((item: HomeItem): boolean => (item.expiresAt === 0 || item.expiresAt > Date.now()) &&
      (term.length === 0 || (item.title + ' ' + item.body + ' ' + item.parent).toLowerCase().includes(term)));
  }
  private filteredChannels(): HomeItem[] {
    const term = this.query.trim().toLowerCase();
    return this.channels.filter((item: HomeItem): boolean => term.length === 0 ||
      (item.title + ' ' + item.body + ' ' + item.id).toLowerCase().includes(term));
  }
  private title(item: HomeItem): ResourceStr {
    if (this.section === 'channel_messages') {
      if (item.body.length > 0) { return item.body; }
      if (item.kind === 'image') { return $r('app.string.home_channel_image'); }
      if (item.kind === 'video') { return $r('app.string.home_channel_video'); }
      if (item.kind === 'sticker') { return $r('app.string.home_channel_sticker'); }
      return messagePlaceholder(item.kind);
    }
    if (this.section === 'updates' && item.fromMe) { return $r('app.string.home_my_status'); }
    if (item.title.length > 0) { return item.title; }
    return item.body.length > 0 && this.section === 'channel_messages' ? item.body : item.parent.length > 0 ? item.parent : item.id;
  }
  private subtitle(item: HomeItem): ResourceStr {
    if (this.section === 'channel_messages') {
      if (item.kind === 'image' || item.kind === 'video' || item.kind === 'sticker') { return $r('app.string.home_channel_open_media'); }
      if (item.kind === 'poll') { return $r('app.string.home_poll_options'); }
      return item.body.length > 0 && item.kind !== 'text' ? messagePlaceholder(item.kind) : '';
    }
    if (this.section === 'updates') { return item.body.length > 0 ? item.body : messagePlaceholder(item.kind); }
    if (this.section === 'calls') {
      if (item.state === 'missed') { return $r('app.string.home_call_missed'); }
      if (item.state === 'answered_elsewhere') { return $r('app.string.home_call_elsewhere'); }
      if (item.state === 'cancelled') { return $r('app.string.home_call_cancelled'); }
      if (item.state === 'rejected') { return $r('app.string.home_call_rejected'); }
      return item.role === 'outgoing' ? $r('app.string.home_call_outgoing') : item.role === 'incoming' ? $r('app.string.home_call_incoming') : $r('app.string.home_call_unknown');
    }
    return item.count === null ? '' : $r('app.string.home_member_count', item.count);
  }
  @Builder
  private rows(items: HomeItem[]) {
    SettingsGroup() {
      ForEach(this.filtered(items), (item: HomeItem, index: number) => {
        if (index > 0) { SettingsDivider() }
        SettingsRow({ grouped: true, label: this.title(item), subtitle: this.subtitle(item),
          value: this.section === 'updates' && item.fromMe ? homeStatusLabel(item.state) : item.kind === 'channel' || item.kind === 'community' || item.kind === 'subgroup' ? '' : shortTime(this.section === 'channel_messages' ? item.duration ?? 0 : item.timestamp),
          controlId: 'wharmony_home_item_' + this.section + '_' + item.kind + '_' + index.toString(), onAction: (): void => { this.onOpen(item); } })
      }, (item: HomeItem): string => item.id)
    }
  }
  build() {
    Scroll(this.scroller) {
      Column({ space: $r('app.float.settings_group_gap') }) {
        if (this.preview || !this.linked) { SettingsFootnote({ text: $r('app.string.settings_account_required') }) }
        if (this.showCreate) {
          SettingsRow({ accent: true, label: this.createLabel, controlId: 'wharmony_home_create',
            interactable: !this.preview && this.linked, onAction: this.onCreate })
        }
        if (this.errorCode.length > 0) { SettingsFootnote({ text: homeFailure(this.errorCode), error: true }) }
        if (this.loading) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
        if (this.items.length > 0) { this.rows(this.items) }
        else if (this.loaded && this.errorCode.length === 0) { SettingsFootnote({ text: $r('app.string.home_empty') }) }
        if (this.section === 'updates') {
          Text($r('app.string.channels_section')).width('100%').fontSize($r('app.float.heading_size')).fontColor($r('app.color.text_primary'))
          if (this.filteredChannels().length > 0) {
            ForEach(this.filteredChannels(), (item: HomeItem) => {
              ChannelListRow({ item: item, onAction: (): void => { this.onOpen(item); } })
            }, (item: HomeItem): string => item.id)
          }
          else if (this.loaded && this.errorCode.length === 0) {
            SettingsFootnote({ text: this.query.trim().length > 0 ? $r('app.string.home_channels_no_match') : $r('app.string.channels_empty') })
          }
          SettingsRow({ accent: true, label: $r('app.string.create_channel'), controlId: 'wharmony_home_create_channel',
            interactable: !this.preview && this.linked, onAction: this.onCreateChannel })
        }
        if (this.showDiscover) {
          SettingsRow({ label: $r('app.string.explore_channels'), controlId: 'wharmony_home_discover',
            interactable: !this.preview && this.linked, onAction: this.onDiscover })
        }
        if (this.nextCursor.length > 0) { Button($r('app.string.home_load_more')).enabled(!this.loading).onClick((): void => { this.load(true, true); }) }
        if (!this.preview && this.linked) { Button($r('app.string.home_refresh')).enabled(!this.loading).onClick((): void => { this.load(true); }) }
      }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
        .padding({ left: $r('app.float.chrome_page_margin'), right: $r('app.float.chrome_page_margin'), top: this.topInset, bottom: this.bottomInset })
    }.id('wharmony_home_' + this.section).width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
  }
}
