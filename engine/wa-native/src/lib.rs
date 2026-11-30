//! Environment-scoped NAPI bridge. Only Rust DTOs cross the async boundary.
use std::collections::HashMap;
use std::future::Future;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex as SyncMutex, OnceLock, Weak};

use napi_derive_ohos::napi;
use napi_ohos::bindgen_prelude::{PromiseRaw, ToNapiValue};
use napi_ohos::{Env, Error, JsValue, Result, Status};
use tokio::sync::Mutex;
use wa_engine::{AccountCatalog, AccountSnapshot, DeviceProfile, Engine};
mod video;

static ENVIRONMENTS: OnceLock<SyncMutex<HashMap<usize, Arc<BridgeContext>>>> = OnceLock::new();

#[derive(Default)]
struct BridgeContext {
    closed: AtomicBool,
    account_epoch: AtomicU64,
    engine: Mutex<Option<Arc<Engine>>>,
    accounts: Mutex<Option<AccountHost>>,
    active_engine: SyncMutex<Option<Weak<Engine>>>,
    platform_video: Arc<video::VideoHost>,
}

struct AccountHost {
    catalog: AccountCatalog,
    profile: DeviceProfile,
}

// Capture the account at NAPI invocation, before the async executor may defer
// polling this request behind an account switch.
struct BridgeRequest {
    context: Arc<BridgeContext>,
    epoch: u64,
}
impl std::ops::Deref for BridgeRequest {
    type Target = BridgeContext;
    fn deref(&self) -> &Self::Target { &self.context }
}
impl BridgeRequest {
    async fn active(&self) -> Result<Arc<Engine>> {
        self.context.active_for(self.epoch).await
    }
}

impl BridgeContext {
    fn ensure_open(&self) -> Result<()> {
        if self.closed.load(Ordering::Acquire) {
            return Err(native_error("ENVIRONMENT_CLOSED".into()));
        }
        Ok(())
    }

    async fn active_for(&self, epoch: u64) -> Result<Arc<Engine>> {
        self.ensure_open()?;
        if epoch != self.account_epoch.load(Ordering::Acquire) {
            return Err(native_error("ACCOUNT_SESSION_CHANGED".into()));
        }
        let slot = self.engine.lock().await;
        self.ensure_open()?;
        if epoch != self.account_epoch.load(Ordering::Acquire) {
            return Err(native_error("ACCOUNT_SESSION_CHANGED".into()));
        }
        slot.clone()
            .ok_or_else(|| native_error("ENGINE_NOT_INITIALIZED".into()))
    }

    async fn initialize(
        &self,
        data_dir: String,
        device_profile: NativeDeviceProfile,
    ) -> Result<NativeAccountSnapshot> {
        let mut slot = self.engine.lock().await;
        self.ensure_open()?;
        if let Some(engine) = slot.as_ref() {
            if !self.accounts.lock().await.as_ref().is_some_and(|host| host.catalog.opened_at(&data_dir)) {
                return Err(native_error("ENGINE_ALREADY_INITIALIZED".into()));
            }
            return Ok(engine.snapshot().await.into());
        }
        let device_profile = device_profile.into_engine()?;
        let mut catalog = AccountCatalog::open(&data_dir).map_err(native_error)?;
        // Account exclusion and detached storage owners are enforced by wa-engine.
        let engine = Arc::new(
            Engine::initialize(catalog.directory(), device_profile.clone())
                .await
                .map_err(native_error)?,
        );
        catalog.cleanup_retired().await;
        *self
            .active_engine
            .lock()
            .map_err(|_| native_error("BRIDGE_LOCK_FAILED".into()))? =
            Some(Arc::downgrade(&engine));
        if self.closed.load(Ordering::Acquire) {
            engine.request_shutdown();
            return Err(native_error("ENVIRONMENT_CLOSED".into()));
        }
        let snapshot = engine.snapshot().await.into();
        *slot = Some(engine);
        *self.accounts.lock().await = Some(AccountHost { catalog, profile: device_profile });
        Ok(snapshot)
    }

    async fn list_accounts(&self) -> Result<String> {
        let slot = self.engine.lock().await;
        self.ensure_open()?;
        let engine = slot.as_ref().ok_or_else(|| native_error("ENGINE_NOT_INITIALIZED".into()))?;
        let snapshot = engine.snapshot().await;
        let mut hosts = self.accounts.lock().await;
        let host = hosts.as_mut().ok_or_else(|| native_error("ENGINE_NOT_INITIALIZED".into()))?;
        host.catalog.update_active(snapshot.linked, engine.account_phone()).map_err(native_error)?;
        host.catalog.cleanup_retired().await;
        host.catalog.json().map_err(native_error)
    }

    async fn stop_for_account_change(&self, slot: &mut Option<Arc<Engine>>) -> Result<()> {
        let video=self.platform_video.clone();
        tokio::task::spawn_blocking(move||video.clear()).await.map_err(|_|native_error("CALL_VIDEO_RELEASE_FAILED".into()))?;
        let result = if let Some(engine) = slot.take() {
            let result = engine.shutdown().await.map_err(native_error);
            drop(engine);
            result
        } else { Ok(()) };
        self.active_engine.lock().map_err(|_| native_error("BRIDGE_LOCK_FAILED".into()))?.take();
        result?;
        Engine::wait_account_release().await.map_err(native_error)
    }

    async fn change_account(&self, id: Option<String>) -> Result<NativeAccountSnapshot> {
        let mut slot = self.engine.lock().await;
        self.ensure_open()?;
        let mut hosts = self.accounts.lock().await;
        let host = hosts.as_mut().ok_or_else(|| native_error("ENGINE_NOT_INITIALIZED".into()))?;
        if let Some(engine) = slot.as_ref() {
            host.catalog.update_active(engine.snapshot().await.linked, engine.account_phone()).map_err(native_error)?;
        }
        let mut next = match id { Some(id) => host.catalog.select(&id), None => host.catalog.add() }.map_err(native_error)?;
        if next.active_id == host.catalog.active_id {
            if let Some(engine) = slot.as_ref() { return Ok(engine.snapshot().await.into()); }
        }
        self.account_epoch.fetch_add(1, Ordering::AcqRel);
        self.stop_for_account_change(&mut slot).await?;
        self.ensure_open()?;
        let engine = Arc::new(Engine::initialize(next.directory(), host.profile.clone()).await.map_err(native_error)?);
        if let Err(error) = next.save() {
            engine.shutdown().await.map_err(native_error)?;
            return Err(native_error(error));
        }
        host.catalog = next;
        *self.active_engine.lock().map_err(|_| native_error("BRIDGE_LOCK_FAILED".into()))? = Some(Arc::downgrade(&engine));
        if self.closed.load(Ordering::Acquire) { engine.request_shutdown(); return Err(native_error("ENVIRONMENT_CLOSED".into())); }
        let snapshot = engine.snapshot().await.into();
        *slot = Some(engine);
        Ok(snapshot)
    }

    async fn logout_account(&self) -> Result<NativeLogoutResult> {
        let mut slot = self.engine.lock().await;
        self.ensure_open()?;
        let mut hosts = self.accounts.lock().await;
        let host = hosts.as_mut().ok_or_else(|| native_error("ENGINE_NOT_INITIALIZED".into()))?;
        let engine = slot.as_ref().ok_or_else(|| native_error("ENGINE_NOT_INITIALIZED".into()))?;
        self.account_epoch.fetch_add(1, Ordering::AcqRel);
        let remote_confirmed = engine.deregister_companion().await;
        self.stop_for_account_change(&mut slot).await?;
        let mut next = host.catalog.without_active();
        next.save().map_err(native_error)?;
        // Replace both recovery slots before removing credentials so a fallback
        // cannot revive an account that the user explicitly signed out of.
        next.save().map_err(native_error)?;
        host.catalog = next;
        let local_cleanup = host.catalog.cleanup_retired().await;
        self.ensure_open()?;
        let engine = Arc::new(Engine::initialize(host.catalog.directory(), host.profile.clone()).await.map_err(native_error)?);
        if self.closed.load(Ordering::Acquire) { engine.request_shutdown(); return Err(native_error("ENVIRONMENT_CLOSED".into())); }
        *self.active_engine.lock().map_err(|_| native_error("BRIDGE_LOCK_FAILED".into()))? = Some(Arc::downgrade(&engine));
        let snapshot = engine.snapshot().await.into();
        *slot = Some(engine);
        Ok(NativeLogoutResult { snapshot, remote_confirmed, local_cleanup })
    }

    async fn shutdown(&self) -> Result<()> {
        // Keep initialization serialized until the previous runtime has flushed/stopped.
        let mut slot = self.engine.lock().await;
        self.account_epoch.fetch_add(1, Ordering::AcqRel);
        let shutdown_result = if let Some(engine) = slot.as_ref() {
            engine.shutdown().await.map_err(native_error)
        } else {
            Ok(())
        };
        slot.take();
        self.active_engine
            .lock()
            .map_err(|_| native_error("BRIDGE_LOCK_FAILED".into()))?
            .take();
        // The engine's lease/reaper guards any remaining store owners after an error.
        // A closed engine must never be returned as the next initialized instance.
        shutdown_result
    }

    fn cleanup(&self) {
        self.closed.store(true, Ordering::Release);
        let video=self.platform_video.clone();
        let _=std::thread::Builder::new().name("wharmony-video-release".into()).spawn(move||video.close_all());
        if let Ok(active) = self.active_engine.lock() {
            if let Some(engine) = active.as_ref().and_then(Weak::upgrade) {
                engine.request_shutdown();
            }
        }
        // Never wait for an async task or a database on the ArkVM thread.
        if let Ok(mut slot) = self.engine.try_lock() {
            slot.take();
        }
    }
}

fn bridge_context(env: &Env) -> Result<BridgeRequest> {
    let key = env.raw() as usize;
    let environments = ENVIRONMENTS.get_or_init(|| SyncMutex::new(HashMap::new()));
    let mut registry = environments
        .lock()
        .map_err(|_| native_error("BRIDGE_LOCK_FAILED".into()))?;
    if let Some(context) = registry.get(&key) {
        return Ok(BridgeRequest { context: context.clone(), epoch: context.account_epoch.load(Ordering::Acquire) });
    }
    let context = Arc::new(BridgeContext::default());
    let cleanup_context = context.clone();
    env.add_env_cleanup_hook(key, move |key| {
        cleanup_context.cleanup();
        if let Some(registry) = ENVIRONMENTS.get() {
            if let Ok(mut contexts) = registry.lock() {
                contexts.remove(&key);
            }
        }
    })?;
    registry.insert(key, context.clone());
    Ok(BridgeRequest { context, epoch: 0 })
}

fn native_error(reason: String) -> Error {
    let status = if reason.starts_with("INVALID_") {
        Status::InvalidArg
    } else {
        Status::GenericFailure
    };
    Error::new(status, reason)
}

fn promise<T, F>(env: &Env, future: F) -> Result<PromiseRaw<'static, T>>
where
    T: 'static + Send + ToNapiValue,
    F: 'static + Send + Future<Output = Result<T>>,
{
    let pending = env.spawn_future(future)?;
    // This contains a VM-owned Promise handle, not a borrowed Rust value.
    Ok(PromiseRaw::new(env.raw(), pending.raw()))
}

#[napi(object)]
pub struct NativeEngineInfo {
    pub name: String,
    pub version: String,
    pub bridge_abi_version: u32,
    pub protocol_revision: String,
    pub target: String,
    pub pairing_available: bool,
}

#[napi(object)]
pub struct NativeDeviceProfile {
    pub manufacturer: String,
    pub model: String,
    pub os_name: String,
    pub os_version: String,
}

impl NativeDeviceProfile {
    fn into_engine(self) -> Result<DeviceProfile> {
        DeviceProfile::new(self.manufacturer, self.model, self.os_name, self.os_version)
            .map_err(native_error)
    }
}

#[napi(object)]
pub struct NativeAccountSnapshot {
    pub initialized: bool,
    pub linked: bool,
    pub connected: bool,
    pub phase: String,
    pub data_dir: String,
    pub qr_code: String,
    pub pairing_code: String,
    pub error_code: String,
    pub generation: u32,
}

#[napi(object)]
pub struct NativeLogoutResult {
    pub snapshot: NativeAccountSnapshot,
    pub remote_confirmed: bool,
    pub local_cleanup: bool,
}

impl From<AccountSnapshot> for NativeAccountSnapshot {
    fn from(snapshot: AccountSnapshot) -> Self {
        Self {
            initialized: snapshot.initialized,
            linked: snapshot.linked,
            connected: snapshot.connected,
            phase: snapshot.phase,
            data_dir: snapshot.data_dir,
            qr_code: snapshot.qr_code,
            pairing_code: snapshot.pairing_code,
            error_code: snapshot.error_code,
            generation: snapshot.generation,
        }
    }
}

#[napi]
pub fn get_engine_info() -> NativeEngineInfo {
    NativeEngineInfo {
        name: "Wharmony".into(),
        version: env!("CARGO_PKG_VERSION").into(),
        bridge_abi_version: wa_engine::BRIDGE_ABI_VERSION,
        protocol_revision: wa_engine::PROTOCOL_REVISION.into(),
        target: format!("{}-unknown-linux-ohos", std::env::consts::ARCH),
        pairing_available: true,
    }
}

#[napi(ts_return_type = "Promise<NativeAccountSnapshot>")]
pub fn initialize(
    env: Env,
    data_dir: String,
    device_profile: NativeDeviceProfile,
) -> Result<PromiseRaw<'static, NativeAccountSnapshot>> {
    let context = bridge_context(&env)?;
    promise(&env, async move {
        context.initialize(data_dir, device_profile).await
    })
}

#[napi(ts_return_type = "Promise<NativeAccountSnapshot>")]
pub fn get_snapshot(env: Env) -> Result<PromiseRaw<'static, NativeAccountSnapshot>> {
    let context = bridge_context(&env)?;
    promise(&env, async move {
        Ok(context.active().await?.snapshot().await.into())
    })
}

#[napi(ts_return_type = "Promise<NativeAccountSnapshot>")]
pub fn connect(env: Env) -> Result<PromiseRaw<'static, NativeAccountSnapshot>> {
    let context = bridge_context(&env)?;
    promise(&env, async move {
        context
            .active()
            .await?
            .connect()
            .await
            .map(Into::into)
            .map_err(native_error)
    })
}

#[napi(ts_return_type = "Promise<NativeAccountSnapshot>")]
pub fn begin_pairing(
    env: Env,
    phone_number: String,
) -> Result<PromiseRaw<'static, NativeAccountSnapshot>> {
    let context = bridge_context(&env)?;
    promise(&env, async move {
        context
            .active()
            .await?
            .begin_pairing(phone_number)
            .await
            .map(Into::into)
            .map_err(native_error)
    })
}

#[napi(ts_return_type = "Promise<NativeAccountSnapshot>")]
pub fn cancel_pairing(env: Env) -> Result<PromiseRaw<'static, NativeAccountSnapshot>> {
    let context = bridge_context(&env)?;
    promise(&env, async move {
        context
            .active()
            .await?
            .cancel_pairing()
            .await
            .map(Into::into)
            .map_err(native_error)
    })
}

#[napi(ts_return_type = "Promise<string>")]
pub fn list_accounts(env: Env) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move { context.list_accounts().await })
}

#[napi(ts_return_type = "Promise<NativeAccountSnapshot>")]
pub fn add_account(env: Env) -> Result<PromiseRaw<'static, NativeAccountSnapshot>> {
    let context = bridge_context(&env)?;
    promise(&env, async move { context.change_account(None).await })
}

#[napi(ts_return_type = "Promise<NativeAccountSnapshot>")]
pub fn switch_account(env: Env, account_id: String) -> Result<PromiseRaw<'static, NativeAccountSnapshot>> {
    let context = bridge_context(&env)?;
    promise(&env, async move { context.change_account(Some(account_id)).await })
}

#[napi(ts_return_type = "Promise<NativeLogoutResult>")]
pub fn logout_account(env: Env) -> Result<PromiseRaw<'static, NativeLogoutResult>> {
    let context = bridge_context(&env)?;
    promise(&env, async move { context.logout_account().await })
}

#[napi(ts_return_type = "Promise<string>")]
pub fn get_home_feed(env:Env,section:String,address:String,cursor:String,refresh:bool)->Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move{context.active().await?.home_feed(section,address,cursor,refresh).await.map_err(native_error)})
}
#[napi(ts_return_type = "Promise<string>")]
pub fn find_channel(env:Env,invite:String)->Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move{context.active().await?.find_channel(invite).await.map_err(native_error)})
}
#[napi(ts_return_type="Promise<string>")]
pub fn search_channels(env:Env,query:String,cursor:String)->Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move{context.active().await?.search_channels(query,cursor).await.map_err(native_error)})
}
#[napi(ts_return_type = "Promise<string>")]
pub fn perform_home_action(env:Env,action:String,target:String,body:String,options:String,operation:String)->Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move{context.active().await?.home_action(action,target,body,options,operation).await.map_err(native_error)})
}
#[napi(ts_return_type = "Promise<void>")]
pub fn mark_status_seen(env:Env,id:String)->Result<PromiseRaw<'static,()>> {
    let context=bridge_context(&env)?;
    promise(&env,async move{context.active().await?.mark_status_seen(id).await.map_err(native_error)})
}
#[napi(ts_return_type="Promise<string>")]
pub fn send_home_media(env:Env,action:String,target:String,body:String,options:String,content:String,data:napi_ohos::bindgen_prelude::ArrayBuffer<'_>,operation:String)->Result<PromiseRaw<'static,String>> {
    if data.len()>32*1024*1024||content.len()>65536{return Err(native_error("MEDIA_SIZE_LIMIT".into()));}
    let bytes=data.to_vec();let context=bridge_context(&env)?;
    promise(&env,async move{context.active().await?.send_home_media(action,target,body,options,content,bytes,operation).await.map_err(native_error)})
}
#[napi(ts_return_type="Promise<ArrayBuffer>")]
pub fn get_home_media(env:Env,scope:String,id:String,parent:String)->Result<PromiseRaw<'static,NativeMediaBytes>> {
    let context=bridge_context(&env)?;
    promise(&env,async move{context.active().await?.home_media(scope,id,parent).await.map(NativeMediaBytes).map_err(native_error)})
}
#[napi(ts_return_type="Promise<string>")]
pub fn get_home_entry(env:Env,scope:String,id:String,parent:String)->Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move{context.active().await?.home_entry(scope,id,parent).await.map_err(native_error)})
}
#[napi(ts_return_type="Promise<string>")]
pub fn prepare_call(env:Env,peer:String,video:bool,incoming:bool)->Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move{context.active().await?.prepare_call(peer,video,incoming).await.map_err(native_error)})
}
#[napi(ts_return_type="Promise<string>")]
pub fn start_call(env:Env,token:String)->Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move{context.active().await?.start_call(token).await.map_err(native_error)})
}
#[napi(ts_return_type="Promise<string>")]
pub fn get_call_snapshot(env:Env)->Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move{context.active().await?.call_snapshot().await.map_err(native_error)})
}
#[napi(ts_return_type="Promise<string>")]
pub fn control_call(env:Env,token:String,action:String)->Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move{context.active().await?.control_call(token,action).await.map_err(native_error)})
}
#[napi(ts_return_type="Promise<void>")]
pub fn push_call_audio(env:Env,token:String,data:napi_ohos::bindgen_prelude::ArrayBuffer<'_>)->Result<PromiseRaw<'static,()>> {
    if data.len()>65536{return Err(native_error("INVALID_CALL_AUDIO".into()));}
    let bytes=data.to_vec();let context=bridge_context(&env)?;
    promise(&env,async move{context.active().await?.push_call_audio(token,bytes).map_err(native_error)})
}
#[napi(ts_return_type="Promise<ArrayBuffer>")]
pub fn pull_call_audio(env:Env,token:String)->Result<PromiseRaw<'static,NativeMediaBytes>> {
    let context=bridge_context(&env)?;
    promise(&env,async move{context.active().await?.pull_call_audio(token).map(NativeMediaBytes).map_err(native_error)})
}
#[napi(ts_return_type="Promise<void>")]
pub fn push_call_video(env:Env,token:String,data:napi_ohos::bindgen_prelude::ArrayBuffer<'_>)->Result<PromiseRaw<'static,()>> {
    if data.len()>2*1024*1024{return Err(native_error("INVALID_CALL_VIDEO".into()));}
    let bytes=data.to_vec();let context=bridge_context(&env)?;
    promise(&env,async move{context.active().await?.push_call_video(token,bytes).map_err(native_error)})
}
/// Binary frame: orientation byte, RTP timestamp u32 LE, keyframe byte, H.264 AU.
#[napi(ts_return_type="Promise<ArrayBuffer>")]
pub fn pull_call_video(env:Env,token:String)->Result<PromiseRaw<'static,NativeMediaBytes>> {
    let context=bridge_context(&env)?;
    promise(&env,async move{
        let frame=context.active().await?.pull_call_video(token).map_err(native_error)?;
        let mut bytes=Vec::new();if let Some(frame)=frame{bytes.push(frame.orientation);bytes.extend_from_slice(&frame.timestamp.to_le_bytes());bytes.push(u8::from(frame.keyframe));bytes.extend_from_slice(&frame.data);}
        Ok(NativeMediaBytes(bytes))
    })
}

#[napi(ts_return_type="Promise<string>")]
pub fn open_call_video(env:Env,surface:String,width:i32,height:i32,fps:i32)->Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move{
        context.active().await?;
        let surface=surface.parse::<u64>().map_err(|_|native_error("INVALID_VIDEO_SURFACE".into()))?;
        let host=context.platform_video.clone();
        let(handle,camera)=tokio::task::spawn_blocking(move||host.open(surface,width,height,fps)).await.map_err(|_|native_error("CALL_VIDEO_SETUP_FAILED".into()))?.map_err(native_error)?;
        if let Err(error)=context.active().await{context.platform_video.close(handle);return Err(error);}
        Ok(format!("{{\"handle\":\"{handle}\",\"surface\":\"{camera}\"}}"))
    })
}
#[napi(ts_return_type="Promise<void>")]
pub fn close_call_video(env:Env,handle:String)->Result<PromiseRaw<'static,()>> {
    let context=bridge_context(&env)?;
    promise(&env,async move{let id=handle.parse::<u64>().map_err(|_|native_error("INVALID_VIDEO_SURFACE".into()))?;
        let host=context.platform_video.clone();tokio::task::spawn_blocking(move||host.close(id)).await.map_err(|_|native_error("CALL_VIDEO_RELEASE_FAILED".into()))?;Ok(())})
}
#[napi(ts_return_type="Promise<ArrayBuffer>")]
pub fn read_camera_video(env:Env,handle:String)->Result<PromiseRaw<'static,NativeMediaBytes>> {
    let context=bridge_context(&env)?;
    promise(&env,async move{context.active().await?;let id=handle.parse::<u64>().map_err(|_|native_error("INVALID_VIDEO_SURFACE".into()))?;context.platform_video.read(id).map(NativeMediaBytes).map_err(native_error)})
}
#[napi(ts_return_type="Promise<void>")]
pub fn write_remote_video(env:Env,handle:String,data:napi_ohos::bindgen_prelude::ArrayBuffer<'_>)->Result<PromiseRaw<'static,()>> {
    if data.len()>2*1024*1024+6{return Err(native_error("INVALID_CALL_VIDEO".into()));}
    let context=bridge_context(&env)?;let bytes=data.to_vec();
    promise(&env,async move{context.active().await?;let id=handle.parse::<u64>().map_err(|_|native_error("INVALID_VIDEO_SURFACE".into()))?;context.platform_video.write(id,&bytes).map_err(native_error)})
}
#[napi(ts_return_type="Promise<void>")]
pub fn request_camera_keyframe(env:Env,handle:String)->Result<PromiseRaw<'static,()>> {
    let context=bridge_context(&env)?;
    promise(&env,async move{context.active().await?;let id=handle.parse::<u64>().map_err(|_|native_error("INVALID_VIDEO_SURFACE".into()))?;context.platform_video.keyframe(id).map_err(native_error)})
}

#[napi]
pub fn normalize_address(address: String) -> Result<String> {
    wa_engine::normalize_address(&address).map_err(native_error)
}

#[napi(ts_return_type = "Promise<string>")]
pub fn chat_revision(env: Env) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move {
        context
            .active()
            .await?
            .chat_revision()
            .await
            .map_err(native_error)
    })
}
#[napi(ts_return_type = "Promise<string>")]
pub fn list_chats(
    env: Env,
    query: String,
    filter: String,
    cursor: String,
    limit: u32,
) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move {
        context
            .active()
            .await?
            .list_chats(query, filter, cursor, limit)
            .await
            .map_err(native_error)
    })
}
#[napi(ts_return_type = "Promise<string>")]
pub fn list_messages(
    env: Env,
    address: String,
    cursor: String,
    limit: u32,
) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move {
        context
            .active()
            .await?
            .list_messages(address, cursor, limit)
            .await
            .map_err(native_error)
    })
}
#[napi(ts_return_type = "Promise<string>")]
pub fn open_chat(env: Env, address: String) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move {
        context
            .active()
            .await?
            .open_chat(address)
            .await
            .map_err(native_error)
    })
}
#[napi(ts_return_type = "Promise<void>")]
pub fn save_draft(env: Env, address: String, body: String) -> Result<PromiseRaw<'static, ()>> {
    let context = bridge_context(&env)?;
    promise(&env, async move {
        context
            .active()
            .await?
            .save_draft(address, body)
            .await
            .map_err(native_error)
    })
}
#[napi(ts_return_type = "Promise<void>")]
pub fn mark_chat_read(env: Env, address: String) -> Result<PromiseRaw<'static, ()>> {
    let context = bridge_context(&env)?;
    promise(&env, async move {
        context
            .active()
            .await?
            .mark_chat_read(address)
            .await
            .map_err(native_error)
    })
}
#[napi(ts_return_type = "Promise<string>")]
pub fn send_text(
    env: Env,
    address: String,
    body: String,
    operation: String,
) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move {
        context
            .active()
            .await?
            .send_text(address, body, operation)
            .await
            .map_err(native_error)
    })
}
#[napi(ts_return_type = "Promise<void>")]
pub fn retry_message(env: Env, address: String, id: String) -> Result<PromiseRaw<'static, ()>> {
    let context = bridge_context(&env)?;
    promise(&env, async move {
        context
            .active()
            .await?
            .retry_message(address, id)
            .await
            .map_err(native_error)
    })
}

#[napi(ts_return_type = "Promise<string>")]
pub fn get_own_profile(env: Env) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move {
        context.active().await?.own_profile().await.map_err(native_error)
    })
}

#[napi(ts_return_type = "Promise<string>")]
pub fn set_profile_name(env: Env, value: String) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move {
        context.active().await?.set_profile_name(value).await.map_err(native_error)
    })
}

#[napi(ts_return_type = "Promise<void>")]
pub fn sync_profile_name(env: Env, value: String) -> Result<PromiseRaw<'static, ()>> {
    let context = bridge_context(&env)?;
    promise(&env, async move {
        context.active().await?.sync_profile_name(value).await.map_err(native_error)
    })
}

#[napi(ts_return_type = "Promise<string>")]
pub fn set_profile_about(env: Env, value: String) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move {
        context.active().await?.set_profile_about(value).await.map_err(native_error)
    })
}

#[napi(ts_return_type = "Promise<string>")]
pub fn get_privacy_settings(env: Env) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move {
        context.active().await?.privacy_settings().await.map_err(native_error)
    })
}

#[napi(ts_return_type = "Promise<string>")]
pub fn set_privacy_setting(env: Env, category: String, value: String) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move {
        context.active().await?.set_privacy_setting(category, value).await.map_err(native_error)
    })
}

#[napi(ts_return_type = "Promise<string>")]
pub fn get_blocked_contacts(env: Env) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move {
        context.active().await?.blocked_contacts().await.map_err(native_error)
    })
}

#[napi(ts_return_type = "Promise<string>")]
pub fn set_contact_blocked(env: Env, address: String, blocked: bool) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move {
        context.active().await?.set_contact_blocked(address, blocked).await.map_err(native_error)
    })
}

#[napi(ts_return_type = "Promise<string>")]
pub fn get_linked_devices(env: Env) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move {
        context.active().await?.linked_devices().await.map_err(native_error)
    })
}

#[napi(ts_return_type = "Promise<void>")]
pub fn shutdown(env: Env) -> Result<PromiseRaw<'static, ()>> {
    let context = bridge_context(&env)?;
    promise(&env, async move { context.shutdown().await })
}

#[napi(ts_return_type = "Promise<string>")]
pub fn get_chat_lists(env: Env) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move { context.active().await?.chat_lists().await.map_err(native_error) })
}

#[napi(ts_return_type = "Promise<string>")]
pub fn get_chat_list_members(env: Env, id: String) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move { context.active().await?.chat_list_members(id).await.map_err(native_error) })
}

#[napi(ts_return_type = "Promise<string>")]
pub fn save_chat_list(env: Env, id: String, name: String, members: String) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move { context.active().await?.save_chat_list(id, name, members).await.map_err(native_error) })
}

#[napi(ts_return_type = "Promise<void>")]
pub fn delete_chat_list(env: Env, id: String) -> Result<PromiseRaw<'static, ()>> {
    let context = bridge_context(&env)?;
    promise(&env, async move { context.active().await?.delete_chat_list(id).await.map_err(native_error) })
}

#[napi(ts_return_type = "Promise<string>")]
pub fn get_chat_statistics(env: Env) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move { context.active().await?.chat_statistics().await.map_err(native_error) })
}

#[napi(ts_return_type = "Promise<string>")]
pub fn export_conversation(env: Env, address: String) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move { context.active().await?.export_conversation(address).await.map_err(native_error) })
}

#[napi(ts_return_type = "Promise<string>")]
pub fn get_notification_events(env: Env) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move { context.active().await?.notification_events().await.map_err(native_error) })
}

#[napi(ts_return_type = "Promise<void>")]
pub fn acknowledge_notifications(env: Env, ids: String) -> Result<PromiseRaw<'static, ()>> {
    let context = bridge_context(&env)?;
    promise(&env, async move { context.active().await?.acknowledge_notifications(ids).await.map_err(native_error) })
}

#[napi(ts_return_type = "Promise<string>")]
pub fn get_own_photo(env: Env) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move { context.active().await?.own_photo().await.map_err(native_error) })
}

#[napi(ts_return_type = "Promise<string>")]
pub fn get_chat_photo(env: Env, address: String) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move { context.active().await?.chat_photo(address).await.map_err(native_error) })
}

#[napi(ts_return_type = "Promise<string>")]
pub fn remove_profile_photo(env: Env) -> Result<PromiseRaw<'static, String>> {
    let context = bridge_context(&env)?;
    promise(&env, async move { context.active().await?.remove_profile_photo().await.map_err(native_error) })
}

#[napi(ts_return_type = "Promise<string>")]
pub fn set_profile_photo(env: Env, data: napi_ohos::bindgen_prelude::ArrayBuffer<'_>) -> Result<PromiseRaw<'static, String>> {
    if data.len() > 1024*1024 { return Err(native_error("INVALID_PROFILE_PHOTO".into())); }
    // Copy on the JS thread. No borrowed VM memory enters the Rust future.
    let owned = data.to_vec();
    let context = bridge_context(&env)?;
    promise(&env, async move { context.active().await?.set_profile_photo(owned).await.map_err(native_error) })
}

#[napi(ts_return_type = "Promise<string>")]
pub fn get_status_audience(env: Env, refresh: bool) -> Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move { context.active().await?.status_audience(refresh).await.map_err(native_error) })
}
#[napi(ts_return_type = "Promise<string>")]
pub fn set_status_audience(env: Env, token: String, mode: String, users: String) -> Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move { context.active().await?.set_status_audience(token,mode,users).await.map_err(native_error) })
}

/// Own the bytes across the worker future; create the ArrayBuffer only on the
/// VM's resolve thread. No borrowed ArkVM memory enters Rust protocol work.
pub struct NativeMediaBytes(Vec<u8>);
impl ToNapiValue for NativeMediaBytes {
    unsafe fn to_napi_value(env:napi_ohos::sys::napi_env,value:Self)->Result<napi_ohos::sys::napi_value> {
        let env=Env::from_raw(env);
        let buffer=napi_ohos::bindgen_prelude::ArrayBuffer::from_data(&env,value.0)?;
        Ok(buffer.raw())
    }
}

#[napi(ts_return_type="Promise<string>")]
pub fn send_content(env:Env,address:String,content:String,data:napi_ohos::bindgen_prelude::ArrayBuffer<'_>,operation:String)->Result<PromiseRaw<'static,String>> {
    if data.len()>32*1024*1024 {return Err(native_error("MEDIA_SIZE_LIMIT".into()));}
    let owned=data.to_vec();
    let context=bridge_context(&env)?;
    promise(&env,async move {context.active().await?.send_content(address,content,owned,operation).await.map_err(native_error)})
}
#[napi(ts_return_type="Promise<ArrayBuffer>")]
pub fn get_message_media(env:Env,address:String,row_id:String)->Result<PromiseRaw<'static,NativeMediaBytes>> {
    let context=bridge_context(&env)?;
    promise(&env,async move {context.active().await?.message_media(address,row_id).await.map(NativeMediaBytes).map_err(native_error)})
}
#[napi(ts_return_type="Promise<string>")]
pub fn get_conversation_details(env:Env,address:String)->Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move {context.active().await?.conversation_details(address).await.map_err(native_error)})
}
#[napi(ts_return_type="Promise<string>")]
pub fn query_messages(env:Env,address:String,query:String,category:String,cursor:String,limit:u32)->Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move {context.active().await?.query_messages(address,query,category,cursor,limit).await.map_err(native_error)})
}
#[napi(ts_return_type="Promise<void>")]
pub fn set_message_starred(env:Env,address:String,row_id:String,starred:bool)->Result<PromiseRaw<'static,()>> {
    let context=bridge_context(&env)?;
    promise(&env,async move {context.active().await?.set_message_starred(address,row_id,starred).await.map_err(native_error)})
}
#[napi(ts_return_type="Promise<void>")]
pub fn set_conversation_muted(env:Env,address:String,until:f64)->Result<PromiseRaw<'static,()>> {
    let context=bridge_context(&env)?;
    promise(&env,async move {context.active().await?.set_conversation_muted(address,until).await.map_err(native_error)})
}
#[napi(ts_return_type="Promise<void>")]
pub fn set_conversation_favorite(env:Env,address:String,favorite:bool)->Result<PromiseRaw<'static,()>> {
    let context=bridge_context(&env)?;
    promise(&env,async move {context.active().await?.set_conversation_favorite(address,favorite).await.map_err(native_error)})
}
#[napi(ts_return_type="Promise<string>")]
pub fn rename_conversation(env:Env,address:String,name:String)->Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move {context.active().await?.rename_conversation(address,name).await.map_err(native_error)})
}
#[napi(ts_return_type="Promise<void>")]
pub fn clear_conversation(env:Env,address:String,keep_starred:bool)->Result<PromiseRaw<'static,()>> {
    let context=bridge_context(&env)?;
    promise(&env,async move {context.active().await?.clear_conversation(address,keep_starred).await.map_err(native_error)})
}
#[napi(ts_return_type="Promise<string>")]
pub fn get_conversation_privacy(env:Env,address:String)->Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move {context.active().await?.get_conversation_privacy(address).await.map_err(native_error)})
}
#[napi(ts_return_type="Promise<string>")]
pub fn set_conversation_privacy(env:Env,address:String,setting:String,value:String)->Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move {context.active().await?.set_conversation_privacy(address,setting,value).await.map_err(native_error)})
}
#[napi(ts_return_type="Promise<string>")]
pub fn report_conversation(env:Env,address:String)->Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move {context.active().await?.report_conversation(address).await.map_err(native_error)})
}

#[napi(ts_return_type="Promise<string>")]
pub fn reply_text(env:Env,address:String,row_id:String,body:String,operation:String)->Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move {context.active().await?.reply_text(address,row_id,body,operation).await.map_err(native_error)})
}
#[napi(ts_return_type="Promise<string>")]
pub fn forward_message(env:Env,address:String,row_id:String,destination:String,operation:String)->Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move {context.active().await?.forward_message(address,row_id,destination,operation).await.map_err(native_error)})
}
#[napi(ts_return_type="Promise<string>")]
pub fn act_on_message(env:Env,address:String,row_id:String,action:String,value:String,operation:String)->Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move {context.active().await?.act_on_message(address,row_id,action,value,operation).await.map_err(native_error)})
}
#[napi(ts_return_type="Promise<string>")]
pub fn refresh_message_rows(env:Env,address:String,rows:String)->Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move {context.active().await?.refresh_message_rows(address,rows).await.map_err(native_error)})
}
#[napi(ts_return_type="Promise<string>")]
pub fn list_starred_messages(env:Env,query:String,cursor:String,limit:u32)->Result<PromiseRaw<'static,String>> {
    let context=bridge_context(&env)?;
    promise(&env,async move {context.active().await?.list_starred_messages(query,cursor,limit).await.map_err(native_error)})
}
