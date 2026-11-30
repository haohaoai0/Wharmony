import { SettingsDestination } from './SettingsDestination';
import { SettingsGroup, SettingsDivider, SettingsFootnote } from './SettingsPrimitives';
import { settingsPagePadding } from '../theme/PresentationTheme';
import { StorageClearResult, StorageDirectoryUsage, StorageResultStatus, StorageUsageSnapshot,
  storageSettingsService } from '../services/StorageSettingsService';
import { APP_ACCENT_KEY, accentColor } from '../theme/AccentColors';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { ChromeMetrics } from '../theme/WharmonyChrome';
import { ControlMaterialCache } from '../theme/SystemMaterial';
import { SettingsRow } from './SettingsRow';

@Component
export struct StorageSettingsPage {
  onManageWallpaper: () => void = (): void => {};
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp('wharmony.dark_appearance') darkAppearance: boolean = false;
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State usage: StorageUsageSnapshot = new StorageUsageSnapshot();
  @State clearResult: StorageClearResult = new StorageClearResult();
  @State loaded: boolean = false;
  @State loading: boolean = false;
  @State clearing: boolean = false;
  @State confirming: boolean = false;
  @State showResult: boolean = false;
  @State busyResult: boolean = false;
  private alive: boolean = false;
  private generation: number = 0;
  private scroller: Scroller = new Scroller();
  private metrics: ChromeMetrics = new ChromeMetrics();
  private pageMaterial: ControlMaterialCache = new ControlMaterialCache();

  aboutToAppear(): void {
    this.alive = true; this.loading = false; this.clearing = false; this.confirming = false;
    this.metrics.load(this.getUIContext()); this.refresh();
  }
  aboutToDisappear(): void { this.alive = false; this.generation++; this.confirming = false; }

  private async refresh(): Promise<void> {
    if (!this.alive || this.loading || this.clearing) { return; }
    const generation: number = ++this.generation;
    this.loading = true; this.confirming = false; this.showResult = false; this.busyResult = false;
    try {
      const context = this.getUIContext().getHostContext();
      const usage: StorageUsageSnapshot = context === undefined ? new StorageUsageSnapshot() : await storageSettingsService.inspect(context);
      if (!this.alive || generation !== this.generation) { return; }
      if (usage.status === StorageResultStatus.Busy) { this.busyResult = true; }
      else { this.usage = usage; this.loaded = true; }
    } catch (error) {
      if (this.alive && generation === this.generation) { this.usage = new StorageUsageSnapshot(); this.loaded = true; }
    } finally { if (this.alive && generation === this.generation) { this.loading = false; } }
  }

  private canClear(): boolean {
    return this.loaded && !this.loading && !this.clearing && !this.busyResult &&
      this.usage.cache.status !== StorageResultStatus.Failed && this.usage.cache.files > 0;
  }

  private async clear(): Promise<void> {
    if (!this.confirming || !this.canClear()) { return; }
    const generation: number = ++this.generation;
    this.confirming = false; this.clearing = true; this.showResult = false; this.busyResult = false;
    try {
      const context = this.getUIContext().getHostContext();
      const result: StorageClearResult = context === undefined ? new StorageClearResult() : await storageSettingsService.clearCache(context);
      if (!this.alive || generation !== this.generation) { return; }
      this.clearResult = result;
      if (result.status === StorageResultStatus.Busy) { this.busyResult = true; }
      else { this.usage = result.usage; this.loaded = true; this.showResult = true; }
    } catch (error) {
      if (this.alive && generation === this.generation) {
        this.clearResult = new StorageClearResult(); this.showResult = true;
        this.usage = new StorageUsageSnapshot(); this.loaded = true;
      }
    } finally { if (this.alive && generation === this.generation) { this.clearing = false; } }
  }

  private resultText(): Resource {
    if (this.clearResult.status === StorageResultStatus.Complete) {
      return $r('app.string.storage_settings_cleared', this.clearResult.deletedFiles);
    }
    if (this.clearResult.status === StorageResultStatus.Partial) {
      return $r('app.string.storage_settings_clear_partial', this.clearResult.deletedFiles);
    }
    return $r('app.string.storage_settings_clear_failed');
  }

  @Builder
  private confirmation() {
    Column({ space: $r('app.float.content_gap') }) {
      Text($r('app.string.storage_settings_confirm_title')).fontSize($r('app.float.chat_title_size'))
        .fontColor($r('app.color.text_primary')).fontWeight(FontWeight.Medium).width('100%')
      Text($r('app.string.storage_settings_confirm_caption')).fontSize($r('app.float.body_size'))
        .fontColor($r('app.color.text_secondary')).width('100%')
      Row({ space: $r('app.float.chat_row_gap') }) {
        Button($r('app.string.cancel_action')).id('wharmony_storage_clear_cancel').layoutWeight(1)
          .fontColor(accentColor(this.accentTheme)).backgroundColor(Color.Transparent)
          .onClick((): void => { this.confirming = false; })
        Button($r('app.string.storage_settings_confirm')).id('wharmony_storage_clear_confirm').layoutWeight(1)
          .fontColor($r('app.color.text_on_accent')).backgroundColor(accentColor(this.accentTheme))
          .enabled(this.canClear()).onClick((): void => { this.clear(); })
      }.width('100%')
    }.id('wharmony_storage_clear_confirmation').width('100%').padding($r('app.float.chat_row_padding'))
      .backgroundColor($r('app.color.surface')).borderRadius($r('app.float.card_radius'))
  }

  build() {
    SettingsDestination({ title: $r('app.string.settings_storage'), scroller: this.scroller }) {
      Scroll(this.scroller) {
        Column({ space: $r('app.float.settings_group_gap') }) {
          SettingsGroup({ title: $r('app.string.settings_section_local_storage'), footer: $r('app.string.storage_settings_files_caption') }) {
            StorageUsageCard({ label: $r('app.string.storage_settings_files'), usage: this.usage.files, loaded: this.loaded, control: 'wharmony_storage_files' })
            SettingsDivider()
            StorageUsageCard({ label: $r('app.string.storage_settings_cache'), usage: this.usage.cache, loaded: this.loaded, control: 'wharmony_storage_cache' })
          }
          if (this.clearing || this.loading) {
            SettingsFootnote({ text: this.clearing ? $r('app.string.storage_settings_clearing') : $r('app.string.storage_settings_reading'), controlId: 'wharmony_storage_loading' })
          }
          if (this.busyResult) { SettingsFootnote({ text: $r('app.string.storage_settings_busy'), controlId: 'wharmony_storage_busy' }) }
          if (this.showResult) { SettingsFootnote({ text: this.resultText(), controlId: 'wharmony_storage_result', error: this.clearResult.status === StorageResultStatus.Failed }) }
          SettingsGroup({ title: $r('app.string.settings_section_storage_tools'), footer: $r('app.string.storage_settings_scope') }) {
            SettingsRow({ grouped: true, label: $r('app.string.storage_settings_clear'), controlId: 'wharmony_storage_clear',
              interactable: this.canClear() && !this.confirming, onAction: (): void => { this.confirming = true; this.showResult = false; } })
            SettingsDivider()
            SettingsRow({ grouped: true, label: $r('app.string.storage_settings_wallpaper'), controlId: 'wharmony_storage_wallpaper',
              interactable: !this.clearing, onAction: this.onManageWallpaper })
          }
          if (this.confirming) { this.confirmation() }
          SettingsGroup() {
            SettingsRow({ grouped: true, accent: true, label: $r('app.string.settings_refresh'), controlId: 'wharmony_storage_refresh', showChevron: false,
              interactable: !this.loading && !this.clearing, onAction: (): void => { this.refresh(); } })
          }
        }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
          .padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
      }.id('wharmony_storage_page').width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
    }
  }
}

function storageByteLabel(bytes: number): Resource {
    if (bytes >= 1073741824) { return $r('app.string.storage_settings_size_gib', (bytes / 1073741824).toFixed(1)); }
    if (bytes >= 1048576) { return $r('app.string.storage_settings_size_mib', (bytes / 1048576).toFixed(1)); }
    if (bytes >= 1024) { return $r('app.string.storage_settings_size_kib', (bytes / 1024).toFixed(1)); }
    return $r('app.string.storage_settings_size_bytes', bytes.toFixed(0));
}


@Component
struct StorageUsageCard {
  @Prop label: Resource = $r('app.string.storage_settings_files');
  @Prop usage: StorageDirectoryUsage = new StorageDirectoryUsage();
  @Prop loaded: boolean = false;
  @Prop control: string = '';
  build() {
    Column({ space: $r('app.float.chat_small_gap') }) {
      Text(this.label).fontSize($r('app.float.settings_caption_size'))
        .fontColor($r('app.color.text_primary')).width('100%')
      Text(!this.loaded ? $r('app.string.storage_settings_reading') : this.usage.status === StorageResultStatus.Failed ?
        $r('app.string.storage_settings_unavailable') : storageByteLabel(this.usage.bytes))
        .id(this.control + '_bytes').fontSize($r('app.float.settings_storage_value_size')).fontColor($r('app.color.text_primary')).width('100%')
      if (this.loaded && this.usage.status !== StorageResultStatus.Failed) {
        Text($r('app.string.storage_settings_counts', this.usage.files, this.usage.directories))
          .fontSize($r('app.float.caption_size')).fontColor($r('app.color.text_secondary')).width('100%')
      }
      if (this.loaded && this.usage.status === StorageResultStatus.Partial) {
        Text($r('app.string.storage_settings_partial')).id(this.control + '_partial')
          .fontSize($r('app.float.caption_size')).fontColor($r('app.color.text_secondary')).width('100%')
      }
    }.id(this.control).width('100%').alignItems(HorizontalAlign.Start).padding($r('app.float.chat_row_padding'))
      .backgroundColor(Color.Transparent)
  }
}
