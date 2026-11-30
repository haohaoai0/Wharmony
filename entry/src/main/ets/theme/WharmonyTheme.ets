import { accentColor, accentTint } from './AccentColors';
import { CustomColors, CustomTheme } from '@kit.ArkUI';

class WharmonyColors implements CustomColors {
  brand: ResourceColor = accentColor();
  fontPrimary: ResourceColor = $r('app.color.text_primary');
  fontSecondary: ResourceColor = $r('app.color.text_secondary');
  fontEmphasize: ResourceColor = accentColor();
  fontOnPrimary: ResourceColor = $r('app.color.text_on_accent');
  iconPrimary: ResourceColor = $r('app.color.text_primary');
  iconSecondary: ResourceColor = $r('app.color.text_secondary');
  iconEmphasize: ResourceColor = accentColor();
  iconOnPrimary: ResourceColor = $r('app.color.text_on_accent');
  backgroundPrimary: ResourceColor = $r('app.color.page_background');
  backgroundSecondary: ResourceColor = $r('app.color.surface');
  backgroundEmphasize: ResourceColor = accentColor();
  compBackgroundPrimary: ResourceColor = $r('app.color.surface');
  compBackgroundSecondary: ResourceColor = $r('app.color.input_background');
  compBackgroundEmphasize: ResourceColor = accentColor();
  compDivider: ResourceColor = $r('app.color.chat_divider');
  interactiveHover: ResourceColor = accentTint();
  interactivePressed: ResourceColor = $r('app.color.chat_pressed');
  interactiveFocus: ResourceColor = accentColor();
  interactiveSelect: ResourceColor = accentTint();
}
export class WharmonyTheme implements CustomTheme {
  colors: CustomColors = new WharmonyColors();
}
