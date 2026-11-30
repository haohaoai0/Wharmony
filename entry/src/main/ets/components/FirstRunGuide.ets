import { INTERFACE_STYLE_RECOVERY_KEY, ONBOARDING_STEP_KEY, interfaceStyleStore,
  onboardingPreviousStep } from '../services/InterfaceStyleStore';
import { notificationSettingsService } from '../services/NotificationSettingsService';
import { OnboardingHabitPreview, OnboardingIllustration } from './OnboardingIllustration';
import { ChromeIconButton } from './ChromeIconButton';
import { GUIDE_MOTION_ACTIVE_KEY, GUIDE_MOTION_REDUCED_KEY, GuideMotionMetrics } from '../services/OnboardingMotion';

// Host requirements: initialize InterfaceStyleStore before mounting; pass real
// linked-account state as connected. Index owns native Back and can use the
// exported onboardingPreviousStep rule. This component never initializes Rust.
@Component
export struct FirstRunGuide {
  @Prop @Watch('connectionChanged') connected: boolean = false;
  @Prop preview: boolean = false;
  onLink: () => void = (): void => {};
  onEditProfile: () => void = (): void => {};
  onComplete: () => void = (): void => {};
  @StorageProp(ONBOARDING_STEP_KEY) @Watch('storedStepChanged') storedStep: string = 'welcome';
  @StorageProp(INTERFACE_STYLE_RECOVERY_KEY) recoveryRequired: boolean = false;
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @StorageProp(GUIDE_MOTION_ACTIVE_KEY) motionActive: boolean = true;
  @StorageProp(GUIDE_MOTION_REDUCED_KEY) reducedMotion: boolean = false;
  @State step: string = 'welcome';
  @State slideDirection: number = 1;
  @State selectedHabit: string = '';
  @State permission: string = 'unknown';
  @State requesting: boolean = false;
  @State saveFailed: boolean = false;
  @State saving: boolean = false;
  private alive: boolean = false;
  private generation: number = 0;
  private scroller: Scroller = new Scroller();
  private metrics: GuideMotionMetrics = new GuideMotionMetrics();

  aboutToAppear(): void {
    this.alive = true;
    this.metrics.load(this.getUIContext());
    this.enter(this.preview ? 'welcome' : interfaceStyleStore.snapshot().onboardingStep);
  }

  aboutToDisappear(): void { this.alive = false; this.generation++; }

  private storedStepChanged(): void {
    if (this.alive && !this.preview) { this.enter(interfaceStyleStore.snapshot().onboardingStep); }
  }

  private connectionChanged(): void {
    if (this.alive && this.step === 'profile' && !this.connected) { this.go('account'); }
  }

  private enter(step: string): void {
    let fallbackFailed: boolean = false;
    // A restored presentation step is not proof an account is linked. Returning
    // to account preserves the explicit link/later choice and does not connect.
    if (step === 'profile' && !this.connected) {
      if (!this.preview) {
        try { interfaceStyleStore.advance('account'); }
        catch (error) { fallbackFailed = true; }
      }
      step = 'account';
    }
    const changed: boolean = this.step !== step;
    if (changed) {
      this.slideDirection = this.stepNumber(step) >= this.stepNumber(this.step) ? 1 : -1;
      this.getUIContext().animateTo({ duration: this.reducedMotion || !this.motionActive ? 0 : this.metrics.pageMs,
        curve: Curve.Friction }, (): void => { this.step = step; });
    }
    if (!changed && step !== 'notifications') {
      if (fallbackFailed) { this.saveFailed = true; }
      return;
    }
    this.generation++;
    this.requesting = false;
    this.saveFailed = fallbackFailed;
    if (changed) {
      this.selectedHabit = '';
      try { this.scroller.scrollTo({ xOffset: 0, yOffset: 0 }); } catch (error) { /* May not be attached yet. */ }
    }
    if (step === 'notifications') { this.checkPermission(); }
  }

  private go(step: string): void {
    if (this.requesting || this.saving) { return; }
    try {
      if (!this.preview) { interfaceStyleStore.advance(step); }
      this.enter(step);
      this.saveFailed = false;
    } catch (error) { this.saveFailed = true; }
  }

  private back(): void { this.go(onboardingPreviousStep(this.step, this.connected)); }

  private swipe(offset: number): void {
    if (Math.abs(offset) < this.metrics.swipeVp || this.requesting || this.saving ||
      (!this.preview && this.recoveryRequired)) { return; }
    if (offset > 0) { this.back(); return; }
    // Browsing forward means the visible "later" action. Permission requests,
    // account linking and final habit confirmation remain explicit buttons.
    if (this.step === 'welcome') { this.go('notifications'); }
    else if (this.step === 'notifications' && this.permission !== 'checking') { this.go('account'); }
    else if (this.step === 'account') { this.go(this.connected ? 'profile' : 'style'); }
    else if (this.step === 'profile') { this.go('style'); }
  }

  private swipeHint(): Resource {
    if (this.step === 'notifications') { return $r('app.string.onboarding_swipe_notifications'); }
    if (this.step === 'account' && !this.connected) { return $r('app.string.onboarding_swipe_account'); }
    if (this.step === 'style') { return $r('app.string.onboarding_swipe_style'); }
    return $r('app.string.onboarding_swipe_hint');
  }

  private async checkPermission(): Promise<void> {
    if (this.preview) { this.permission = 'preview'; return; }
    const generation: number = ++this.generation;
    this.permission = 'checking';
    try {
      const permitted: boolean = await notificationSettingsService.permitted();
      if (this.alive && this.step === 'notifications' && generation === this.generation) {
        this.permission = permitted ? 'allowed' : 'denied';
      }
    } catch (error) {
      if (this.alive && this.step === 'notifications' && generation === this.generation) { this.permission = 'failed'; }
    }
  }

  private async requestPermission(): Promise<void> {
    if (this.preview || this.requesting || this.step !== 'notifications') { return; }
    const generation: number = ++this.generation;
    this.requesting = true;
    try {
      // Only this explicit button handler requests a native system prompt.
      const permitted: boolean = await notificationSettingsService.requestPermission();
      if (this.alive && this.step === 'notifications' && generation === this.generation) {
        this.permission = permitted ? 'allowed' : 'denied';
      }
    } catch (error) {
      if (this.alive && this.step === 'notifications' && generation === this.generation) { this.permission = 'failed'; }
    } finally { if (this.alive && generation === this.generation) { this.requesting = false; } }
  }

  private complete(): void {
    if (this.saving || (this.selectedHabit !== 'android' && this.selectedHabit !== 'ios')) { return; }
    this.saving = true;
    try {
      if (!this.preview) { interfaceStyleStore.complete(this.selectedHabit); }
    } catch (error) { this.saveFailed = true; this.saving = false; return; }
    this.saving = false;
    this.onComplete();
  }

  private primary(): void {
    if (!this.canContinue()) { return; }
    if (this.step === 'welcome') { this.go('notifications'); }
    else if (this.step === 'notifications') {
      if (this.permission === 'allowed' || this.preview) { this.go('account'); }
      else { this.requestPermission(); }
    } else if (this.step === 'account') {
      if (this.connected) { this.go('profile'); }
      else if (!this.preview) { this.onLink(); }
    } else if (this.step === 'profile') { this.go('style'); }
    else if (this.step === 'style') { this.complete(); }
  }

  private canContinue(): boolean {
    if (this.saving || this.requesting || (!this.preview && this.recoveryRequired)) { return false; }
    if (this.step === 'notifications' && this.permission === 'checking') { return false; }
    if (this.step === 'account' && !this.connected && this.preview) { return false; }
    return this.step !== 'style' || this.selectedHabit.length > 0;
  }

  private number(): number { return this.stepNumber(this.step); }

  private stepNumber(step: string): number {
    if (step === 'notifications') { return 2; }
    if (step === 'account') { return 3; }
    if (step === 'profile') { return 4; }
    if (step === 'style') { return 5; }
    return 1;
  }

  private title(step: string): Resource {
    if (step === 'notifications') { return $r('app.string.onboarding_notifications_title'); }
    if (step === 'account') { return $r('app.string.onboarding_account_title'); }
    if (step === 'profile') { return $r('app.string.onboarding_profile_title'); }
    if (step === 'style') { return $r('app.string.onboarding_style_title'); }
    return $r('app.string.onboarding_welcome_title');
  }

  private body(step: string): Resource {
    if (step === 'notifications') { return $r('app.string.onboarding_notifications_body'); }
    if (step === 'account') { return $r('app.string.onboarding_account_body'); }
    if (step === 'profile') { return $r('app.string.onboarding_profile_body'); }
    if (step === 'style') { return $r('app.string.onboarding_style_body'); }
    return $r('app.string.onboarding_welcome_body');
  }

  private primaryLabel(): Resource {
    if (this.step === 'welcome') { return $r('app.string.onboarding_start'); }
    if (this.step === 'notifications') {
      return this.permission === 'allowed' || this.preview ? $r('app.string.onboarding_continue') : $r('app.string.onboarding_notifications_allow');
    }
    if (this.step === 'account') { return this.connected ? $r('app.string.onboarding_continue') : $r('app.string.onboarding_account_link'); }
    if (this.step === 'profile') { return $r('app.string.onboarding_profile_use_existing'); }
    return $r('app.string.onboarding_finish');
  }

  private permissionLabel(): Resource {
    if (this.requesting) { return $r('app.string.onboarding_notifications_requesting'); }
    if (this.permission === 'allowed') { return $r('app.string.onboarding_notifications_allowed'); }
    if (this.permission === 'failed') { return $r('app.string.onboarding_notifications_failed'); }
    if (this.permission === 'checking') { return $r('app.string.onboarding_notifications_checking'); }
    return $r('app.string.onboarding_notifications_denied');
  }

  private choose(habit: string): void {
    if (this.saving || this.step !== 'style') { return; }
    // Keep selection local until complete(): reopening the last step always
    // requires an explicit choice, even though the stored default is Android.
    this.getUIContext().animateTo({ duration: this.reducedMotion ? 0 : 180, curve: Curve.EaseOut }, (): void => {
      this.selectedHabit = habit;
    });
    this.saveFailed = false;
  }

  @Builder
  private header() {
    Row({ space: $r('app.float.onboarding_progress_gap_vp') }) {
      if (this.step !== 'welcome') {
        ChromeIconButton({ controlId: 'wharmony_onboarding_back', label: $r('app.string.onboarding_back'),
          interactable: !this.requesting && !this.saving, onAction: (): void => { this.back(); } })
      } else {
        Blank().width($r('app.float.onboarding_header_control_vp')).height($r('app.float.onboarding_header_control_vp'))
      }
      Progress({ value: this.number(), total: 5, type: ProgressType.Linear })
        .color($r('app.color.onboarding_primary')).backgroundColor($r('app.color.onboarding_track'))
        .style({ strokeWidth: $r('app.float.onboarding_progress_height_vp'), enableSmoothEffect: !this.reducedMotion })
        .height($r('app.float.onboarding_progress_height_vp')).layoutWeight(1)
        .accessibilityText($r('app.string.onboarding_step', this.number()))
      Blank().width($r('app.float.onboarding_header_control_vp')).height($r('app.float.onboarding_header_control_vp'))
    }.width('100%').constraintSize({ maxWidth: $r('app.float.onboarding_page_max_width_vp') })
      .padding({ left: $r('app.float.onboarding_page_gutter_vp'), right: $r('app.float.onboarding_page_gutter_vp'),
        top: this.topInset, bottom: $r('app.float.onboarding_header_bottom_vp') })
      .margin({ top: $r('app.float.onboarding_header_top_vp') })
  }

  @Builder
  private habitChoice(habit: string, title: Resource, caption: Resource) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Column({ space: $r('app.float.onboarding_small_gap_vp') }) {
        OnboardingHabitPreview({ habit: habit })
        Row({ space: $r('app.float.onboarding_small_gap_vp') }) {
          Text(title).fontSize($r('app.float.onboarding_choice_title_fp')).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.onboarding_text')).layoutWeight(1)
          if (this.selectedHabit === habit) {
            SymbolGlyph($r('sys.symbol.checkmark')).fontSize($r('app.float.onboarding_selection_icon_fp'))
              .fontColor([$r('app.color.onboarding_primary')])
              .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.6, y: 0.6 })))
          }
        }.width('100%')
        Text(caption).fontSize($r('app.float.onboarding_caption_fp')).fontColor($r('app.color.onboarding_secondary')).width('100%')
      }.width('100%').alignItems(HorizontalAlign.Start).padding($r('app.float.onboarding_card_padding_vp'))
    }.id('wharmony_onboarding_habit_' + habit).layoutWeight(1).padding(0)
      .constraintSize({ minHeight: $r('app.float.onboarding_choice_min_height_vp') })
      .backgroundColor(this.selectedHabit === habit ? $r('app.color.onboarding_selected') : $r('app.color.onboarding_surface'))
      .borderRadius($r('app.float.onboarding_card_radius_vp'))
      .border({ width: $r('app.float.onboarding_card_border_vp'),
        color: this.selectedHabit === habit ? $r('app.color.onboarding_primary') : $r('app.color.onboarding_outline') })
      .accessibilityDescription(this.selectedHabit === habit ? $r('app.string.onboarding_style_selected') : $r('app.string.onboarding_style_not_selected'))
      .scale({ x: this.selectedHabit === habit ? 1 : 0.97, y: this.selectedHabit === habit ? 1 : 0.97 })
      .enabled(!this.saving).onClick((): void => { this.choose(habit); })
  }

  @Builder
  private footer() {
    Column({ space: $r('app.float.onboarding_small_gap_vp') }) {
      Text(this.swipeHint()).id('wharmony_onboarding_swipe_hint').fontSize($r('app.float.onboarding_caption_fp'))
        .fontColor($r('app.color.onboarding_secondary')).width('100%').textAlign(TextAlign.Center)
      if (this.step === 'style' && this.selectedHabit.length === 0) {
        Text($r('app.string.onboarding_style_select')).fontSize($r('app.float.onboarding_caption_fp'))
          .fontColor($r('app.color.onboarding_secondary')).width('100%').textAlign(TextAlign.Center)
      }
      Button(this.primaryLabel()).id('wharmony_onboarding_primary').width('100%')
        .constraintSize({ minHeight: $r('app.float.onboarding_button_height_vp') })
        .fontSize($r('app.float.onboarding_button_fp')).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.onboarding_primary_text')).borderRadius($r('app.float.onboarding_button_radius_vp'))
        .backgroundColor(this.canContinue() ? $r('app.color.onboarding_primary') : $r('app.color.onboarding_disabled'))
        .enabled(this.canContinue()).onClick((): void => { this.primary(); })
      if (this.step === 'notifications' && this.permission !== 'allowed') {
        Button($r('app.string.onboarding_notifications_later')).id('wharmony_onboarding_notifications_later')
          .width('100%').fontSize($r('app.float.onboarding_body_fp')).fontColor($r('app.color.onboarding_primary'))
          .backgroundColor(Color.Transparent).enabled(!this.requesting && !this.saving)
          .onClick((): void => { this.go('account'); })
      } else if (this.step === 'account' && !this.connected) {
        Button($r('app.string.onboarding_account_later')).id('wharmony_onboarding_account_later')
          .width('100%').fontSize($r('app.float.onboarding_body_fp')).fontColor($r('app.color.onboarding_primary'))
          .backgroundColor(Color.Transparent).enabled(!this.saving).onClick((): void => { this.go('style'); })
      } else if (this.step === 'profile') {
        Button($r('app.string.onboarding_profile_later')).id('wharmony_onboarding_profile_later')
          .width('100%').fontSize($r('app.float.onboarding_body_fp')).fontColor($r('app.color.onboarding_primary'))
          .backgroundColor(Color.Transparent).enabled(!this.saving).onClick((): void => { this.go('style'); })
      }
    }.width('100%').constraintSize({ maxWidth: $r('app.float.onboarding_page_max_width_vp') })
      .padding({ left: $r('app.float.onboarding_page_gutter_vp'), right: $r('app.float.onboarding_page_gutter_vp'),
        top: $r('app.float.onboarding_footer_top_vp'), bottom: this.bottomInset })
      .margin({ bottom: $r('app.float.onboarding_footer_bottom_vp') })
      .backgroundColor(Color.Transparent)
  }

  @Builder
  private content(step: string) {
    Column({ space: $r('app.float.onboarding_section_gap_vp') }) {
      if (step !== 'style') { OnboardingIllustration({ kind: step }) }
      Column({ space: $r('app.float.onboarding_text_gap_vp') }) {
        Text(this.title(step)).id('wharmony_onboarding_title').fontSize($r('app.float.onboarding_title_fp'))
          .fontWeight(FontWeight.Bold).fontColor($r('app.color.onboarding_text')).width('100%').textAlign(TextAlign.Center)
        Text(this.body(step)).fontSize($r('app.float.onboarding_body_fp')).fontColor($r('app.color.onboarding_secondary'))
          .width('100%').textAlign(TextAlign.Center)
      }.width('100%')
      if (this.preview) {
        Text($r('app.string.onboarding_preview_caption')).fontSize($r('app.float.onboarding_caption_fp'))
          .fontColor($r('app.color.onboarding_secondary')).width('100%').textAlign(TextAlign.Center)
      }
      if (step === 'notifications' && !this.preview) {
        Text(this.permissionLabel()).id('wharmony_onboarding_notification_state').fontSize($r('app.float.onboarding_body_fp'))
          .fontColor(this.permission === 'failed' ? $r('app.color.onboarding_error') : $r('app.color.onboarding_secondary'))
          .width('100%').textAlign(TextAlign.Center)
      } else if (step === 'account') {
        Text(this.connected ? $r('app.string.onboarding_account_linked') : $r('app.string.onboarding_account_later_caption'))
          .id('wharmony_onboarding_account_state').fontSize($r('app.float.onboarding_caption_fp'))
          .fontColor($r('app.color.onboarding_secondary')).width('100%').textAlign(TextAlign.Center)
      } else if (step === 'profile' && this.connected) {
        Button($r('app.string.onboarding_profile_edit')).id('wharmony_onboarding_edit_profile')
          .fontSize($r('app.float.onboarding_button_fp')).fontColor($r('app.color.onboarding_primary'))
          .backgroundColor($r('app.color.onboarding_surface')).borderRadius($r('app.float.onboarding_button_radius_vp'))
          .constraintSize({ minHeight: $r('app.float.onboarding_button_height_vp') }).width('100%')
          .enabled(!this.preview && !this.saving).onClick((): void => { this.onEditProfile(); })
      } else if (step === 'style') {
        Row({ space: $r('app.float.onboarding_choice_gap_vp') }) {
          this.habitChoice('android', $r('app.string.onboarding_style_android'), $r('app.string.onboarding_style_android_caption'))
          this.habitChoice('ios', $r('app.string.onboarding_style_ios'), $r('app.string.onboarding_style_ios_caption'))
        }.width('100%').alignItems(VerticalAlign.Top)
        Text($r('app.string.onboarding_style_shared')).fontSize($r('app.float.onboarding_caption_fp'))
          .fontColor($r('app.color.onboarding_secondary')).width('100%').textAlign(TextAlign.Center)
      }
      if (this.saveFailed || (!this.preview && this.recoveryRequired)) {
        Text(this.recoveryRequired ? $r('app.string.onboarding_recovery_required') : $r('app.string.onboarding_save_failed'))
          .id('wharmony_onboarding_save_error').fontSize($r('app.float.onboarding_body_fp'))
          .fontColor($r('app.color.onboarding_error')).width('100%').textAlign(TextAlign.Center)
      }
    }.width('100%').constraintSize({ maxWidth: $r('app.float.onboarding_page_max_width_vp') })
      .padding({ left: $r('app.float.onboarding_page_gutter_vp'), right: $r('app.float.onboarding_page_gutter_vp'),
        top: $r('app.float.onboarding_content_top_vp'), bottom: $r('app.float.onboarding_content_bottom_vp') })
      .id('wharmony_guide_page_' + step)
      .transition(TransitionEffect.asymmetric(
        TransitionEffect.OPACITY.combine(TransitionEffect.translate({ x: this.slideDirection * this.metrics.slideVp })),
        TransitionEffect.OPACITY.combine(TransitionEffect.translate({ x: -this.slideDirection * this.metrics.slideVp }))))
  }

  build() {
    Column() {
      this.header()
      Scroll(this.scroller) {
        Stack({ alignContent: Alignment.Top }) {
          ForEach([this.step], (step: string) => { this.content(step) }, (step: string): string => step)
        }.width('100%')
      }.id('wharmony_first_run_guide').layoutWeight(1).width('100%').scrollBar(BarState.Off).align(Alignment.Top)
        .parallelGesture(PanGesture({ fingers: 1, direction: PanDirection.Horizontal, distance: this.metrics.swipeVp * 0.5 })
          .onActionEnd((event: GestureEvent): void => { this.swipe(event.offsetX); }))
      this.footer()
    }.width('100%').height('100%').backgroundColor(Color.Transparent)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
