//! Authoritative local account and transport owner. HarmonyOS bindings live in wa-native.
//! Do not install unfiltered log/tracing providers: the pinned upstream logs pairing secrets.

mod chat;
mod chat_identity;
mod chat_store;
mod chat_content;
mod settings;
mod local_settings;
mod conversation_tools;
mod message_actions;
mod accounts;
mod home_feed;
mod calls;
pub use accounts::AccountCatalog;

use std::path::PathBuf;
use std::sync::{Arc, Mutex, MutexGuard, OnceLock};
use std::time::{Duration, Instant};
use tokio::runtime::Handle;
use tokio::sync::{Mutex as AsyncMutex, OwnedSemaphorePermit, Semaphore};
use tokio::task::JoinHandle;
use whatsapp_rust::bot::{Bot, BotRunOutcome, EventDelivery};
use whatsapp_rust::pair_code::{PairCodeOptions, PairError};
use whatsapp_rust::request::IqError;
use whatsapp_rust::store::{DeviceStore, SqliteStore};
use whatsapp_rust::types::events::{Event, EventKind};
use whatsapp_rust::wacore::store::DevicePropsOverride;
use whatsapp_rust::wacore::store::traits::ProtocolStore;
use whatsapp_rust::{
    Client, ClientProfile, ConflictKind, ConnectError, DrainOutcome, ErrorChainExt, Jid,
    ProtocolTerminalReason, RunCompletionReason, StoreRelease,
};

pub const PROTOCOL_REVISION: &str = "edaa64b68d0de24bdb6848b98a824a32e276c55c";
pub const BRIDGE_ABI_VERSION: u32 = 7;
const STOP_TIMEOUT: Duration = Duration::from_secs(40);
const PAIR_CODE_RETRY_DELAY_SECS: u64 = 60;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DeviceProfile {
    pub manufacturer: String,
    pub model: String,
    pub os_name: String,
    pub os_version: String,
}

impl DeviceProfile {
    pub fn new(
        manufacturer: String,
        model: String,
        os_name: String,
        os_version: String,
    ) -> Result<Self, String> {
        let manufacturer = manufacturer.trim();
        let model = model.trim();
        let os_name = os_name.trim();
        let os_version = os_version.trim();
        if [manufacturer, model, os_name, os_version]
            .iter()
            .any(|value| value.is_empty() || value.len() > 96)
        {
            return Err("INVALID_DEVICE_PROFILE".into());
        }
        Ok(Self {
            manufacturer: manufacturer.to_owned(),
            model: model.to_owned(),
            os_name: os_name.to_owned(),
            os_version: os_version.to_owned(),
        })
    }

    fn os_label(&self) -> String {
        format!("{} {}", self.os_name, self.os_version)
    }

    fn client_profile(&self) -> ClientProfile {
        let mut profile = ClientProfile::web();
        profile.device = self.model.clone();
        profile.os_version = self.os_label();
        profile.manufacturer = self.manufacturer.clone();
        profile
    }
}

/// No Debug implementation: QR/code fields must only be rendered inside the account UI.
#[derive(Clone)]
pub struct AccountSnapshot {
    pub initialized: bool,
    pub linked: bool,
    /// Authenticated session readiness, never just a pre-login Noise socket.
    pub connected: bool,
    pub phase: String,
    pub data_dir: String,
    pub qr_code: String,
    pub pairing_code: String,
    pub error_code: String,
    pub generation: u32,
}

struct AccountLease {
    _permit: OwnedSemaphorePermit,
}

/// A lost executor is not evidence of backend release. Keep the account excluded in that case.
struct LeaseFence(Option<Arc<AccountLease>>);
impl Drop for LeaseFence {
    fn drop(&mut self) {
        if let Some(lease) = self.0.take() {
            std::mem::forget(lease);
        }
    }
}

fn account_semaphore() -> Arc<Semaphore> {
    static OWNER: OnceLock<Arc<Semaphore>> = OnceLock::new();
    OWNER.get_or_init(|| Arc::new(Semaphore::new(1))).clone()
}

struct RuntimeSession {
    client: Arc<Client>,
    driver: JoinHandle<()>,
    pair_request: Option<JoinHandle<()>>,
}

impl Drop for RuntimeSession {
    fn drop(&mut self) {
        self.client.signal_shutdown_sync();
        if let Some(request) = &self.pair_request {
            request.abort();
        }
        self.driver.abort();
    }
}

struct State {
    snapshot: AccountSnapshot,
    closed: bool,
    runtime: Option<RuntimeSession>,
    stop_task: Option<JoinHandle<Result<(), String>>>,
    release_pending: Option<StoreRelease>,
    qr_expires: Option<Instant>,
    code_expires: Option<Instant>,
    phone_pairing: bool,
    building: bool,
    retry_until: Option<Instant>,
    retry_status: Option<i32>,
    revoked: bool,
}

impl State {
    fn clear_codes(&mut self) {
        self.snapshot.qr_code.clear();
        self.snapshot.pairing_code.clear();
        self.qr_expires = None;
        self.code_expires = None;
    }
    fn accepts(&self, generation: u32) -> bool {
        !self.closed && self.snapshot.generation == generation
    }
    fn invalidate(&mut self) {
        self.snapshot.generation = self.snapshot.generation.wrapping_add(1);
        self.snapshot.connected = false;
        self.clear_codes();
    }
    fn fail(&mut self, code: String) {
        self.clear_codes();
        self.snapshot.connected = false;
        self.snapshot.phase = "error".into();
        self.snapshot.error_code = code;
    }
    fn has_linked_identity(&mut self) -> bool {
        if let Some(runtime) = &self.runtime {
            if runtime.client.pn().is_some()
                && runtime
                    .client
                    .persistence_manager()
                    .get_device_snapshot()
                    .account
                    .is_some()
                && !self.revoked
            {
                self.snapshot.linked = true;
                self.clear_codes();
            }
        }
        self.snapshot.linked
    }
    fn retry_error(&mut self) -> Option<String> {
        let remaining = self.retry_until?.checked_duration_since(Instant::now());
        match remaining {
            Some(remaining) if !remaining.is_zero() => {
                let seconds = remaining.as_secs() + u64::from(remaining.subsec_nanos() > 0);
                Some(pairing_error(self.retry_status, Some(seconds)))
            }
            _ => {
                self.retry_until = None;
                self.retry_status = None;
                None
            }
        }
    }
    fn fail_pairing(&mut self, status: Option<i32>, backoff: Option<u64>) {
        // The pinned protocol also uses 400 for per-number throttling, often
        // without a backoff hint. Require a deliberate, delayed retry.
        let backoff = backoff.or_else(|| {
            matches!(status, Some(400 | 429)).then_some(PAIR_CODE_RETRY_DELAY_SECS)
        });
        if let Some(seconds) = backoff {
            if let Some(deadline) = Instant::now().checked_add(Duration::from_secs(seconds)) {
                self.retry_until = Some(self.retry_until.map_or(deadline, |old| old.max(deadline)));
                self.retry_status = status;
            }
        }
        self.fail(pairing_error(status, backoff));
    }

    fn fail_code_request(&mut self, error: &PairError) {
        if let Some(rejection) = error.server_rejection() {
            self.fail_pairing(
                Some(i32::from(rejection.code)),
                rejection.backoff.map(u64::from),
            );
        } else {
            self.fail(match error {
                PairError::RequestFailed(IqError::Timeout) => "PAIRING_CODE_REQUEST_TIMEOUT",
                PairError::RequestFailed(
                    IqError::NotConnected
                    | IqError::Disconnected(_)
                    | IqError::Socket(_)
                    | IqError::InternalChannelClosed,
                ) => "TRANSPORT_FAILED",
                _ => "PAIRING_CODE_REQUEST_FAILED",
            }.into());
        }
    }
}

type SharedState = Arc<Mutex<State>>;
fn lock_state(shared: &SharedState) -> MutexGuard<'_, State> {
    shared
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

pub struct Engine {
    requested_dir: PathBuf,
    data_dir: PathBuf,
    store: Arc<SqliteStore>,
    lease: Arc<AccountLease>,
    state: SharedState,
    operation: AsyncMutex<()>,
    settings_operation: Arc<AsyncMutex<()>>,
    pending_profile_name: Arc<Mutex<Option<String>>>,
    executor: Handle,
    chat: Arc<chat::ChatRuntime>,
    calls: Arc<calls::CallRuntime>,
    owner: Option<String>,
    device_profile: DeviceProfile,
}

impl Engine {
    pub fn account_phone(&self) -> String {
        let state = lock_state(&self.state);
        let address = state.runtime.as_ref().and_then(|session| session.client.pn())
            .map(|jid| jid.to_non_ad().to_string()).or_else(|| self.owner.clone()).unwrap_or_default();
        address.split('@').next().unwrap_or_default().to_string()
    }

    pub async fn deregister_companion(&self) -> bool {
        let _operation = self.operation.lock().await;
        let client = lock_state(&self.state).runtime.as_ref().map(|session| session.client.clone());
        let Some(client) = client else { return false; };
        let confirmed = tokio::time::timeout(Duration::from_secs(20), client.logout()).await
            .is_ok_and(|report| matches!(report.deregistration, whatsapp_rust::DeregistrationOutcome::Confirmed));
        client.signal_shutdown_sync();
        confirmed
    }

    pub async fn wait_account_release() -> Result<(), String> {
        let permit = tokio::time::timeout(STOP_TIMEOUT, account_semaphore().acquire_owned()).await
            .map_err(|_| "ACCOUNT_CLOSING".to_string())?
            .map_err(|_| "ACCOUNT_CLOSING".to_string())?;
        drop(permit); Ok(())
    }
    pub async fn initialize(
        data_dir: String,
        device_profile: DeviceProfile,
    ) -> Result<Self, String> {
        let path = PathBuf::from(data_dir);
        if !path.is_absolute() {
            return Err("INVALID_DATA_DIRECTORY".into());
        }
        // Reapers share this lease until every upstream backend owner is released.
        let permit = account_semaphore()
            .try_acquire_owned()
            .map_err(|_| "ACCOUNT_IN_USE".to_string())?;
        let lease = Arc::new(AccountLease { _permit: permit });
        let mut fence = LeaseFence(Some(lease.clone()));
        // SQLite open runs blocking migrations. An abandoned FFI future must not release the
        // account lease while those migrations still own an open database in another thread.
        let initialization = Handle::current().spawn(async move {
            let result = Self::initialize_owned(path, lease, device_profile).await;
            drop(fence.0.take());
            result
        });
        initialization
            .await
            .map_err(|_| "STORE_OPEN_FAILED".to_string())?
    }

    async fn initialize_owned(
        path: PathBuf,
        lease: Arc<AccountLease>,
        device_profile: DeviceProfile,
    ) -> Result<Self, String> {
        tokio::fs::create_dir_all(&path)
            .await
            .map_err(|_| "STORE_DIRECTORY_FAILED".to_string())?;
        let canonical = tokio::fs::canonicalize(&path)
            .await
            .map_err(|_| "STORE_DIRECTORY_FAILED".to_string())?;
        let database_path = canonical.join("protocol.db");
        let database = database_path
            .to_str()
            .ok_or_else(|| "INVALID_DATA_DIRECTORY".to_string())?;
        let store = Arc::new(
            SqliteStore::open(database)
                .await
                .map_err(|_| "STORE_OPEN_FAILED".to_string())?,
        );
        let persisted = store
            .load()
            .await
            .map_err(|_| "STORE_READ_FAILED".to_string())?;
        let owner = persisted
            .as_ref()
            .and_then(|device| device.pn.as_ref())
            .map(|pn| pn.to_non_ad().to_string());
        let linked =
            persisted.is_some_and(|device| device.pn.is_some() && device.account.is_some());
        let snapshot = AccountSnapshot {
            initialized: true,
            linked,
            connected: false,
            phase: if linked { "linked" } else { "setup_pending" }.into(),
            data_dir: canonical.to_string_lossy().into_owned(),
            qr_code: String::new(),
            pairing_code: String::new(),
            error_code: String::new(),
            generation: 0,
        };
        let state = Arc::new(Mutex::new(State {
            snapshot,
            closed: false,
            runtime: None,
            stop_task: None,
            release_pending: None,
            qr_expires: None,
            code_expires: None,
            phone_pairing: false,
            building: false,
            retry_until: None,
            retry_status: None,
            revoked: false,
        }));
        let chat_store =
            chat_store::ChatStore::open(canonical.join("app.db").to_string_lossy().into_owned())
                .await?;
        let chat = chat::ChatRuntime::new(chat_store, state.clone());
        Ok(Self {
            requested_dir: path,
            data_dir: canonical,
            store,
            lease,
            state,
            operation: AsyncMutex::new(()),
            settings_operation: Arc::new(AsyncMutex::new(())),
            pending_profile_name: Arc::new(Mutex::new(None)),
            executor: Handle::current(),
            chat,
            calls: calls::CallRuntime::new(),
            owner,
            device_profile,
        })
    }

    pub fn data_dir(&self) -> String {
        self.data_dir.to_string_lossy().into_owned()
    }
    pub fn was_opened_at(&self, requested_dir: &str) -> bool {
        self.requested_dir == PathBuf::from(requested_dir)
    }

    async fn ensure_chat_access(&self) -> Result<(), String> {
        self.ensure_open()?;
        if !lock_state(&self.state).snapshot.linked {
            return Err("ACCOUNT_NOT_LINKED".into());
        }
        let owner = lock_state(&self.state)
            .runtime
            .as_ref()
            .and_then(|session| session.client.pn())
            .map(|pn| pn.to_non_ad().to_string())
            .or(self.owner.clone())
            .ok_or("ACCOUNT_NOT_LINKED")?;
        self.chat.store.bind_owner(owner).await?;
        // The protocol may learn mappings after a durability hook or while offline.
        // Reconcile durable identities before exposing a product snapshot.
        let client = lock_state(&self.state).runtime.as_ref().map(|session| session.client.clone());
        if let Some(client) = client { self.chat.reconcile(&client).await }
        else {
            let mappings = self.store.get_all_lid_mappings().await.map_err(|_| "CHAT_IDENTITY_LOOKUP_FAILED")?;
            self.chat.reconcile_pairs(mappings.into_iter().map(|entry| (format!("{}@lid", entry.lid), format!("{}@s.whatsapp.net", entry.phone_number))).collect()).await
        }
    }
    fn kick_outbox(&self) {
        let state = lock_state(&self.state);
        if let Some(session) = &state.runtime {
            self.chat
                .kick(session.client.clone(), state.snapshot.generation);
        }
    }
    pub async fn chat_revision(&self) -> Result<String, String> {
        self.ensure_chat_access().await?;
        self.chat.store.revision().await
    }
    pub async fn list_chats(
        &self,
        query: String,
        filter: String,
        cursor: String,
        limit: u32,
    ) -> Result<String, String> {
        self.ensure_chat_access().await?;
        if query.len() > 256 || local_settings::list_filter(&filter).is_err() {
            return Err("INVALID_CHAT_QUERY".into());
        }
        serde_json::to_string(&self.chat.store.chats(query, filter, cursor, limit).await?)
            .map_err(|_| "CHAT_SERIALIZATION_FAILED".into())
    }
    pub async fn list_messages(
        &self,
        address: String,
        cursor: String,
        limit: u32,
    ) -> Result<String, String> {
        self.ensure_chat_access().await?;
        serde_json::to_string(
            &self
                .chat
                .store
                .messages(chat::chat_address(&address)?, cursor, limit)
                .await?,
        )
        .map_err(|_| "CHAT_SERIALIZATION_FAILED".into())
    }
    pub async fn open_chat(&self, address: String) -> Result<String, String> {
        self.ensure_chat_access().await?;
        serde_json::to_string(
            &self
                .chat
                .store
                .create_chat(chat::chat_address(&address)?, chat::now())
                .await?,
        )
        .map_err(|_| "CHAT_SERIALIZATION_FAILED".into())
    }
    pub async fn save_draft(&self, address: String, body: String) -> Result<(), String> {
        self.ensure_chat_access().await?;
        let address=chat::chat_address(&address)?;
        let body=if self.chat.store.tool_ephemeral(address.clone()).await?.is_some_and(|n|n>0) {String::new()} else {body};
        self.chat
            .store
            .draft(address, body)
            .await
    }
    pub async fn mark_chat_read(&self, address: String) -> Result<(), String> {
        self.ensure_chat_access().await?;
        self.chat
            .store
            .mark_read(chat::chat_address(&address)?)
            .await
    }
    pub async fn send_text(
        &self,
        address: String,
        body: String,
        operation: String,
    ) -> Result<String, String> {
        self.ensure_chat_access().await?;
        if body.trim().is_empty() || body.len() > 16384 {
            return Err("INVALID_MESSAGE_TEXT".into());
        }
        if !(8..=100).contains(&operation.len())
            || !operation
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b == b'-')
        {
            return Err("INVALID_OPERATION_ID".into());
        }
        let address=chat::chat_address(&address)?;
        if let Some(ttl)=self.chat.store.tool_ephemeral(address.clone()).await?.filter(|n|*n>0) {
            return self.send_ephemeral_text(address,body,operation,ttl).await;
        }
        let id = format!("3EB0{:028X}", rand::random::<u128>() & ((1u128 << 112) - 1));
        let message = self
            .chat
            .store
            .queue(
                chat::chat_address(&address)?,
                body,
                operation,
                id,
                chat::now(),
            )
            .await?;
        self.kick_outbox();
        serde_json::to_string(&message).map_err(|_| "CHAT_SERIALIZATION_FAILED".into())
    }
    pub async fn retry_message(&self, address: String, id: String) -> Result<(), String> {
        self.ensure_chat_access().await?;
        self.chat
            .store
            .retry(chat::chat_address(&address)?, id)
            .await?;
        self.kick_outbox();
        Ok(())
    }

    pub async fn snapshot(&self) -> AccountSnapshot {
        let mut state = lock_state(&self.state);
        if !state.closed {
            if state.snapshot.error_code.starts_with("PAIRING_FAILED") {
                if let Some(code) = state.retry_error() {
                    state.snapshot.error_code = code;
                }
            }
            if let Some(runtime) = &state.runtime {
                let ready = runtime.client.is_session_ready()
                    && !runtime.client.shutdown_signal().is_fired()
                    && !state.revoked;
                let paired = runtime.client.pn().is_some()
                    && runtime
                        .client
                        .persistence_manager()
                        .get_device_snapshot()
                        .account
                        .is_some();
                state.snapshot.connected = ready;
                if paired && !state.revoked {
                    state.snapshot.linked = true;
                }
                if ready {
                    state.snapshot.phase = "connected".into();
                    state.clear_codes();
                }
            }
            let now = Instant::now();
            if state.qr_expires.is_some_and(|deadline| deadline <= now) {
                state.snapshot.qr_code.clear();
                state.qr_expires = None;
            }
            if state.code_expires.is_some_and(|deadline| deadline <= now) {
                state.snapshot.pairing_code.clear();
                state.code_expires = None;
                if !state.snapshot.linked {
                    state.snapshot.phase = "error".into();
                    state.snapshot.error_code = "PAIRING_TIMEOUT".into();
                }
            }
        }
        state.snapshot.clone()
    }

    pub async fn connect(&self) -> Result<AccountSnapshot, String> {
        let _operation = self.operation.lock().await;
        self.ensure_open()?;
        self.start(None).await?;
        Ok(self.snapshot().await)
    }

    pub async fn begin_pairing(&self, phone_number: String) -> Result<AccountSnapshot, String> {
        let _operation = self.operation.lock().await;
        self.ensure_open()?;
        let phone = normalize_phone(&phone_number)?;
        if self.snapshot().await.linked {
            return Err("ALREADY_LINKED".into());
        }
        if let Some(code) = lock_state(&self.state).retry_error() {
            return Err(code);
        }
        self.stop_current().await?;
        self.start(phone).await?;
        Ok(self.snapshot().await)
    }

    pub async fn cancel_pairing(&self) -> Result<AccountSnapshot, String> {
        {
            let mut state = lock_state(&self.state);
            if state.closed {
                return Err("ENGINE_CLOSED".into());
            }
            // Check identity and retire callbacks under the same lock as PairSuccess.
            if state.has_linked_identity() {
                return Ok(state.snapshot.clone());
            }
            state.invalidate();
            if let Some(session) = &state.runtime {
                session.client.signal_shutdown_sync();
            }
        }
        let _operation = self.operation.lock().await;
        self.ensure_open()?;
        self.stop_current().await?;
        let mut state = lock_state(&self.state);
        if state.closed {
            return Err("ENGINE_CLOSED".into());
        }
        state.snapshot.phase = "setup_pending".into();
        // Hiding/cancelling the QR must not erase the reason the phone rejected it.
        // A fresh explicit start clears this failure once the old runtime is stopped.
        if let Some(error) = state.retry_error() {
            state.snapshot.error_code = error;
        }
        Ok(state.snapshot.clone())
    }

    /// Publishes terminal flags synchronously; graceful cleanup then runs off the UI thread.
    pub fn request_shutdown(&self) {
        self.calls.stop_sync(&self.executor);
        let mut state = lock_state(&self.state);
        if state.closed {
            return;
        }
        state.closed = true;
        state.invalidate();
        state.snapshot.phase = "closed".into();
        if let Some(session) = state.runtime.take() {
            session.client.signal_shutdown_sync();
            let release = session.client.store_release();
            state.release_pending = Some(release.clone());
            state.stop_task = Some(self.executor.spawn(stop_session(session, release)));
        }
    }

    pub async fn shutdown(&self) -> Result<(), String> {
        self.request_shutdown();
        let _operation = self.operation.lock().await;
        let task = lock_state(&self.state).stop_task.take();
        if let Some(task) = task {
            task.await.map_err(|_| "SHUTDOWN_FAILED".to_string())??;
        }
        self.wait_release().await
    }

    fn ensure_open(&self) -> Result<(), String> {
        if lock_state(&self.state).closed {
            Err("ENGINE_CLOSED".into())
        } else {
            Ok(())
        }
    }

    async fn wait_release(&self) -> Result<(), String> {
        if lock_state(&self.state).building {
            return Err("ACCOUNT_CLOSING".into());
        }
        let pending = lock_state(&self.state).release_pending.clone();
        if let Some(release) = pending {
            tokio::time::timeout(STOP_TIMEOUT, release.wait())
                .await
                .map_err(|_| "ACCOUNT_CLOSING".to_string())?;
            lock_state(&self.state).release_pending = None;
        }
        Ok(())
    }

    async fn stop_current(&self) -> Result<(), String> {
        self.calls.stop("").await?;
        let session = {
            let mut state = lock_state(&self.state);
            state.invalidate();
            let session = state.runtime.take();
            if let Some(session) = &session {
                state.release_pending = Some(session.client.store_release());
            }
            session
        };
        if let Some(session) = session {
            let release = session.client.store_release();
            stop_session(session, release).await?;
        }
        self.wait_release().await
    }

    async fn start(&self, phone: Option<String>) -> Result<(), String> {
        if lock_state(&self.state).building {
            return Err("ACCOUNT_STARTING".into());
        }
        let active = lock_state(&self.state)
            .runtime
            .as_ref()
            .is_some_and(|session| !session.driver.is_finished());
        if active {
            return Ok(());
        }
        self.stop_current().await?;
        self.ensure_open()?;
        let generation = {
            let mut state = lock_state(&self.state);
            state.building = true;
            state.snapshot.error_code.clear();
            state.phone_pairing = phone.is_some();
            state.snapshot.phase = if state.phone_pairing { "requesting_code" } else { "connecting" }.into();
            state.snapshot.generation
        };
        let shared = self.state.clone();
        let chat_runtime = self.chat.clone();
        let call_runtime = self.calls.clone();
        let builder = Bot::builder()
            .with_device_props(DevicePropsOverride::new().with_os(self.device_profile.os_label()))
            .with_backend_arc(self.store.clone())
            .with_inbound_durability_hook(chat::Durability {
                store: self.chat.store.clone(),
            })
            .with_history_sync_capture_hook(chat::Durability {
                store: self.chat.store.clone(),
            })
            .with_event_delivery(EventDelivery::Ordered { capacity: 256 })
            .on_event_for(
                &[
                    EventKind::Connected,
                    EventKind::Disconnected,
                    EventKind::PairSuccess,
                    EventKind::PairError,
                    EventKind::LoggedOut,
                    EventKind::PairingQrCode,
                    EventKind::PairingCode,
                    EventKind::PairingCodeRefresh,
                    EventKind::PairingCodeError,
                    EventKind::PairingQrCodesExhausted,
                    EventKind::QrScannedWithoutMultidevice,
                    EventKind::ClientOutdated,
                    EventKind::TemporaryBan,
                    EventKind::ConnectFailure,
                    EventKind::StreamError,
                    EventKind::StreamReplaced,
                    EventKind::PairPasskeyRequest,
                    EventKind::PairPasskeyError,
                    EventKind::AppStateSyncFailed,
                    EventKind::Messages,
                    EventKind::Receipt,
                    EventKind::ServerAck,
                    EventKind::ContactUpdate,
                    EventKind::ContactRemoved,
                    EventKind::MuteUpdate,
                    EventKind::StarUpdate,
                    EventKind::LockChatUpdate,
                    EventKind::GroupUpdate,
                    EventKind::HistorySync,
                    EventKind::CallLogSync,
                    EventKind::CallLogHistory,
                    EventKind::MissedCall,
                    EventKind::CallEndedElsewhere,
                    EventKind::NewsletterLiveUpdate,
                    EventKind::IncomingCall,
                ],
                move |event, client| {
                    let shared = shared.clone();
                    let chat_runtime = chat_runtime.clone();
                    let call_runtime = call_runtime.clone();
                    async move {
                        apply_event(&shared, generation, &event, &client);
                        if lock_state(&shared).accepts(generation) { call_runtime.event(&event); }
                        if chat_runtime
                            .event(&event, client, generation)
                            .await
                            .is_err()
                        {
                            let mut state = lock_state(&shared);
                            if state.accepts(generation) {
                                state.snapshot.error_code = "CHAT_STORE_FAILED".into();
                            }
                        }
                    }
                },
            );
        // Construction survives cancellation of an FFI future. The returned Bot is dropped
        // when its result is abandoned; the separate release observer still excludes reopening.
        let executor = self.executor.clone();
        let construction_state = self.state.clone();
        let mut lease_fence = LeaseFence(Some(self.lease.clone()));
        let construction = self.executor.spawn(async move {
            let result = builder.build().await;
            if let Ok(bot) = &result {
                let release = bot.client().store_release();
                {
                    let mut state = lock_state(&construction_state);
                    state.building = false;
                    state.release_pending = Some(release.clone());
                }
                executor.spawn(async move {
                    release.wait().await;
                    drop(lease_fence.0.take());
                });
            } else {
                // The pinned builder returns errors before activating its services.
                drop(lease_fence.0.take());
                lock_state(&construction_state).building = false;
            }
            result
        });
        let bot = construction
            .await
            .map_err(|_| "ENGINE_START_FAILED".to_string())?
            .map_err(|_| {
                let mut state = lock_state(&self.state);
                if state.accepts(generation) {
                    state.fail("ENGINE_START_FAILED".into());
                }
                "ENGINE_START_FAILED".to_string()
            })?;
        let client = bot.client();
        client
            .set_client_profile(self.device_profile.client_profile())
            .await;
        let mut state = lock_state(&self.state);
        if !state.accepts(generation) {
            client.signal_shutdown_sync();
            drop(bot);
            return Err(if state.closed {
                "ENGINE_CLOSED"
            } else {
                "PAIRING_CANCELLED"
            }
            .into());
        }
        let handle = bot.spawn();
        let shared = self.state.clone();
        let driver = self.executor.spawn(async move {
            let outcome = handle.await;
            let mut state = lock_state(&shared);
            if state.accepts(generation) {
                let revoked = run_revoked(&outcome);
                if revoked {
                    state.revoked = true;
                    state.snapshot.linked = false;
                }
                state.snapshot.connected = false;
                state.clear_codes();
                if state.snapshot.error_code.is_empty() || revoked {
                    state.fail(run_error(outcome));
                }
                if revoked {
                    state.snapshot.phase = "logged_out".into();
                }
            }
        });
        let pair_request = Some({
            let client = client.clone();
            let shared = self.state.clone();
            self.executor.spawn(async move {
                if let Err(error) = client.wait_for_socket_ready(Duration::from_secs(30)).await {
                    let mut state = lock_state(&shared);
                    if state.accepts(generation) {
                        if state.snapshot.error_code.is_empty() {
                            state.fail(connect_error(&error).into());
                        }
                        client.signal_shutdown_sync();
                    }
                    return;
                }
                let Some(phone_number) = phone else {
                    return;
                };
                if client.is_logged_in() {
                    return;
                }
                {
                    let state = lock_state(&shared);
                    if !state.accepts(generation) || !state.snapshot.error_code.is_empty() {
                        return;
                    }
                }
                let result = client
                    .pair_with_code(PairCodeOptions {
                        phone_number,
                        ..Default::default()
                    })
                    .await;
                if let Err(error) = result {
                    if error.lost_the_flow_to_another_request() {
                        return;
                    }
                    let mut state = lock_state(&shared);
                    if state.accepts(generation) {
                        if state.snapshot.error_code.is_empty() {
                            state.fail_code_request(&error);
                        }
                    }
                }
            })
        });
        state.release_pending = None;
        state.runtime = Some(RuntimeSession {
            client,
            driver,
            pair_request,
        });
        Ok(())
    }
}

impl Drop for Engine {
    fn drop(&mut self) {
        self.request_shutdown();
    }
}

async fn stop_session(mut session: RuntimeSession, release: StoreRelease) -> Result<(), String> {
    if let Some(request) = session.pair_request.take() {
        request.abort();
        let _ = request.await;
    }
    // Withdraw outstanding code, preserving the authoritative session database.
    session.client.cancel_pair_code().await;
    let shutdown = tokio::time::timeout(STOP_TIMEOUT, session.client.shutdown()).await;
    let durability = match shutdown {
        Ok(report) => {
            report.device.is_ok()
                && report.message_secrets.failed_batches == 0
                && matches!(report.inbound, DrainOutcome::Completed)
                && matches!(report.outbound, DrainOutcome::Completed)
                && matches!(report.signal_settle, DrainOutcome::Completed)
        }
        Err(_) => {
            session.client.signal_shutdown_sync();
            false
        }
    };
    if tokio::time::timeout(STOP_TIMEOUT, &mut session.driver)
        .await
        .is_err()
    {
        session.driver.abort();
        let _ = (&mut session.driver).await;
    }
    drop(session);
    tokio::time::timeout(STOP_TIMEOUT, release.wait())
        .await
        .map_err(|_| "ACCOUNT_CLOSING".to_string())?;
    if durability {
        Ok(())
    } else {
        Err("SHUTDOWN_FLUSH_FAILED".into())
    }
}

fn apply_event(shared: &SharedState, generation: u32, event: &Event, client: &Client) {
    let mut state = lock_state(shared);
    if !state.accepts(generation) {
        return;
    }
    match event {
        Event::Connected(_)
            if client.is_session_ready() && !client.shutdown_signal().is_fired() =>
        {
            state.revoked = false;
            state.snapshot.linked = true;
            state.snapshot.connected = true;
            state.snapshot.phase = "connected".into();
            state.clear_codes();
            if state.snapshot.error_code != "APP_STATE_SYNC_INCOMPLETE" {
                state.snapshot.error_code.clear();
            }
        }
        Event::PairSuccess(_)
            if !state.revoked
                && client.pn().is_some()
                && client
                    .persistence_manager()
                    .get_device_snapshot()
                    .account
                    .is_some() =>
        {
            state.snapshot.linked = true;
            state.snapshot.connected = false;
            state.snapshot.phase = "linked".into();
            state.snapshot.error_code.clear();
            state.clear_codes();
        }
        Event::PairingQrCode(qr)
            if !state.snapshot.linked && !state.phone_pairing && state.snapshot.error_code.is_empty() => {
            state.snapshot.qr_code = qr.code.clone();
            state.qr_expires = Some(Instant::now() + qr.timeout);
            if state.snapshot.pairing_code.is_empty() {
                state.snapshot.phase = "awaiting_qr".into();
            }
        }
        Event::PairingCode(code) if !state.snapshot.linked && state.snapshot.error_code.is_empty() => {
            state.snapshot.pairing_code = code.code.clone();
            state.code_expires = Some(Instant::now() + code.timeout);
            state.snapshot.phase = "awaiting_code".into();
            state.snapshot.error_code.clear();
        }
        Event::PairingCodeRefresh(_) => state.fail("PAIRING_CODE_REFRESH_REQUIRED".into()),
        Event::PairingCodeError(error) if state.snapshot.error_code.is_empty() => {
            // The direct caller owns stage 1 and retains the typed IQ failure.
            // Its event loses timeout/transport details and may arrive later.
            if state.phone_pairing && state.snapshot.phase == "requesting_code" {
                return;
            }
            state.fail_pairing(
                error.rejection.map(|rejection| rejection.code()),
                error.backoff.map(|backoff| backoff.as_secs()),
            );
        }
        Event::PairError(error) => state.fail(pair_crypto_error(&error.error)),
        Event::PairingQrCodesExhausted(info) if state.snapshot.error_code.is_empty() => {
            state.snapshot.qr_code.clear();
            state.qr_expires = None;
            // QR refs can finish while a phone code is still legitimately outstanding.
            if info.disconnected || (!state.phone_pairing && state.snapshot.pairing_code.is_empty()) {
                state.fail("PAIRING_TIMEOUT".into());
            }
        }
        Event::QrScannedWithoutMultidevice(_) => state.fail("MULTIDEVICE_REQUIRED".into()),
        Event::Disconnected(info) => {
            state.snapshot.connected = false;
            state.clear_codes();
            state.snapshot.phase = if state.revoked {
                "logged_out"
            } else {
                "disconnected"
            }
            .into();
            if state.snapshot.error_code.is_empty() {
                state.snapshot.error_code = match &info.reason {
                    whatsapp_rust::wacore::net::DisconnectReason::ServerClose {
                        code: Some(code),
                        ..
                    } => format!("TRANSPORT_CLOSED:{code}"),
                    whatsapp_rust::wacore::net::DisconnectReason::ReadError(_) => {
                        "TRANSPORT_FAILED".into()
                    }
                    _ => "CONNECTION_LOST".into(),
                };
            }
        }
        Event::LoggedOut(info) => {
            state.revoked = true;
            state.snapshot.linked = false;
            state.fail(format!("LOGGED_OUT:{}", info.reason.code()));
            state.snapshot.phase = "logged_out".into();
        }
        Event::ConnectFailure(info) => {
            state.fail(format!("CONNECTION_FAILED:{}", info.reason.code()));
            if info.reason.is_logged_out() {
                state.revoked = true;
                state.snapshot.linked = false;
                state.snapshot.phase = "logged_out".into();
            }
        }
        Event::TemporaryBan(info) => {
            state.fail(format!("ACCOUNT_TEMPORARILY_BANNED:{}", info.code.code()))
        }
        Event::ClientOutdated(_) => state.fail("CLIENT_OUTDATED".into()),
        Event::StreamReplaced(_) => state.fail("SESSION_REPLACED".into()),
        Event::StreamError(info) => {
            // 515 is the expected reconnect between PairSuccess and authentication.
            if info.code != "515" {
                let suffix = info
                    .code
                    .parse::<u16>()
                    .map(|code| format!(":{code}"))
                    .unwrap_or_default();
                state.fail(format!("STREAM_ERROR{suffix}"));
            }
        }
        Event::PairPasskeyRequest(_) | Event::PairPasskeyError(_) => {
            state.fail("PASSKEY_REQUIRED".into());
            // This build has no platform WebAuthn assertion provider. End the unsupported gate.
            client.signal_shutdown_sync();
        }
        Event::AppStateSyncFailed(_) => {
            state.snapshot.error_code = "APP_STATE_SYNC_INCOMPLETE".into()
        }
        _ => {}
    }
}

// PairError exposes a free-form error instead of its original PairCryptoError.
// Match only the pinned library's fixed prefix/reason; never export its source,
// device identity, protobuf bytes, or arbitrary error text.
fn pair_crypto_error(error: &str) -> String {
    let Some(detail) = error.strip_prefix("pairing crypto failed with code ") else {
        return "PAIRING_FAILED".into();
    };
    let Some((status, detail)) = detail.split_once(": ") else {
        return "PAIRING_FAILED".into();
    };
    let Some((reason, _)) = detail.split_once(" (source: ") else {
        return "PAIRING_FAILED".into();
    };
    match (status, reason) {
        ("401", "hmac-mismatch") => "PAIRING_CRYPTO_HMAC_MISMATCH:401",
        ("401", "signature-mismatch") => "PAIRING_CRYPTO_SIGNATURE_MISMATCH:401",
        ("401", "invalid-key") => "PAIRING_CRYPTO_INVALID_KEY:401",
        ("500", "internal-error") => "PAIRING_CRYPTO_INTERNAL_ERROR:500",
        _ => "PAIRING_FAILED",
    }
    .into()
}

fn connect_error(error: &ConnectError) -> &'static str {
    match error {
        ConnectError::Timeout { .. } => "CONNECTION_TIMEOUT",
        ConnectError::Version(_) => "VERSION_RESOLUTION_FAILED",
        ConnectError::Transport(_) => "TRANSPORT_FAILED",
        ConnectError::Handshake(_) => "HANDSHAKE_FAILED",
        ConnectError::Shutdown => "CONNECTION_STOPPED",
        _ => "CONNECTION_FAILED",
    }
}

fn pairing_error(status: Option<i32>, backoff: Option<u64>) -> String {
    let mut code = "PAIRING_FAILED".to_string();
    if let Some(status) = status {
        code.push_str(&format!(":{status}"));
    }
    if let Some(seconds) = backoff {
        code.push_str(&format!(":retry_after={seconds}"));
    }
    code
}

fn run_error(outcome: BotRunOutcome) -> String {
    match outcome {
        BotRunOutcome::Completed(RunCompletionReason::AutoReconnectDisabled {
            protocol_error: Some(reason),
            ..
        }) => match reason {
            ProtocolTerminalReason::ConnectFailure(reason) => {
                format!("CONNECTION_FAILED:{}", reason.code())
            }
            ProtocolTerminalReason::StreamErrorCode(code) => format!("STREAM_ERROR:{code}"),
            ProtocolTerminalReason::Conflict(ConflictKind::Replaced) => "SESSION_REPLACED".into(),
            ProtocolTerminalReason::Conflict(ConflictKind::DeviceRemoved) => "LOGGED_OUT".into(),
            _ => "CONNECTION_FAILED".into(),
        },
        BotRunOutcome::Completed(RunCompletionReason::AutoReconnectDisabled {
            connect_error: Some(error),
            ..
        }) => connect_error(&error).into(),
        BotRunOutcome::Completed(RunCompletionReason::ShutdownRequested) => {
            "CONNECTION_STOPPED".into()
        }
        _ => "CONNECTION_FAILED".into(),
    }
}

fn run_revoked(outcome: &BotRunOutcome) -> bool {
    match outcome {
        BotRunOutcome::Completed(RunCompletionReason::AutoReconnectDisabled {
            protocol_error: Some(ProtocolTerminalReason::ConnectFailure(reason)),
            ..
        }) => reason.is_logged_out(),
        BotRunOutcome::Completed(RunCompletionReason::AutoReconnectDisabled {
            protocol_error: Some(ProtocolTerminalReason::Conflict(ConflictKind::DeviceRemoved)),
            ..
        }) => true,
        _ => false,
    }
}

fn normalize_phone(input: &str) -> Result<Option<String>, String> {
    if input.is_empty() {
        return Ok(None);
    }
    let phone = input.trim().strip_prefix('+').unwrap_or(input.trim());
    if !(7..=15).contains(&phone.len())
        || phone.starts_with('0')
        || !phone.bytes().all(|byte| byte.is_ascii_digit())
    {
        return Err("INVALID_PHONE_NUMBER".into());
    }
    Ok(Some(phone.into()))
}

pub fn normalize_address(address: &str) -> Result<String, String> {
    let jid: Jid = address.parse().map_err(|_| "INVALID_ADDRESS".to_string())?;
    Ok(jid.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use whatsapp_rust::types::events::{
        PairPasskeyRequest, PairingCode, PairingQrCode, PairingQrCodesExhausted,
    };

    fn test_device_profile() -> DeviceProfile {
        DeviceProfile::new(
            "HUAWEI".into(),
            "ALN-AL00".into(),
            "HarmonyOS".into(),
            "6.0.0".into(),
        )
        .unwrap()
    }

    #[test]
    fn device_profile_maps_real_fields_and_rejects_missing_values() {
        let input = DeviceProfile::new(
            " HUAWEI ".into(),
            " ALN-AL00 ".into(),
            " HarmonyOS ".into(),
            " 6.0.0 ".into(),
        )
        .unwrap();
        let profile = input.client_profile();
        assert_eq!(profile.manufacturer, "HUAWEI");
        assert_eq!(profile.device, "ALN-AL00");
        assert_eq!(profile.os_version, "HarmonyOS 6.0.0");
        assert_eq!(
            input.os_label(),
            profile.os_version,
            "DeviceProps and Noise UserAgent must describe the same OS"
        );
        assert_eq!(
            DeviceProfile::new(
                String::new(),
                "ALN-AL00".into(),
                "HarmonyOS".into(),
                "6.0.0".into(),
            )
            .unwrap_err(),
            "INVALID_DEVICE_PROFILE"
        );
    }

    #[test]
    fn pairing_error_diagnostic_exports_only_known_reason_and_status() {
        for (detail, expected) in [
            ("401: hmac-mismatch", "PAIRING_CRYPTO_HMAC_MISMATCH:401"),
            (
                "401: signature-mismatch",
                "PAIRING_CRYPTO_SIGNATURE_MISMATCH:401",
            ),
            ("401: invalid-key", "PAIRING_CRYPTO_INVALID_KEY:401"),
            ("500: internal-error", "PAIRING_CRYPTO_INTERNAL_ERROR:500"),
            ("500: hmac-mismatch", "PAIRING_FAILED"),
            ("401: private-unknown-reason", "PAIRING_FAILED"),
        ] {
            let input =
                format!("pairing crypto failed with code {detail} (source: private-payload)");
            assert_eq!(pair_crypto_error(&input), expected);
        }
        assert_eq!(pair_crypto_error("private-payload"), "PAIRING_FAILED");
    }

    fn fixture_state() -> State {
        State {
            snapshot: AccountSnapshot {
                initialized: true,
                linked: false,
                connected: false,
                phase: "setup_pending".into(),
                data_dir: "offline-test".into(),
                qr_code: String::new(),
                pairing_code: String::new(),
                error_code: String::new(),
                generation: 7,
            },
            closed: false,
            runtime: None,
            stop_task: None,
            release_pending: None,
            qr_expires: None,
            code_expires: None,
            phone_pairing: false,
            building: false,
            retry_until: None,
            retry_status: None,
            revoked: false,
        }
    }

    #[test]
    fn validates_phone_without_echoing_input() {
        assert_eq!(normalize_phone("").unwrap(), None);
        assert_eq!(
            normalize_phone(" +15551234567 ").unwrap(),
            Some("15551234567".into())
        );
        for phone in [
            "123",
            "0123456789",
            "1555 1234567",
            "1555123456789012",
            "   ",
            "phone-secret",
        ] {
            assert_eq!(normalize_phone(phone).unwrap_err(), "INVALID_PHONE_NUMBER");
        }
        assert_eq!(
            normalize_address("bad-private-address").unwrap_err(),
            "INVALID_ADDRESS"
        );
    }

    #[test]
    fn invalidation_clears_secrets_and_preserves_server_backoff() {
        let mut state = fixture_state();
        state.snapshot.qr_code = "offline-qr-fixture".into();
        state.snapshot.pairing_code = "OFFLINE1".into();
        state.fail_pairing(Some(429), Some(30));
        assert_eq!(
            state.retry_error().unwrap(),
            "PAIRING_FAILED:429:retry_after=30"
        );
        state.invalidate();
        assert!(state.snapshot.qr_code.is_empty());
        assert!(state.snapshot.pairing_code.is_empty());
        assert!(!state.accepts(7));
        assert!(state.retry_error().is_some());
        state.retry_until = Some(Instant::now() + Duration::from_millis(1200));
        assert_eq!(
            state.retry_error().unwrap(),
            "PAIRING_FAILED:429:retry_after=2"
        );
        state.retry_until = Some(Instant::now());
        assert!(state.retry_error().is_none());
        state.closed = true;
        assert!(!state.accepts(state.snapshot.generation));
    }

    #[test]
    fn code_request_failures_keep_only_typed_diagnostics_and_back_off_when_needed() {
        let mut state = fixture_state();
        state.fail_code_request(&PairError::RequestFailed(IqError::Timeout));
        assert_eq!(state.snapshot.error_code, "PAIRING_CODE_REQUEST_TIMEOUT");
        state.fail_code_request(&PairError::RequestFailed(IqError::NotConnected));
        assert_eq!(state.snapshot.error_code, "TRANSPORT_FAILED");
        state.fail_code_request(&PairError::RequestFailed(IqError::UnexpectedResponseType {
            got: Some("private-response-must-not-leave-engine".into()),
        }));
        assert_eq!(state.snapshot.error_code, "PAIRING_CODE_REQUEST_FAILED");
        for status in [400, 429] {
            state.fail_pairing(Some(status), None);
            assert_eq!(
                state.snapshot.error_code,
                format!("PAIRING_FAILED:{status}:retry_after=60")
            );
            state.invalidate();
            assert!(state.retry_error().is_some(), "cancellation must preserve the cooldown");
        }
    }

    #[test]
    fn offline_sqlite_runtime_release_and_reopen() {
        let runtime = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap();
        runtime.block_on(async {
            let directory = std::env::temp_dir().join(format!(
                "wharmony-engine-offline-{}-{}",
                std::process::id(),
                std::time::SystemTime::now()
                    .duration_since(std::time::UNIX_EPOCH)
                    .unwrap()
                    .as_nanos()
            ));
            let path = directory.to_string_lossy().into_owned();
            let device_profile = test_device_profile();
            let engine = Arc::new(
                Engine::initialize(path.clone(), device_profile.clone())
                    .await
                    .unwrap(),
            );
            let initial = engine.snapshot().await;
            assert!(initial.initialized);
            assert!(!initial.linked && !initial.connected);
            assert_eq!(initial.phase, "setup_pending");
            assert!(lock_state(&engine.state).runtime.is_none());
            // Settings cannot accidentally initiate pairing, query an unauthenticated
            // client or invent profile/privacy defaults in an unlinked account.
            assert_eq!(engine.own_profile().await.err().as_deref(), Some("ACCOUNT_NOT_LINKED"));
            assert_eq!(engine.privacy_settings().await.err().as_deref(), Some("ACCOUNT_NOT_LINKED"));
            assert_eq!(engine.status_audience(false).await.err().as_deref(), Some("ACCOUNT_NOT_LINKED"));
            assert_eq!(engine.status_audience(true).await.err().as_deref(), Some("ACCOUNT_NOT_LINKED"));
            assert_eq!(engine.set_status_audience(String::new(),"contacts".into(),"[]".into()).await.err().as_deref(), Some("ACCOUNT_NOT_LINKED"));
            assert_eq!(engine.blocked_contacts().await.err().as_deref(), Some("ACCOUNT_NOT_LINKED"));
            assert_eq!(engine.linked_devices().await.err().as_deref(), Some("ACCOUNT_NOT_LINKED"));
            assert_eq!(engine.list_starred_messages(String::new(),String::new(),50).await.err().as_deref(), Some("ACCOUNT_NOT_LINKED"));
            assert_eq!(engine.refresh_message_rows("100000@lid".into(),"[]".into()).await.err().as_deref(), Some("ACCOUNT_NOT_LINKED"));
            assert_eq!(engine.reply_text("100000@lid".into(),"1".into(),"fixture".into(),"offline-reply-op".into()).await.err().as_deref(), Some("ACCOUNT_NOT_LINKED"));
            assert_eq!(engine.forward_message("100000@lid".into(),"1".into(),"200000@lid".into(),"offline-forward-op".into()).await.err().as_deref(), Some("ACCOUNT_NOT_LINKED"));
            assert_eq!(engine.act_on_message("100000@lid".into(),"1".into(),"react".into(),"👍".into(),"offline-react-op".into()).await.err().as_deref(), Some("ACCOUNT_NOT_LINKED"));
            assert_eq!(engine.set_privacy_setting("last".into(), "contacts".into()).await.err().as_deref(), Some("ACCOUNT_NOT_LINKED"));
            assert!(lock_state(&engine.state).runtime.is_none());
            assert_eq!(
                Engine::initialize(path.clone(), device_profile.clone())
                    .await
                    .err()
                    .unwrap(),
                "ACCOUNT_IN_USE"
            );
            assert_eq!(
                engine
                    .begin_pairing("private-invalid-input".into())
                    .await
                    .err()
                    .unwrap(),
                "INVALID_PHONE_NUMBER"
            );
            assert!(lock_state(&engine.state).runtime.is_none());
            lock_state(&engine.state).fail_pairing(Some(429), Some(60));
            assert!(
                engine
                    .begin_pairing(String::new())
                    .await
                    .err()
                    .unwrap()
                    .starts_with("PAIRING_FAILED:429:retry_after=")
            );
            engine.cancel_pairing().await.unwrap();
            assert!(
                engine
                    .begin_pairing("15551234567".into())
                    .await
                    .err()
                    .unwrap()
                    .starts_with("PAIRING_FAILED:429:retry_after=")
            );
            lock_state(&engine.state).retry_until = None;
            lock_state(&engine.state).fail("PAIRING_CRYPTO_HMAC_MISMATCH:401".into());
            let cancelled = engine.cancel_pairing().await.unwrap();
            assert_eq!(cancelled.error_code, "PAIRING_CRYPTO_HMAC_MISMATCH:401");
            assert!(cancelled.qr_code.is_empty() && cancelled.pairing_code.is_empty());

            // Build the actual pinned bot, with its actual SQLite persistence owner, but make
            // the client terminal BEFORE spawning it so this test performs no network I/O.
            let bot = Bot::builder()
                .with_backend_arc(engine.store.clone())
                .build()
                .await
                .unwrap();
            let client = bot.client();
            assert!(!client.is_socket_connected());
            let shared = Arc::new(Mutex::new(fixture_state()));
            apply_event(
                &shared,
                7,
                &Event::PairingQrCode(
                    PairingQrCode::builder()
                        .code("offline-qr-fixture".into())
                        .timeout(Duration::from_secs(20))
                        .build(),
                ),
                &client,
            );
            assert_eq!(lock_state(&shared).snapshot.phase, "awaiting_qr");
            {
                let mut state = lock_state(&shared);
                state.clear_codes();
                state.phone_pairing = true;
                state.snapshot.phase = "requesting_code".into();
            }
            apply_event(
                &shared,
                7,
                &Event::PairingQrCode(
                    PairingQrCode::builder()
                        .code("concurrent-qr-must-stay-hidden".into())
                        .timeout(Duration::from_secs(20))
                        .build(),
                ),
                &client,
            );
            assert_eq!(lock_state(&shared).snapshot.phase, "requesting_code");
            assert!(lock_state(&shared).snapshot.qr_code.is_empty());
            let request_error_event = Event::PairingCodeError(
                whatsapp_rust::types::events::PairingCodeError::builder()
                    .error("private-native-source".into())
                    .build(),
            );
            apply_event(&shared, 7, &request_error_event, &client);
            assert!(lock_state(&shared).snapshot.error_code.is_empty(), "the direct request owns its typed failure");
            lock_state(&shared).fail_code_request(&PairError::RequestFailed(IqError::Timeout));
            apply_event(&shared, 7, &request_error_event, &client);
            assert_eq!(lock_state(&shared).snapshot.error_code, "PAIRING_CODE_REQUEST_TIMEOUT");
            lock_state(&shared).snapshot.error_code.clear();
            apply_event(
                &shared,
                7,
                &Event::PairingCode(
                    PairingCode::builder()
                        .code("OFFLINE1".into())
                        .timeout(Duration::from_secs(180))
                        .build(),
                ),
                &client,
            );
            apply_event(
                &shared,
                7,
                &Event::PairingQrCodesExhausted(
                    PairingQrCodesExhausted::builder()
                        .disconnected(false)
                        .build(),
                ),
                &client,
            );
            assert_eq!(lock_state(&shared).snapshot.phase, "awaiting_code");
            assert_eq!(lock_state(&shared).snapshot.pairing_code, "OFFLINE1");
            lock_state(&shared).invalidate();
            apply_event(
                &shared,
                7,
                &Event::PairingQrCode(
                    PairingQrCode::builder()
                        .code("stale-offline-fixture".into())
                        .timeout(Duration::from_secs(20))
                        .build(),
                ),
                &client,
            );
            assert!(lock_state(&shared).snapshot.qr_code.is_empty());
            apply_event(
                &shared,
                8,
                &Event::PairPasskeyRequest(
                    PairPasskeyRequest::builder()
                        .request_options_json("{}".into())
                        .build(),
                ),
                &client,
            );
            assert_eq!(lock_state(&shared).snapshot.error_code, "PASSKEY_REQUIRED");
            assert!(
                !lock_state(&shared).snapshot.linked && !lock_state(&shared).snapshot.connected
            );

            let release = client.store_release();
            let mut fence = LeaseFence(Some(engine.lease.clone()));
            engine.executor.spawn(async move {
                release.wait().await;
                drop(fence.0.take());
            });
            client.signal_shutdown_sync();
            let handle = bot.spawn();
            let driver = engine.executor.spawn(async move {
                let _ = handle.await;
            });
            lock_state(&engine.state).runtime = Some(RuntimeSession {
                client,
                driver,
                pair_request: None,
            });
            engine.shutdown().await.unwrap();
            engine.shutdown().await.unwrap();
            assert_eq!(engine.snapshot().await.phase, "closed");
            assert_eq!(engine.connect().await.err().unwrap(), "ENGINE_CLOSED");
            assert_eq!(
                engine.begin_pairing(String::new()).await.err().unwrap(),
                "ENGINE_CLOSED"
            );
            assert!(directory.join("protocol.db").exists());
            drop(engine);
            tokio::task::yield_now().await;

            let reopened = Engine::initialize(path.clone(), device_profile.clone())
                .await
                .unwrap();
            assert!(!reopened.snapshot().await.connected);
            // A persisted identity is evidence of a local linked store, never a live socket.
            let mut device = reopened.store.load().await.unwrap().unwrap();
            device.pn = Some("15551234567@s.whatsapp.net".parse().unwrap());
            device.account = Some(Arc::new(
                whatsapp_rust::waproto::whatsapp::ADVSignedDeviceIdentity::default(),
            ));
            reopened.store.save(&device).await.unwrap();
            drop(device);
            reopened.shutdown().await.unwrap();
            drop(reopened);
            let restored = Engine::initialize(path, device_profile).await.unwrap();
            let snapshot = restored.snapshot().await;
            assert!(snapshot.linked && !snapshot.connected);
            assert_eq!(snapshot.phase, "linked");
            assert_eq!(restored.cancel_pairing().await.unwrap().phase, "linked");
            restored.shutdown().await.unwrap();
            drop(restored);
            tokio::fs::remove_dir_all(directory).await.unwrap();
        });
    }
}
