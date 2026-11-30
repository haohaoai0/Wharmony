import { accentColor, accentMaterialTint } from './AccentColors';
import { CommonModifier, uiMaterial } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';
import { materialSettingsStore, validMaterialLevel } from '../services/MaterialSettingsStore';

// Ported from HarmonyX's SystemMaterial: one capability check, one five-level
// mapping, and explicit material removal when the system cannot render it.
class ImmersiveMaterialAttribute extends CommonModifier {
  private material: uiMaterial.Material | undefined;
  constructor(material: uiMaterial.Material | undefined) { super(); this.material = material; }
  applyNormalAttribute(instance: CommonAttribute): void {
    if (deviceInfo.apiAvailable('26.0.0')) {
      instance.systemMaterial(this.material !== undefined && uiMaterial.isImmersiveMaterialSupported() ?
        this.material : uiMaterial.Material.empty);
    }
  }
}

export function materialModifier(material: uiMaterial.Material | undefined): CommonModifier {
  return new ImmersiveMaterialAttribute(material);
}

export class SystemMaterialUtil {
  static supported(): boolean {
    if (deviceInfo.apiAvailable('26.0.0')) { return uiMaterial.isImmersiveMaterialSupported(); }
    return false;
  }
  static resolveImmersiveStyle(level: number): uiMaterial.ImmersiveStyle {
    if (deviceInfo.apiAvailable('26.0.0')) {
      if (level <= 0) { return uiMaterial.ImmersiveStyle.ULTRA_THIN; }
      if (level === 1) { return uiMaterial.ImmersiveStyle.THIN; }
      if (level === 3) { return uiMaterial.ImmersiveStyle.THICK; }
      if (level >= 4) { return uiMaterial.ImmersiveStyle.ULTRA_THICK; }
      return uiMaterial.ImmersiveStyle.REGULAR;
    }
    // No material is constructed on this branch. Keep the legacy return inert.
    return 2;
  }
  static immersiveMaterial(level: number, interactive: boolean, shadow: boolean,
    invert: boolean, lightColor: ResourceColor | undefined, tint: ResourceColor | undefined = undefined): uiMaterial.Material | undefined {
    if (deviceInfo.apiAvailable('26.0.0')) {
      if (!uiMaterial.isImmersiveMaterialSupported()) { return undefined; }
      return new uiMaterial.ImmersiveMaterial({ style: SystemMaterialUtil.resolveImmersiveStyle(level),
        interactive: interactive, applyShadow: shadow, colorInvert: invert, materialColor: tint,
        lightEffect: interactive && lightColor !== undefined ? { color: lightColor } : null });
    }
    return undefined;
  }
}

export function materialSurfaceColor(fallback: ResourceColor): ResourceColor {
  return SystemMaterialUtil.supported() ? Color.Transparent : fallback;
}

// Conversation cards blur only their backdrop. Keep their text and controls
// live, and use the same thickness preference as the other control surfaces.
export function cardSurfaceBlur(_revision: number): BlurStyle {
  const level = validMaterialLevel(materialSettingsStore.snapshot().controlsLevel);
  if (level === 0) { return BlurStyle.COMPONENT_ULTRA_THIN; }
  if (level === 1) { return BlurStyle.COMPONENT_THIN; }
  if (level === 3) { return BlurStyle.COMPONENT_THICK; }
  if (level === 4) { return BlurStyle.COMPONENT_ULTRA_THICK; }
  return BlurStyle.COMPONENT_REGULAR;
}

// Every field/button owns a cache. Scrolling, text entry and geometry changes
// reuse its material instead of resetting a newly constructed optical surface.
export class ControlMaterialCache {
  private cached: uiMaterial.Material | undefined = undefined;
  private cacheKey: string = '';
  private resolve(key: string, level: number, interactive: boolean, shadow: boolean,
    tint: ResourceColor | undefined, invert: boolean = true): CommonModifier {
    if (key !== this.cacheKey) {
      this.cached = SystemMaterialUtil.immersiveMaterial(level, interactive, shadow, invert, accentColor(), tint);
      this.cacheKey = key;
    }
    return materialModifier(this.cached);
  }
  control(revision: number, selected: boolean = false): CommonModifier {
    const level = materialSettingsStore.snapshot().controlsLevel;
    return this.resolve('control:' + revision + ':' + selected, level, true, false,
      selected ? accentMaterialTint(0.2) : undefined);
  }
  toolbar(revision: number, emphasized: boolean, theme: string): CommonModifier {
    return this.resolve('toolbar:' + revision + ':' + emphasized + ':' + theme,
      materialSettingsStore.snapshot().controlsLevel, true, true,
      emphasized ? accentMaterialTint(0.8) : undefined, false);
  }
  floating(revision: number): CommonModifier {
    const settings = materialSettingsStore.snapshot();
    return this.resolve('floating:' + revision, 1, false, true,
      settings.fabTint ? accentMaterialTint(0.8) : undefined, false);
  }
  input(revision: number): CommonModifier {
    return this.resolve('input:' + revision, materialSettingsStore.snapshot().controlsLevel, true, true, undefined);
  }
  page(revision: number): CommonModifier {
    return this.resolve('page:' + revision, 2, false, true, undefined);
  }
  settingsControl(revision: number): CommonModifier {
    return this.resolve('settings-control:' + revision, materialSettingsStore.snapshot().controlsLevel, false, true, undefined);
  }
  profileStatus(revision: number): CommonModifier {
    const settings = materialSettingsStore.snapshot();
    if (!settings.profileStatusEnabled) { return materialModifier(undefined); }
    return this.resolve('profile-status:' + revision, settings.profileStatusLevel, true, true, undefined, false);
  }
}

class SelectionMaterialAttribute extends CommonModifier {
  private control: uiMaterial.Material | undefined;
  private menu: uiMaterial.Material | undefined;
  constructor(control: uiMaterial.Material | undefined, menu: uiMaterial.Material | undefined) {
    super(); this.control = control; this.menu = menu;
  }
  applyNormalAttribute(instance: CommonAttribute): void {
    if (deviceInfo.apiAvailable('26.0.0')) {
      const select = instance as SelectAttribute;
      select.systemMaterial(this.control);
      select.menuSystemMaterial(this.menu);
    }
  }
}

// Native Select owns its pop-up menu. Set both materials instead of drawing a
// replacement picker; each selector retains its own material instances.
export class SelectionMaterialCache {
  private revision: number = -1;
  private control: uiMaterial.Material | undefined = undefined;
  private menu: uiMaterial.Material | undefined = undefined;
  attribute(revision: number): CommonModifier {
    if (revision !== this.revision) {
      const settings = materialSettingsStore.snapshot();
      this.control = SystemMaterialUtil.immersiveMaterial(settings.controlsLevel, false, true, true, undefined);
      this.menu = SystemMaterialUtil.immersiveMaterial(settings.overlaysLevel, false, true, true, undefined);
      if (deviceInfo.apiAvailable('26.0.0')) {
        if (!settings.overlaysEnabled) { this.menu = uiMaterial.Material.empty; }
      }
      this.revision = revision;
    }
    return new SelectionMaterialAttribute(this.control, this.menu);
  }
}

export class OverlayMaterialCache {
  private cachedLevel: number = -1;
  private cached: uiMaterial.Material | undefined = undefined;
  private nativeMaterial(level: number): uiMaterial.Material | undefined {
    if (level !== this.cachedLevel) {
      this.cached = SystemMaterialUtil.immersiveMaterial(level, false, true, false, undefined);
      this.cachedLevel = level;
    }
    return this.cached;
  }
  private blur(level: number): BlurStyle {
    if (level === 0) { return BlurStyle.COMPONENT_ULTRA_THIN; }
    if (level === 1) { return BlurStyle.COMPONENT_THIN; }
    if (level === 3) { return BlurStyle.COMPONENT_THICK; }
    if (level === 4) { return BlurStyle.COMPONENT_ULTRA_THICK; }
    return BlurStyle.COMPONENT_REGULAR;
  }
  sheet(options: SheetOptions, _revision: number): SheetOptions {
    const width = AppStorage.get<number>('windowWidthVp') ?? 0;
    const height = AppStorage.get<number>('windowHeightVp') ?? 0;
    const top = AppStorage.get<number>('avoidAreaRectHeight') ?? 0;
    const bottom = AppStorage.get<number>('navigationRectHeight') ?? 0;
    if (width >= 840) {
      options.preferType = SheetType.CENTER;
      options.width = Math.min(600, width - 48);
      options.height = Math.min(720, height - top - bottom - 48);
      options.dragBar = false;
    } else if (height > 0 && height < 600) {
      const bounded = Math.max(1, (height - top - bottom) * 0.9);
      options.height = bounded;
      options.detents = [bounded];
    }
    return this.sheetSurface(options, _revision);
  }
  sheetSurface(options: SheetOptions, _revision: number): SheetOptions {
    const settings = materialSettingsStore.snapshot();
    if (settings.overlaysEnabled) {
      options.backgroundColor = Color.Transparent;
      options.blurStyle = this.blur(settings.overlaysLevel);
      if (deviceInfo.apiAvailable('26.0.0')) {
        if (uiMaterial.isImmersiveMaterialSupported()) {
          options.blurStyle = BlurStyle.NONE;
          options.systemMaterial = this.nativeMaterial(validMaterialLevel(settings.overlaysLevel));
        }
      }
    } else {
      options.backgroundColor = $r('app.color.surface');
      options.blurStyle = BlurStyle.NONE;
      if (deviceInfo.apiAvailable('26.0.0')) { options.systemMaterial = uiMaterial.Material.empty; }
    }
    return options;
  }
  menu(options: MenuOptions, _revision: number): MenuOptions {
    const settings = materialSettingsStore.snapshot();
    options.backgroundColor = settings.overlaysEnabled ? Color.Transparent : $r('app.color.surface');
    options.backgroundBlurStyle = settings.overlaysEnabled ? this.blur(settings.overlaysLevel) : BlurStyle.NONE;
    if (deviceInfo.apiAvailable('26.0.0')) {
      if (uiMaterial.isImmersiveMaterialSupported()) {
        options.backgroundBlurStyle = BlurStyle.NONE;
        options.systemMaterial = settings.overlaysEnabled ? this.nativeMaterial(validMaterialLevel(settings.overlaysLevel)) : uiMaterial.Material.empty;
      }
    }
    return options;
  }
}
