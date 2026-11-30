export interface LocalAccount {
  id: string;
  phone: string;
  linked: boolean;
}

export interface LocalAccountCatalog {
  activeId: string;
  accounts: LocalAccount[];
  cleanupPending: boolean;
}
