import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { ThemeControl } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { APP_ACCENT_KEY, APP_ACCENTS, AccentOption } from '../theme/AccentColors';
import { WharmonyTheme } from '../theme/WharmonyTheme';
import { MATERIAL_REVISION_KEY } from './MaterialSettingsStore';

export class AppThemeStore {
  private currentAccent: string = 'green';
  private valid(id: string): string {
    return APP_ACCENTS.some((option: AccentOption): boolean => option.id === id) ? id : 'green';
  }
  initialize(context: common.Context): void {
    let id: string = 'green';
    try {
      const store = preferences.getPreferencesSync(context, { name: 'wharmony_app_theme' });
      id = this.valid(store.getSync('accent', 'green') as string);
    } catch (error) { /* The default is only an appearance preference. */ }
    this.publish(id);
  }
  save(context: common.Context, id: string): boolean {
    try {
      const store = preferences.getPreferencesSync(context, { name: 'wharmony_app_theme' });
      const selected = this.valid(id);
      try {
        store.putSync('accent', selected);
        store.flushSync();
      } catch (error) {
        try { store.putSync('accent', this.currentAccent); } catch (rollbackError) {}
        return false;
      }
      this.publish(selected);
    } catch (error) { return false; }
    if (deviceInfo.apiAvailable('26.0.0')) {
      try { ThemeControl.setDefaultTheme(new WharmonyTheme()); }
      catch (error) { hilog.warn(0x0000, 'Wharmony', 'Native appearance will be reapplied on window creation'); }
    }
    return true;
  }
  private publish(id: string): void {
    this.currentAccent = id;
    AppStorage.setOrCreate(APP_ACCENT_KEY, id);
    // Native title and material caches observe the same global appearance revision.
    AppStorage.setOrCreate(MATERIAL_REVISION_KEY, (AppStorage.get<number>(MATERIAL_REVISION_KEY) ?? 0) + 1);
  }
}

export const appThemeStore: AppThemeStore = new AppThemeStore();
