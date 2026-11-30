import { SettingsDestination } from './SettingsDestination';
import { settingsPagePadding } from '../theme/PresentationTheme';
import { INTERFACE_HABIT_KEY, INTERFACE_STYLE_RECOVERY_KEY, interfaceStyleStore } from '../services/InterfaceStyleStore';
import { ChromeMetrics } from '../theme/WharmonyChrome';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { OnboardingHabitPreview } from './OnboardingIllustration';

@Component
export struct InterfaceHabitPage {
  @StorageProp(INTERFACE_HABIT_KEY) habit: string = 'android';
  @StorageProp(INTERFACE_STYLE_RECOVERY_KEY) recovery: boolean = false;
  @StorageProp('wharmony.dark_appearance') dark: boolean = false;
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State selected: string = '';
  @State failed: boolean = false;
  private metrics: ChromeMetrics = new ChromeMetrics();
  private scroller: Scroller = new Scroller();
  aboutToAppear(): void { this.metrics.load(this.getUIContext()); this.selected = this.habit; }
  private save(): void {
    try { interfaceStyleStore.selectHabit(this.selected); this.failed = false; }
    catch (error) { this.failed = true; }
  }
  build() {
    SettingsDestination({ title: $r('app.string.interface_habit_title'), scroller: this.scroller }) {
      Scroll(this.scroller) {
        Column({ space: $r('app.float.onboarding_section_gap_vp') }) {
          Text($r('app.string.interface_habit_caption')).fontSize($r('app.float.body_size')).fontColor($r('app.color.text_secondary')).width('100%')
          HabitSettingChoice({ habit: 'android', selected: this.selected === 'android', onSelect: (): void => { this.selected = 'android'; this.failed = false; } })
          HabitSettingChoice({ habit: 'ios', selected: this.selected === 'ios', onSelect: (): void => { this.selected = 'ios'; this.failed = false; } })
          Button($r('app.string.interface_habit_apply')).id('wharmony_habit_apply').width('100%').height($r('app.float.button_height'))
            .backgroundColor($r('app.color.onboarding_primary')).fontColor($r('app.color.onboarding_primary_text'))
            .enabled(!this.recovery && this.selected !== this.habit && this.selected.length > 0).onClick((): void => { this.save(); })
          if (this.failed || this.recovery) {
            Text(this.recovery ? $r('app.string.settings_recovery_required') : $r('app.string.settings_save_failed'))
              .id('wharmony_habit_error').fontSize($r('app.float.body_size')).fontColor($r('app.color.text_error'))
          }
        }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
          .padding(settingsPagePadding(this.topInset, this.bottomInset, this.metrics))
      }.id('wharmony_habit_page').width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
    }
  }
}

@Component
struct HabitSettingChoice {
  @Prop habit: string = 'android';
  @Prop selected: boolean = false;
  onSelect: () => void = (): void => {};
  build() {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Column({ space: $r('app.float.onboarding_text_gap_vp') }) {
        OnboardingHabitPreview({ habit: this.habit })
        Row() {
          Text(this.habit === 'ios' ? $r('app.string.onboarding_style_ios') : $r('app.string.onboarding_style_android'))
            .fontSize($r('app.float.onboarding_choice_title_fp')).fontColor($r('app.color.text_primary')).fontWeight(FontWeight.Medium).layoutWeight(1)
          if (this.selected) { SymbolGlyph($r('sys.symbol.checkmark')).fontSize($r('app.float.chat_icon_size')).fontColor([$r('app.color.onboarding_primary')]) }
        }.width('100%')
      }.padding($r('app.float.card_gap')).width('100%')
    }.id('wharmony_habit_' + this.habit).width('100%').padding(0).backgroundColor(this.selected ? $r('app.color.onboarding_selected') : $r('app.color.onboarding_surface'))
      .borderRadius($r('app.float.card_radius')).border({ width: $r('app.float.chat_hairline'), color: this.selected ? $r('app.color.onboarding_primary') : $r('app.color.onboarding_outline') })
      .accessibilityDescription(this.selected ? $r('app.string.settings_selected') : $r('app.string.settings_not_selected')).onClick(this.onSelect)
  }
}
