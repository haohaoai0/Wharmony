import { SettingsDestination } from './SettingsDestination';
import { SettingsGroup, SettingsDivider, SettingsFootnote } from './SettingsPrimitives';
import { SettingsRow } from './SettingsRow';
import { ContactsPage } from './ContactsPage';
import { HomeActionResult, emptyHomeOptions } from '../models/HomeFeedModels';
import { Conversation, displayName } from '../models/ChatModels';
import { homeFeedService, homeFailure } from '../services/HomeFeedService';
import { accountSettingsService } from '../services/AccountSettingsService';
import { settingsPagePadding } from '../theme/PresentationTheme';
import { ChromeMetrics } from '../theme/WharmonyChrome';
import { ChatAttachment, chooseChatAttachment } from '../services/ChatContentService';

@Component
export struct HomeEditorPage {
  @Prop action: string = 'community_create';
  @Prop target: string = '';
  @Prop preview: boolean = false;
  onSaved: (result: HomeActionResult) => void = (): void => {};
  onPrivacy: () => void = (): void => {};
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State body: string = '';
  @State description: string = '';
  @State recipients: Conversation[] = [];
  @State picker: boolean = false;
  @State busy: boolean = false;
  @State errorCode: string = '';
  @State resultState: string = '';
  @State createdId: string = '';
  @State loadingChannel: boolean = false;
  @State audienceToken: string = '';
  @State attachment: ChatAttachment | null = null;
  @State pollMode: boolean = false;
  @State pollOptions: string[] = ['', ''];
  @State pollMultiple: boolean = false;
  private operation: string = '';
  private generation: number = 0;
  private alive: boolean = false;
  private visible: boolean = false;
  private scroller: Scroller = new Scroller();
  private metrics: ChromeMetrics = new ChromeMetrics();
  aboutToAppear(): void { this.alive = true; this.operation = homeFeedService.operation(); this.metrics.load(this.getUIContext()); }
  aboutToDisappear(): void { this.alive = false; this.generation++; this.recipients = []; this.body = ''; this.attachment = null; }
  private async selectMedia(): Promise<void> {
    if (this.preview || this.frozen() || (this.action !== 'status_post' && this.action !== 'channel_post') ||
      (this.action === 'channel_post' && this.pollMode)) { return; }
    const context = this.getUIContext().getHostContext(); if (context === undefined) { return; }
    const generation = this.generation; this.busy = true;
    try { const picked = await chooseChatAttachment(context, 'photo'); if (this.alive && generation === this.generation && picked !== null) { this.attachment = picked; this.changed(); } }
    catch (error) { if (this.alive && generation === this.generation) { this.errorCode = (error as Error).message; } }
    finally { if (this.alive && generation === this.generation) { this.busy = false; } }
  }
  private frozen(): boolean {
    return this.busy || this.resultState === 'unknown' || this.resultState === 'pending_approval' ||
      this.resultState === 'needs_configuration' || (this.action === 'group_create' && this.createdId.length > 0);
  }
  private title(): Resource {
    if (this.action === 'group_create') {
      return this.picker ? $r('app.string.group_members_select') : $r('app.string.new_group');
    }
    if (this.action === 'status_post') { return $r('app.string.compose_status'); }
    if (this.action === 'channel_create') { return $r('app.string.create_channel'); }
    if (this.action === 'channel_post') { return $r('app.string.home_channel_post'); }
    if (this.action === 'community_create_group') { return $r('app.string.home_create_group'); }
    if (this.action === 'community_description') { return $r('app.string.home_edit_community'); }
    if (this.action === 'channel_update') { return $r('app.string.home_edit_channel'); }
    return $r('app.string.create_community');
  }
  private changed(): void {
    if (this.resultState === 'rejected') { this.resultState = ''; }
    this.errorCode = ''; this.operation = homeFeedService.operation();
  }
  private async audience(): Promise<void> {
    if (this.action !== 'status_post' || this.preview) { return; }
    const generation = this.generation;
    try {
      const audience = await accountSettingsService.audience(true);
      if (!this.alive || !this.visible || generation !== this.generation) { return; }
      this.audienceToken = audience.observed && audience.editable ? audience.token : '';
    } catch (error) { if (this.alive && this.visible && generation === this.generation) { this.errorCode = (error as Error).message; } }
  }
  private async channelInfo(): Promise<void> {
    if (this.action !== 'channel_update' || this.preview || this.loadingChannel || !this.visible) { return; }
    this.loadingChannel = true; this.errorCode = '';
    const generation = this.generation;
    try {
      const result = await homeFeedService.feed('channel_info', this.target, '', true);
      if (!this.alive || !this.visible || generation !== this.generation) { return; }
      if (result.items.length > 0) {
        this.body = result.items[0].title;
        this.description = result.items[0].body;
      } else { this.errorCode = result.errorCode.length > 0 ? result.errorCode : 'CHANNEL_LOOKUP_FAILED'; }
    } catch (error) {
      if (this.alive && this.visible && generation === this.generation) { this.errorCode = (error as Error).message; }
    } finally {
      if (generation === this.generation) { this.loadingChannel = false; }
    }
  }
  private async checkUnknown(): Promise<void> {
    if (this.preview || this.busy || this.resultState !== 'unknown' || this.action !== 'channel_update' || !this.visible) { return; }
    this.busy = true; this.errorCode = '';
    const generation = this.generation;
    try {
      const result = await homeFeedService.feed('channel_info', this.target, '', true);
      if (!this.alive || !this.visible || generation !== this.generation) { return; }
      if (result.items.length > 0 && result.items[0].title === this.body && result.items[0].body === this.description) {
        this.resultState = 'confirmed';
        this.errorCode = '';
        this.onSaved({ state: 'confirmed', resourceId: this.target, errorCode: '' });
      } else {
        this.errorCode = result.errorCode.length > 0 ? result.errorCode : 'UNCONFIRMED';
      }
    } catch (error) {
      if (this.alive && this.visible && generation === this.generation) { this.errorCode = (error as Error).message; }
    } finally {
      if (generation === this.generation) { this.busy = false; }
    }
  }
  private select(chat: Conversation): void {
    if (this.action !== 'group_create') { this.picker = false; }
    if (this.frozen() || chat.kind !== 'direct') { return; }
    if (this.recipients.some((row: Conversation): boolean => row.id === chat.id)) {
      if (this.action === 'group_create') { this.remove(chat.id); }
      return;
    }
    this.recipients = [...this.recipients, chat]; this.changed();
  }
  private remove(id: string): void {
    this.recipients = this.recipients.filter((row: Conversation): boolean => row.id !== id);
    this.changed();
  }
  private validGroup(): boolean {
    return this.body.trim().length > 0 && this.recipients.length > 0 && this.attachment === null;
  }
  private validPoll(): boolean {
    if (this.pollOptions.length < 2 || this.pollOptions.length > 12) { return false; }
    for (let i = 0; i < this.pollOptions.length; i++) {
      const option = this.pollOptions[i].trim();
      if (option.length === 0 || option.length > 100) { return false; }
      for (let j = i + 1; j < this.pollOptions.length; j++) {
        if (option === this.pollOptions[j].trim()) { return false; }
      }
    }
    return true;
  }
  private async submit(): Promise<void> {
    if (this.preview || this.frozen() ||
      (this.body.trim().length === 0 && this.attachment === null && this.action !== 'community_description')) { return; }
    if (this.action === 'group_create' && !this.validGroup()) { return; }
    if (this.action === 'channel_post' && this.pollMode && (this.attachment !== null || !this.validPoll())) { this.errorCode = 'INVALID_CHANNEL_POLL'; return; }
    const options = emptyHomeOptions(); options.description = this.description;
    options.recipients = this.recipients.map((row: Conversation): string => row.id); options.audienceToken = this.audienceToken;
    options.pollOptions = this.pollOptions.map((option: string): string => option.trim()); options.pollMultiple = this.pollMultiple;
    const generation = this.generation; this.busy = true; this.errorCode = '';
    try {
      const selectedAction = this.action === 'channel_post' && this.pollMode ? 'channel_poll_post' : this.action;
      const body = selectedAction === 'group_create' ? this.body.trim() : this.body;
      const result = this.attachment === null ? await homeFeedService.action(selectedAction, this.target, body, options, this.operation) :
        await homeFeedService.sendMedia(this.action, this.target, this.body, options, this.attachment, this.operation);
      if (!this.alive || !this.visible || generation !== this.generation) { return; }
      this.resultState = result.state; this.createdId = result.resourceId; this.errorCode = result.errorCode;
      if (result.state === 'confirmed' || result.state === 'submitted') { this.onSaved(result); }
    } catch (error) {
      if (this.alive && this.visible && generation === this.generation) {
        this.errorCode = (error as Error).message;
        if (this.errorCode.includes('PENDING') || this.errorCode.includes('UNCONFIRMED') ||
          (this.action === 'group_create' && !this.errorCode.includes('ACCOUNT_OFFLINE') &&
            !this.errorCode.includes('ACCOUNT_NOT_LINKED') && !this.errorCode.includes('ENGINE_NOT_INITIALIZED') &&
            !this.errorCode.includes('INVALID_'))) { this.resultState = 'unknown'; }
      }
    } finally { this.busy = false; }
  }
  build() {
    SettingsDestination({ title: this.title(), scroller: this.scroller,
      onVisible: (): void => { this.visible = true; this.audience(); this.channelInfo(); },
      onInvisible: (): void => { this.visible = false; this.generation++; this.loadingChannel = false; },
      onBack: (): boolean => { if (this.picker) { this.picker = false; return true; } return false; } }) {
      if (this.picker && this.action === 'group_create') {
        Column() {
          ContactsPage({ asSheet: true, selectMembers: true, selectedMembers: this.recipients, preview: this.preview,
            onSelect: (chat: Conversation): void => { this.select(chat); }, onClose: (): void => { this.picker = false; } })
            .width('100%').height('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
        }.width('100%').height('100%')
          .padding({ top: this.topInset + this.metrics.titleHeight + this.metrics.contentGap })
      } else if (this.picker) {
        ContactsPage({ asSheet: true, preview: this.preview, onSelect: (chat: Conversation): void => { this.select(chat); },
          onClose: (): void => { this.picker = false; } })
      } else {
        Scroll(this.scroller) {
          Column({ space: $r('app.float.settings_group_gap') }) {
            if (this.preview) { SettingsFootnote({ text: $r('app.string.settings_account_required') }) }
            if (this.errorCode.length > 0 && (this.action !== 'group_create' || this.resultState !== 'unknown')) {
              SettingsFootnote({ text: homeFailure(this.errorCode), error: true })
            }
            if (this.loadingChannel) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
            if (this.action === 'channel_update' && this.body.length === 0 && !this.loadingChannel) {
              Button($r('app.string.home_refresh')).enabled(!this.preview).onClick((): void => { this.channelInfo(); })
            }
            if (this.action === 'group_create') {
              SettingsGroup({ title: $r('app.string.group_name') }) {
                TextInput({ text: this.body, placeholder: $r('app.string.group_name_placeholder') }).id('wharmony_group_editor_name')
                  .width('100%').height($r('app.float.settings_row_height')).backgroundColor(Color.Transparent)
                  .fontSize($r('app.float.body_size')).fontColor($r('app.color.text_primary')).maxLength(100)
                  .enabled(!this.preview && !this.frozen()).accessibilityText($r('app.string.group_name'))
                  .onChange((value: string): void => { this.body = value; this.changed(); })
              }
            } else {
              TextArea({ text: this.body, placeholder: this.action === 'channel_post' && this.pollMode ? $r('app.string.home_poll_question') : this.title() }).id('wharmony_home_editor_body')
                .fontSize($r('app.float.body_size')).fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.input_background'))
                .constraintSize({ minHeight: $r('app.float.chrome_status_editor_height') })
                .maxLength(this.action === 'status_post' ? 700 : this.action === 'channel_post' ? this.pollMode ? 255 : 4096 : this.action === 'community_description' ? 2048 : 100)
                .enabled(!this.frozen() && !this.loadingChannel).onChange((value: string): void => { this.body = value; this.changed(); })
            }
            if (this.action === 'channel_post') {
              SettingsRow({ label: this.pollMode ? $r('app.string.home_poll_switch_to_text') : $r('app.string.home_poll_create'), interactable: !this.frozen() && this.attachment === null,
                onAction: (): void => { this.pollMode = !this.pollMode; this.changed(); } })
              if (this.pollMode) {
                SettingsGroup({ title: $r('app.string.home_poll_options') }) {
                  ForEach(this.pollOptions, (option: string, index: number) => {
                    TextInput({ text: option, placeholder: $r('app.string.home_poll_option_hint', index + 1) })
                      .maxLength(100).enabled(!this.frozen()).onChange((value: string): void => {
                        const next = this.pollOptions.slice(); next[index] = value; this.pollOptions = next; this.changed();
                      })
                    if (this.pollOptions.length > 2) {
                      SettingsRow({ label: $r('app.string.home_poll_remove_option'), interactable: !this.frozen(), onAction: (): void => {
                        this.pollOptions = this.pollOptions.filter((value: string, rowIndex: number): boolean => rowIndex !== index); this.changed();
                      } })
                    }
                  }, (option: string, index: number): string => 'home_poll_option_' + index.toString())
                  SettingsRow({ accent: true, label: $r('app.string.home_poll_add_option'), interactable: !this.frozen() && this.pollOptions.length < 12, onAction: (): void => {
                    this.pollOptions = [...this.pollOptions, '']; this.changed();
                  } })
                }
                if (!this.validPoll()) { SettingsFootnote({ text: $r('app.string.home_poll_validation_hint') }) }
                SettingsRow({ label: $r('app.string.home_poll_multiple'), value: this.pollMultiple ? $r('app.string.home_poll_multiple_on') : $r('app.string.home_poll_multiple_off'),
                  interactable: !this.frozen(), onAction: (): void => { this.pollMultiple = !this.pollMultiple; this.changed(); } })
              }
            }
            if (this.action === 'community_create' || this.action === 'channel_create' || this.action === 'channel_update') {
              TextArea({ text: this.description, placeholder: $r('app.string.home_description') }).id('wharmony_home_editor_description')
                .fontSize($r('app.float.body_size')).fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.input_background'))
                .maxLength(2048).enabled(!this.frozen() && !this.loadingChannel).onChange((value: string): void => { this.description = value; this.changed(); })
            }
            if (this.action === 'status_post' || this.action === 'community_create_group' || this.action === 'group_create') {
              SettingsGroup({ title: this.action === 'group_create' ? $r('app.string.group_members') : $r('app.string.home_recipients') }) {
                ForEach(this.recipients, (chat: Conversation) => {
                  SettingsRow({ grouped: true, label: displayName(chat), value: $r('app.string.home_remove'), showChevron: false,
                    interactable: !this.frozen(), onAction: (): void => { this.remove(chat.id); } })
                  SettingsDivider()
                }, (chat: Conversation): string => chat.id)
                SettingsRow({ grouped: true, accent: true,
                  label: this.action === 'group_create' ? $r('app.string.group_members_select') : $r('app.string.home_select_recipients'),
                  controlId: 'wharmony_home_select_recipients',
                  interactable: !this.frozen() && !this.preview, onAction: (): void => { this.picker = true; } })
              }
              if (this.action === 'group_create' && this.recipients.length === 0) {
                SettingsFootnote({ text: $r('app.string.group_members_required') })
              }
            }
            if (this.action === 'status_post' || (this.action === 'channel_post' && !this.pollMode)) {
              SettingsRow({ label: $r('app.string.home_add_media'), controlId: 'wharmony_home_add_media', interactable: !this.frozen() && !this.preview, onAction: (): void => { this.selectMedia(); } })
              if (this.attachment !== null) {
                if (this.attachment.content.kind === 'image') { Image(this.attachment.uri).width('100%').height($r('app.float.home_media_height')).objectFit(ImageFit.Contain) }
                else { Video({ src: this.attachment.uri }).width('100%').height($r('app.float.home_media_height')).controls(true).autoPlay(false) }
                Button($r('app.string.home_remove')).enabled(!this.frozen()).onClick((): void => { this.attachment = null; this.changed(); })
              }
              if (this.action === 'status_post') {
                SettingsFootnote({ text: $r('app.string.home_status_selected_scope') })
                SettingsRow({ label: $r('app.string.status_privacy'), controlId: 'wharmony_status_privacy', onAction: this.onPrivacy })
                if (this.audienceToken.length === 0) { SettingsFootnote({ text: $r('app.string.home_status_audience_error'), error: true }) }
              }
            }
            if (this.resultState === 'unknown') {
              SettingsFootnote({ text: this.action === 'group_create' ? $r('app.string.group_create_unconfirmed') : $r('app.string.home_result_unconfirmed'), error: true })
            }
            if (this.resultState === 'unknown' && this.action === 'channel_update') {
              Button($r('app.string.home_check_result')).enabled(!this.busy).onClick((): void => { this.checkUnknown(); })
            }
            if (this.resultState === 'needs_configuration') {
              SettingsFootnote({ text: $r('app.string.home_partial_created'), error: true })
              Button($r('app.string.home_open_created')).onClick((): void => { this.onSaved({ state: this.resultState, resourceId: this.createdId, errorCode: this.errorCode }); })
            }
            if (this.busy) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
            if (this.action === 'group_create' && this.createdId.length > 0) {
              Button($r('app.string.group_open_created')).id('wharmony_group_open_created').width('100%').enabled(!this.busy)
                .onClick((): void => { this.onSaved({ state: this.resultState, resourceId: this.createdId, errorCode: this.errorCode }); })
            } else {
              Button(this.action === 'status_post' || this.action === 'channel_post' ? $r('app.string.publish_status') : this.action === 'community_description' || this.action === 'channel_update' ? $r('app.string.home_save') : $r('app.string.home_create'))
                .id('wharmony_home_editor_submit').width('100%').height($r('app.float.chat_action_height'))
                .enabled(!this.preview && !this.frozen() && !this.loadingChannel && (this.body.trim().length > 0 || this.attachment !== null || this.action === 'community_description') &&
                  (this.action !== 'channel_post' || !this.pollMode || this.validPoll()) &&
                  (this.action !== 'group_create' || this.validGroup()) &&
                  (this.action !== 'status_post' || (this.recipients.length > 0 && this.audienceToken.length > 0)))
                .onClick((): void => { this.submit(); })
            }
          }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') }).padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
        }.id('wharmony_home_editor').width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
      }
    }
  }
}
