/*
 * Copyright (c) 2026 Huawei Device Co., Ltd.
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *     http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

// Modified for Wharmony's account lifecycle, notifications, and window setup (2026).

import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { KeyboardAvoidMode, ThemeControl, window } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';
import { waEngineService } from '../services/WaEngineService';
import { WharmonyTheme } from '../theme/WharmonyTheme';
import { chatAppearanceStore } from '../services/ChatAppearanceStore';
import { materialSettingsStore } from '../services/MaterialSettingsStore';
import { appThemeStore } from '../services/AppThemeStore';
import { notificationSettingsService } from '../services/NotificationSettingsService';
import { clientSettingsStore } from '../services/ClientSettingsStore';
import { interfaceStyleStore } from '../services/InterfaceStyleStore';
import { callService } from '../services/CallService';
import { onboardingMotion } from '../services/OnboardingMotion';

const DOMAIN = 0x0000;

export default class EntryAbility extends UIAbility {
  protected previewMode(): boolean { return false; }
  protected contentPage(): string { return 'pages/Index'; }
  private mainWindow: window.Window | null = null;
  private keyboardChanged = (height: number): void => {
    if (this.mainWindow === null) { return; }
    const keyboard = this.mainWindow.getUIContext().px2vp(Math.max(0, height));
    if (keyboard > 0) { AppStorage.setOrCreate('lastKeyboardHeightVp', keyboard); }
    AppStorage.setOrCreate('keyboardHeightVp', keyboard);
  };
  private sizeChanged = (size: window.Size): void => { this.updateMetrics(size); };
  private avoidChanged = (area: window.AvoidAreaOptions): void => {
    if (area.type === window.AvoidAreaType.TYPE_SYSTEM || area.type === window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR ||
      area.type === window.AvoidAreaType.TYPE_CUTOUT) { this.updateMetrics(null); }
  };

  private updateMetrics(size: window.Size | null): void {
    if (this.mainWindow === null) { return; }
    try {
    const context = this.mainWindow.getUIContext();
    const rect = this.mainWindow.getWindowProperties().windowRect;
    const width = context.px2vp(size === null ? rect.width : size.width);
    const height = context.px2vp(size === null ? rect.height : size.height);
    AppStorage.setOrCreate('windowWidthVp', width);
    AppStorage.setOrCreate('windowHeightVp', height);
    AppStorage.setOrCreate('windowIsLargeScreen', width >= 840);
    const system = this.mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
    const navigation = this.mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
    AppStorage.setOrCreate('avoidAreaRectHeight', context.px2vp(system.topRect.height));
    AppStorage.setOrCreate('navigationRectHeight', context.px2vp(navigation.bottomRect.height));
    } catch (error) {
      hilog.warn(DOMAIN, 'Wharmony', 'Window metrics unavailable during window transition');
    }
  }
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    interfaceStyleStore.initialize(this.context);
    clientSettingsStore.initialize(this.context);
    onboardingMotion.initialize();
    if (!this.previewMode()) { notificationSettingsService.initialize(this.context, true); callService.initialize(this.context); }
    appThemeStore.initialize(this.context);
    AppStorage.setOrCreate('wharmony.dark_appearance', this.context.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
    materialSettingsStore.initialize(this.context);
    chatAppearanceStore.restore(this.context).catch((): void => {
      hilog.warn(DOMAIN, 'Wharmony', 'Appearance preferences unavailable');
    });
    try {
      this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
    } catch (err) {
      hilog.error(DOMAIN, 'testTag', 'Failed to set colorMode. Cause: %{public}s', JSON.stringify(err));
    }
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onCreate');
  }

  onConfigurationUpdate(config: Configuration): void {
    if (config.colorMode !== undefined) {
      AppStorage.setOrCreate('wharmony.dark_appearance', config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
    }
  }

  onDestroy(): void {
    onboardingMotion.release();
    clientSettingsStore.release();
    if (!this.previewMode()) { notificationSettingsService.stop(); callService.release().catch((): void => {}); }
    if (!this.previewMode()) { waEngineService.shutdown().catch(() => {
      hilog.error(DOMAIN, 'Wharmony', 'Engine shutdown failed');
    }); }
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    this.configureAndLoad(windowStage).catch((): void => {
      hilog.error(DOMAIN, 'Wharmony', 'Could not create the application window');
    });
  }

  private async configureAndLoad(windowStage: window.WindowStage): Promise<void> {
    try {
    const target = windowStage.getMainWindowSync();
    this.mainWindow = target;
    // Match HarmonyX: prepare immersive window geometry before navigation mounts.
    try { await target.setWindowLayoutFullScreen(true); }
    catch (error) { hilog.warn(DOMAIN, 'Wharmony', 'Could not enable immersive window layout'); }
    if (this.mainWindow !== target) { return; }

    windowStage.loadContent(this.contentPage(), (err) => {
      if (this.mainWindow !== target) { return; }
      if (err.code) {
        hilog.error(DOMAIN, 'testTag', 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      this.updateMetrics(null);
      target.on('windowSizeChange', this.sizeChanged);
      target.on('avoidAreaChange', this.avoidChanged);
      AppStorage.setOrCreate('keyboardHeightVp', 0);
      target.on('keyboardHeightChange', this.keyboardChanged);
      target.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
      clientSettingsStore.applyAfterContent();
      if (deviceInfo.apiAvailable('26.0.0')) { ThemeControl.setDefaultTheme(new WharmonyTheme()); }
      hilog.info(DOMAIN, 'testTag', 'Succeeded in loading the content.');
    });
    } catch (error) {
      hilog.error(DOMAIN, 'Wharmony', 'Could not prepare the application window');
    }
  }

  onWindowStageDestroy(): void {
    if (this.mainWindow !== null) {
      try {
      this.mainWindow.off('windowSizeChange', this.sizeChanged);
      this.mainWindow.off('avoidAreaChange', this.avoidChanged);
      this.mainWindow.off('keyboardHeightChange', this.keyboardChanged);
      } catch (error) {
        hilog.warn(DOMAIN, 'Wharmony', 'Window listeners already released');
      }
      this.mainWindow = null;
      AppStorage.setOrCreate('keyboardHeightVp', 0);
    }
    // Main window is destroyed, release UI related resources
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageDestroy');
  }

  onForeground(): void {
    onboardingMotion.foreground(true);
    if (!this.previewMode()) { waEngineService.enterForeground(); }
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onForeground');
  }

  onBackground(): void {
    onboardingMotion.foreground(false);
    if (!this.previewMode()) { waEngineService.enterBackground().catch(() => {
      // A generic diagnostic only: upstream errors and pairing material are private.
      hilog.error(DOMAIN, 'Wharmony', 'Could not cancel pending account linking');
    }); }
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onBackground');
  }
}
