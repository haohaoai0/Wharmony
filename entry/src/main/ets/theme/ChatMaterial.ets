import { CommonModifier, uiMaterial } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';

// Same capability guard as the reference projects; API 24 keeps the resource surface.
export class ChatMaterial extends CommonModifier {
  applyNormalAttribute(instance: CommonAttribute): void {
    if (deviceInfo.apiAvailable('26.0.0')) {
      instance.backgroundColor(Color.Transparent);
      instance.systemMaterial(new uiMaterial.ImmersiveMaterial({
        style: uiMaterial.ImmersiveStyle.REGULAR,
        colorInvert: false, applyShadow: true, interactive: false
      }));
    }
  }
}
