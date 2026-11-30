import { ColorMetrics } from '@kit.ArkUI';

export const APP_ACCENT_KEY: string = 'wharmony.accent_theme';

export interface AccentOption {
  id: string;
  label: Resource;
}

export const APP_ACCENTS: AccentOption[] = [
  { id: 'green', label: $r('app.string.accent_green') },
  { id: 'blue', label: $r('app.string.theme_blue') },
  { id: 'ocean', label: $r('app.string.theme_ocean') },
  { id: 'graphite', label: $r('app.string.theme_graphite') },
  { id: 'lilac', label: $r('app.string.theme_lilac') },
  { id: 'rose', label: $r('app.string.theme_rose') },
  { id: 'peach', label: $r('app.string.theme_peach') },
  { id: 'mint', label: $r('app.string.theme_mint') }
];

export function currentAccent(): string { return AppStorage.get<string>(APP_ACCENT_KEY) ?? 'green'; }

export function accentColor(theme: string = currentAccent()): ResourceColor {
  if (theme === 'blue') { return $r('app.color.accent_blue'); }
  if (theme === 'ocean') { return $r('app.color.accent_ocean'); }
  if (theme === 'graphite') { return $r('app.color.accent_graphite'); }
  if (theme === 'lilac') { return $r('app.color.accent_lilac'); }
  if (theme === 'rose') { return $r('app.color.accent_rose'); }
  if (theme === 'peach') { return $r('app.color.accent_peach'); }
  if (theme === 'mint') { return $r('app.color.accent_mint'); }
  return $r('app.color.brand_accent');
}

export function accentMaterialTint(opacity: number, theme: string = currentAccent()): ResourceColor {
  try {
    const color = ColorMetrics.resourceColor(accentColor(theme));
    return ColorMetrics.rgba(color.red, color.green, color.blue, opacity).color;
  } catch (error) { return $r('app.color.brand_tint'); }
}

export function accentTint(theme: string = currentAccent()): ResourceColor {
  return accentMaterialTint(0.14, theme);
}
