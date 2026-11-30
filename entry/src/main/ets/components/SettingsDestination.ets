import { HdsNavigationTitleBarOptions, HdsNavDestination, HdsNavDestinationTitleMode } from '@kit.UIDesignKit';
import { MATERIAL_REVISION_KEY } from '../services/MaterialSettingsStore';
import { chromeSystemBarStyle, chromeTitleStyle } from '../theme/WharmonyChrome';
import { settingsCanvas } from '../theme/PresentationTheme';
import { applicationPageBackground } from './ApplicationPageBackground';
import { INTERFACE_HABIT_KEY } from '../services/InterfaceStyleStore';

// All settings destinations share chrome and native Navigation transitions.
// The content's Scroller stays owned by its page, including its saved position.
@Component
export struct SettingsDestination {
  @StorageProp(MATERIAL_REVISION_KEY) materialRevision: number = 0;
  @StorageProp('wharmony.dark_appearance') dark: boolean = false;
  @StorageProp(INTERFACE_HABIT_KEY) interfaceHabit: string = 'android';
  @Prop title: ResourceStr = $r('app.string.settings_title');
  @Prop actionLabel: Resource = $r('app.string.reset_theme');
  @Prop actionId: string = '';
  @Prop actionEnabled: boolean = true;
  @Prop actionIcon: Resource = $r('sys.symbol.arrow_counterclockwise');
  @Prop bindScroll: boolean = true;
  @Prop wallpaper: boolean = false;
  @Prop controlId: string = 'wharmony_settings_destination';
  scroller: Scroller = new Scroller();
  @BuilderParam pageContent: () => void = this.empty;
  onVisible: () => void = (): void => {};
  onInvisible: () => void = (): void => {};
  onAction: () => void = (): void => {};
  onBack: () => boolean = (): boolean => false;

  @Builder private empty() {}
  private titleOptions(): HdsNavigationTitleBarOptions {
    const style = chromeTitleStyle(false, this.materialRevision);
    if (style.originalStyle?.backgroundStyle !== undefined) { style.originalStyle.backgroundStyle.backgroundColor = Color.Transparent; }
    if (style.scrollEffectStyle?.backgroundStyle !== undefined) { style.scrollEffectStyle.backgroundStyle.backgroundColor = Color.Transparent; }
    return { avoidLayoutSafeArea: true, style: style, content: { title: { mainTitle: this.title, mainTitleId: 'wharmony_subpage_title' },
      menu: this.actionId.length === 0 ? undefined : { value: [{ content: { icon: this.actionIcon, label: this.actionLabel,
        componentId: this.actionId, action: (): void => { if (this.actionEnabled) { this.onAction(); } } } }] } } };
  }
  build() {
    HdsNavDestination() {
      Stack({ alignContent: Alignment.TopStart }) {
        if (this.wallpaper || this.interfaceHabit === 'ios') { applicationPageBackground() }
        this.pageContent()
      }.width('100%').height('100%').backgroundColor(this.wallpaper ? Color.Transparent : settingsCanvas())
    }
      .id(this.controlId).titleMode(HdsNavDestinationTitleMode.MINI).hideBackButton(false)
      .titleBar(this.titleOptions()).bindToScrollable(this.bindScroll ? [this.scroller] : [])
      .backgroundColor(this.wallpaper ? Color.Transparent : settingsCanvas()).systemBarStyle(chromeSystemBarStyle(this.dark), chromeSystemBarStyle(this.dark))
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
      .onBackPressed((): boolean => this.onBack())
      .onShown(this.onVisible).onHidden(this.onInvisible)
  }
}
