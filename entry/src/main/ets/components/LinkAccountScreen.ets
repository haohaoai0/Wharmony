import { OnboardingIllustration } from './OnboardingIllustration';
import { ChromeIconButton } from './ChromeIconButton';

// Presentation only: Index owns all native operations, generations and secrets.
@Component
export struct LinkAccountScreen {
  @Prop onboarding: boolean = false;
  @Prop canGoBack: boolean = true;
  @Prop initializing: boolean = false;
  @Prop initialized: boolean = false;
  @Prop linked: boolean = false;
  @Prop connected: boolean = false;
  @Prop available: boolean = false;
  @Prop actionBusy: boolean = false;
  @Prop cancelBusy: boolean = false;
  @Prop phoneMode: boolean = false;
  @Prop phoneNumber: string = '';
  @Prop qrCode: string = '';
  @Prop pairingCode: string = '';
  @Prop phase: string = '';
  @Prop foreground: boolean = true;
  @Prop retrySeconds: number = 0;
  @Prop snapshotReady: boolean = false;
  @Prop errorCode: string = '';
  @Prop serverReason: string = '';
  @Prop errorLabel: Resource = $r('app.string.error_service');
  @Prop statusLabel: Resource = $r('app.string.status_ready');
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  onBack: () => void = (): void => {};
  onStartQr: () => void = (): void => {};
  onPhone: () => void = (): void => {};
  onQrMode: () => void = (): void => {};
  onSubmitPhone: () => void = (): void => {};
  onPhoneChange: (value: string) => void = (): void => {};
  onCancel: () => void = (): void => {};
  onRetry: () => void = (): void => {};
  private scroller: Scroller = new Scroller();

  private pending(): boolean {
    return !this.linked && (this.phase === 'connecting' || this.phase === 'awaiting_qr' ||
      this.phase === 'requesting_code' || this.phase === 'awaiting_code' || this.phase === 'pairing');
  }
  private showQr(): boolean {
    return this.foreground && !this.phoneMode && !this.linked && this.errorCode.length === 0 && this.phase === 'awaiting_qr' &&
      this.qrCode.length > 0 && this.qrCode.length <= 512;
  }
  private showCode(): boolean {
    return this.foreground && !this.linked && this.errorCode.length === 0 && this.phase === 'awaiting_code' && this.pairingCode.length > 0;
  }
  private showPhone(): boolean {
    return this.phoneMode && this.initialized && !this.linked && !this.pending() && !this.initializing;
  }
  private actionsReady(): boolean {
    return this.foreground && !this.actionBusy && this.retrySeconds === 0 && (!this.initialized || this.snapshotReady);
  }
  private title(): Resource {
    if (this.showQr()) { return $r('app.string.link_scan_title'); }
    if (this.showCode()) { return $r('app.string.link_code_title'); }
    if (this.showPhone()) { return $r('app.string.link_phone_title'); }
    return $r('app.string.link_screen_title');
  }
  private description(): Resource {
    if (this.showQr()) { return $r('app.string.link_scan_body'); }
    if (this.showCode()) { return $r('app.string.phone_code_instructions'); }
    if (this.showPhone()) { return $r('app.string.link_phone_body'); }
    return $r('app.string.link_screen_body');
  }
  private primaryLabel(): Resource {
    if (this.initializing) { return $r('app.string.link_preparing'); }
    if (this.errorCode === 'INVALID_PHONE_NUMBER' && this.showPhone()) { return $r('app.string.request_pairing_code'); }
    if (this.errorCode.length > 0) { return this.errorCode === 'PASSKEY_REQUIRED' ? $r('app.string.link_return') : $r('app.string.retry'); }
    if (this.linked) { return $r('app.string.restore_connection'); }
    if (this.phase === 'pairing') { return $r('app.string.status_pairing'); }
    if (this.showQr()) { return $r('app.string.use_phone_number'); }
    if (this.showCode()) { return $r('app.string.use_qr'); }
    if (this.phase === 'requesting_code') { return $r('app.string.status_requesting_pairing_code'); }
    if (this.pending()) { return $r('app.string.link_waiting'); }
    if (this.showPhone()) { return $r('app.string.request_pairing_code'); }
    return $r('app.string.link_get_qr');
  }
  private primaryId(): string {
    if (this.errorCode === 'PASSKEY_REQUIRED') { return 'wharmony_link_return'; }
    if (this.errorCode === 'INVALID_PHONE_NUMBER' && this.showPhone()) { return 'wharmony_submit_phone'; }
    if (this.errorCode.length > 0 || this.linked) { return 'wharmony_retry_connection'; }
    if (this.showQr()) { return 'wharmony_pair_phone'; }
    if (this.showCode()) { return 'wharmony_use_qr'; }
    return this.showPhone() ? 'wharmony_submit_phone' : 'wharmony_link_qr';
  }
  private primaryEnabled(): boolean {
    if (this.initializing || !this.foreground || this.actionBusy) { return false; }
    if (this.errorCode === 'PASSKEY_REQUIRED') { return !this.cancelBusy; }
    if (!this.actionsReady()) { return false; }
    if (this.errorCode.length > 0) { return true; }
    if (this.linked) { return !this.connected; }
    if (!this.initialized || !this.available || this.phase === 'pairing') { return false; }
    if (this.showQr() || this.showCode()) { return !this.cancelBusy; }
    if (this.pending()) { return false; }
    return !this.phoneMode || this.phoneNumber.length > 0;
  }
  private primary(): void {
    if (!this.primaryEnabled()) { return; }
    if (this.errorCode === 'PASSKEY_REQUIRED') { this.onBack(); }
    else if (this.errorCode === 'INVALID_PHONE_NUMBER' && this.showPhone()) { this.onSubmitPhone(); }
    else if (this.errorCode.length > 0 || this.linked) { this.onRetry(); }
    else if (this.showQr()) { this.onPhone(); }
    else if (this.showCode()) { this.onQrMode(); }
    else if (this.showPhone()) { this.onSubmitPhone(); }
    else { this.onStartQr(); }
  }
  private errorReference(): string {
    if (!/^[A-Z_]{1,48}$/.test(this.errorCode)) { return ''; }
    return /^[0-9]{1,6}$/.test(this.serverReason) ? `${this.errorCode}:${this.serverReason}` : this.errorCode;
  }
  @Builder
  private header() {
    Row({ space: $r('app.float.onboarding_progress_gap_vp') }) {
      ChromeIconButton({ controlId: 'wharmony_link_back', interactable: this.canGoBack && !this.cancelBusy, onAction: this.onBack })
      if (this.onboarding) {
        Progress({ value: 3, total: 5, type: ProgressType.Linear }).layoutWeight(1).height($r('app.float.onboarding_progress_height_vp'))
          .color($r('app.color.onboarding_primary')).backgroundColor($r('app.color.onboarding_track'))
          .style({ strokeWidth: $r('app.float.onboarding_progress_height_vp'), enableSmoothEffect: false })
          .accessibilityText($r('app.string.onboarding_step', 3))
      } else {
        Text($r('app.string.link_header_title')).fontSize($r('app.float.onboarding_body_fp')).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.onboarding_text')).textAlign(TextAlign.Center).layoutWeight(1)
      }
      Blank().width($r('app.float.onboarding_header_control_vp')).height($r('app.float.onboarding_header_control_vp'))
    }.id('wharmony_link_header').width('100%').constraintSize({ maxWidth: $r('app.float.onboarding_page_max_width_vp') })
      .padding({ left: $r('app.float.onboarding_page_gutter_vp'), right: $r('app.float.onboarding_page_gutter_vp'),
        top: this.topInset, bottom: $r('app.float.onboarding_header_bottom_vp') })
      .margin({ top: $r('app.float.onboarding_header_top_vp') })
  }
  @Builder
  private instructions() {
    Column({ space: $r('app.float.link_instruction_gap_vp') }) {
      LinkInstruction({ number: 1, text: $r('app.string.link_step_open') })
      LinkInstruction({ number: 2, text: $r('app.string.link_step_devices') })
      LinkInstruction({ number: 3, text: this.phoneMode ? $r('app.string.link_step_phone') : $r('app.string.link_step_scan') })
    }.id('wharmony_link_instructions').width('100%').padding($r('app.float.onboarding_card_padding_vp'))
      .backgroundColor($r('app.color.onboarding_surface')).borderRadius($r('app.float.onboarding_card_radius_vp'))
  }
  @Builder
  private qrPanel() {
    Column() {
      QRCode(this.qrCode).id('wharmony_pairing_qr').width('100%').aspectRatio(1)
        .constraintSize({ maxWidth: $r('app.float.qr_size'), maxHeight: $r('app.float.qr_size') })
        .color($r('app.color.qr_foreground')).backgroundColor($r('app.color.qr_background'))
    }.width('100%').padding($r('app.float.link_qr_padding_vp')).backgroundColor($r('app.color.qr_background'))
      .borderRadius($r('app.float.onboarding_card_radius_vp'))
  }
  @Builder
  private codePanel() {
    Text(this.pairingCode).id('wharmony_pairing_code').width('100%').height($r('app.float.link_code_height_vp'))
      .fontSize($r('app.float.link_code_size_fp')).minFontSize($r('app.float.link_code_min_size_fp')).maxFontSize($r('app.float.link_code_size_fp'))
      .heightAdaptivePolicy(TextHeightAdaptivePolicy.MIN_FONT_SIZE_FIRST).fontWeight(FontWeight.Bold).maxLines(1)
      .letterSpacing($r('app.float.link_code_spacing_vp')).fontColor($r('app.color.onboarding_text')).textAlign(TextAlign.Center)
      .backgroundColor($r('app.color.onboarding_selected')).borderRadius($r('app.float.onboarding_card_radius_vp'))
  }
  @Builder
  private phoneInput() {
    Column({ space: $r('app.float.onboarding_small_gap_vp') }) {
      Text($r('app.string.link_phone_label')).fontSize($r('app.float.onboarding_caption_fp')).fontColor($r('app.color.onboarding_secondary')).width('100%')
      TextInput({ placeholder: $r('app.string.phone_number_placeholder'), text: this.phoneNumber })
        .id('wharmony_phone_number').type(InputType.PhoneNumber).inputFilter('[0-9]').maxLength(15).enableAutoFill(false)
        .height($r('app.float.onboarding_button_height_vp')).fontSize($r('app.float.onboarding_body_fp'))
        .fontColor($r('app.color.onboarding_text')).placeholderColor($r('app.color.onboarding_secondary'))
        .backgroundColor($r('app.color.onboarding_surface')).borderRadius($r('app.float.onboarding_card_radius_vp'))
        .enabled(!this.actionBusy && this.foreground && this.retrySeconds === 0).onChange(this.onPhoneChange)
      Text($r('app.string.link_phone_no_sms')).fontSize($r('app.float.onboarding_caption_fp')).fontColor($r('app.color.onboarding_secondary')).width('100%')
    }.width('100%')
  }
  @Builder
  private status() {
    if (this.errorCode.length > 0 && !this.initializing) {
      Column({ space: $r('app.float.onboarding_small_gap_vp') }) {
        Row({ space: $r('app.float.onboarding_small_gap_vp') }) {
          SymbolGlyph($r('sys.symbol.exclamationmark_circle')).fontSize($r('app.float.link_status_icon_fp')).fontColor([$r('app.color.onboarding_error')])
          Text(this.errorLabel).id('wharmony_account_error').layoutWeight(1).fontSize($r('app.float.onboarding_body_fp')).fontColor($r('app.color.onboarding_error'))
        }.width('100%').alignItems(VerticalAlign.Top)
        if (this.errorReference().length > 0) {
          Text($r('app.string.link_error_reference', this.errorReference())).id('wharmony_link_error_reference')
            .width('100%').fontSize($r('app.float.onboarding_caption_fp')).fontColor($r('app.color.onboarding_secondary'))
        }
      }.width('100%').padding($r('app.float.onboarding_card_padding_vp')).backgroundColor($r('app.color.onboarding_surface'))
        .borderRadius($r('app.float.onboarding_card_radius_vp'))
    } else if (!this.foreground) {
      Text($r('app.string.error_background')).id('wharmony_link_paused').fontSize($r('app.float.onboarding_body_fp')).fontColor($r('app.color.onboarding_secondary')).width('100%')
    } else if (this.initializing || this.actionBusy || this.pending() || this.linked) {
      Row({ space: $r('app.float.onboarding_small_gap_vp') }) {
        if (this.initializing || this.actionBusy || this.pending()) {
          LoadingProgress().width($r('app.float.link_loading_size_vp')).height($r('app.float.link_loading_size_vp')).color($r('app.color.onboarding_primary'))
        }
        Text(this.statusLabel).id('wharmony_account_status').fontSize($r('app.float.onboarding_caption_fp')).fontColor($r('app.color.onboarding_secondary'))
      }.width('100%').justifyContent(FlexAlign.Center)
    }
    if (this.retrySeconds > 0) {
      Text($r('app.string.retry_after_seconds', this.retrySeconds)).id('wharmony_retry_countdown').fontSize($r('app.float.onboarding_caption_fp'))
        .fontColor($r('app.color.onboarding_secondary')).width('100%').textAlign(TextAlign.Center)
    }
  }
  @Builder
  private footer() {
    Column({ space: $r('app.float.onboarding_small_gap_vp') }) {
      LinkAction({ label: this.primaryLabel(), controlId: this.primaryId(), interactable: this.primaryEnabled(), primary: true, onAction: (): void => { this.primary(); } })
      if (this.pending() || this.qrCode.length > 0 || this.pairingCode.length > 0 || this.retrySeconds > 0) {
        LinkAction({ label: $r('app.string.cancel_pairing'), controlId: 'wharmony_cancel_pairing', interactable: !this.cancelBusy && this.foreground,
          onAction: this.onCancel })
      } else if (this.initialized && !this.initializing && !this.linked && this.available) {
        LinkAction({ label: this.phoneMode ? $r('app.string.use_qr') : $r('app.string.use_phone_number'),
          controlId: 'wharmony_link_method', interactable: this.actionsReady(), onAction: (): void => { if (this.phoneMode) { this.onQrMode(); } else { this.onPhone(); } } })
      }
      Text(this.pending() || this.showQr() || this.showCode() ? $r('app.string.pairing_secret_caption') : $r('app.string.link_footer_privacy'))
        .fontSize($r('app.float.link_footer_size_fp')).fontColor($r('app.color.onboarding_secondary')).width('100%').textAlign(TextAlign.Center)
    }.id('wharmony_link_footer').width('100%').constraintSize({ maxWidth: $r('app.float.onboarding_page_max_width_vp') })
      .padding({ left: $r('app.float.onboarding_page_gutter_vp'), right: $r('app.float.onboarding_page_gutter_vp'),
        top: $r('app.float.onboarding_footer_top_vp'), bottom: this.bottomInset })
      .margin({ bottom: $r('app.float.onboarding_footer_bottom_vp') }).backgroundColor(Color.Transparent)
  }
  build() {
    Column() {
      this.header()
      Scroll(this.scroller) {
        Column({ space: $r('app.float.onboarding_section_gap_vp') }) {
          if (!this.showQr() && !this.showCode()) { OnboardingIllustration({ kind: 'account' }) }
          Column({ space: $r('app.float.onboarding_text_gap_vp') }) {
            Text(this.title()).id('wharmony_link_title').fontSize($r('app.float.onboarding_title_fp')).fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.onboarding_text')).width('100%').textAlign(TextAlign.Center)
            Text(this.description()).fontSize($r('app.float.onboarding_body_fp')).fontColor($r('app.color.onboarding_secondary')).width('100%').textAlign(TextAlign.Center)
          }.width('100%')
          if (this.showQr()) { this.qrPanel() }
          else if (this.showCode()) { this.codePanel() }
          if (this.initialized && !this.linked && !this.initializing && !this.available) {
            Text($r('app.string.pairing_unavailable')).id('wharmony_link_unavailable').fontSize($r('app.float.onboarding_body_fp')).fontColor($r('app.color.onboarding_secondary')).width('100%')
          }
          this.status()
          if (this.showPhone()) { this.phoneInput() }
          if (!this.linked && !this.initializing && (!this.pending() || this.showQr() || this.showCode())) { this.instructions() }
        }.width('100%').constraintSize({ maxWidth: $r('app.float.onboarding_page_max_width_vp') })
          .padding({ left: $r('app.float.onboarding_page_gutter_vp'), right: $r('app.float.onboarding_page_gutter_vp'),
            top: $r('app.float.onboarding_content_top_vp'), bottom: $r('app.float.onboarding_content_bottom_vp') })
      }.id('wharmony_link_content').width('100%').layoutWeight(1).scrollBar(BarState.Off).align(Alignment.Top)
      this.footer()
    }.id('wharmony_link_screen').width('100%').height('100%').backgroundColor(Color.Transparent)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}

@Component
struct LinkInstruction {
  @Prop number: number = 1;
  @Prop text: Resource = $r('app.string.link_step_open');
  build() {
    Row({ space: $r('app.float.link_instruction_gap_vp') }) {
      Text(this.number.toString()).fontSize($r('app.float.onboarding_caption_fp')).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.onboarding_primary')).width($r('app.float.link_step_size_vp')).height($r('app.float.link_step_size_vp'))
        .textAlign(TextAlign.Center).backgroundColor($r('app.color.onboarding_selected')).borderRadius($r('app.float.link_step_size_vp'))
      Text(this.text).layoutWeight(1).fontSize($r('app.float.onboarding_body_fp')).fontColor($r('app.color.onboarding_text'))
    }.width('100%').alignItems(VerticalAlign.Top)
  }
}

@Component
struct LinkAction {
  @Prop label: Resource = $r('app.string.link_get_qr');
  @Prop controlId: string = '';
  @Prop interactable: boolean = false;
  @Prop primary: boolean = false;
  onAction: () => void = (): void => {};
  build() {
    Button(this.label).id(this.controlId).width('100%').constraintSize({ minHeight: $r('app.float.onboarding_button_height_vp') })
      .fontSize($r('app.float.onboarding_button_fp')).fontWeight(FontWeight.Medium).borderRadius($r('app.float.onboarding_button_radius_vp'))
      .fontColor(this.primary ? $r('app.color.onboarding_primary_text') : $r('app.color.onboarding_primary'))
      .backgroundColor(this.primary ? (this.interactable ? $r('app.color.onboarding_primary') : $r('app.color.onboarding_disabled')) : Color.Transparent)
      .enabled(this.interactable).onClick(this.onAction)
  }
}
