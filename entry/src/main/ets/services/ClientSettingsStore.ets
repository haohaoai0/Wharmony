import { common, systemConfiguration } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { i18n } from '@kit.LocalizationKit';

export const CLIENT_SETTINGS_REVISION: string = 'wharmony.client_settings_revision';
export const REDUCE_MOTION_KEY: string = 'wharmony.reduce_motion';
export const ENTER_SENDS_KEY: string = 'wharmony.enter_sends';

export interface ClientSettings {
  version: number;
  language: string;
  fontScale: number;
  reduceMotion: boolean;
  enterSends: boolean;
}

function defaults(): ClientSettings {
  return { version: 1, language: 'system', fontScale: 0, reduceMotion: false, enterSends: false };
}

function copy(value: ClientSettings): ClientSettings {
  return { version: 1, language: value.language, fontScale: value.fontScale,
    reduceMotion: value.reduceMotion, enterSends: value.enterSends };
}

function valid(value: ClientSettings): boolean {
  return value.version === 1 && ['system', 'zh-Hans', 'en-US'].indexOf(value.language) >= 0 &&
    [0, 1, 1.15, 1.3].indexOf(value.fontScale) >= 0 &&
    typeof value.reduceMotion === 'boolean' && typeof value.enterSends === 'boolean';
}

export class ClientSettingsStore {
  private current: ClientSettings = defaults();
  private context: common.UIAbilityContext | null = null;
  private application: common.ApplicationContext | null = null;
  private systemLanguage: string = '';
  private systemFontScale: number = 1;
  private windowReady: boolean = false;
  private owners: number = 0;
  private callback: systemConfiguration.UpdatedCallback = {
    onLanguageUpdated: (language: string): void => {
      this.systemLanguage = language;
      if (this.windowReady && this.current.language === 'system') {
        try { this.application?.setLanguage(language); } catch (error) { /* The page shows restore errors on its next operation. */ }
      }
    },
    onFontSizeScaleUpdated: (scale: number): void => {
      if (!Number.isFinite(scale) || scale <= 0) { return; }
      this.systemFontScale = scale;
      if (this.windowReady && this.current.fontScale === 0) {
        try { this.application?.setFontSizeScale(scale); } catch (error) { /* Keep the stored choice. */ }
      }
    }
  };

  initialize(context: common.UIAbilityContext): void {
    this.owners++;
    if (this.context !== null) { return; }
    this.context = context;
    this.application = context.getApplicationContext();
    AppStorage.setOrCreate('wharmony.client_settings_recovery', false);
    this.systemLanguage = i18n.System.getSystemLanguage();
    this.systemFontScale = context.config.fontSizeScale ?? 1;
    try {
      const store = preferences.getPreferencesSync(context, { name: 'wharmony_client_settings' });
      const parsed = JSON.parse(store.getSync('settings', JSON.stringify(defaults())) as string) as ClientSettings;
      this.current = valid(parsed) ? copy(parsed) : defaults();
    } catch (error) { this.current = defaults(); }
    try { this.application.onSystemConfigurationUpdated(this.callback); }
    catch (error) { AppStorage.setOrCreate('wharmony.client_settings_recovery', true); }
    this.publish();
  }

  applyAfterContent(): void {
    this.windowReady = true;
    if (this.application === null) { return; }
    // System values are captured before any app override. Zero is our sentinel;
    // it is never passed to setFontSizeScale as a zero-sized font.
    try {
      this.application.setLanguage(this.current.language === 'system' ? this.systemLanguage : this.current.language);
      this.application.setFontSizeScale(this.current.fontScale === 0 ? this.systemFontScale : this.current.fontScale);
    } catch (error) { AppStorage.setOrCreate('wharmony.client_settings_recovery', true); }
  }

  release(): void {
    this.owners = Math.max(0, this.owners - 1);
    if (this.owners > 0 || this.application === null) { return; }
    try { this.application.offSystemConfigurationUpdated(this.callback); } catch (error) {}
    this.application = null;
    this.context = null;
    this.windowReady = false;
  }

  snapshot(): ClientSettings { return copy(this.current); }

  save(value: ClientSettings): void {
    if (!valid(value)) { throw new Error('INVALID_CLIENT_SETTINGS'); }
    if (this.context === null || this.application === null || !this.windowReady) {
      throw new Error('CLIENT_SETTINGS_NOT_READY');
    }
    const previous = copy(this.current);
    const next = copy(value);
    const store = preferences.getPreferencesSync(this.context, { name: 'wharmony_client_settings' });
    try {
      this.applyDifference(next, previous);
      store.putSync('settings', JSON.stringify(next));
      store.flushSync();
    } catch (error) {
      let recovered: boolean = true;
      try { this.applyDifference(previous, next); } catch (runtimeRollback) { recovered = false; }
      try { store.putSync('settings', JSON.stringify(previous)); store.flushSync(); } catch (cacheRollback) { recovered = false; }
      throw new Error(recovered ? 'CLIENT_SETTINGS_SAVE_FAILED' : 'CLIENT_SETTINGS_RECOVERY_REQUIRED');
    }
    this.current = next;
    this.publish();
  }

  private applyDifference(next: ClientSettings, old: ClientSettings): void {
    if (this.application === null) { throw new Error('CLIENT_SETTINGS_NOT_READY'); }
    if (next.language !== old.language) {
      this.application.setLanguage(next.language === 'system' ? this.systemLanguage : next.language);
    }
    if (next.fontScale !== old.fontScale) {
      this.application.setFontSizeScale(next.fontScale === 0 ? this.systemFontScale : next.fontScale);
    }
  }

  private publish(): void {
    AppStorage.setOrCreate(REDUCE_MOTION_KEY, this.current.reduceMotion);
    AppStorage.setOrCreate(ENTER_SENDS_KEY, this.current.enterSends);
    AppStorage.setOrCreate(CLIENT_SETTINGS_REVISION, (AppStorage.get<number>(CLIENT_SETTINGS_REVISION) ?? 0) + 1);
  }
}

export const clientSettingsStore: ClientSettingsStore = new ClientSettingsStore();
