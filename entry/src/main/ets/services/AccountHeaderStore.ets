import { OwnProfile } from '../models/AccountSettingsModels';
import { accountSettingsService } from './AccountSettingsService';
import { OwnPhoto } from './ProfilePhotoService';

export class AccountHeaderData {
  profile: OwnProfile;
  photo: OwnPhoto;
  revision: number;

  constructor(profile: OwnProfile, photo: OwnPhoto, revision: number) {
    this.profile = profile;
    this.photo = photo;
    this.revision = revision;
  }
}

class AccountHeaderStore {
  private cached: AccountHeaderData | null = null;
  private loading: Promise<AccountHeaderData> | null = null;
  private epoch: number = 0;

  async load(): Promise<AccountHeaderData> {
    const revision = accountSettingsService.profileMutationVersion();
    const cached = this.cached;
    if (cached !== null && cached.revision === revision) { return cached; }
    const active = this.loading;
    if (active !== null) { return active; }
    const task = this.read(revision, this.epoch);
    this.loading = task;
    try {
      return await task;
    } finally {
      if (this.loading === task) { this.loading = null; }
    }
  }

  clear(): void {
    this.epoch++;
    this.cached = null;
    this.loading = null;
  }

  private async read(revision: number, epoch: number): Promise<AccountHeaderData> {
    const profile = await accountSettingsService.profile();
    let photo: OwnPhoto = { state: 'error', id: '', url: '' };
    try { photo = await accountSettingsService.photo(); }
    catch (error) { /* Profile text remains useful when photo access fails. */ }
    const next = new AccountHeaderData(profile, photo, revision);
    if (epoch !== this.epoch) { throw new Error('ACCOUNT_SESSION_CHANGED'); }
    if (accountSettingsService.profileMutationVersion() === revision) { this.cached = next; }
    return next;
  }
}

export const accountHeaderStore: AccountHeaderStore = new AccountHeaderStore();
