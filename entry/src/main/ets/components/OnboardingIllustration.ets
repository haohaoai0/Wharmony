import { GUIDE_MOTION_ACTIVE_KEY, GUIDE_MOTION_REDUCED_KEY, GuideMotionMetrics } from '../services/OnboardingMotion';

// Original code-native illustrations. No recording frames, personal profile
// content, simulated status bars, dynamic islands or keyboards are embedded.
@Component
export struct OnboardingIllustration {
  @Prop @Watch('kindChanged') kind: string = 'welcome';
  @StorageProp(GUIDE_MOTION_ACTIVE_KEY) @Watch('motionChanged') motionActive: boolean = true;
  @StorageProp(GUIDE_MOTION_REDUCED_KEY) @Watch('motionChanged') reducedMotion: boolean = false;
  @State breath: number = 0;
  @State signal: number = 0;
  @State reveal: number = 1;
  private metrics: GuideMotionMetrics = new GuideMotionMetrics();
  private alive: boolean = false;
  private visible: boolean = false;
  private running: boolean = false;

  aboutToAppear(): void {
    this.alive = true;
    this.metrics.load(this.getUIContext());
  }

  aboutToDisappear(): void { this.alive = false; this.stopMotion(); }
  private kindChanged(): void { this.syncMotion(true); }
  private motionChanged(): void { this.syncMotion(false); }

  private stopMotion(): void {
    this.running = false;
    this.getUIContext().animateTo({ duration: 0 }, (): void => {
      this.breath = 0; this.signal = 0; this.reveal = 1;
    });
  }

  private syncMotion(restart: boolean): void {
    if (!this.alive || !this.visible || !this.motionActive || this.reducedMotion) {
      this.stopMotion(); return;
    }
    if (this.running && !restart) { return; }
    this.stopMotion();
    this.running = true;
    const context = this.getUIContext();
    context.animateTo({ duration: 0 }, (): void => { this.reveal = 0; });
    context.animateTo({ duration: this.metrics.enterMs, curve: Curve.Friction }, (): void => { this.reveal = 1; });
    // Native render-thread loops: no JS animation timer or repeated layout work.
    context.animateTo({ duration: this.metrics.cycleMs, curve: Curve.EaseInOut, iterations: -1,
      playMode: PlayMode.Alternate }, (): void => { this.breath = 1; });
    context.animateTo({ duration: this.kind === 'notifications' ? this.metrics.signalMs : this.metrics.cycleMs * 0.72,
      curve: Curve.EaseInOut, iterations: -1, playMode: PlayMode.Alternate }, (): void => { this.signal = 1; });
  }

  private symbol(): Resource {
    if (this.kind === 'notifications') { return $r('sys.symbol.bell'); }
    if (this.kind === 'account') { return $r('sys.symbol.link'); }
    if (this.kind === 'profile') { return $r('sys.symbol.person'); }
    return $r('sys.symbol.message');
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width($r('app.float.onboarding_illustration_circle_vp')).height($r('app.float.onboarding_illustration_circle_vp'))
        .backgroundColor($r('app.color.onboarding_illustration_soft')).borderRadius($r('app.float.onboarding_illustration_circle_vp'))
        .scale({ x: 0.96 + 0.08 * this.breath, y: 0.96 + 0.08 * this.breath }).opacity(0.8 + 0.2 * this.breath)
      Column().width($r('app.float.onboarding_illustration_ring_vp')).height($r('app.float.onboarding_illustration_ring_vp'))
        .backgroundColor(Color.Transparent).borderRadius($r('app.float.onboarding_illustration_ring_vp'))
        .border({ width: $r('app.float.onboarding_card_border_vp'), color: $r('app.color.onboarding_primary') })
        .scale({ x: 0.86 + 0.14 * this.breath, y: 0.86 + 0.14 * this.breath }).opacity(0.14 - 0.08 * this.breath)
      Column().width($r('app.float.onboarding_illustration_card_width_vp')).height($r('app.float.onboarding_illustration_card_height_vp'))
        .backgroundColor($r('app.color.onboarding_illustration_card')).borderRadius($r('app.float.onboarding_illustration_card_radius_vp'))
        .border({ width: $r('app.float.onboarding_card_border_vp'), color: $r('app.color.onboarding_primary') })
        .rotate({ angle: -12 + 5 * this.breath }).translate({ y: -this.metrics.liftVp * this.breath }).renderGroup(true)
      SymbolGlyph(this.symbol()).fontSize($r('app.float.onboarding_illustration_icon_fp'))
        .fontColor([$r('app.color.onboarding_primary')])
        .id('wharmony_guide_art_symbol_' + this.kind)
        .rotate({ angle: this.kind === 'notifications' ? -12 + 24 * this.signal : this.kind === 'account' ? -6 + 12 * this.signal : 0 })
        .translate({ y: -this.metrics.liftVp * this.breath })
      if (this.kind === 'welcome') {
        Row({ space: $r('app.float.onboarding_preview_gap_vp') }) {
          ForEach([0, 1, 2], (item: number) => {
            Column().width($r('app.float.onboarding_illustration_typing_vp')).height($r('app.float.onboarding_illustration_typing_vp'))
              .backgroundColor($r('app.color.onboarding_primary')).borderRadius($r('app.float.onboarding_illustration_typing_vp'))
              .opacity(item === 1 ? 0.3 + 0.7 * this.signal : 1 - 0.7 * this.signal)
              .translate({ y: item === 1 ? -this.metrics.liftVp * this.signal * 0.4 : -this.metrics.liftVp * (1 - this.signal) * 0.4 })
          }, (item: number): string => item.toString())
        }.translate({ y: this.metrics.orbitVp * 1.4 }).renderGroup(true)
      }
      Column() {
        if (this.kind === 'profile') {
          SymbolGlyph($r('sys.symbol.checkmark')).fontSize($r('app.float.onboarding_illustration_badge_fp'))
            .fontColor([$r('app.color.onboarding_primary_text')])
        }
      }.width($r('app.float.onboarding_illustration_dot_vp')).height($r('app.float.onboarding_illustration_dot_vp'))
        .justifyContent(FlexAlign.Center)
        .backgroundColor($r('app.color.onboarding_primary')).borderRadius($r('app.float.onboarding_illustration_dot_vp'))
        .translate({ x: this.metrics.orbitVp + this.metrics.liftVp * this.signal, y: this.metrics.orbitVp - this.metrics.liftVp * this.breath })
        .scale({ x: 0.86 + 0.14 * this.signal, y: 0.86 + 0.14 * this.signal })
      Column().width($r('app.float.onboarding_illustration_typing_vp')).height($r('app.float.onboarding_illustration_typing_vp'))
        .backgroundColor($r('app.color.onboarding_primary')).borderRadius($r('app.float.onboarding_illustration_typing_vp')).opacity(0.5)
        .translate({ x: -this.metrics.orbitVp * 1.4, y: -this.metrics.orbitVp + this.metrics.liftVp * this.breath })
    }.width('100%').height($r('app.float.onboarding_illustration_height_vp'))
      .scale({ x: 0.86 + 0.14 * this.reveal, y: 0.86 + 0.14 * this.reveal }).opacity(0.3 + 0.7 * this.reveal)
      .id('wharmony_guide_art_' + this.kind).accessibilityLevel('no')
      .onVisibleAreaChange([0, 0.25], (visible: boolean, ratio: number): void => {
        this.visible = visible && ratio >= 0.25; this.syncMotion(false);
      })
  }
}

@Component
export struct OnboardingHabitPreview {
  @Prop habit: string = 'android';

  build() {
    Column({ space: $r('app.float.onboarding_preview_gap_vp') }) {
      Text($r('app.string.brand_name')).fontSize($r('app.float.onboarding_preview_brand_fp')).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.onboarding_text')).width('100%').textAlign(TextAlign.Start)
      ForEach([0, 1, 2], (item: number) => {
        Row({ space: $r('app.float.onboarding_preview_gap_vp') }) {
          Column().width($r('app.float.onboarding_preview_avatar_vp')).height($r('app.float.onboarding_preview_avatar_vp'))
            .backgroundColor($r('app.color.onboarding_illustration_soft')).borderRadius($r('app.float.onboarding_preview_avatar_vp'))
          Column({ space: $r('app.float.onboarding_preview_gap_vp') }) {
            Column().height($r('app.float.onboarding_preview_line_vp')).width('88%').backgroundColor($r('app.color.onboarding_outline'))
            Column().height($r('app.float.onboarding_preview_short_line_vp')).width('64%').backgroundColor($r('app.color.onboarding_track'))
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        }.width('100%')
      }, (item: number): string => item.toString())
      Row() {
        ForEach(this.habit === 'ios' ? [0, 1, 2, 3, 4] : [0, 1, 2, 3], (item: number) => {
          Column() {
            Column().width($r('app.float.onboarding_preview_tab_dot_vp')).height($r('app.float.onboarding_preview_tab_dot_vp'))
              .backgroundColor(item === 0 ? $r('app.color.onboarding_primary') : $r('app.color.onboarding_secondary'))
              .borderRadius($r('app.float.onboarding_preview_tab_dot_vp'))
          }.layoutWeight(1)
        }, (item: number): string => item.toString())
      }.width('100%').padding($r('app.float.onboarding_preview_tab_padding_vp'))
        .backgroundColor($r('app.color.onboarding_surface')).borderRadius($r('app.float.onboarding_preview_radius_vp'))
    }.width('100%').height($r('app.float.onboarding_preview_height_vp'))
      .padding($r('app.float.onboarding_preview_padding_vp')).alignItems(HorizontalAlign.Start)
      .backgroundColor($r('app.color.onboarding_background')).borderRadius($r('app.float.onboarding_preview_radius_vp'))
      .accessibilityLevel('no')
  }
}
