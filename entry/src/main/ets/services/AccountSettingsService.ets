import {
  getStatusAudience, setStatusAudience, getOwnPhoto, setProfilePhoto, removeProfilePhoto, getOwnProfile, setProfileName, syncProfileName, setProfileAbout, getPrivacySettings, setPrivacySetting,
  getBlockedContacts, setContactBlocked, getLinkedDevices
} from 'wa_native';
import { OwnPhoto } from './ProfilePhotoService';
import { BlockedContact, OwnProfile, PrivacyRow, ProfileNameResult, StatusAudience } from '../models/AccountSettingsModels';

// Named presentation DTOs from the real pinned Rust client. No defaults masquerade as server reads.
export class AccountSettingsService {
  private profileMutationRevision: number = 0;
  profileMutationVersion(): number { return this.profileMutationRevision; }
  private profileChanged(): void { this.profileMutationRevision++; }
  async audience(refresh: boolean): Promise<StatusAudience> { return JSON.parse(await getStatusAudience(refresh)) as StatusAudience; }
  async saveAudience(token: string, mode: string, users: string[]): Promise<StatusAudience> {
    return JSON.parse(await setStatusAudience(token, mode, JSON.stringify(users))) as StatusAudience;
  }
  async photo(): Promise<OwnPhoto> { return JSON.parse(await getOwnPhoto()) as OwnPhoto; }
  async setPhoto(value: ArrayBuffer): Promise<OwnPhoto> {
    const photo = JSON.parse(await setProfilePhoto(value)) as OwnPhoto;
    this.profileChanged();
    return photo;
  }
  async removePhoto(): Promise<OwnPhoto> {
    const photo = JSON.parse(await removeProfilePhoto()) as OwnPhoto;
    this.profileChanged();
    return photo;
  }
  async profile(): Promise<OwnProfile> { return JSON.parse(await getOwnProfile()) as OwnProfile; }
  async name(value: string): Promise<ProfileNameResult> {
    const result = JSON.parse(await setProfileName(value)) as ProfileNameResult;
    this.profileChanged();
    return result;
  }
  async syncName(value: string): Promise<void> {
    await syncProfileName(value);
    this.profileChanged();
  }
  async about(value: string): Promise<OwnProfile> {
    const profile = JSON.parse(await setProfileAbout(value)) as OwnProfile;
    this.profileChanged();
    return profile;
  }
  async privacy(): Promise<PrivacyRow[]> { return JSON.parse(await getPrivacySettings()) as PrivacyRow[]; }
  async savePrivacy(category: string, value: string): Promise<PrivacyRow[]> {
    return JSON.parse(await setPrivacySetting(category, value)) as PrivacyRow[];
  }
  async blocked(): Promise<BlockedContact[]> { return JSON.parse(await getBlockedContacts()) as BlockedContact[]; }
  async block(address: string, blocked: boolean): Promise<BlockedContact[]> {
    return JSON.parse(await setContactBlocked(address, blocked)) as BlockedContact[];
  }
  async devices(): Promise<string[]> { return JSON.parse(await getLinkedDevices()) as string[]; }
}

export const accountSettingsService: AccountSettingsService = new AccountSettingsService();

export function settingsFailure(error: Error): Resource {
  const message = error.message;
  if (message.indexOf('SETTINGS_OPERATION_PENDING') >= 0) { return $r('app.string.settings_operation_pending'); }
  if (message.indexOf('STATUS_AUDIENCE_CHANGED') >= 0) { return $r('app.string.status_audience_changed'); }
  if (message.indexOf('SETTINGS_SAVED_REFRESH_FAILED') >= 0 || message.indexOf('SETTINGS_SAVE_NOT_CONFIRMED') >= 0) {
    return $r('app.string.settings_save_unconfirmed');
  }
  if (message.indexOf('ACCOUNT_NOT_LINKED') >= 0 || message.indexOf('ENGINE_NOT_INITIALIZED') >= 0) {
    return $r('app.string.settings_account_required');
  }
  if (message.indexOf('ACCOUNT_OFFLINE') >= 0 || message.indexOf('SETTINGS_SESSION_CHANGED') >= 0) {
    return $r('app.string.settings_account_offline');
  }
  return $r('app.string.settings_request_failed');
}
