import {
  NativeAccountSnapshot,
  NativeDeviceProfile,
  NativeEngineInfo,
  NativeLogoutResult,
  listAccounts,
  addAccount,
  switchAccount,
  logoutAccount,
  beginPairing,
  cancelPairing,
  connect,
  getEngineInfo,
  getSnapshot,
  initialize,
  shutdown
} from 'wa_native';
import { deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { LocalAccountCatalog } from '../models/LocalAccountModels';

interface ForegroundObserver {
  id: number;
  callback: (foreground: boolean) => void;
}

// The native engine owns account storage. No QR or pairing code is cached here.
export class WaEngineService {
  private engineInfo: NativeEngineInfo | null = null;
  private initialization: Promise<NativeAccountSnapshot> | null = null;
  private initialized: boolean = false;
  private closing: boolean = false;
  private pendingShutdown: Promise<void> | null = null;
  private lifecycleEpoch: number = 0;
  private foreground: boolean = true;
  private backgroundCancellation: Promise<void> | null = null;
  private pendingCancellation: Promise<NativeAccountSnapshot> | null = null;
  private nextObserverId: number = 1;
  private observers: ForegroundObserver[] = [];
  private diagnosticKey: string = '';
  private changingAccount: boolean = false;

  private firstNonEmpty(values: string[]): string {
    for (let index = 0; index < values.length; index++) {
      const value = values[index].trim();
      if (value.length > 0) {
        return value;
      }
    }
    return '';
  }

  private currentDeviceProfile(): NativeDeviceProfile {
    const manufacturer = this.firstNonEmpty([deviceInfo.manufacture, deviceInfo.brand]);
    const model = this.firstNonEmpty([
      deviceInfo.productModel,
      deviceInfo.productModelAlias,
      deviceInfo.marketName,
      deviceInfo.softwareModel
    ]);
    const fullOsName = deviceInfo.osFullName.trim();
    const osNameSeparator = fullOsName.indexOf('-');
    const osNameFromFull = osNameSeparator > 0 ? fullOsName.substring(0, osNameSeparator) : fullOsName;
    const osName = this.firstNonEmpty([deviceInfo.distributionOSName, osNameFromFull]);
    const osVersion = this.firstNonEmpty([
      deviceInfo.distributionOSVersion,
      `${deviceInfo.majorVersion}.${deviceInfo.seniorVersion}.${deviceInfo.featureVersion}`,
      fullOsName
    ]);
    if (manufacturer.length === 0 || model.length === 0 || osName.length === 0 || osVersion.length === 0) {
      throw new Error('DEVICE_PROFILE_UNAVAILABLE');
    }
    return {
      manufacturer: manufacturer,
      model: model,
      osName: osName,
      osVersion: osVersion
    };
  }

  private recordSnapshot(snapshot: NativeAccountSnapshot): NativeAccountSnapshot {
    const phase = /^[a-z_]{1,32}$/.test(snapshot.phase) ? snapshot.phase : 'unclassified';
    const error = /^[A-Z_]{1,48}(:[0-9]{1,6})?(:retry_after=[0-9]{1,10})?$/.test(snapshot.errorCode) ?
      snapshot.errorCode : (snapshot.errorCode.length === 0 ? 'NONE' : 'UNCLASSIFIED');
    const key = `${snapshot.generation}:${phase}:${error}:${snapshot.linked}:${snapshot.connected}:` +
      `${snapshot.qrCode.length > 0}:${snapshot.pairingCode.length > 0}`;
    if (key !== this.diagnosticKey) {
      this.diagnosticKey = key;
      // Bounded engine enums, numeric reasons and presence flags only. Never log
      // the native DTO, native exception, phone number, QR or pairing code.
      hilog.info(0x0000, 'WharmonyAuth', 'Auth generation:phase:error:linked:connected:hasQR:hasCode %{public}s', key);
    }
    return snapshot;
  }

  async initialize(dataDir: string): Promise<NativeAccountSnapshot> {
    while (this.pendingShutdown !== null) {
      try {
        await this.pendingShutdown;
      } catch (error) {
        // Opening again uses the native result; do not retain a stale snapshot.
      }
    }
    if (this.closing) {
      throw new Error('ACCOUNT_CLOSING');
    }
    if (this.initialized) {
      return this.getSnapshot();
    }
    if (this.initialization !== null) {
      return this.initialization;
    }
    this.engineInfo = getEngineInfo();
    if (this.engineInfo.bridgeAbiVersion !== 7) {
      throw new Error('ABI_MISMATCH');
    }
    const epoch = this.lifecycleEpoch;
    this.initialization = initialize(dataDir, this.currentDeviceProfile());
    try {
      const snapshot = await this.initialization;
      if (epoch !== this.lifecycleEpoch) {
        throw new Error('ENGINE_NOT_INITIALIZED');
      }
      this.initialized = snapshot.initialized;
      return this.recordSnapshot(snapshot);
    } finally {
      if (epoch === this.lifecycleEpoch) {
        this.initialization = null;
      }
    }
  }

  pairingAvailable(): boolean {
    return this.engineInfo !== null && this.engineInfo.pairingAvailable;
  }

  isForeground(): boolean {
    return this.foreground;
  }

  observeForeground(callback: (foreground: boolean) => void): number {
    const id = this.nextObserverId++;
    this.observers.push({ id: id, callback: callback });
    return id;
  }

  removeForegroundObserver(id: number): void {
    this.observers = this.observers.filter((observer: ForegroundObserver): boolean => observer.id !== id);
  }

  enterForeground(): void {
    this.foreground = true;
    this.notifyForeground();
  }

  async enterBackground(): Promise<void> {
    this.foreground = false;
    // Clear page secrets synchronously before awaiting native cancellation.
    this.notifyForeground();
    if (this.initialized) {
      const task = this.cancelBackgroundPairing();
      this.backgroundCancellation = task;
      try {
        await task;
      } finally {
        if (this.backgroundCancellation === task) {
          this.backgroundCancellation = null;
        }
      }
    }
  }

  private async cancelBackgroundPairing(): Promise<void> {
    await this.cancelPairing();
  }

  private async awaitBackgroundCancellation(): Promise<void> {
    if (this.backgroundCancellation !== null) {
      try {
        await this.backgroundCancellation;
      } catch (error) {
        // A subsequent explicit user operation surfaces its own native result.
      }
    }
    if (this.pendingCancellation !== null) {
      try {
        await this.pendingCancellation;
      } catch (error) {
        // Cancellation is surfaced by its caller; never log a native message.
      }
    }
  }

  private notifyForeground(): void {
    for (let index = 0; index < this.observers.length; index++) {
      this.observers[index].callback(this.foreground);
    }
  }

  async getSnapshot(): Promise<NativeAccountSnapshot> {
    const epoch = this.lifecycleEpoch;
    try {
      const snapshot = await getSnapshot();
      if (epoch !== this.lifecycleEpoch || this.changingAccount) { throw new Error('ACCOUNT_SESSION_CHANGED'); }
      return this.recordSnapshot(snapshot);
    } catch (error) {
      this.invalidateMissingEngine(error as Error, epoch);
      throw error as Error;
    }
  }

  async accounts(): Promise<LocalAccountCatalog> {
    const epoch = this.lifecycleEpoch;
    const result = JSON.parse(await listAccounts()) as LocalAccountCatalog;
    if (epoch !== this.lifecycleEpoch || this.changingAccount) { throw new Error('ACCOUNT_SESSION_CHANGED'); }
    return result;
  }

  async changeAccount(action: string, id: string): Promise<NativeLogoutResult> {
    await this.awaitBackgroundCancellation();
    if (!this.foreground) { throw new Error('APP_BACKGROUND'); }
    if (this.changingAccount || this.closing || this.pendingShutdown !== null) { throw new Error('ACCOUNT_CLOSING'); }
    if (action !== 'add' && action !== 'switch' && action !== 'logout') { throw new Error('INVALID_ACCOUNT_ACTION'); }
    this.changingAccount = true;
    const epoch = ++this.lifecycleEpoch;
    this.initialized = false;
    this.initialization = null;
    this.diagnosticKey = '';
    try {
      let result: NativeLogoutResult;
      if (action === 'logout') { result = await logoutAccount(); }
      else {
        const snapshot = action === 'add' ? await addAccount() : await switchAccount(id);
        result = { snapshot: snapshot, remoteConfirmed: true, localCleanup: true };
      }
      if (epoch !== this.lifecycleEpoch) { throw new Error('ACCOUNT_SESSION_CHANGED'); }
      this.initialized = result.snapshot.initialized;
      this.recordSnapshot(result.snapshot);
      return result;
    } finally { this.changingAccount = false; }
  }

  async connect(): Promise<NativeAccountSnapshot> {
    await this.awaitBackgroundCancellation();
    if (!this.foreground) {
      throw new Error('APP_BACKGROUND');
    }
    const epoch = this.lifecycleEpoch;
    try {
      const snapshot = await connect();
      if (epoch !== this.lifecycleEpoch || this.changingAccount) { throw new Error('ACCOUNT_SESSION_CHANGED'); }
      return this.recordSnapshot(snapshot);
    } catch (error) {
      this.invalidateMissingEngine(error as Error, epoch);
      throw error as Error;
    }
  }

  async beginPairing(phoneNumber: string): Promise<NativeAccountSnapshot> {
    await this.awaitBackgroundCancellation();
    if (!this.foreground) {
      throw new Error('APP_BACKGROUND');
    }
    const epoch = this.lifecycleEpoch;
    try {
      const snapshot = await beginPairing(phoneNumber);
      if (epoch !== this.lifecycleEpoch || this.changingAccount) { throw new Error('ACCOUNT_SESSION_CHANGED'); }
      return this.recordSnapshot(snapshot);
    } catch (error) {
      this.invalidateMissingEngine(error as Error, epoch);
      throw error as Error;
    }
  }

  async cancelPairing(): Promise<NativeAccountSnapshot> {
    if (this.pendingCancellation !== null) {
      return this.pendingCancellation;
    }
    const epoch = this.lifecycleEpoch;
    const task = cancelPairing();
    this.pendingCancellation = task;
    try {
      const snapshot = await task;
      if (epoch !== this.lifecycleEpoch || this.changingAccount) { throw new Error('ACCOUNT_SESSION_CHANGED'); }
      return this.recordSnapshot(snapshot);
    } catch (error) {
      this.invalidateMissingEngine(error as Error, epoch);
      throw error as Error;
    } finally {
      if (this.pendingCancellation === task) {
        this.pendingCancellation = null;
      }
    }
  }

  async shutdown(): Promise<void> {
    if (this.pendingShutdown !== null) {
      return this.pendingShutdown;
    }
    this.lifecycleEpoch++;
    this.closing = true;
    this.foreground = false;
    this.notifyForeground();
    this.initialized = false;
    this.initialization = null;
    this.engineInfo = null;
    const task = shutdown();
    this.pendingShutdown = task;
    try {
      await task;
    } finally {
      if (this.pendingShutdown === task) {
        this.pendingShutdown = null;
        this.closing = false;
      }
    }
  }

  private invalidateMissingEngine(error: Error, epoch: number): void {
    if (epoch !== this.lifecycleEpoch || error.message.split(':')[0] !== 'ENGINE_NOT_INITIALIZED') {
      return;
    }
    this.lifecycleEpoch++;
    this.initialized = false;
    this.initialization = null;
    this.engineInfo = null;
  }
}

export const waEngineService: WaEngineService = new WaEngineService();
