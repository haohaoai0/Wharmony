import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { NativeAccountSnapshot, NativeLogoutResult } from 'wa_native';
import { waEngineService } from '../services/WaEngineService';
import { notificationSettingsService } from '../services/NotificationSettingsService';
import { ChatShell } from '../components/ChatShell';
import { LinkAccountScreen } from '../components/LinkAccountScreen';
import { FirstRunGuide } from '../components/FirstRunGuide';
import { AccountProfilePage } from '../components/AccountProfilePage';
import { HdsNavigation } from '@kit.UIDesignKit';
import { ONBOARDING_DONE_KEY, interfaceStyleStore, onboardingPreviousStep } from '../services/InterfaceStyleStore';
import { chromeSystemBarStyle } from '../theme/WharmonyChrome';
import { accountHeaderStore } from '../services/AccountHeaderStore';
import { applicationPageBackground } from '../components/ApplicationPageBackground';
import { chatAvatarStore } from '../services/ChatAvatarStore';
import { CallOverlay } from '../components/CallOverlay';
import { callService } from '../services/CallService';
import { mediaPlayback } from '../services/InlineMediaService';

const SNAPSHOT_INTERVAL_MS: number = 1200;

@Entry
@Component
struct Index {
  @StorageProp(ONBOARDING_DONE_KEY) onboarded: boolean = false;
  @StorageProp('wharmony.dark_appearance') darkAppearance: boolean = false;
  @State linkFlowActive: boolean = false;
  private guidePaths: NavPathStack = new NavPathStack();
  private localPreparing: boolean = false;
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State initializing: boolean = true;
  @State initialized: boolean = false;
  @State linked: boolean = false;
  @State connected: boolean = false;
  @State phase: string = 'setup_pending';
  @State errorCode: string = '';
  @State serverReason: string = '';
  @State actionBusy: boolean = false;
  @State cancelBusy: boolean = false;
  @State phoneMode: boolean = false;
  @State phoneNumber: string = '';
  @State qrCode: string = '';
  @State pairingCode: string = '';
  @State foreground: boolean = true;
  @State retrySeconds: number = 0;
  @State snapshotReady: boolean = false;
  @State accountChanging: boolean = false;
  private pageAlive: boolean = false;
  private pageVisible: boolean = false;
  private allowSecrets: boolean = false;
  private localGeneration: number = 0;
  private nativeGeneration: number = -1;
  private snapshotBusy: boolean = false;
  private snapshotTimer: number = -1;
  private foregroundObserver: number = -1;
  private localErrorCode: string = '';
  private retryDeadline: number = 0;
  private retryKeys: string[] = [];

  aboutToAppear(): void {
    this.pageAlive = true;
    this.pageVisible = true;
    this.foreground = waEngineService.isForeground();
    this.foregroundObserver = waEngineService.observeForeground((value: boolean): void => {
      this.foreground = value;
      if (value && this.pageVisible) {
        if (this.initialized) {
          this.resumePage();
        } else if (this.engineAllowed()) {
          this.prepareLocalData();
        }
      } else {
        this.hideSecrets();
      }
    });
    if (this.engineAllowed()) { this.prepareLocalData(); }
    else { this.initializing = false; }
  }

  private engineAllowed(): boolean { return this.onboarded || this.linkFlowActive; }
  private beginLinkFlow(): void {
    accountHeaderStore.clear();
    this.linkFlowActive = true;
    if (!this.initialized) { this.prepareLocalData(); }
    else { this.resumePage(); }
  }
  private guideCompleted(): void {
    this.linkFlowActive = false;
    if (!this.initialized) { this.prepareLocalData(); }
  }
  private leaveLinkFlow(): void {
    this.hideSecrets();
    this.cancelWhenHidden();
    this.linkFlowActive = false;
    if (this.initialized) { this.resumePage(); }
  }

  onBackPress(): boolean {
    if (this.linkFlowActive) {
      this.leaveLinkFlow();
      return true;
    }
    if (!this.onboarded) {
      if (this.guidePaths.size() > 0) { this.guidePaths.pop(); return true; }
      const step = interfaceStyleStore.snapshot().onboardingStep;
      if (step === 'welcome') { return false; }
      try { interfaceStyleStore.advance(onboardingPreviousStep(step, this.linked)); }
      catch (error) { /* Guide keeps its visible recovery state and durable step. */ }
      return true;
    }
    return false;
  }

  onPageShow(): void {
    this.pageVisible = true;
    if (this.initialized && this.foreground) {
      this.resumePage();
    }
  }

  onPageHide(): void {
    this.pageVisible = false;
    this.hideSecrets();
    this.cancelWhenHidden();
  }

  aboutToDisappear(): void {
    this.pageAlive = false;
    this.pageVisible = false;
    this.hideSecrets();
    waEngineService.removeForegroundObserver(this.foregroundObserver);
    this.foregroundObserver = -1;
    this.cancelWhenHidden();
  }

  private hideSecrets(): void {
    this.localGeneration++;
    this.allowSecrets = false;
    this.qrCode = '';
    this.pairingCode = '';
    this.phoneNumber = '';
    this.localErrorCode = '';
    this.actionBusy = false;
    this.cancelBusy = false;
    this.snapshotReady = false;
    this.retryDeadline = 0;
    this.retrySeconds = 0;
    this.retryKeys = [];
    this.stopSnapshotTimer();
  }

  private cancelWhenHidden(): void {
    if (this.initialized && !this.linked) {
      waEngineService.cancelPairing().catch(() => {
        // Never print the native error or transient pairing material.
      });
    }
  }

  private visible(): boolean {
    return this.pageAlive && this.pageVisible && this.foreground;
  }

  private current(generation: number): boolean {
    return this.visible() && generation === this.localGeneration;
  }

  private resumePage(): void {
    if (!this.visible() || !this.initialized) {
      return;
    }
    this.refreshSnapshot();
    this.startSnapshotTimer();
    if (this.linked && !this.connected && !this.actionBusy && this.retrySeconds === 0) {
      this.restoreConnection();
    }
  }

  private startSnapshotTimer(): void {
    if (this.snapshotTimer >= 0 || !this.visible()) {
      return;
    }
    // Only foreground authentication state is inspected here. This is not a
    // message receiver, notification service, or background keep-alive.
    this.snapshotTimer = setInterval(() => {
      this.updateRetryCountdown();
      this.refreshSnapshot();
    }, SNAPSHOT_INTERVAL_MS);
  }

  private stopSnapshotTimer(): void {
    if (this.snapshotTimer >= 0) {
      clearInterval(this.snapshotTimer);
      this.snapshotTimer = -1;
    }
  }

  private async refreshSnapshot(): Promise<void> {
    if (!this.visible() || !this.initialized || this.snapshotBusy || this.actionBusy) {
      return;
    }
    const generation = this.localGeneration;
    this.snapshotBusy = true;
    try {
      const snapshot = await waEngineService.getSnapshot();
      if (this.current(generation)) {
        this.applySnapshot(snapshot);
      }
    } catch (error) {
      if (this.current(generation)) {
        this.setOperationError(error as BusinessError);
        this.allowSecrets = false;
        this.qrCode = '';
        this.pairingCode = '';
      }
    } finally {
      this.snapshotBusy = false;
    }
  }

  private applySnapshot(snapshot: NativeAccountSnapshot): void {
    if (snapshot.generation < this.nativeGeneration) {
      return;
    }
    this.nativeGeneration = snapshot.generation;
    this.snapshotReady = true;
    this.updateRetryWindow(snapshot.generation, snapshot.errorCode);
    this.initialized = snapshot.initialized;
    this.linked = snapshot.linked;
    notificationSettingsService.setLinked(snapshot.linked);
    callService.setLinked(snapshot.linked);
    this.connected = snapshot.connected;
    if (snapshot.linked && this.linkFlowActive) {
      if (!this.onboarded && interfaceStyleStore.snapshot().onboardingStep === 'account') {
        try { interfaceStyleStore.advance('profile'); }
        catch (error) { /* Guide displays the durable preference recovery state. */ }
      }
      this.linkFlowActive = false;
    }
    this.phase = this.phoneMode && snapshot.phase === 'awaiting_qr' ? 'requesting_code' : snapshot.phase;
    if (snapshot.connected || snapshot.errorCode.length > 0) {
      this.localErrorCode = '';
    }
    this.setErrorCode(snapshot.errorCode.length > 0 ? snapshot.errorCode : this.localErrorCode);
    if (snapshot.linked || this.errorCode.length > 0 || !this.allowSecrets || !this.visible()) {
      this.qrCode = '';
      this.pairingCode = '';
      if (snapshot.linked || this.errorCode.length > 0) {
        this.allowSecrets = false;
        if (snapshot.linked) {
          this.phoneNumber = '';
        }
      }
      return;
    }
    this.qrCode = !this.phoneMode && snapshot.phase === 'awaiting_qr' && snapshot.qrCode.length <= 512 ? snapshot.qrCode : '';
    this.pairingCode = snapshot.phase === 'awaiting_code' ? snapshot.pairingCode : '';
    if (!this.phoneMode && snapshot.phase === 'awaiting_qr' && snapshot.qrCode.length > 512) {
      this.errorCode = 'QR_TOO_LONG';
      this.localErrorCode = 'QR_TOO_LONG';
      this.allowSecrets = false;
    }
  }

  private async prepareLocalData(): Promise<void> {
    if (!this.engineAllowed() || this.localPreparing || this.accountChanging) { return; }
    this.localPreparing = true;
    const generation = ++this.localGeneration;
    this.initializing = true;
    this.errorCode = '';
    this.localErrorCode = '';
    this.serverReason = '';
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const snapshot = await waEngineService.initialize(`${context.filesDir}/wharmony`);
      if (!this.current(generation)) {
        return;
      }
      this.applySnapshot(snapshot);
      this.initializing = false;
      this.startSnapshotTimer();
      if (snapshot.linked && !snapshot.connected) {
        this.restoreConnection();
      }
    } catch (error) {
      if (this.current(generation)) {
        this.setOperationError(error as BusinessError);
        this.initialized = false;
        this.initializing = false;
      }
    } finally {
      this.localPreparing = false;
      if (generation !== this.localGeneration && this.visible() && this.engineAllowed() && !this.initialized) {
        this.prepareLocalData();
      }
    }
  }

  private async startPairing(usePhone: boolean): Promise<void> {
    this.updateRetryCountdown();
    if (this.actionBusy || !this.visible() || !this.snapshotReady || this.retrySeconds > 0) {
      return;
    }
    if (usePhone && !/^[1-9][0-9]{6,14}$/.test(this.phoneNumber)) {
      this.errorCode = 'INVALID_PHONE_NUMBER';
      this.localErrorCode = 'INVALID_PHONE_NUMBER';
      this.serverReason = '';
      return;
    }
    const number = usePhone ? this.phoneNumber : '';
    const generation = ++this.localGeneration;
    this.actionBusy = true;
    this.errorCode = '';
    this.localErrorCode = '';
    this.serverReason = '';
    this.phoneMode = usePhone;
    this.qrCode = '';
    this.pairingCode = '';
    this.allowSecrets = true;
    this.phase = usePhone ? 'requesting_code' : 'connecting';
    try {
      const snapshot = await waEngineService.beginPairing(number);
      if (this.current(generation)) {
        this.applySnapshot(snapshot);
      }
    } catch (error) {
      if (this.current(generation)) {
        this.setOperationError(error as BusinessError);
        this.allowSecrets = false;
        this.phase = 'error';
      }
    } finally {
      if (this.current(generation)) {
        this.actionBusy = false;
      }
    }
  }

  private async cancelPairing(): Promise<void> {
    if (this.cancelBusy || !this.visible()) {
      return;
    }
    const generation = ++this.localGeneration;
    this.allowSecrets = false;
    this.qrCode = '';
    this.pairingCode = '';
    this.phoneNumber = '';
    this.errorCode = '';
    this.localErrorCode = '';
    this.serverReason = '';
    this.actionBusy = true;
    this.cancelBusy = true;
    try {
      const snapshot = await waEngineService.cancelPairing();
      if (this.current(generation)) {
        this.applySnapshot(snapshot);
      }
    } catch (error) {
      if (this.current(generation)) {
        this.setOperationError(error as BusinessError);
      }
    } finally {
      if (this.current(generation)) {
        this.actionBusy = false;
        this.cancelBusy = false;
      }
    }
  }

  private async showPhoneMode(): Promise<void> {
    const generation = this.localGeneration + 1;
    await this.cancelPairing();
    if (this.current(generation)) {
      this.phoneMode = true;
    }
  }

  private async showQrMode(): Promise<void> {
    const generation = this.localGeneration + 1;
    await this.cancelPairing();
    if (this.current(generation)) { this.phoneMode = false; }
  }

  private phoneChanged(value: string): void {
    this.phoneNumber = value;
    if (this.errorCode === 'INVALID_PHONE_NUMBER') {
      this.localErrorCode = '';
      this.errorCode = '';
    }
  }

  private async restoreConnection(): Promise<void> {
    this.updateRetryCountdown();
    if (this.actionBusy || !this.visible() || !this.snapshotReady || this.retrySeconds > 0) {
      return;
    }
    const generation = ++this.localGeneration;
    this.actionBusy = true;
    this.errorCode = '';
    this.localErrorCode = '';
    this.serverReason = '';
    this.allowSecrets = false;
    this.qrCode = '';
    this.pairingCode = '';
    this.phase = 'connecting';
    try {
      const snapshot = await waEngineService.connect();
      if (this.current(generation)) {
        this.applySnapshot(snapshot);
      }
    } catch (error) {
      if (this.current(generation)) {
        this.setOperationError(error as BusinessError);
        this.phase = 'error';
      }
    } finally {
      if (this.current(generation)) {
        this.actionBusy = false;
      }
    }
  }

  private async retry(): Promise<void> {
    this.updateRetryCountdown();
    if (this.retrySeconds > 0 || (this.initialized && !this.snapshotReady)) {
      return;
    }
    if (!this.initialized) {
      await this.prepareLocalData();
    } else if (this.linked) {
      await this.restoreConnection();
    } else if (this.phoneMode) {
      await this.startPairing(true);
    } else {
      await this.startPairing(false);
    }
  }

  private async manageAccount(action: string, id: string): Promise<void> {
    if (!this.visible() || this.accountChanging || this.actionBusy) { return; }
    this.accountChanging = true;
    this.hideSecrets();
    const generation = this.localGeneration;
    this.linked = false; this.connected = false; this.initialized = false;
    this.nativeGeneration = -1; this.phoneMode = false; this.linkFlowActive = false;
    accountHeaderStore.clear(); chatAvatarStore.clear(); mediaPlayback.stopAll();
    try {
      await callService.hangup();
      callService.setLinked(false);
      await notificationSettingsService.resetAccount();
      const result: NativeLogoutResult = await waEngineService.changeAccount(action, id);
      if (!this.current(generation)) { return; }
      this.applySnapshot(result.snapshot);
      this.linkFlowActive = action === 'add' || (action === 'switch' && !result.snapshot.linked);
      if (action === 'logout' && (!result.remoteConfirmed || !result.localCleanup)) {
        this.getUIContext().showAlertDialog({ title: $r('app.string.local_accounts_logout'),
          message: !result.localCleanup ? $r('app.string.local_accounts_cleanup_failed') : $r('app.string.local_accounts_remote_unconfirmed'),
          confirm: { value: $r('app.string.local_accounts_ok'), action: (): void => {} } });
      }
      this.startSnapshotTimer();
      if (result.snapshot.linked) { this.restoreConnection(); }
    } catch (error) {
      if (this.current(generation)) {
        this.getUIContext().showAlertDialog({ title: $r('app.string.local_accounts_title'),
          message: $r('app.string.local_accounts_change_failed'),
          confirm: { value: $r('app.string.local_accounts_ok'), action: (): void => {} } });
      }
    } finally {
      this.accountChanging = false;
      if (this.visible() && !this.initialized && this.engineAllowed()) { await this.prepareLocalData(); }
    }
  }

  private safeErrorCode(error: BusinessError): string {
    const candidate = error.message.split(':')[0];
    switch (candidate) {
      case 'ABI_MISMATCH':
      case 'INVALID_PHONE_NUMBER':
      case 'PAIRING_TIMEOUT':
      case 'CONNECTION_FAILED':
      case 'PAIRING_FAILED':
      case 'PAIRING_CODE_REQUEST_TIMEOUT':
      case 'PAIRING_CODE_REQUEST_FAILED':
      case 'PASSKEY_REQUIRED':
      case 'ENGINE_CLOSED':
      case 'ENGINE_NOT_INITIALIZED':
      case 'ACCOUNT_IN_USE':
      case 'ACCOUNT_CLOSING':
      case 'PAIRING_CODE_REFRESH_REQUIRED':
      case 'MULTIDEVICE_REQUIRED':
      case 'CONNECTION_LOST':
      case 'LOGGED_OUT':
      case 'ACCOUNT_TEMPORARILY_BANNED':
      case 'CLIENT_OUTDATED':
      case 'SESSION_REPLACED':
      case 'STREAM_ERROR':
      case 'APP_STATE_SYNC_INCOMPLETE':
      case 'CONNECTION_TIMEOUT':
      case 'VERSION_RESOLUTION_FAILED':
      case 'TRANSPORT_FAILED':
      case 'HANDSHAKE_FAILED':
      case 'CONNECTION_STOPPED':
      case 'ENGINE_START_FAILED':
      case 'ALREADY_LINKED':
      case 'STORE_DIRECTORY_FAILED':
      case 'STORE_OPEN_FAILED':
      case 'STORE_READ_FAILED':
      case 'INVALID_DATA_DIRECTORY':
      case 'SHUTDOWN_FAILED':
      case 'SHUTDOWN_FLUSH_FAILED':
      case 'APP_BACKGROUND':
        return error.message;
      default:
        return 'ENGINE_OPERATION_FAILED';
    }
  }

  private setErrorCode(value: string): void {
    const parts: string[] = value.split(':');
    this.errorCode = parts[0];
    this.serverReason = parts.length > 1 && /^[0-9]{1,6}$/.test(parts[1]) ? parts[1] : '';
    if (/^[0-9]{1,6}$/.test(value)) {
      this.errorCode = 'ENGINE_OPERATION_FAILED';
      this.serverReason = value;
    }
    if (this.errorCode === 'ENGINE_NOT_INITIALIZED') {
      this.initialized = false;
      this.linked = false;
      this.connected = false;
      this.snapshotReady = false;
      this.nativeGeneration = -1;
      this.allowSecrets = false;
      this.qrCode = '';
      this.pairingCode = '';
      this.phoneNumber = '';
      this.retryDeadline = 0;
      this.retrySeconds = 0;
      this.retryKeys = [];
      this.stopSnapshotTimer();
    }
  }

  private setOperationError(error: BusinessError): void {
    this.localErrorCode = this.safeErrorCode(error);
    this.setErrorCode(this.localErrorCode);
    this.updateRetryWindow(this.nativeGeneration, this.localErrorCode);
  }

  private updateRetryWindow(generation: number, value: string): void {
    const key = `${generation}:${value}`;
    if (this.retryKeys.indexOf(key) < 0) {
      const parts: string[] = value.split(':');
      for (let index = 1; index < parts.length; index++) {
        if (!/^retry_after=[0-9]{1,10}$/.test(parts[index])) {
          continue;
        }
        const seconds = Number(parts[index].substring('retry_after='.length));
        this.retryKeys.push(key);
        // Keep an existing foreground deadline if a newer snapshot would shorten it.
        this.retryDeadline = Math.max(this.retryDeadline, Date.now() + seconds * 1000);
        break;
      }
    }
    this.updateRetryCountdown();
  }

  private updateRetryCountdown(): void {
    this.retrySeconds = Math.max(0, Math.ceil((this.retryDeadline - Date.now()) / 1000));
  }

  private statusText(): Resource {
    if (this.initializing) {
      return $r('app.string.initializing');
    }
    if (this.linked && this.connected) {
      return $r('app.string.status_connected');
    }
    if (this.errorCode.length > 0) {
      return $r('app.string.status_error');
    }
    if (this.phase === 'connecting') {
      return $r('app.string.status_connecting');
    }
    if (this.phase === 'requesting_code') {
      return $r('app.string.status_requesting_pairing_code');
    }
    if (this.linked) {
      return $r('app.string.status_linked_offline');
    }
    if (this.phase === 'awaiting_qr') {
      return $r('app.string.status_waiting_qr');
    }
    if (this.phase === 'awaiting_code') {
      return $r('app.string.status_waiting_code');
    }
    if (this.phase === 'pairing') {
      return $r('app.string.status_pairing');
    }
    if (this.phase === 'logged_out') {
      return $r('app.string.status_logged_out');
    }
    if (this.phase === 'disconnected' || this.phase === 'closed') {
      return $r('app.string.status_disconnected');
    }
    return $r('app.string.status_ready');
  }

  private errorText(): Resource {
    switch (this.errorCode) {
      case 'INVALID_PHONE_NUMBER':
        return $r('app.string.error_phone_number');
      case 'PAIRING_TIMEOUT':
      case 'PAIRING_CODE_REFRESH_REQUIRED':
        return $r('app.string.error_pairing_timeout');
      case 'CONNECTION_FAILED':
      case 'TRANSPORT_FAILED':
      case 'CONNECTION_LOST':
      case 'STREAM_ERROR':
      case 'CONNECTION_STOPPED':
        return $r('app.string.error_connection');
      case 'CONNECTION_TIMEOUT':
        return $r('app.string.error_connection_timeout');
      case 'HANDSHAKE_FAILED':
        return $r('app.string.error_handshake');
      case 'VERSION_RESOLUTION_FAILED':
        return $r('app.string.error_version_resolution');
      case 'PAIRING_FAILED':
        if (this.serverReason === '400') { return $r('app.string.error_pairing_bad_request'); }
        if (this.serverReason === '403') { return $r('app.string.error_pairing_forbidden'); }
        if (this.serverReason === '429') { return $r('app.string.error_pairing_rate_limit'); }
        if (this.serverReason === '452') { return $r('app.string.error_pairing_feature_unavailable'); }
        return $r('app.string.error_pairing');
      case 'PAIRING_CODE_REQUEST_TIMEOUT':
        return $r('app.string.error_pairing_code_request_timeout');
      case 'PAIRING_CODE_REQUEST_FAILED':
        return $r('app.string.error_pairing_code_request_failed');
      case 'PAIRING_CRYPTO_HMAC_MISMATCH':
      case 'PAIRING_CRYPTO_SIGNATURE_MISMATCH':
      case 'PAIRING_CRYPTO_INVALID_KEY':
        return $r('app.string.error_pairing_identity');
      case 'PAIRING_CRYPTO_INTERNAL_ERROR':
        return $r('app.string.error_pairing_decode');
      case 'PASSKEY_REQUIRED':
        return $r('app.string.error_passkey');
      case 'ABI_MISMATCH':
        return $r('app.string.error_abi');
      case 'ENGINE_CLOSED':
        return $r('app.string.error_closed');
      case 'ENGINE_NOT_INITIALIZED':
        return $r('app.string.error_not_initialized');
      case 'ACCOUNT_IN_USE':
        return $r('app.string.error_account_in_use');
      case 'ACCOUNT_CLOSING':
        return $r('app.string.error_account_closing');
      case 'ACCOUNT_TEMPORARILY_BANNED':
        return $r('app.string.error_account_banned');
      case 'MULTIDEVICE_REQUIRED':
        return $r('app.string.error_multidevice');
      case 'CLIENT_OUTDATED':
        return $r('app.string.error_client_outdated');
      case 'SESSION_REPLACED':
        return $r('app.string.error_session_replaced');
      case 'APP_STATE_SYNC_INCOMPLETE':
        return $r('app.string.error_app_state_sync');
      case 'LOGGED_OUT':
        return $r('app.string.error_logged_out');
      case 'ALREADY_LINKED':
        return $r('app.string.error_already_linked');
      case 'STORE_DIRECTORY_FAILED':
      case 'STORE_OPEN_FAILED':
      case 'STORE_READ_FAILED':
      case 'INVALID_DATA_DIRECTORY':
        return $r('app.string.initialization_failed');
      case 'QR_TOO_LONG':
        return $r('app.string.error_qr_size');
      case 'APP_BACKGROUND':
        return $r('app.string.error_background');
      default:
        return $r('app.string.error_service');
    }
  }

  @Builder
  private guideDestination(name: string) {
    if (name === 'Profile') { AccountProfilePage({ connected: this.connected, preview: false }) }
  }
  build() {
    Stack() {
    Stack() { applicationPageBackground() }
      .id('wharmony_application_wallpaper').width('100%').height('100%').hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
    if (this.accountChanging) {
      Column({ space: $r('app.float.onboarding_small_gap_vp') }) {
        LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size'))
        Text($r('app.string.local_accounts_changing')).fontColor($r('app.color.text_secondary'))
      }.width('100%').height('100%').justifyContent(FlexAlign.Center)
    } else if (!this.onboarded && !this.linkFlowActive) {
      HdsNavigation(this.guidePaths) {
        FirstRunGuide({ connected: this.linked, onLink: (): void => { this.beginLinkFlow(); },
          onEditProfile: (): void => { this.guidePaths.pushPathByName('Profile', ''); },
          onComplete: (): void => { this.guideCompleted(); } })
      }.hideTitleBar(true).mode(NavigationMode.Stack).navDestination(this.guideDestination)
        .systemBarStyle(chromeSystemBarStyle(this.darkAppearance), chromeSystemBarStyle(this.darkAppearance))
        .width('100%').height('100%').backgroundColor(Color.Transparent)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
    } else if (this.onboarded && !this.linkFlowActive && this.initialized) {
      ChatShell({ connected: this.connected, linked: this.linked, engineIssue: this.linked ? this.errorCode : '',
        onAccountAction: (action: string, id: string): void => { this.manageAccount(action, id); },
        onLink: (): void => { this.beginLinkFlow(); } })
    } else {
      LinkAccountScreen({ onboarding: !this.onboarded, canGoBack: this.linkFlowActive,
        initializing: this.initializing, initialized: this.initialized, linked: this.linked, connected: this.connected,
        available: waEngineService.pairingAvailable(), actionBusy: this.actionBusy, cancelBusy: this.cancelBusy,
        phoneMode: this.phoneMode, phoneNumber: this.phoneNumber, qrCode: this.qrCode, pairingCode: this.pairingCode,
        phase: this.phase, foreground: this.foreground, retrySeconds: this.retrySeconds, snapshotReady: this.snapshotReady,
        errorCode: this.errorCode, serverReason: this.serverReason, errorLabel: this.errorText(), statusLabel: this.statusText(),
        onBack: (): void => { this.leaveLinkFlow(); }, onStartQr: (): void => { this.startPairing(false); },
        onPhone: (): void => { this.showPhoneMode(); }, onQrMode: (): void => { this.showQrMode(); },
        onSubmitPhone: (): void => { this.startPairing(true); }, onPhoneChange: (value: string): void => { this.phoneChanged(value); },
        onCancel: (): void => { this.cancelPairing(); }, onRetry: (): void => { this.retry(); } })
    }
    CallOverlay()
    }.width('100%').height('100%')
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
  }
}
