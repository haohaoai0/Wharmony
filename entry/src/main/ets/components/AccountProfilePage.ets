import { SettingsRow } from './SettingsRow';
import { SettingsValueRow } from './SettingsPrimitives';
import { ConversationAvatar } from './ConversationAvatar';
import { OverlayMaterialCache } from '../theme/SystemMaterial';
import { SettingsDestination } from './SettingsDestination';
import { SettingsGroup, SettingsDivider, SettingsFootnote, SettingsHero } from './SettingsPrimitives';
import { settingsPagePadding } from '../theme/PresentationTheme';
import { image } from '@kit.ImageKit';
import { OwnPhoto, ProfilePhotoCandidate, chooseProfilePhoto } from '../services/ProfilePhotoService';
import { accountSettingsService, settingsFailure } from '../services/AccountSettingsService';
import { APP_ACCENT_KEY, accentColor } from '../theme/AccentColors';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { ChromeMetrics } from '../theme/WharmonyChrome';

@Component
export struct AccountProfilePage {
  @Prop qr: boolean = false;
  @Prop preview: boolean = false;
  @Prop @Watch('connectionChanged') connected: boolean = false;
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp('wharmony.dark_appearance') darkAppearance: boolean = false;
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State photo: OwnPhoto = { state: 'unknown', id: '', url: '' };
  @State photoPreview: image.PixelMap | null = null;
  @State removingPhoto: boolean = false;
  @State editorVisible: boolean = false;
  @State editingField: string = '';
  private editorMaterial: OverlayMaterialCache = new OverlayMaterialCache();
  private candidate: ProfilePhotoCandidate | null = null;
  @State name: string = '';
  @State about: string = '';
  @State phone: string = '';
  @State username: string = '';
  @State savedName: string = '';
  @State savedAbout: string = '';
  @State syncPending: boolean = false;
  @State loaded: boolean = false;
  @State loading: boolean = false;
  @State saving: boolean = false;
  @State hasError: boolean = false;
  @State errorMessage: Resource = $r('app.string.settings_request_failed');
  @State result: ResourceStr = '';
  @State refreshRequired: boolean = false;
  private alive: boolean = false;
  private visible: boolean = false;
  private reloadPending: boolean = false;
  private generation: number = 0;
  private scroller: Scroller = new Scroller();
  private metrics: ChromeMetrics = new ChromeMetrics();

  aboutToAppear(): void { this.alive = true; this.metrics.load(this.getUIContext()); }
  aboutToDisappear(): void { this.alive = false; this.generation++; this.name = ''; this.about = ''; this.phone = ''; this.username = ''; this.photo = { state: 'unknown', id: '', url: '' }; this.discardPhoto(); }
  private connectionChanged(): void {
    if (!this.alive) { return; }
    this.generation++; this.loaded = false; this.load();
  }
  private finish(write: boolean): void {
    if (write) { this.saving = false; } else { this.loading = false; }
    if (this.alive && this.visible && this.reloadPending) { this.reloadPending = false; this.load(); }
  }
  private async load(): Promise<void> {
    if (!this.alive || !this.visible) { return; }
    if (this.loading || this.saving) { this.reloadPending = true; return; }
    this.reloadPending = false;
    if (this.preview || !this.connected) {
      this.hasError = true;
      this.errorMessage = this.preview ? $r('app.string.settings_account_required') : $r('app.string.settings_account_offline');
      return;
    }
    const generation = ++this.generation; this.loading = true;
    try {
      const profile = await accountSettingsService.profile();
      if (!this.alive || !this.visible || generation !== this.generation) { return; }
      this.phone = profile.phone; this.username = profile.username ?? '';
      this.name = profile.name; this.savedName = profile.name; this.syncPending = profile.nameSyncPending;
      this.about = profile.about ?? ''; this.savedAbout = this.about;
      this.loaded = true; this.hasError = false; this.refreshRequired = false;
      try {
        const photo = await accountSettingsService.photo();
        if (this.alive && this.visible && generation === this.generation) { this.photo = photo; }
      } catch (error) { if (this.alive && this.visible && generation === this.generation) { this.photo = { state: 'error', id: '', url: '' }; } }
    } catch (error) {
      if (this.alive && this.visible && generation === this.generation) { this.hasError = true; this.errorMessage = settingsFailure(error as Error); }
    } finally { this.finish(false); }
  }
  private canEdit(): boolean { return this.alive && this.visible && this.loaded && !this.loading && !this.saving && !this.refreshRequired && !this.preview && this.connected; }
  private async save(name: boolean): Promise<void> {
    if (!this.canEdit()) { return; }
    const generation = ++this.generation; this.saving = true; this.hasError = false; this.result = '';
    try {
      if (name) {
        if (this.syncPending && this.name === this.savedName) {
          await accountSettingsService.syncName(this.savedName);
          if (!this.alive || !this.visible || generation !== this.generation) { return; }
          this.syncPending = false; this.result = $r('app.string.settings_profile_name_synced');
        } else {
          const result = await accountSettingsService.name(this.name);
          if (!this.alive || !this.visible || generation !== this.generation) { return; }
          this.name = result.name; this.savedName = result.name; this.syncPending = result.syncPending;
          this.result = result.syncPending ? $r('app.string.settings_profile_name_pending') : $r('app.string.settings_profile_name_synced');
        }
      } else {
        const profile = await accountSettingsService.about(this.about);
        if (!this.alive || !this.visible || generation !== this.generation) { return; }
        this.about = profile.about ?? ''; this.savedAbout = this.about; this.result = $r('app.string.settings_server_saved');
      }
    } catch (error) {
      if (this.alive && this.visible && generation === this.generation) {
        const message = (error as Error).message;
        this.refreshRequired = message.indexOf('SETTINGS_SAVED_REFRESH_FAILED') >= 0 || message.indexOf('SETTINGS_SAVE_NOT_CONFIRMED') >= 0 || message.indexOf('SETTINGS_OPERATION_PENDING') >= 0;
        this.hasError = true; this.errorMessage = settingsFailure(error as Error);
      }
    } finally { this.finish(true); }
  }
  private discardPhoto(): void {
    const candidate = this.candidate; this.candidate = null; this.photoPreview = null;
    if (candidate !== null) { candidate.dispose().catch((): void => {}); }
  }
  private async pickPhoto(): Promise<void> {
    if (!this.canEdit()) { return; }
    const context = this.getUIContext().getHostContext();
    if (context === undefined) { return; }
    const generation = ++this.generation; this.saving = true; this.result = '';
    try {
      const candidate = await chooseProfilePhoto(context, (): boolean => this.alive && this.visible && generation === this.generation);
      if (candidate !== null) {
        this.discardPhoto(); this.candidate = candidate; this.photoPreview = candidate.preview; this.removingPhoto = false;
      }
    } catch (error) { if (this.alive && this.visible && generation === this.generation) { this.hasError = true; this.errorMessage = $r('app.string.profile_photo_select_failed'); } }
    finally { this.finish(true); }
  }
  private async uploadPhoto(remove: boolean): Promise<void> {
    if (!this.canEdit() || (remove ? !this.removingPhoto : this.candidate === null)) { return; }
    const candidate = this.candidate;
    if (!remove && candidate === null) { return; }
    const generation = ++this.generation; this.saving = true; this.hasError = false; this.result = '';
    try {
      const photo = remove ? await accountSettingsService.removePhoto() : await accountSettingsService.setPhoto(candidate === null ? new ArrayBuffer(0) : candidate.bytes);
      if (!this.alive || !this.visible || generation !== this.generation) { return; }
      this.photo = photo; this.discardPhoto(); this.removingPhoto = false; this.result = $r('app.string.settings_server_saved');
    } catch (error) {
      if (this.alive && this.visible && generation === this.generation) {
        const message = (error as Error).message;
        this.refreshRequired = message.indexOf('SETTINGS_SAVED_REFRESH_FAILED') >= 0 || message.indexOf('SETTINGS_SAVE_NOT_CONFIRMED') >= 0 || message.indexOf('SETTINGS_OPERATION_PENDING') >= 0;
        this.hasError = true; this.errorMessage = settingsFailure(error as Error);
      }
    } finally { this.finish(true); }
  }
  private openEditor(field: string): void {
    if (!this.canEdit()) { return; }
    this.editingField = field; this.name = this.savedName; this.about = this.savedAbout;
    this.hasError = false; this.result = ''; this.editorVisible = true;
  }
  @Builder
  private editor() {
    Scroll() {
      Column({ space: $r('app.float.settings_group_gap') }) {
        Text(this.editingField === 'name' ? $r('app.string.profile_name') : this.editingField === 'about' ? $r('app.string.profile_about') : $r('app.string.settings_profile_edit_photo'))
          .fontSize($r('app.float.settings_hero_title_size')).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        if (this.editingField === 'photo') { this.photoEditor() }
        else if (this.editingField === 'name') {
          SettingsGroup() {
            TextInput({ text: this.name, placeholder: $r('app.string.profile_name') }).id('wharmony_profile_name_input').maxLength(25).enabled(this.canEdit())
              .fontColor($r('app.color.text_primary')).backgroundColor(Color.Transparent).height($r('app.float.settings_field_height'))
              .onChange((value: string): void => { this.name = value; })
          }
          Button(this.syncPending && this.name === this.savedName ? $r('app.string.settings_profile_retry_sync') : $r('app.string.settings_save_name'))
            .id('wharmony_profile_save_name').fontColor($r('app.color.text_on_accent')).backgroundColor(accentColor(this.accentTheme))
            .width('100%').height($r('app.float.chat_action_height'))
            .enabled(this.canEdit() && this.name.trim().length > 0 && (this.name !== this.savedName || this.syncPending)).onClick((): void => { this.save(true); })
        } else {
          SettingsGroup() {
            TextArea({ text: this.about, placeholder: $r('app.string.set_about') }).id('wharmony_profile_about_input').maxLength(139).maxLines(4).enabled(this.canEdit())
              .fontColor($r('app.color.text_primary')).backgroundColor(Color.Transparent).onChange((value: string): void => { this.about = value; })
          }
          Button($r('app.string.settings_save_about')).id('wharmony_profile_save_about').fontColor($r('app.color.text_on_accent'))
            .backgroundColor(accentColor(this.accentTheme)).width('100%').height($r('app.float.chat_action_height'))
            .enabled(this.canEdit() && this.about !== this.savedAbout).onClick((): void => { this.save(false); })
        }
        if (this.hasError) { SettingsFootnote({ text: this.errorMessage, error: true }) }
        if (this.result !== '') { SettingsFootnote({ text: this.result }) }
      }.width('100%').padding($r('app.float.settings_hero_inset'))
    }.width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
  }
  @Builder
  private photoEditor() {
    if (this.photoPreview !== null) {
      Image(this.photoPreview).id('wharmony_profile_photo_preview').width($r('app.float.settings_header_avatar')).height($r('app.float.settings_header_avatar')).objectFit(ImageFit.Cover).borderRadius($r('app.float.card_radius'))
    } else if (this.photo.state === 'found') {
      Image(this.photo.url).id('wharmony_profile_photo').width($r('app.float.settings_header_avatar')).height($r('app.float.settings_header_avatar')).objectFit(ImageFit.Cover).borderRadius($r('app.float.card_radius'))
    } else {
      Text(this.photo.state === 'absent' ? $r('app.string.profile_photo_absent') : $r('app.string.settings_not_loaded')).fontColor($r('app.color.text_secondary')).width('100%')
    }
    Button($r('app.string.profile_photo_choose')).id('wharmony_profile_photo_picker').enabled(this.canEdit()).fontColor(accentColor(this.accentTheme)).backgroundColor(Color.Transparent).onClick((): void => { this.pickPhoto(); })
    if (this.photoPreview !== null) {
      Text($r('app.string.profile_photo_crop_caption')).fontSize($r('app.float.caption_size')).fontColor($r('app.color.text_secondary'))
      Button($r('app.string.profile_photo_upload')).id('wharmony_profile_photo_upload').enabled(this.canEdit()).onClick((): void => { this.uploadPhoto(false); })
      Button($r('app.string.cancel_action')).enabled(!this.saving).onClick((): void => { this.discardPhoto(); })
    }
    if (this.photo.state === 'found' && this.photoPreview === null) {
      Button($r('app.string.profile_photo_remove')).id('wharmony_profile_photo_remove').enabled(this.canEdit()).fontColor($r('app.color.text_error'))
        .onClick((): void => { this.removingPhoto = true; })
      if (this.removingPhoto) {
        Text($r('app.string.profile_photo_remove_confirm')).fontColor($r('app.color.text_primary'))
        Button($r('app.string.profile_photo_remove')).enabled(this.canEdit()).onClick((): void => { this.uploadPhoto(true); })
        Button($r('app.string.cancel_action')).enabled(!this.saving).onClick((): void => { this.removingPhoto = false; })
      }
    }
  }
  build() {
    SettingsDestination({ title: this.qr ? $r('app.string.profile_qr') : $r('app.string.profile_title'), scroller: this.scroller,
      onVisible: (): void => { this.visible = true; this.load(); },
      onInvisible: (): void => { this.visible = false; this.generation++; this.reloadPending = true; this.editorVisible = false; } }) {
      Scroll(this.scroller) {
        Column({ space: $r('app.float.settings_group_gap') }) {
          if (this.loading || this.saving) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
          if (this.qr) {
            if (this.loaded && /^[1-9][0-9]{5,14}$/.test(this.phone)) {
              SettingsGroup() {
                Column({ space: $r('app.float.settings_hero_gap') }) {
                  ConversationAvatar({ title: this.savedName, photoUrl: this.photo.state === 'found' ? this.photo.url : '', avatarSize: $r('app.float.chat_avatar_size') })
                  Text(this.savedName).fontSize($r('app.float.settings_row_text_size')).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
                  QRCode('https://wa.me/' + this.phone).id('wharmony_profile_contact_qr').width($r('app.float.qr_size')).height($r('app.float.qr_size'))
                    .color($r('app.color.qr_foreground')).backgroundColor($r('app.color.qr_background'))
                  Text('https://wa.me/' + this.phone).fontSize($r('app.float.settings_caption_size')).fontColor($r('app.color.text_secondary')).copyOption(CopyOptions.LocalDevice)
                }.width('100%').padding($r('app.float.settings_qr_card_inset'))
              }
              SettingsFootnote({ text: $r('app.string.settings_contact_qr_caption') })
            } else {
              SettingsHero({ symbol: $r('sys.symbol.qrcode'), title: $r('app.string.profile_qr') })
            }
          } else {
            Column({ space: $r('app.float.settings_hero_gap') }) {
              ConversationAvatar({ title: this.savedName, photoUrl: this.photo.state === 'found' ? this.photo.url : '', avatarSize: $r('app.float.settings_profile_avatar') })
              Button($r('app.string.settings_profile_edit_photo')).id('wharmony_profile_photo_choose').enabled(this.canEdit())
                .fontSize($r('app.float.settings_value_size')).fontColor(accentColor(this.accentTheme)).backgroundColor(Color.Transparent)
                .onClick((): void => { this.openEditor('photo'); })
            }.width('100%').padding({ top: $r('app.float.settings_hero_inset'), bottom: $r('app.float.settings_hero_inset') })
            SettingsGroup({ footer: $r('app.string.settings_profile_primary_caption') }) {
              SettingsRow({ grouped: true, label: $r('app.string.profile_name'), value: this.loaded ? this.savedName : $r('app.string.settings_not_loaded'),
                controlId: 'wharmony_profile_edit_name', interactable: this.canEdit(), onAction: (): void => { this.openEditor('name'); } })
              SettingsDivider()
              SettingsRow({ grouped: true, label: $r('app.string.profile_about'), value: this.loaded ? this.savedAbout : $r('app.string.settings_not_loaded'),
                controlId: 'wharmony_profile_edit_about', interactable: this.canEdit(), onAction: (): void => { this.openEditor('about'); } })
              SettingsDivider()
              SettingsValueRow({ label: $r('app.string.profile_username'), value: this.loaded ? (this.username.length > 0 ? '@' + this.username : $r('app.string.settings_username_absent')) : $r('app.string.settings_not_loaded') })
              SettingsDivider()
              SettingsValueRow({ label: $r('app.string.profile_phone'), value: this.loaded ? this.phone : $r('app.string.settings_not_loaded') })
            }
          }
          if (this.hasError) { SettingsFootnote({ text: this.errorMessage, controlId: 'wharmony_profile_error', error: true }) }
          if (this.result !== '') { SettingsFootnote({ text: this.result, controlId: 'wharmony_profile_result' }) }
          SettingsGroup() {
            SettingsRow({ grouped: true, accent: true, label: $r('app.string.settings_refresh'), controlId: 'wharmony_profile_refresh', showChevron: false,
              interactable: !this.loading && !this.saving && this.connected && !this.preview, onAction: (): void => { this.load(); } })
          }
        }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
          .padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
      }.id(this.qr ? 'wharmony_profile_qr_page' : 'wharmony_profile_editor').width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
        .bindSheet($$this.editorVisible, this.editor(), this.editorMaterial.sheet({ height: SheetSize.LARGE, preferType: SheetType.BOTTOM,
          showClose: true, dragBar: true, onDisappear: (): void => { this.discardPhoto(); this.name = this.savedName; this.about = this.savedAbout; } }, this.materialRevision))
    }
  }
}
