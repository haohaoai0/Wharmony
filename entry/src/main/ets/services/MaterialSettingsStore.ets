import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

export const MATERIAL_REVISION_KEY: string = 'wharmony.material_revision';

export class MaterialSettings {
  titleImmersive: boolean = true;
  tabsLevel: number = 10;
  controlsLevel: number = 1;
  overlaysEnabled: boolean = true;
  overlaysLevel: number = 2;
  profileStatusEnabled: boolean = true;
  profileStatusLevel: number = 2;
  fabTint: boolean = true;
  gradientMask: boolean = true;
}

export function validMaterialLevel(value: number): number {
  return Number.isInteger(value) && value >= 0 && value <= 4 ? value : 2;
}

interface MaterialSettingsRecord {
  version: number;
  value: MaterialSettings;
}

function normalizedSettings(settings: MaterialSettings): MaterialSettings {
  const copy = new MaterialSettings();
  copy.titleImmersive = typeof settings.titleImmersive === 'boolean' ? settings.titleImmersive : true;
  copy.tabsLevel = [0, 1, 2, 10].indexOf(settings.tabsLevel) >= 0 ? settings.tabsLevel : 10;
  copy.controlsLevel = validMaterialLevel(settings.controlsLevel);
  copy.overlaysEnabled = typeof settings.overlaysEnabled === 'boolean' ? settings.overlaysEnabled : true;
  copy.overlaysLevel = validMaterialLevel(settings.overlaysLevel);
  copy.profileStatusEnabled = typeof settings.profileStatusEnabled === 'boolean' ? settings.profileStatusEnabled : true;
  copy.profileStatusLevel = validMaterialLevel(settings.profileStatusLevel);
  copy.fabTint = typeof settings.fabTint === 'boolean' ? settings.fabTint : true;
  copy.gradientMask = typeof settings.gradientMask === 'boolean' ? settings.gradientMask : true;
  return copy;
}

function serialize(settings: MaterialSettings): string {
  const record: MaterialSettingsRecord = { version: 1, value: settings };
  return JSON.stringify(record);
}

// Publish only a flushed complete record. Legacy individual keys are read until
// the first successful save; they are never partially overwritten by a migration.
export class MaterialSettingsStore {
  private currentSettings: MaterialSettings = new MaterialSettings();

  initialize(context: common.Context): void {
    try {
      const store = preferences.getPreferencesSync(context, { name: 'wharmony_materials' });
      const saved = String(store.getSync('settings', ''));
      if (saved.length > 0) {
        const record = JSON.parse(saved) as MaterialSettingsRecord;
        if (record.version !== 1) { throw new Error('INVALID_MATERIAL_SETTINGS'); }
        this.publish(record.value);
        return;
      }
      const settings = new MaterialSettings();
      settings.titleImmersive = store.getSync('title_immersive', true) as boolean;
      const tabs = store.getSync('tabs_level', 10) as number;
      settings.tabsLevel = [0, 1, 2, 10].indexOf(tabs) >= 0 ? tabs : 10;
      settings.controlsLevel = validMaterialLevel(store.getSync('controls_level', 1) as number);
      settings.overlaysEnabled = store.getSync('overlays_enabled', true) as boolean;
      settings.overlaysLevel = validMaterialLevel(store.getSync('overlays_level', 2) as number);
      settings.profileStatusEnabled = store.getSync('profile_status_enabled', true) as boolean;
      settings.profileStatusLevel = validMaterialLevel(store.getSync('profile_status_level', 2) as number);
      settings.fabTint = store.getSync('fab_tint', true) as boolean;
      settings.gradientMask = store.getSync('gradient_mask', true) as boolean;
      this.publish(settings);
    } catch (error) { this.publish(new MaterialSettings()); }
  }

  snapshot(): MaterialSettings {
    return normalizedSettings(this.currentSettings);
  }

  save(context: common.Context, settings: MaterialSettings): boolean {
    try {
      const store = preferences.getPreferencesSync(context, { name: 'wharmony_materials' });
      const next = normalizedSettings(settings);
      try {
        store.putSync('settings', serialize(next));
        store.flushSync();
      } catch (error) {
        // putSync changes the shared cache even if flushSync fails.
        try { store.putSync('settings', serialize(this.currentSettings)); } catch (rollbackError) {}
        return false;
      }
      this.publish(next);
      return true;
    } catch (error) { return false; }
  }

  private publish(settings: MaterialSettings): void {
    this.currentSettings = normalizedSettings(settings);
    AppStorage.setOrCreate<number>(MATERIAL_REVISION_KEY, (AppStorage.get<number>(MATERIAL_REVISION_KEY) ?? 0) + 1);
  }
}

export const materialSettingsStore: MaterialSettingsStore = new MaterialSettingsStore();
