import { interfaceStyleStore } from '../services/InterfaceStyleStore';
import { ChromeMetrics } from './WharmonyChrome';

// Style changes close the destination stack. Every new page reads the same
// durable presentation record; account and protocol state are independent.
export function settingsCanvas(): ResourceColor {
  return interfaceStyleStore.snapshot().habit === 'ios' ? Color.Transparent : $r('app.color.settings_background');
}

export function settingsPagePadding(top: number, bottom: number, metrics: ChromeMetrics): Padding {
  return { left: $r('app.float.settings_page_margin'), right: $r('app.float.settings_page_margin'),
    top: top + metrics.titleHeight + metrics.formGap,
    bottom: bottom + metrics.sectionGap + (interfaceStyleStore.snapshot().habit === 'ios' ? metrics.rootBarHeight + metrics.rootBarGap : 0) };
}
