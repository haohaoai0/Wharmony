import { accentColor, currentAccent } from './AccentColors';
import { SymbolGlyphModifier, UIContext } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';
import { hdsEffect, hdsMaterial, HdsTabsFloatingStyle, ScrollEffectType, TitleBarStyleOptions } from '@kit.UIDesignKit';
import { materialSettingsStore } from '../services/MaterialSettingsStore';

// Numeric geometry is needed when adding window insets. ResourceManager returns
// pixels; resolve these once per component and convert them to ArkUI vp.
export class ChromeMetrics {
  titleHeight: number = 56;
  rootBarHeight: number = 56;
  rootBarGap: number = 8;
  chatToolsHeight: number = 112;
  filterToolsHeight: number = 52;
  chatRowHeight: number = 80;
  searchToolsHeight: number = 60;
  contentGap: number = 12;
  cardGap: number = 16;
  sectionGap: number = 24;
  formGap: number = 20;
  listBottomGap: number = 88;
  iosHeaderHeight: number = 48;
  iosLargeTitleHeight: number = 52;

  load(context: UIContext): void {
    this.titleHeight = this.dimension(context, $r('app.float.chrome_title_height'), 56);
    this.rootBarHeight = this.dimension(context, $r('app.float.chrome_root_bar_height'), 56);
    this.rootBarGap = this.dimension(context, $r('app.float.chrome_root_bar_gap'), 8);
    this.chatToolsHeight = this.dimension(context, $r('app.float.chrome_chat_tools_height'), 112);
    this.filterToolsHeight = this.dimension(context, $r('app.float.chrome_filter_tools_height'), 52);
    this.chatRowHeight = this.dimension(context, $r('app.float.chat_row_min_height'), 80);
    this.searchToolsHeight = this.dimension(context, $r('app.float.chrome_search_tools_height'), 60);
    this.contentGap = this.dimension(context, $r('app.float.content_gap'), 12);
    this.cardGap = this.dimension(context, $r('app.float.card_gap'), 16);
    this.sectionGap = this.dimension(context, $r('app.float.section_gap'), 24);
    this.formGap = this.dimension(context, $r('app.float.chrome_form_top_gap'), 20);
    this.listBottomGap = this.dimension(context, $r('app.float.chrome_list_bottom_gap'), 88);
    this.iosHeaderHeight = this.dimension(context, $r('app.float.ios_header_row_height'), 48);
    this.iosLargeTitleHeight = this.dimension(context, $r('app.float.ios_large_title_height'), 52);
  }

  private dimension(context: UIContext, resource: Resource, fallback: number): number {
    try {
      const manager = context.getHostContext()?.resourceManager;
      return manager === undefined ? fallback : context.px2vp(manager.getNumber(resource.id));
    } catch (error) { return fallback; }
  }
}

export function chromeTitleStyle(cover: boolean = false, _revision: number = 0, branded: boolean = false): TitleBarStyleOptions {
  const settings = materialSettingsStore.snapshot();
  return {
    scrollEffectOpts: { scrollEffectType: settings.titleImmersive ? ScrollEffectType.IMMERSIVE_GRADIENT_BLUR : ScrollEffectType.GRADIENT_BLUR,
      enableScrollEffect: true },
    originalStyle: { contentStyle: { titleStyle: { mainTitleColor: branded ? accentColor() : $r('app.color.text_primary'), subTitleColor: $r('app.color.text_secondary') },
      menuStyle: { iconColor: $r('app.color.text_primary') }, subIconStyle: { iconColor: $r('app.color.text_primary') },
      backIconStyle: { iconColor: $r('app.color.text_primary') } },
      backgroundStyle: { backgroundColor: cover ? Color.Transparent : $r('app.color.title_scrim') } },
    scrollEffectStyle: { backgroundStyle: { backgroundColor: $r('app.color.page_background') },
      contentStyle: { titleStyle: { mainTitleColor: branded ? accentColor() : $r('app.color.text_primary'), subTitleColor: $r('app.color.text_secondary') },
      menuStyle: { iconColor: $r('app.color.text_primary') }, subIconStyle: { iconColor: $r('app.color.text_primary') },
      backIconStyle: { iconColor: $r('app.color.text_primary') } } },
    systemMaterialEffect: deviceInfo.apiAvailable('26.0.0') ? {
      materialType: settings.titleImmersive ? hdsMaterial.MaterialType.IMMERSIVE : hdsMaterial.MaterialType.NONE,
      materialLevel: branded ? hdsMaterial.MaterialLevel.ADAPTIVE : hdsMaterial.MaterialLevel.EXQUISITE
    } : undefined
  };
}

// Match HarmonyX: status-bar ink follows the canvas, independently of the
// accent-coloured title. HDS owns both states; do not also set Window bar ink.
export function chromeSystemBarStyle(dark: boolean): SystemBarStyle {
  return { statusBarContentColor: dark ? '#FFFFFF' : '#000000' };
}

export function rootFloatingStyle(bottomInset: number, _revision: number, barGap: number): HdsTabsFloatingStyle {
  const settings = materialSettingsStore.snapshot();
  return {
    barBottomMargin: bottomInset + barGap,
    barSideMargin: $r('app.float.chrome_page_margin'),
    lightColor: accentColor(),
    gradientMask: settings.gradientMask ? undefined : { maskColor: Color.Transparent, maskHeight: 1 },
    systemMaterialEffect: {
      materialType: hdsMaterial.MaterialType.IMMERSIVE,
      materialLevel: settings.tabsLevel
    }
  };
}

export function rootTabStyle(icon: Resource, label: Resource, theme: string = currentAccent()): BottomTabBarStyle {
  const normal = new SymbolGlyphModifier(icon).fontColor([$r('app.color.text_secondary')]);
  const selected = new SymbolGlyphModifier(icon).fontColor([accentColor(theme)]);
  return BottomTabBarStyle.of({ normal: normal, selected: selected }, label)
    .labelStyle({ unselectedColor: $r('app.color.text_secondary'), selectedColor: accentColor(theme) })
    .padding({ bottom: 0 });
}

export function surfaceLight(pressed: boolean = false): VisualEffect {
  if (!pressed) {
    return new hdsEffect.HdsEffectBuilder().pointLight({
      illuminatedType: hdsEffect.PointLightIlluminatedType.BORDER_CONTENT
    }).buildEffect();
  }
  return new hdsEffect.HdsEffectBuilder().pointLight({
    options: { color: accentColor(), intensity: 2, height: 130 },
    illuminatedType: hdsEffect.PointLightIlluminatedType.BORDER_CONTENT
  }).buildEffect();
}
