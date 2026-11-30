export interface OwnProfile {
  phone: string;
  name: string;
  about: string | null;
  username: string | null;
  nameSyncPending: boolean;
}

export interface ProfileNameResult {
  name: string;
  syncPending: boolean;
}

export interface PrivacyRow {
  category: string;
  value: string;
}

export interface BlockedContact {
  address: string;
}

export interface PrivacyChoice {
  id: string;
  label: Resource;
}

export interface PrivacyCategoryRow {
  id: string;
  label: Resource;
}

export interface StatusAudienceList { id: string; name: string; selected: boolean; users: string[]; }
export interface StatusAudience {
  observed: boolean;
  mode: number;
  users: string[];
  lists: StatusAudienceList[];
  editable: boolean;
  token: string;
}
