//! Settings use the authenticated pinned client. No UI-side copy is authoritative.
use crate::{AccountLease, Engine, SharedState, lock_state};
use tokio::sync::OwnedMutexGuard;
use serde::Serialize;
use std::future::Future;
use std::sync::Arc;
use whatsapp_rust::{ProfilePictureLookup, ProfilePictureRequest, ProfilePictureTarget, ProfilePictureType};
use std::time::Duration;
use whatsapp_rust::features::PushNameOutcome;
use whatsapp_rust::wacore::iq::privacy::{PrivacyCategory, PrivacyValue};
use whatsapp_rust::{Client, Jid, AppStateResyncMode, WAPatchName};
use whatsapp_rust::buffa::EnumValue;
use whatsapp_rust::waproto::whatsapp as wa;
type AudienceAction = wa::sync_action_value::StatusPrivacyAction;
type AudienceMode = wa::sync_action_value::status_privacy_action::StatusDistributionMode;

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct OwnProfile {
    phone: String,
    name: String,
    about: Option<String>,
    username: Option<String>,
    name_sync_pending: bool,
}

#[derive(Serialize)]
struct PrivacyRow {
    category: String,
    value: String,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct NameResult {
    name: String,
    sync_pending: bool,
}

#[derive(Serialize)]
struct BlockedRow {
    address: String,
}

fn encode<T: Serialize>(value: &T) -> Result<String, String> {
    serde_json::to_string(value).map_err(|_| "SETTINGS_SERIALIZATION_FAILED".into())
}

async fn request<T, E, F>(future: F, failure: &'static str) -> Result<T, String>
where
    F: Future<Output = Result<T, E>>,
{
    tokio::time::timeout(Duration::from_secs(20), future)
        .await
        .map_err(|_| "SETTINGS_REQUEST_TIMEOUT".to_string())?
        .map_err(|_| failure.to_string())
}

fn spawn_settings_work<T, F>(executor: &tokio::runtime::Handle, lease: Arc<AccountLease>, guard: OwnedMutexGuard<()>, work: F) -> tokio::task::JoinHandle<Result<T,String>>
where T: Send + 'static, F: Future<Output=Result<T,String>> + Send + 'static {
    executor.spawn(async move {
        let _lease = lease;
        let _guard = guard;
        work.await
    })
}
async fn observe_settings_work<T: Send + 'static>(mut task: tokio::task::JoinHandle<Result<T,String>>, duration: Duration) -> Result<T,String> {
    // A UI deadline detaches, rather than aborting, a collection mutation.
    match tokio::time::timeout(duration, &mut task).await {
        Ok(result) => result.map_err(|_| "SETTINGS_REQUEST_FAILED".to_string())?,
        Err(_) => Err("SETTINGS_OPERATION_PENDING".into()),
    }
}

fn privacy_pair(category: &str, value: &str) -> Result<(PrivacyCategory, PrivacyValue), String> {
    let category = PrivacyCategory::from(category);
    let value = PrivacyValue::from(value);
    if matches!(category, PrivacyCategory::Other(_))
        || matches!(value, PrivacyValue::Other(_) | PrivacyValue::ContactBlacklist)
        || !category.is_valid_value(&value)
    {
        return Err("INVALID_PRIVACY_SETTING".into());
    }
    // Exclusion lists require a separate conflict-checked editor, not an empty list.
    Ok((category, value))
}

#[derive(Serialize)]
#[serde(rename_all="camelCase")]
struct AudienceList { id: String, name: String, selected: bool, users: Vec<String> }
#[derive(Serialize)]
#[serde(rename_all="camelCase")]
struct StatusAudience { observed: bool, mode: i32, users: Vec<String>, lists: Vec<AudienceList>, editable: bool, token: String }
fn audience_mode(mode: &EnumValue<AudienceMode>) -> i32 {
    match mode { EnumValue::Known(value) => *value as i32, EnumValue::Unknown(value) => *value }
}
pub(crate) fn audience_token(action: &AudienceAction) -> Result<String,String> {
    let bytes = whatsapp_rust::waproto::codec::status_privacy_action_to_vec(action);
    if bytes.len() > 65536 { return Err("STATUS_AUDIENCE_TOO_LARGE".into()); }
    let mut token = String::with_capacity(bytes.len()*2);
    use std::fmt::Write;
    for byte in bytes { write!(&mut token,"{byte:02x}").map_err(|_| "SETTINGS_SERIALIZATION_FAILED")?; }
    Ok(token)
}
fn audience_model(action: Option<&AudienceAction>) -> Result<StatusAudience,String> {
    let Some(action) = action else { return Ok(StatusAudience { observed:false,mode:-1,users:vec![],lists:vec![],editable:false,token:String::new() }); };
    let mode = action.mode.as_ref().map(audience_mode).unwrap_or(-1);
    let editable = (0..=2).contains(&mode) && action.custom_lists.is_empty() && action.modes.len() <= 1 &&
        action.modes.iter().all(|value| audience_mode(value)==mode) && action.user_jid.len() <= 1000;
    Ok(StatusAudience { observed:true,mode,users:action.user_jid.clone(),editable,token:audience_token(action)?,
        lists:action.custom_lists.iter().map(|row|AudienceList { id:row.list_id.clone().unwrap_or_default(),name:row.name.clone().unwrap_or_default(),
            selected:row.is_selected.unwrap_or(false),users:row.user_jid.clone() }).collect() })
}
fn audience_edit(prior: &AudienceAction, token: &str, mode: &str, users: Vec<String>) -> Result<AudienceAction,String> {
    if !audience_model(Some(prior))?.editable { return Err("STATUS_AUDIENCE_FORMAT_UNSUPPORTED".into()); }
    if token.len()>131072 || audience_token(prior)?!=token { return Err("STATUS_AUDIENCE_CHANGED".into()); }
    let mode = match mode { "only"=>AudienceMode::ALLOW_LIST,"except"=>AudienceMode::DENY_LIST,"contacts"=>AudienceMode::CONTACTS,
        _=>return Err("INVALID_STATUS_AUDIENCE".into()) };
    if users.len()>1000 { return Err("INVALID_STATUS_AUDIENCE".into()); }
    let mut selected = Vec::new();
    let mut seen = std::collections::HashSet::new();
    for address in users {
        let jid=crate::chat::chat_address(&address)?.parse::<Jid>().map_err(|_| "INVALID_STATUS_AUDIENCE")?.to_non_ad();
        if !(jid.is_pn() || jid.is_lid()) { return Err("INVALID_STATUS_AUDIENCE".into()); }
        let value=jid.to_string(); if seen.insert(value.clone()) { selected.push(value); }
    }
    // Preserve synced cross-posting fields. New multi-audience/custom-list
    // formats are read-only rather than being flattened into a legacy list.
    let mut next=prior.clone(); next.mode=Some(mode.into()); next.user_jid=selected;
    if !next.modes.is_empty() { next.modes=vec![mode.into()]; }
    Ok(next)
}
async fn sync_audience(client: &Client) -> Result<(),String> {
    // The owner worker (not a cancelable UI timeout) drives this apply through
    // completion. Incremental sync never resets a collection or credentials.
    let report=client.resync_app_state([WAPatchName::RegularHigh],AppStateResyncMode::Incremental).await
        .map_err(|_| "STATUS_AUDIENCE_SYNC_FAILED".to_string())?;
    if report.synced.contains(&WAPatchName::RegularHigh) && report.all_synced() { Ok(()) }
    else { Err("STATUS_AUDIENCE_SYNC_INCOMPLETE".into()) }
}

fn profile_text(value: &str, max: usize, allow_empty: bool) -> Result<(), String> {
    if (!allow_empty && value.trim().is_empty())
        || value.chars().count() > max
        || value.chars().any(char::is_control)
    {
        return Err("INVALID_PROFILE_TEXT".into());
    }
    Ok(())
}

#[derive(serde::Serialize)]
struct PhotoResult { state: String, id: String, url: String }

impl Engine {
    pub async fn status_audience(&self, refresh: bool) -> Result<String,String> {
        let guard=self.settings_guard()?;
        let (client,generation)=self.settings_client()?;
        if !refresh { return encode(&audience_model(client.status().audience().as_deref())?); }
        let shared=self.state.clone();
        self.settings_task(guard,async move {
            sync_audience(&client).await?; settings_current_state(&shared,&client,generation)?;
            encode(&audience_model(client.status().audience().as_deref())?)
        }).await
    }
    pub async fn set_status_audience(&self, token: String, mode: String, users: String) -> Result<String,String> {
        if users.len()>100000 || token.len()>131072 { return Err("INVALID_STATUS_AUDIENCE".into()); }
        let users:Vec<String>=serde_json::from_str(&users).map_err(|_| "INVALID_STATUS_AUDIENCE")?;
        let guard=self.settings_guard()?;
        let (client,generation)=self.settings_client()?;
        let shared=self.state.clone();
        self.settings_task(guard,async move {
            // Refresh before comparing the edit token, so an already-observed
            // primary-device change is never overwritten by an old screen.
            sync_audience(&client).await?; settings_current_state(&shared,&client,generation)?;
            let prior=client.status().audience().ok_or("STATUS_AUDIENCE_NOT_OBSERVED")?;
            let next=audience_edit(&prior,&token,&mode,users)?;
            let desired=audience_token(&next)?;
            let value=wa::SyncActionValue { status_privacy:Some(next).into(),timestamp:Some(crate::chat::now()),..Default::default() };
            client.send_app_state_action(&whatsapp_rust::wacore::appstate::schemas::STATUS_PRIVACY,&[],&value).await
                .map_err(|_| "STATUS_AUDIENCE_WRITE_FAILED".to_string())?;
            settings_current_state(&shared,&client,generation)?;
            sync_audience(&client).await.map_err(|_| "SETTINGS_SAVED_REFRESH_FAILED".to_string())?;
            settings_current_state(&shared,&client,generation)?;
            let actual=client.status().audience().ok_or("SETTINGS_SAVE_NOT_CONFIRMED")?;
            if audience_token(&actual)?!=desired { return Err("SETTINGS_SAVE_NOT_CONFIRMED".into()); }
            encode(&audience_model(Some(&actual))?)
        }).await
    }
    pub(crate) fn settings_guard(&self) -> Result<OwnedMutexGuard<()>, String> {
        self.settings_operation.clone().try_lock_owned().map_err(|_| "SETTINGS_OPERATION_PENDING".into())
    }
    pub(crate) async fn settings_task<T, F>(&self, guard: OwnedMutexGuard<()>, work: F) -> Result<T, String>
    where T: Send + 'static, F: Future<Output=Result<T,String>> + Send + 'static {
        let task = spawn_settings_work(&self.executor, self.lease.clone(), guard, work);
        observe_settings_work(task, Duration::from_secs(20)).await
    }

    fn name_sync_pending(&self, name: &str) -> bool {
        self.pending_profile_name.lock().unwrap_or_else(|e|e.into_inner()).as_deref() == Some(name)
    }
    async fn profile_photo_lookup(&self, client: &Arc<Client>, generation: u32) -> Result<PhotoResult, String> {
        let own = client.pn().ok_or("ACCOUNT_NOT_LINKED")?.to_non_ad();
        let result = request(client.pictures().lookup(ProfilePictureRequest::new(ProfilePictureTarget::Contact(&own), ProfilePictureType::Full)), "PROFILE_PHOTO_READ_FAILED").await?;
        self.settings_current(client, generation)?;
        match result {
            ProfilePictureLookup::Found(photo) => Ok(PhotoResult { state: "found".into(), id: photo.id, url: photo.url }),
            ProfilePictureLookup::NotFound => Ok(PhotoResult { state: "absent".into(), id: String::new(), url: String::new() }),
            _ => Err("PROFILE_PHOTO_READ_INCOMPLETE".into()),
        }
    }
    pub async fn own_photo(&self) -> Result<String, String> {
        let (client, generation) = self.settings_client()?;
        encode(&self.profile_photo_lookup(&client, generation).await?)
    }
    pub async fn chat_photo(&self, address: String) -> Result<String, String> {
        let canonical = crate::chat::chat_address(&address)?;
        self.ensure_chat_access().await?;
        let canonical = self.chat.store.resolve(canonical).await?;
        let mut jid = canonical.parse::<Jid>().map_err(|_| "INVALID_ADDRESS")?;
        let (client, generation) = self.settings_client()?;
        if jid.is_pn() {
            if let Some(entry) = request(client.get_lid_pn_entry(&jid), "CHAT_IDENTITY_LOOKUP_FAILED").await? {
                jid = format!("{}@lid", entry.lid).parse::<Jid>().map_err(|_| "INVALID_ADDRESS")?;
            }
        }
        let target = if canonical.ends_with("@g.us") {
            ProfilePictureTarget::Group(&jid)
        } else {
            ProfilePictureTarget::Contact(&jid)
        };
        let result = request(
            client.pictures().lookup(ProfilePictureRequest::new(target, ProfilePictureType::Preview)),
            "CHAT_PHOTO_READ_FAILED",
        ).await?;
        self.settings_current(&client, generation)?;
        match result {
            ProfilePictureLookup::Found(photo) => Ok(encode(&PhotoResult {
                state: "found".into(), id: photo.id, url: photo.url,
            })?),
            ProfilePictureLookup::NotFound => Ok(encode(&PhotoResult {
                state: "absent".into(), id: String::new(), url: String::new(),
            })?),
            ProfilePictureLookup::NotAuthorized => Ok(encode(&PhotoResult {
                state: "hidden".into(), id: String::new(), url: String::new(),
            })?),
            _ => Ok(encode(&PhotoResult {
                state: "unavailable".into(), id: String::new(), url: String::new(),
            })?),
        }
    }
    pub async fn set_profile_photo(&self, data: Vec<u8>) -> Result<String, String> {
        if data.len() > 1024*1024 || data.len() < 4 || !data.starts_with(&[0xff,0xd8]) || !data.ends_with(&[0xff,0xd9]) {
            return Err("INVALID_PROFILE_PHOTO".into());
        }
        let _operation = self.settings_guard()?;
        let (client, generation) = self.settings_client()?;
        let result = request(client.profile().set_profile_picture(data), "PROFILE_PHOTO_WRITE_FAILED").await?;
        self.settings_current(&client, generation)?;
        let read = self.profile_photo_lookup(&client, generation).await.map_err(|_| "SETTINGS_SAVED_REFRESH_FAILED".to_string())?;
        if read.state != "found" || read.id != result.id { return Err("SETTINGS_SAVE_NOT_CONFIRMED".into()); }
        encode(&read)
    }
    pub async fn remove_profile_photo(&self) -> Result<String, String> {
        let _operation = self.settings_guard()?;
        let (client, generation) = self.settings_client()?;
        request(client.profile().remove_profile_picture(), "PROFILE_PHOTO_WRITE_FAILED").await?;
        self.settings_current(&client, generation)?;
        let read = self.profile_photo_lookup(&client, generation).await.map_err(|_| "SETTINGS_SAVED_REFRESH_FAILED".to_string())?;
        if read.state != "absent" { return Err("SETTINGS_SAVE_NOT_CONFIRMED".into()); }
        encode(&read)
    }
    pub(crate) fn settings_client(&self) -> Result<(Arc<Client>, u32), String> {
        self.ensure_open()?;
        let state = lock_state(&self.state);
        if !state.snapshot.linked { return Err("ACCOUNT_NOT_LINKED".into()); }
        let client = state.runtime.as_ref().map(|runtime| runtime.client.clone())
            .ok_or("ACCOUNT_OFFLINE")?;
        if !client.is_session_ready() || client.shutdown_signal().is_fired() || state.revoked {
            return Err("ACCOUNT_OFFLINE".into());
        }
        Ok((client, state.snapshot.generation))
    }

    pub(crate) fn settings_current(&self, client: &Arc<Client>, generation: u32) -> Result<(), String> {
        settings_current_state(&self.state, client, generation)
    }
}

pub(crate) fn settings_current_state(shared: &SharedState, client: &Arc<Client>, generation: u32) -> Result<(), String> {
        let state = lock_state(shared);
        if !state.accepts(generation) || !state.snapshot.linked || state.revoked
            || !state.runtime.as_ref().is_some_and(|runtime| Arc::ptr_eq(&runtime.client, client))
        {
            return Err("SETTINGS_SESSION_CHANGED".into());
        }
        Ok(())
}

impl Engine {
    pub async fn own_profile(&self) -> Result<String, String> {
        let _read_guard = self.settings_guard()?;
        let (client, generation) = self.settings_client()?;
        let pn = client.pn().ok_or("ACCOUNT_NOT_LINKED")?.to_non_ad();
        let info = request(client.contacts().get_user_info(std::slice::from_ref(&pn)), "PROFILE_READ_FAILED").await?;
        self.settings_current(&client, generation)?;
        let row = info.get(&pn).ok_or("PROFILE_READ_INCOMPLETE")?;
        if row.status_error.is_some() { return Err("PROFILE_READ_INCOMPLETE".into()); }
        encode(&OwnProfile { phone: pn.user.to_string(), name: client.push_name(), about: row.status.clone(),
            username: row.username.as_ref().map(ToString::to_string), name_sync_pending: self.name_sync_pending(&client.push_name()) })
    }

    pub async fn set_profile_name(&self, value: String) -> Result<String, String> {
        profile_text(&value, 25, false)?;
        let guard = self.settings_guard()?;
        let (client, generation) = self.settings_client()?;
        let shared = self.state.clone(); let pending = self.pending_profile_name.clone();
        self.settings_task(guard, async move {
            let outcome = client.profile().set_push_name(&value).await.map_err(|_| "PROFILE_NAME_WRITE_FAILED".to_string())?;
            settings_current_state(&shared, &client, generation)?;
            let sync_pending = !matches!(outcome, PushNameOutcome::Synced);
            let name = client.push_name();
            *pending.lock().unwrap_or_else(|e|e.into_inner()) = if sync_pending { Some(name.clone()) } else { None };
            encode(&NameResult { name, sync_pending })
        }).await
    }

    pub async fn sync_profile_name(&self, value: String) -> Result<(), String> {
        profile_text(&value, 25, false)?;
        let guard = self.settings_guard()?;
        let (client, generation) = self.settings_client()?;
        if client.push_name() != value { return Err("PROFILE_NAME_CHANGED".into()); }
        let shared = self.state.clone(); let pending = self.pending_profile_name.clone();
        self.settings_task(guard, async move {
            client.profile().sync_push_name(&value).await.map_err(|_| "PROFILE_NAME_SYNC_FAILED".to_string())?;
            settings_current_state(&shared, &client, generation)?;
            *pending.lock().unwrap_or_else(|e|e.into_inner()) = None;
            Ok(())
        }).await
    }

    pub async fn set_profile_about(&self, value: String) -> Result<String, String> {
        profile_text(&value, 139, true)?;
        let _operation = self.settings_guard()?;
        let (client, generation) = self.settings_client()?;
        request(client.profile().set_status_text(&value), "PROFILE_ABOUT_WRITE_FAILED").await?;
        self.settings_current(&client, generation)?;
        // A successful set IQ is followed by an independent read. Do not resend on a read failure.
        let pn = client.pn().ok_or("SETTINGS_SESSION_CHANGED")?.to_non_ad();
        let info = request(client.contacts().get_user_info(std::slice::from_ref(&pn)), "SETTINGS_SAVED_REFRESH_FAILED")
            .await.map_err(|_| "SETTINGS_SAVED_REFRESH_FAILED".to_string())?;
        self.settings_current(&client, generation)?;
        let row = info.get(&pn).ok_or("SETTINGS_SAVE_NOT_CONFIRMED")?;
        if row.status_error.is_some() || row.status.as_deref().unwrap_or_default() != value {
            return Err("SETTINGS_SAVE_NOT_CONFIRMED".into());
        }
        encode(&OwnProfile { phone: pn.user.to_string(), name: client.push_name(), about: row.status.clone(),
            username: row.username.as_ref().map(ToString::to_string), name_sync_pending: self.name_sync_pending(&client.push_name()) })
    }

    pub async fn privacy_settings(&self) -> Result<String, String> {
        let (client, generation) = self.settings_client()?;
        let response = request(client.fetch_privacy_settings(), "PRIVACY_READ_FAILED").await?;
        self.settings_current(&client, generation)?;
        encode(&response.settings.into_iter().map(|row| PrivacyRow {
            category: row.category.as_str().to_string(), value: row.value.as_str().to_string()
        }).collect::<Vec<_>>())
    }

    pub async fn set_privacy_setting(&self, category: String, value: String) -> Result<String, String> {
        let (key, selection) = privacy_pair(&category, &value)?;
        let _operation = self.settings_guard()?;
        let (client, generation) = self.settings_client()?;
        request(client.set_privacy_setting(key, selection), "PRIVACY_WRITE_FAILED").await?;
        self.settings_current(&client, generation)?;
        let response = request(client.fetch_privacy_settings(), "SETTINGS_SAVED_REFRESH_FAILED")
            .await.map_err(|_| "SETTINGS_SAVED_REFRESH_FAILED".to_string())?;
        self.settings_current(&client, generation)?;
        if !response.settings.iter().any(|row| row.category.as_str() == category && row.value.as_str() == value) {
            return Err("SETTINGS_SAVE_NOT_CONFIRMED".into());
        }
        encode(&response.settings.into_iter().map(|row| PrivacyRow {
            category: row.category.as_str().to_string(), value: row.value.as_str().to_string()
        }).collect::<Vec<_>>())
    }

    pub async fn blocked_contacts(&self) -> Result<String, String> {
        let (client, generation) = self.settings_client()?;
        let rows = request(client.blocking().get_blocklist(), "BLOCKLIST_READ_FAILED").await?;
        self.settings_current(&client, generation)?;
        encode(&rows.into_iter().map(|row| BlockedRow { address: row.jid.to_non_ad().to_string() }).collect::<Vec<_>>())
    }

    pub async fn set_contact_blocked(&self, address: String, blocked: bool) -> Result<String, String> {
        let jid = crate::normalize_address(&address)?.parse::<Jid>().map_err(|_| "INVALID_ADDRESS")?.to_non_ad();
        if !(jid.is_pn() || jid.is_lid()) { return Err("INVALID_BLOCK_TARGET".into()); }
        let _operation = self.settings_guard()?;
        let (client, generation) = self.settings_client()?;
        if jid.is_pn() && request(client.get_lid_pn_entry(&jid), "BLOCK_TARGET_LOOKUP_FAILED").await?.is_none() {
            let rows = request(client.contacts().is_on_whatsapp(std::slice::from_ref(&jid)), "BLOCK_TARGET_LOOKUP_FAILED").await?;
            self.settings_current(&client, generation)?;
            if !rows.iter().any(|row| row.is_registered) { return Err("BLOCK_TARGET_NOT_REGISTERED".into()); }
        }
        if blocked { request(client.blocking().block(&jid), "BLOCKLIST_WRITE_FAILED").await?; }
        else { request(client.blocking().unblock(&jid), "BLOCKLIST_WRITE_FAILED").await?; }
        self.settings_current(&client, generation)?;
        let confirmed = request(client.blocking().is_blocked(&jid), "SETTINGS_SAVED_REFRESH_FAILED")
            .await.map_err(|_| "SETTINGS_SAVED_REFRESH_FAILED".to_string())?;
        if confirmed != blocked { return Err("SETTINGS_SAVE_NOT_CONFIRMED".into()); }
        self.settings_current(&client, generation)?;
        let rows = request(client.blocking().get_blocklist(), "SETTINGS_SAVED_REFRESH_FAILED").await?;
        self.settings_current(&client, generation)?;
        encode(&rows.into_iter().map(|row| BlockedRow { address: row.jid.to_non_ad().to_string() }).collect::<Vec<_>>())
    }

    pub async fn linked_devices(&self) -> Result<String, String> {
        let (client, generation) = self.settings_client()?;
        let own = client.pn().ok_or("ACCOUNT_NOT_LINKED")?.to_non_ad();
        let devices = request(client.signal().get_user_devices(std::slice::from_ref(&own)), "DEVICES_READ_FAILED").await?;
        self.settings_current(&client, generation)?;
        encode(&devices.into_iter().map(|jid| jid.to_string()).collect::<Vec<_>>())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn syncd_worker_keeps_the_lease_and_operation_guard_after_a_ui_deadline_or_vm_cancellation() {
        tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap().block_on(async {
            for cancel_vm in [false,true] {
                let leases = Arc::new(tokio::sync::Semaphore::new(1));
                let lease = Arc::new(AccountLease { _permit: leases.clone().acquire_owned().await.unwrap() });
                let operations = Arc::new(tokio::sync::Mutex::new(()));
                let guard = operations.clone().lock_owned().await;
                let (entered, wait_entered) = tokio::sync::oneshot::channel();
                let (resume, wait_resume) = tokio::sync::oneshot::channel();
                let task = spawn_settings_work(&tokio::runtime::Handle::current(), lease.clone(), guard, async move {
                    let _ = entered.send(()); let _ = wait_resume.await; Ok::<_,String>(())
                });
                drop(lease); wait_entered.await.unwrap();
                if cancel_vm {
                    let observer = tokio::spawn(observe_settings_work(task, Duration::from_secs(20)));
                    observer.abort(); assert!(observer.await.unwrap_err().is_cancelled());
                } else {
                    assert_eq!(observe_settings_work(task, Duration::from_millis(1)).await.err().as_deref(), Some("SETTINGS_OPERATION_PENDING"));
                }
                assert_eq!(leases.available_permits(),0);
                assert!(operations.clone().try_lock_owned().is_err());
                resume.send(()).unwrap();
                let _next = operations.lock().await;
                assert_eq!(leases.available_permits(),1);
            }
        });
    }
    #[test]
    fn status_audience_absence_unknown_and_multi_selection_are_not_invented_or_overwritten() {
        let absent=audience_model(None).unwrap(); assert!(!absent.observed && !absent.editable);assert_eq!(absent.mode,-1);
        for mode in [3,4,99] {
            let action=AudienceAction { mode:Some(EnumValue::from(mode)),..Default::default() };
            let model=audience_model(Some(&action)).unwrap();assert!(model.observed);assert!(!model.editable);assert_eq!(model.mode,mode);
            assert!(audience_edit(&action,&model.token,"contacts",vec![]).is_err());
        }
        let multi=AudienceAction {mode:Some(AudienceMode::CONTACTS.into()),modes:vec![AudienceMode::CONTACTS.into(),AudienceMode::CLOSE_FRIENDS.into()],..Default::default()};
        assert!(!audience_model(Some(&multi)).unwrap().editable);
    }
    #[test]
    fn status_audience_edits_fence_stale_screens_preserve_cross_posting_and_validate_real_user_addresses() {
        let prior=AudienceAction { mode:Some(AudienceMode::CONTACTS.into()),modes:vec![AudienceMode::CONTACTS.into()],share_to_fb:Some(true),share_to_ig:Some(false),..Default::default() };
        let token=audience_token(&prior).unwrap();
        let next=audience_edit(&prior,&token,"only",vec!["user@lid".into(),"user@lid".into()]).unwrap();
        assert_eq!(next.user_jid,vec!["user@lid"]);assert_eq!(next.share_to_fb,Some(true));assert_eq!(next.share_to_ig,Some(false));
        assert_eq!(next.mode,Some(AudienceMode::ALLOW_LIST.into()));assert_eq!(next.modes,vec![EnumValue::Known(AudienceMode::ALLOW_LIST)]);
        assert!(audience_edit(&next,&token,"contacts",vec![]).is_err());
        assert!(audience_edit(&prior,&token,"surprise",vec![]).is_err());
        assert!(audience_edit(&prior,&token,"except",vec!["group@g.us".into()]).is_err());
        assert!(audience_edit(&prior,&token,"only",vec!["user@lid".into();1001]).is_err());
    }
    #[test]
    fn privacy_input_is_a_known_category_value_pair_not_an_unchecked_iq() {
        for (category, values) in [("last", vec!["all", "contacts", "none"]),
            ("online", vec!["all", "match_last_seen"]), ("readreceipts", vec!["all", "none"]),
            ("calladd", vec!["all", "known", "contacts"]), ("defense", vec!["off", "on_standard"])] {
            for value in values { assert!(privacy_pair(category, value).is_ok()); }
        }
        for (category, value) in [("last", "on_standard"), ("online", "contacts"), ("injected", "all"),
            ("last", "contact_blacklist"), ("readreceipts", "contacts"), ("profile", "surprise")] {
            assert!(privacy_pair(category, value).is_err());
        }
    }
    #[test]
    fn profile_limits_count_unicode_and_do_not_silently_strip_control_characters() {
        assert!(profile_text(&"字".repeat(25), 25, false).is_ok());
        assert!(profile_text(&"字".repeat(26), 25, false).is_err());
        assert!(profile_text("   ", 25, false).is_err());
        assert!(profile_text("", 139, true).is_ok());
        assert!(profile_text("name\nprivate", 25, false).is_err());
    }
}
