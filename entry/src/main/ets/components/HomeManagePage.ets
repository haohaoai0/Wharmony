import { HomeItem, emptyHomeItem, emptyHomeOptions } from '../models/HomeFeedModels';
import { homeFeedService, homeFailure } from '../services/HomeFeedService';
import { waEngineService } from '../services/WaEngineService';
import { SettingsDestination } from './SettingsDestination';
import { SettingsRow } from './SettingsRow';
import { SettingsFootnote } from './SettingsPrimitives';
import { HomeFeedPanel } from './HomeFeedPanel';
import { settingsPagePadding } from '../theme/PresentationTheme';
import { ChromeMetrics } from '../theme/WharmonyChrome';

@Component
export struct HomeManagePage {
  @Prop address: string = '';
  @Prop linked: boolean = false;
  @Prop preview: boolean = false;
  onEdit: (action: string, target: string) => void = (): void => {};
  onChanged: () => void = (): void => {};
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State community: HomeItem = emptyHomeItem();
  @State mode: string = '';
  @State busy: boolean = false;
  @State errorCode: string = '';
  @State resultState: string = '';
  @State visible: boolean = false;
  private alive: boolean = false;
  private generation: number = 0;
  private operation: string = '';
  private scroller: Scroller = new Scroller();
  private metrics: ChromeMetrics = new ChromeMetrics();
  aboutToAppear(): void { this.alive = true; this.metrics.load(this.getUIContext()); }
  aboutToDisappear(): void { this.alive = false; this.generation++; }
  private admin(): boolean { return this.community.role === 'owner' || this.community.role === 'admin'; }
  private async refresh(): Promise<void> {
    if (this.preview || !this.linked || !waEngineService.isForeground()) { return; }
    const generation = this.generation;
    try {
      const result = await homeFeedService.feed('community_info', this.address, '', true);
      if (!this.alive || !this.visible || generation !== this.generation) { return; }
      if (result.items.length > 0) { this.community = result.items[0]; }
      this.errorCode = result.errorCode;
    } catch (error) { if (this.alive && this.visible && generation === this.generation) { this.errorCode = (error as Error).message; } }
  }
  private confirm(action: string, body: string = ''): void {
    if (this.busy || this.resultState === 'unknown' || this.preview || !this.linked) { return; }
    this.getUIContext().showAlertDialog({ title: $r('app.string.home_confirm_action'), message: $r('app.string.home_confirm_description'),
      primaryButton: { value: $r('app.string.cancel_action'), action: (): void => {} },
      secondaryButton: { value: $r('app.string.home_continue'), action: (): void => { this.perform(action, body); } } });
  }
  private async perform(action: string, body: string): Promise<void> {
    if (this.busy || this.preview || !this.linked) { return; }
    this.busy = true; this.errorCode = ''; const generation = this.generation;
    this.operation = homeFeedService.operation();
    try {
      const result = await homeFeedService.action(action, this.address, body, emptyHomeOptions(), this.operation);
      if (!this.alive || !this.visible || generation !== this.generation) { return; }
      this.errorCode = result.errorCode; this.resultState = result.state;
      if (result.state === 'confirmed') { this.mode = ''; this.onChanged(); await this.refresh(); }
    } catch (error) { if (this.alive && this.visible && generation === this.generation) { this.errorCode = (error as Error).message; if (this.errorCode.includes('PENDING')) { this.resultState = 'unknown'; } } }
    finally { if (this.alive && generation === this.generation) { this.busy = false; } }
  }
  build() {
    SettingsDestination({ title: $r('app.string.home_manage_community'), scroller: this.scroller,
      onVisible: (): void => { this.visible = true; this.refresh(); },
      onInvisible: (): void => { this.visible = false; this.generation++; },
      onBack: (): boolean => { if (this.mode.length > 0) { this.mode = ''; return true; } return false; } }) {
      if (this.mode.length > 0) {
        Column() {
          if (this.errorCode.length > 0) { SettingsFootnote({ text: homeFailure(this.errorCode), error: true }) }
          HomeFeedPanel({ section: this.mode === 'link' ? 'groups_linkable' : 'subgroups', address: this.mode === 'link' ? '' : this.address,
            active: this.visible, linked: this.linked, preview: this.preview, showCreate: false,
            topInset: this.topInset + this.metrics.titleHeight, bottomInset: this.bottomInset,
            onOpen: (item: HomeItem): void => { this.confirm(this.mode === 'link' ? 'community_link_group' : 'community_unlink_group', item.id); } })
        }.height('100%').width('100%')
      } else {
        Scroll(this.scroller) {
          Column({ space: $r('app.float.settings_group_gap') }) {
            Text(this.community.title).fontSize($r('app.float.heading_size')).fontColor($r('app.color.text_primary')).width('100%')
            if (this.errorCode.length > 0) { SettingsFootnote({ text: homeFailure(this.errorCode), error: true }) }
            if (this.resultState === 'unknown') { SettingsFootnote({ text: $r('app.string.home_result_unconfirmed'), error: true }) }
            if (this.resultState === 'partial') { SettingsFootnote({ text: $r('app.string.home_partial_action'), error: true }) }
            if (this.admin()) {
              SettingsRow({ label: $r('app.string.home_edit_community'), interactable: !this.busy && this.resultState !== 'unknown', onAction: (): void => { this.onEdit('community_description', this.address); } })
              SettingsRow({ label: $r('app.string.home_link_group'), interactable: !this.busy && this.resultState !== 'unknown', onAction: (): void => { this.mode = 'link'; } })
              SettingsRow({ label: $r('app.string.home_unlink_group'), interactable: !this.busy && this.resultState !== 'unknown', onAction: (): void => { this.mode = 'unlink'; } })
              SettingsRow({ label: $r('app.string.home_deactivate_community'), interactable: !this.busy && this.resultState !== 'unknown', onAction: (): void => { this.confirm('community_deactivate'); } })
            }
            SettingsRow({ label: $r('app.string.home_leave_community'), interactable: !this.preview && this.linked && !this.busy && this.resultState !== 'unknown', onAction: (): void => { this.confirm('community_leave'); } })
            SettingsFootnote({ text: $r('app.string.home_community_management_description') })
            if (this.busy) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
          }.width('100%').padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
        }.width('100%').height('100%').scrollBar(BarState.Off)
      }
    }
  }
}
