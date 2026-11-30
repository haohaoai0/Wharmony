import { HomeItem, emptyHomeItem } from '../models/HomeFeedModels';
import { homeFeedService, homeFailure } from '../services/HomeFeedService';
import { SettingsDestination } from './SettingsDestination';
import { SettingsRow } from './SettingsRow';
import { SettingsFootnote } from './SettingsPrimitives';
import { settingsPagePadding } from '../theme/PresentationTheme';
import { ChromeMetrics } from '../theme/WharmonyChrome';
import { waEngineService } from '../services/WaEngineService';
import { ChannelListRow } from './ChannelListRow';

@Component
export struct ChannelFindPage {
  @Prop preview: boolean = false;
  @Prop @Watch('linkedChanged') linked: boolean = false;
  onOpen: (item: HomeItem) => void = (): void => {};
  onCreate: () => void = (): void => {};
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State query: string = '';
  @State channel: HomeItem = emptyHomeItem();
  @State loading: boolean = false;
  @State error: string = '';
  @State items: HomeItem[] = [];
  @State nextCursor: string = '';
  @State loaded: boolean = false;
  @State visible: boolean = false;
  private generation: number = 0;
  private scroller: Scroller = new Scroller();
  private metrics: ChromeMetrics = new ChromeMetrics();
  private alive: boolean = false;
  private observer: number = -1;
  private linkedChanged(): void {
    this.generation++; this.loading = false; this.channel = emptyHomeItem();
    this.items = []; this.nextCursor = ''; this.error = ''; this.loaded = false;
    if (this.linked && this.visible) { this.search(); }
  }
  aboutToAppear(): void {
    this.alive = true; this.metrics.load(this.getUIContext());
    this.observer = waEngineService.observeForeground((foreground: boolean): void => {
      if (!foreground) { this.generation++; this.loading = false; }
      else if (this.visible && !this.loaded) { this.search(); }
    });
  }
  aboutToDisappear(): void { this.alive = false; this.generation++; this.loading = false; this.items = []; waEngineService.removeForegroundObserver(this.observer); }
  private async invite(): Promise<void> {
    if (this.preview || !this.linked || this.loading || !this.visible || !waEngineService.isForeground()) { return; }
    const generation = this.generation; this.loading = true; this.error = ''; this.channel = emptyHomeItem(); this.items = []; this.nextCursor = ''; this.loaded = false;
    try { const item = await homeFeedService.findChannel(this.query); if (this.alive && this.visible && generation === this.generation) { this.channel = item; this.loaded = true; } }
    catch (error) { if (this.alive && this.visible && generation === this.generation) { this.error = (error as Error).message; } }
    finally { if (generation === this.generation) { this.loading = false; } }
  }
  private async search(more: boolean = false): Promise<void> {
    if (this.preview || !this.linked || this.loading || !this.visible || !waEngineService.isForeground()) { return; }
    const generation = this.generation;
    this.loading = true; this.error = ''; this.channel = emptyHomeItem();
    try {
      if (this.query.trim().startsWith('https://')) {
        const result = await homeFeedService.findChannel(this.query);
        if (this.alive && this.visible && generation === this.generation) { this.channel = result; this.items = []; this.nextCursor = ''; }
      } else {
        const result = await homeFeedService.searchChannels(this.query, more ? this.nextCursor : '');
        if (!this.alive || !this.visible || generation !== this.generation) { return; }
        if (more) { const items = this.items.slice(); for (const row of result.items) { if (!items.some((item: HomeItem): boolean => item.id === row.id)) { items.push(row); } } this.items = items; }
        else { this.items = result.items; }
        this.nextCursor = result.nextCursor; this.error = result.errorCode;
      }
      if (this.alive && this.visible && generation === this.generation) { this.loaded = true; }
    }
    catch (error) { if (this.alive && this.visible && generation === this.generation) { this.error = (error as Error).message; } }
    finally { if (generation === this.generation) { this.loading = false; } }
  }
  build() {
    SettingsDestination({ title: $r('app.string.explore_channels'), scroller: this.scroller,
      onVisible: (): void => { this.visible = true; if (!this.loaded) { this.search(); } }, onInvisible: (): void => { this.visible = false; this.generation++; this.loading = false; } }) {
      Scroll(this.scroller) {
        Column({ space: $r('app.float.settings_group_gap') }) {
          SettingsFootnote({ text: $r('app.string.home_channel_find_scope') })
          if (!this.linked) { SettingsFootnote({ text: $r('app.string.settings_account_required'), error: true }) }
          TextInput({ text: this.query, placeholder: $r('app.string.home_channel_invite') }).id('wharmony_channel_invite_input')
            .fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.input_background'))
            .maxLength(192).enabled(!this.preview).onChange((value: string): void => {
              this.query = value; this.generation++; this.loading = false; this.channel = emptyHomeItem();
              this.items = []; this.nextCursor = ''; this.error = ''; this.loaded = false;
            })
          Button($r('app.string.find_channels')).id('wharmony_channel_find').enabled(!this.preview && this.linked && !this.loading)
            .onClick((): void => { this.search(); })
          if (this.query.trim().length > 0 && !this.query.trim().startsWith('https://')) {
            Button($r('app.string.home_invite_lookup')).enabled(!this.preview && this.linked && !this.loading).onClick((): void => { this.invite(); })
          }
          if (this.loading) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
          if (this.error.length > 0) { SettingsFootnote({ text: homeFailure(this.error), error: true }) }
          if (this.channel.id.length > 0) { ChannelListRow({ item: this.channel, onAction: (): void => { this.onOpen(this.channel); } }) }
          ForEach(this.items, (item: HomeItem) => {
            ChannelListRow({ item: item, onAction: (): void => { this.onOpen(item); } })
          }, (item: HomeItem): string => item.id)
          if (this.nextCursor.length > 0) { Button($r('app.string.home_load_more')).enabled(!this.loading).onClick((): void => { this.search(true); }) }
          if (this.loaded && this.items.length === 0 && this.channel.id.length === 0 && this.error.length === 0) {
            SettingsFootnote({ text: this.query.trim().length > 0 ? $r('app.string.no_matching_channels') : $r('app.string.channels_empty') })
          }
          SettingsRow({ label: $r('app.string.create_channel'), accent: true, interactable: !this.preview, onAction: this.onCreate })
        }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') }).padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
      }.id('wharmony_channel_find_page').width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
    }
  }
}
