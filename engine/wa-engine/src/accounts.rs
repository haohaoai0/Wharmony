//! Local account selection metadata. Credentials and messages stay in each Engine store.
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};

#[derive(Clone, Serialize, Deserialize)]
pub struct LocalAccount {
    pub id: String,
    pub phone: String,
    pub linked: bool,
}

#[derive(Clone, Serialize, Deserialize)]
pub struct AccountCatalog {
    #[serde(skip)]
    root: PathBuf,
    version: u32,
    sequence: u64,
    #[serde(rename = "activeId")]
    pub active_id: String,
    pub accounts: Vec<LocalAccount>,
    #[serde(default)]
    retired: Vec<String>,
}

fn valid_id(id: &str) -> bool {
    id == "legacy" || (id.len() == 32 && id.bytes().all(|b| b.is_ascii_hexdigit()))
}

impl AccountCatalog {
    pub fn open(root: &str) -> Result<Self, String> {
        let root = PathBuf::from(root);
        if !root.is_absolute() { return Err("INVALID_DATA_DIRECTORY".into()); }
        std::fs::create_dir_all(&root).map_err(|_| "ACCOUNT_CATALOG_READ_FAILED")?;
        let root = std::fs::canonicalize(root).map_err(|_| "ACCOUNT_CATALOG_READ_FAILED")?;
        let mut candidates = Vec::new();
        let mut found = false;
        for slot in 0..2 {
            match std::fs::read(root.join(format!("accounts.{slot}.json"))) {
                Ok(bytes) => {
                    found = true;
                    if bytes.len() > 65536 { continue; }
                    if let Ok(mut catalog) = serde_json::from_slice::<Self>(&bytes) {
                        catalog.root = root.clone();
                        if catalog.valid() { candidates.push(catalog); }
                    }
                }
                Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
                Err(_) => return Err("ACCOUNT_CATALOG_READ_FAILED".into()),
            }
        }
        if let Some(catalog) = candidates.into_iter().max_by_key(|row| row.sequence) {
            return Ok(catalog);
        }
        if found { return Err("ACCOUNT_CATALOG_READ_FAILED".into()); }
        // Adopt the existing database in place; never move or replace an old account.
        let mut catalog = Self { root, version: 1, sequence: 0, active_id: "legacy".into(),
            accounts: vec![LocalAccount { id: "legacy".into(), phone: String::new(), linked: false }], retired: Vec::new() };
        catalog.save()?;
        Ok(catalog)
    }

    fn valid(&self) -> bool {
        self.version == 1 && !self.accounts.is_empty() && self.accounts.len() <= 16
            && self.accounts.iter().all(|row| valid_id(&row.id)
                && row.phone.len() <= 15 && row.phone.bytes().all(|b| b.is_ascii_digit()))
            && self.accounts.iter().enumerate().all(|(i, row)| !self.accounts[..i].iter().any(|old| old.id == row.id))
            && self.accounts.iter().any(|row| row.id == self.active_id)
            && self.retired.len() <= 64 && self.retired.iter().all(|id| valid_id(id)
                && !self.accounts.iter().any(|row| &row.id == id))
    }

    pub fn opened_at(&self, root: &str) -> bool {
        std::fs::canonicalize(root).is_ok_and(|path| path == self.root)
    }

    pub fn directory(&self) -> String {
        self.directory_for(&self.active_id).to_string_lossy().into_owned()
    }

    fn directory_for(&self, id: &str) -> PathBuf {
        if id == "legacy" { self.root.clone() } else { self.root.join("accounts").join(id) }
    }

    pub fn update_active(&mut self, linked: bool, phone: String) -> Result<(), String> {
        let row = self.accounts.iter_mut().find(|row| row.id == self.active_id)
            .ok_or("INVALID_ACCOUNT_ID")?;
        let phone = if phone.is_empty() { row.phone.clone() } else { phone };
        if row.linked != linked || row.phone != phone {
            row.linked = linked; row.phone = phone; self.save()?;
        }
        Ok(())
    }

    pub fn select(&self, id: &str) -> Result<Self, String> {
        if !valid_id(id) || !self.accounts.iter().any(|row| row.id == id) {
            return Err("INVALID_ACCOUNT_ID".into());
        }
        let mut next = self.clone(); next.active_id = id.into(); Ok(next)
    }

    pub fn add(&self) -> Result<Self, String> {
        // Reuse an unfinished link rather than accumulating empty accounts.
        if self.accounts.iter().any(|row| row.id == self.active_id && !row.linked && row.phone.is_empty()) {
            return Ok(self.clone());
        }
        if self.accounts.len() >= 16 { return Err("ACCOUNT_LIMIT_REACHED".into()); }
        let mut next = self.clone(); next.push_empty(); Ok(next)
    }

    fn push_empty(&mut self) {
        loop {
            let id = format!("{:032x}", rand::random::<u128>());
            if self.accounts.iter().any(|row| row.id == id) { continue; }
            self.accounts.push(LocalAccount { id: id.clone(), phone: String::new(), linked: false });
            self.active_id = id; return;
        }
    }

    pub fn without_active(&self) -> Self {
        let mut next = self.clone(); next.accounts.retain(|row| row.id != self.active_id);
        next.retired.push(self.active_id.clone());
        if let Some(first) = next.accounts.first() { next.active_id = first.id.clone(); }
        else { next.push_empty(); }
        next
    }

    pub fn json(&self) -> Result<String, String> {
        #[derive(Serialize)]
        #[serde(rename_all = "camelCase")]
        struct AccountList<'a> { active_id: &'a str, accounts: &'a [LocalAccount], cleanup_pending: bool }
        serde_json::to_string(&AccountList { active_id: &self.active_id, accounts: &self.accounts,
            cleanup_pending: !self.retired.is_empty() }).map_err(|_| "ACCOUNT_CATALOG_READ_FAILED".into())
    }

    pub async fn cleanup_retired(&mut self) -> bool {
        let mut pending = Vec::new();
        for id in &self.retired {
            if self.erase(id).await.is_err() { pending.push(id.clone()); }
        }
        if pending.len() != self.retired.len() {
            self.retired = pending;
            if self.save().is_err() { return false; }
        }
        self.retired.is_empty()
    }

    pub fn save(&mut self) -> Result<(), String> {
        if !self.valid() { return Err("INVALID_ACCOUNT_CATALOG".into()); }
        let sequence = self.sequence.checked_add(1).ok_or("ACCOUNT_CATALOG_WRITE_FAILED")?;
        let mut next = self.clone(); next.sequence = sequence;
        let bytes = serde_json::to_vec(&next).map_err(|_| "ACCOUNT_CATALOG_WRITE_FAILED")?;
        // Keep the previous valid slot through crashes and Windows rename rules.
        let target = self.root.join(format!("accounts.{}.json", sequence % 2));
        let temporary = self.root.join("accounts.next.json");
        let mut file = std::fs::File::create(&temporary).map_err(|_| "ACCOUNT_CATALOG_WRITE_FAILED")?;
        use std::io::Write;
        file.write_all(&bytes).and_then(|_| file.sync_all()).map_err(|_| "ACCOUNT_CATALOG_WRITE_FAILED")?;
        drop(file);
        if target.exists() { std::fs::remove_file(&target).map_err(|_| "ACCOUNT_CATALOG_WRITE_FAILED")?; }
        std::fs::rename(&temporary, &target).map_err(|_| "ACCOUNT_CATALOG_WRITE_FAILED")?;
        self.sequence = sequence; Ok(())
    }

    /// Call only after Engine shutdown, drop and its account lease release.
    pub async fn erase(&self, id: &str) -> Result<(), String> {
        if !valid_id(id) { return Err("INVALID_ACCOUNT_ID".into()); }
        let target = self.directory_for(id);
        if id != "legacy" {
            if target.parent() != Some(self.root.join("accounts").as_path()) { return Err("INVALID_ACCOUNT_ID".into()); }
            if let Ok(resolved) = std::fs::canonicalize(&target) {
                if !resolved.starts_with(&self.root) || resolved == self.root { return Err("INVALID_ACCOUNT_ID".into()); }
            }
            return remove_directory(&target).await;
        }
        // The legacy root also contains the catalog and newer account directories.
        for name in ["protocol.db", "protocol.db-wal", "protocol.db-shm", "app.db", "app.db-wal", "app.db-shm"] {
            match tokio::fs::remove_file(target.join(name)).await {
                Ok(()) => {}
                Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
                Err(_) => return Err("ACCOUNT_LOCAL_CLEANUP_FAILED".into()),
            }
        }
        Ok(())
    }
}

async fn remove_directory(path: &Path) -> Result<(), String> {
    match tokio::fs::remove_dir_all(path).await {
        Ok(()) => Ok(()),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(_) => Err("ACCOUNT_LOCAL_CLEANUP_FAILED".into()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn catalog_adopts_legacy_isolates_new_accounts_and_restores_selection() {
        let root = std::env::temp_dir().join(format!("wharmony-accounts-{:032x}", rand::random::<u128>()));
        std::fs::create_dir_all(&root).unwrap();
        std::fs::write(root.join("protocol.db"), b"existing-account").unwrap();
        let path = root.to_string_lossy().into_owned();
        let mut catalog = AccountCatalog::open(&path).unwrap();
        assert_eq!(catalog.directory(), std::fs::canonicalize(&root).unwrap().to_string_lossy());
        assert_eq!(catalog.add().unwrap().accounts.len(), 1);
        catalog.update_active(true, "15551234567".into()).unwrap();
        let mut second = catalog.add().unwrap(); second.save().unwrap();
        assert_ne!(second.active_id, "legacy"); assert_ne!(second.directory(), catalog.directory());
        assert_eq!(AccountCatalog::open(&path).unwrap().active_id, second.active_id);
        assert_eq!(std::fs::read(root.join("protocol.db")).unwrap(), b"existing-account");
        assert!(second.select("../legacy").is_err());
        assert!(second.select("00000000000000000000000000000000").is_err());
        let mut removed = second.without_active(); removed.save().unwrap();
        assert_eq!(AccountCatalog::open(&path).unwrap().active_id, "legacy");
        std::fs::remove_dir_all(root).unwrap();
    }
    #[test]
    fn logout_last_account_never_reopens_its_old_credentials() {
        let root = std::env::temp_dir().join(format!("wharmony-logout-{:032x}", rand::random::<u128>()));
        let path = root.to_string_lossy().into_owned();
        let catalog = AccountCatalog::open(&path).unwrap();
        let mut next = catalog.without_active(); next.save().unwrap();
        assert_ne!(next.active_id, "legacy"); assert_eq!(next.accounts.len(), 1);
        let reopened = AccountCatalog::open(&path).unwrap();
        assert_eq!(reopened.active_id, next.active_id);
        assert!(reopened.select("legacy").is_err());
        std::fs::remove_dir_all(root).unwrap();
    }
    #[test]
    fn interrupted_catalog_write_keeps_previous_valid_selection() {
        let root = std::env::temp_dir().join(format!("wharmony-catalog-crash-{:032x}", rand::random::<u128>()));
        let path = root.to_string_lossy().into_owned();
        let mut catalog = AccountCatalog::open(&path).unwrap();
        catalog.update_active(true, "15551234567".into()).unwrap();
        let mut next = catalog.add().unwrap(); next.save().unwrap();
        let latest = root.join(format!("accounts.{}.json", next.sequence % 2));
        std::fs::write(latest, b"{interrupted").unwrap();
        let restored = AccountCatalog::open(&path).unwrap();
        assert_eq!(restored.active_id, "legacy");
        assert_eq!(restored.accounts[0].phone, "15551234567");
        std::fs::write(root.join("accounts.0.json"), b"broken").unwrap();
        std::fs::write(root.join("accounts.1.json"), b"broken").unwrap();
        assert_eq!(AccountCatalog::open(&path).err().as_deref(), Some("ACCOUNT_CATALOG_READ_FAILED"));
        std::fs::remove_dir_all(root).unwrap();
    }
    #[test]
    fn logout_erases_only_the_selected_account_and_retains_other_databases() {
        tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap().block_on(async {
            let root = std::env::temp_dir().join(format!("wharmony-account-erase-{:032x}", rand::random::<u128>()));
            let path = root.to_string_lossy().into_owned();
            let mut first = AccountCatalog::open(&path).unwrap();
            std::fs::write(root.join("protocol.db"), b"legacy-secret").unwrap();
            std::fs::write(root.join("app.db"), b"legacy-chats").unwrap();
            first.update_active(true, "15551234567".into()).unwrap();
            let mut second = first.add().unwrap(); second.save().unwrap();
            std::fs::create_dir_all(second.directory()).unwrap();
            std::fs::write(Path::new(&second.directory()).join("protocol.db"), b"second-secret").unwrap();
            std::fs::write(Path::new(&second.directory()).join("app.db"), b"second-chats").unwrap();
            let mut retired_first = second.select("legacy").unwrap().without_active();
            retired_first.save().unwrap(); retired_first.save().unwrap();
            assert!(retired_first.cleanup_retired().await);
            assert!(!root.join("protocol.db").exists()); assert!(!root.join("app.db").exists());
            assert_eq!(std::fs::read(Path::new(&second.directory()).join("protocol.db")).unwrap(), b"second-secret");
            assert_eq!(std::fs::read(Path::new(&second.directory()).join("app.db")).unwrap(), b"second-chats");
            assert_eq!(AccountCatalog::open(&path).unwrap().active_id, second.active_id);
            let mut retired_second = retired_first.without_active(); retired_second.save().unwrap(); retired_second.save().unwrap();
            assert!(retired_second.cleanup_retired().await);
            assert!(!Path::new(&second.directory()).exists());
            std::fs::remove_dir_all(root).unwrap();
        });
    }
}
