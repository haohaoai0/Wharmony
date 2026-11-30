//! Text messaging, durable ingestion and outbox. No protocol task calls ArkVM.
use crate::chat_store::{ChatStore, ConversationMetadata, Incoming};
use crate::{SharedState, lock_state, normalize_address};
use std::sync::Arc;
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use tokio::sync::Mutex;
use whatsapp_rust::types::durability_hook::{HistorySyncCaptureHook, InboundDurabilityHook};
use whatsapp_rust::types::events::{Event, InboundMessage};
use whatsapp_rust::wacore::history_sync::{HistorySyncStream, MAX_DECOMPRESSED};
use whatsapp_rust::wacore::types::presence::ReceiptType;
use whatsapp_rust::waproto::whatsapp as wa;
use whatsapp_rust::{Client, Jid, MessageId, SendOptions, SendRequest, anyhow, async_trait};
use whatsapp_rust::wacore::types::lid_pn::LearningSource;
use whatsapp_rust::buffa::Message as ProtoMessage;

pub fn now() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis()
        .min(i64::MAX as u128) as i64
}
pub fn chat_address(input: &str) -> Result<String, String> {
    let value = normalize_address(input)?
        .parse::<Jid>()
        .map_err(|_| "INVALID_ADDRESS")?
        .to_non_ad()
        .to_string();
    if value.ends_with("@s.whatsapp.net") || value.ends_with("@lid") || value.ends_with("@g.us") {
        Ok(value)
    } else {
        Err("UNSUPPORTED_CHAT_ADDRESS".into())
    }
}
fn visible_chat(input: &str) -> bool {
    chat_address(input).is_ok()
}

pub(crate) fn content(message: &wa::Message, ephemeral: bool) -> Option<(String, String, String, Vec<u8>)> {
    content_inner(message,ephemeral,0)
}
fn content_inner(message:&wa::Message,ephemeral:bool,depth:u8)->Option<(String,String,String,Vec<u8>)>{
    if depth>4 {return None;}
    // Never retain the content, key or thumbnail of a disappearing/view-once envelope.
    if ephemeral || message.ephemeral_message.is_set() {
        return Some((String::new(), "disappearing".into(), String::new(), Vec::new()));
    }
    if message.view_once_message.is_set() || message.view_once_message_v2.is_set() || message.view_once_message_v2_extension.is_set() {
        return Some((String::new(), "view_once".into(), String::new(), Vec::new()));
    }
    if let Some(inner)=message.document_with_caption_message.as_option().and_then(|m|m.message.as_option()) {
        return content_inner(inner,ephemeral,depth+1);
    }
    if let Some(inner)=message.device_sent_message.as_option().and_then(|m|m.message.as_option()) {
        return content_inner(inner,ephemeral,depth+1);
    }
    if let Some(text) = &message.conversation {
        return Some((text.clone(), "text".into(), String::new(), message.encode_to_vec()));
    }
    if let Some(text) = message
        .extended_text_message
        .as_option()
        .and_then(|m| m.text.as_ref())
    {
        return Some((text.clone(), "text".into(), String::new(), message.encode_to_vec()));
    }
    crate::chat_content::display_content(message)
}
fn inbound(message: &InboundMessage, unread: bool) -> Option<Incoming> {
    let info = &message.info;
    let chat = info.source.chat.to_string();
    if !visible_chat(&chat) {
        return None;
    }
    let (body, kind, content, payload) = content(
        &message.message,
        message.ephemeral_expiration.is_some_and(|v| v > 0),
    )?;
    let name = info.push_name.to_string();
    Some(Incoming {
        title: if !info.source.is_group && !info.source.is_from_me && !name.is_empty() {
            name.clone()
        } else {
            chat.clone()
        },
        chat,
        sender: info.source.sender.to_string(),
        sender_name: name,
        id: info.id.to_string(),
        from_me: info.source.is_from_me,
        timestamp: info.timestamp.timestamp_millis(),
        body,
        kind,
        unread,
        content,
        payload,
    })
}

async fn bind_account(store: &Arc<ChatStore>, client: &Client) -> Result<(), String> {
    let owner = client
        .pn()
        .ok_or("ACCOUNT_NOT_LINKED")?
        .to_non_ad()
        .to_string();
    store.bind_owner(owner).await
}
async fn canonical(client: &Client, store: &Arc<ChatStore>, value: String) -> Result<String, String> {
    let jid = value
        .parse::<Jid>()
        .map_err(|_| "INVALID_ADDRESS")?
        .to_non_ad();
    if jid.is_lid() || jid.is_pn() {
        if let Some(entry) = client
            .get_lid_pn_entry(&jid)
            .await
            .map_err(|_| "CHAT_IDENTITY_LOOKUP_FAILED")?
        {
            let pn = format!("{}@s.whatsapp.net", entry.phone_number);
            store.merge_identities(vec![(format!("{}@lid", entry.lid), pn.clone())]).await?;
            return Ok(pn);
        }
    }
    store.resolve(jid.to_string()).await
}
async fn canonical_rows(client: &Client, store: &Arc<ChatStore>, rows: Vec<Incoming>) -> Result<Vec<Incoming>, String> {
    let mut mapped = Vec::with_capacity(rows.len());
    let mut identities = std::collections::HashMap::<String, String>::new();
    for mut row in rows {
        let old = row.chat.clone();
        row.chat = if let Some(id) = identities.get(&row.chat) { id.clone() } else {
            let id = canonical(client, store, row.chat.clone()).await?;
            identities.insert(row.chat, id.clone());
            id
        };
        if crate::chat_identity::fallback_title(&row.title, &old) {
            row.title = row.chat.clone();
        }
        row.sender = if let Some(id) = identities.get(&row.sender) { id.clone() } else {
            let id = canonical(client, store, row.sender.clone()).await?;
            identities.insert(row.sender, id.clone());
            id
        };
        mapped.push(row);
    }
    Ok(mapped)
}

pub struct ChatRuntime {
    pub store: Arc<ChatStore>,
    state: SharedState,
    send_lock: Mutex<()>,
    identity_snapshot: Mutex<Vec<(String, String)>>,
}
impl ChatRuntime {
    pub fn new(store: Arc<ChatStore>, state: SharedState) -> Arc<Self> {
        Arc::new(Self {
            store,
            state,
            send_lock: Mutex::new(()),
            identity_snapshot: Mutex::new(Vec::new()),
        })
    }
    pub async fn reconcile(&self, client: &Client) -> Result<(), String> {
        let mappings = client.persistence_manager().backend().get_all_lid_mappings().await
            .map_err(|_| "CHAT_IDENTITY_LOOKUP_FAILED")?;
        let mut pairs = Vec::with_capacity(mappings.len());
        for mapping in mappings {
            let lid = format!("{}@lid", mapping.lid).parse::<Jid>().map_err(|_| "INVALID_IDENTITY_PAIR")?;
            // A directed live mapping may be newer than its pending backend write.
            // Never let an older disk snapshot undo the accepted protocol cache.
            if let Some(entry) = client.get_lid_pn_entry(&lid).await.map_err(|_| "CHAT_IDENTITY_LOOKUP_FAILED")? {
                pairs.push((format!("{}@lid", entry.lid), format!("{}@s.whatsapp.net", entry.phone_number)));
            }
        }
        self.reconcile_pairs(pairs).await
    }
    pub async fn reconcile_pairs(&self, mut pairs: Vec<(String, String)>) -> Result<(), String> {
        pairs.sort();
        let mut previous = self.identity_snapshot.lock().await;
        if *previous != pairs {
            self.store.merge_identities(pairs.clone()).await?;
            *previous = pairs;
        }
        Ok(())
    }
    pub fn kick(self: &Arc<Self>, client: Arc<Client>, generation: u32) {
        let runtime = self.clone();
        tokio::spawn(async move {
            runtime.drain(client, generation).await;
        });
    }
    async fn drain(&self, client: Arc<Client>, generation: u32) {
        // Every trigger waits for the previous drain. No lost wake-up between empty and unlock.
        let _sending = self.send_lock.lock().await;
        loop {
            if !lock_state(&self.state).accepts(generation)
                || !client.is_session_ready()
                || client.shutdown_signal().is_fired()
            {
                break;
            }
            let row = match self.store.claim().await {
                Ok(Some(row)) => row,
                _ => break,
            };
            let Ok(jid) = row.chat_id.parse::<Jid>() else {
                let _ = self
                    .store
                    .advance(Some(row.chat_id), vec![row.message_id], "failed")
                    .await;
                continue;
            };
            let Ok(id) = MessageId::new(&row.message_id) else {
                break;
            };
            let ttl=match self.store.tool_ephemeral(row.chat_id.clone()).await {Ok(value)=>value.unwrap_or(0),Err(_)=>{
                self.store.advance(Some(row.chat_id),vec![row.message_id],"failed").await.ok();continue;
            }};
            let message = match crate::chat_content::outbox_message(&self.store, &client, &row, ttl>0).await {
                Ok(message) => message,
                Err(_) => {
                    self.store.advance(Some(row.chat_id), vec![row.message_id], "failed").await.ok();
                    continue;
                }
            };
            // Upload can outlive a disconnect. Do not publish an envelope on a replaced session.
            if !lock_state(&self.state).accepts(generation) || !client.is_session_ready() || client.shutdown_signal().is_fired() {
                self.store.advance(Some(row.chat_id), vec![row.message_id], "unknown").await.ok();
                break;
            }
            let request = SendRequest::new(&jid, message)
            .with_options(if ttl>0 {SendOptions::default().with_message_id(id).with_ephemeral_expiration(ttl)} else {SendOptions::default().with_message_id(id)});
            let result = tokio::time::timeout(Duration::from_secs(60), client.send(request)).await;
            // A timeout/error can happen after the stanza was written. Explicit same-ID retry only.
            let status = if matches!(result, Ok(Ok(_))) {
                "submitted"
            } else {
                "unknown"
            };
            let _ = self
                .store
                .advance(Some(row.chat_id), vec![row.message_id], status)
                .await;
        }
    }
    pub async fn event(
        self: &Arc<Self>,
        event: &Event,
        client: Arc<Client>,
        generation: u32,
    ) -> Result<(), String> {
        if !lock_state(&self.state).accepts(generation) {
            return Ok(());
        }
        crate::conversation_tools::apply_event(&self.store,event).await?;
        crate::home_feed::event(&self.store,&client,event).await?;
        crate::conversation_tools::reduce_event(&self.store,event,&client).await?;
        match event {
            Event::Connected(_) => {
                bind_account(&self.store, &client).await?;
                self.reconcile(&client).await?;
                self.kick(client, generation);
            }
            // Also receives replay/PDO paths. Store dedup is shared with the pre-ACK hook.
            Event::Messages(batch) => {
                bind_account(&self.store, &client).await?;
                crate::message_actions::reduce(&self.store, &client, &batch.messages).await?;
                self.store
                    .ingest(
                        canonical_rows(
                            &client,
                            &self.store,
                            batch
                                .messages
                                .iter()
                                .filter_map(|m| inbound(m, true))
                                .collect(),
                        )
                        .await?,
                    )
                    .await?;
            }
            Event::ServerAck(ack) if ack.class.as_deref() == Some("message") => {
                let status = if ack.error.is_some() {
                    "failed"
                } else {
                    "acknowledged"
                };
                // No broad ID-only correlation: ACKs without an address remain unconfirmed.
                if let Some(from) = &ack.from {
                    crate::message_actions::acknowledge(&self.store, from.to_non_ad().to_string(), ack.id.clone(), ack.error.is_some()).await?;
                    self.store
                        .advance(
                            Some(canonical(&client, &self.store, from.to_string()).await?),
                            vec![ack.id.clone()],
                            status,
                        )
                        .await?;
                }
            }
            Event::Receipt(receipt) => {
                let status = match receipt.r#type {
                    ReceiptType::Delivered => Some("delivered"),
                    ReceiptType::Read | ReceiptType::Played => Some("read"),
                    _ => None,
                };
                if let Some(status) = status {
                    self.store
                        .advance(
                            Some(canonical(&client, &self.store, receipt.source.chat.to_string()).await?),
                            receipt
                                .message_ids
                                .iter()
                                .map(ToString::to_string)
                                .collect(),
                            status,
                        )
                        .await?;
                }
            }
            Event::ContactUpdate(update) => {
                bind_account(&self.store, &client).await?;
                let address = update.jid.to_non_ad().to_string();
                let lid = update.action.lid_jid.as_deref().or_else(|| update.jid.is_lid().then_some(address.as_str()));
                let pn = update.action.pn_jid.as_deref().or_else(|| update.jid.is_pn().then_some(address.as_str()));
                if let (Some(lid), Some(pn)) = (lid, pn) { learn_pairs(&client, vec![(lid.to_owned(), pn.to_owned())]).await?; }
                let name = update.action.full_name.as_ref().filter(|name| !name.trim().is_empty())
                    .or(update.action.first_name.as_ref());
                let address = canonical(&client, &self.store, update.jid.to_string()).await?;
                if let Some(name) = name.filter(|_| visible_chat(&address)) {
                    self.store.contact_name(address, name.clone()).await?;
                }
            }
            Event::ContactRemoved(update) => {
                bind_account(&self.store, &client).await?;
                let address = canonical(&client, &self.store, update.jid.to_string()).await?;
                self.store.remove_contact(address).await?;
            }
            Event::HistorySync(_) => {
                bind_account(&self.store, &client).await?;
                self.reconcile(&client).await?;
            }
            Event::GroupUpdate(update) => {
                if let whatsapp_rust::wacore::stanza::groups::GroupNotificationAction::Subject { subject, .. } = update.action.as_ref() {
                    bind_account(&self.store, &client).await?;
                    self.store.group_name(update.group_jid.to_non_ad().to_string(), subject.clone()).await?;
                }
            }
            _ => {}
        }
        Ok(())
    }
}

pub struct Durability {
    pub store: Arc<ChatStore>,
}

struct HistoryBatch {
    chats: Vec<ConversationMetadata>,
    messages: Vec<Incoming>,
    pairs: Vec<(String, String)>,
    names: Vec<(String, String, i32)>,
    privacy: Vec<crate::conversation_tools::PrivacySnapshot>,
}

async fn learn_pairs(client: &Client, pairs: Vec<(String, String)>) -> Result<(), String> {
    let mut seen_lids = std::collections::HashSet::new();
    let mut seen_phones = std::collections::HashSet::new();
    for (lid, pn) in pairs {
        let (Ok(lid), Ok(pn)) = (lid.parse::<Jid>(), pn.parse::<Jid>()) else { continue; };
        if !lid.is_lid() || !pn.is_pn() || !seen_lids.insert(lid.user.to_string()) || !seen_phones.insert(pn.user.to_string()) { continue; }
        client.add_lid_pn_mapping(&lid.user, &pn.user, LearningSource::Other).await
            .map_err(|_| "CHAT_IDENTITY_LOOKUP_FAILED")?;
    }
    Ok(())
}
#[async_trait]
impl InboundDurabilityHook for Durability {
    async fn on_messages(
        &self,
        client: Arc<Client>,
        batch: &[InboundMessage],
    ) -> anyhow::Result<()> {
        bind_account(&self.store, &client)
            .await
            .map_err(|_| anyhow::anyhow!("ACCOUNT_STORE_MISMATCH"))?;
        crate::message_actions::reduce(&self.store, &client, batch).await
            .map_err(|_| anyhow::anyhow!("MESSAGE_ACTION_STORE_FAILED"))?;
        crate::home_feed::ingest_status(&self.store,&client,batch).await
            .map_err(|_| anyhow::anyhow!("STATUS_STORE_FAILED"))?;
        let rows = canonical_rows(
            &client,
            &self.store,
            batch.iter().filter_map(|m| inbound(m, true)).collect(),
        )
        .await
        .map_err(|_| anyhow::anyhow!("CHAT_IDENTITY_LOOKUP_FAILED"))?;
        self.store
            .ingest(rows)
            .await
            .map_err(|_| anyhow::anyhow!("CHAT_STORE_FAILED"))
    }
}
fn decode_history(bytes: &[u8]) -> Result<HistoryBatch, String> {
    let mut stream = HistorySyncStream::new(&bytes, MAX_DECOMPRESSED);
    let mut rows = Vec::new();
    let mut chats = Vec::new();
    let mut conversation_pairs = Vec::new();
    let mut privacy = Vec::new();
    while let Some(c) = stream
        .next_conversation()
        .map_err(|_| "HISTORY_DECODE_FAILED")?
    {
        if !visible_chat(&c.id) {
            continue;
        }
        privacy.push(crate::conversation_tools::PrivacySnapshot {
            address: c.id.clone(), ephemeral: c.ephemeral_expiration,
            ephemeral_stamp: c.ephemeral_setting_timestamp, advanced: c.limit_sharing,
            advanced_stamp: c.limit_sharing_setting_timestamp,
        });
        let lid = c.lid_jid.as_deref().or_else(|| c.id.ends_with("@lid").then_some(c.id.as_str()));
        let pn = c.pn_jid.as_deref().or_else(|| c.id.ends_with("@s.whatsapp.net").then_some(c.id.as_str()));
        if let (Some(lid), Some(pn)) = (lid, pn) { conversation_pairs.push((lid.to_owned(), pn.to_owned())); }
        let title = c
            .display_name
            .as_ref()
            .filter(|name| !crate::chat_identity::fallback_title(name, &c.id))
            .or(c.name.as_ref().filter(|name| !crate::chat_identity::fallback_title(name, &c.id)))
            .cloned()
            .unwrap_or_else(|| c.id.clone());
        chats.push(ConversationMetadata {
            id: c.id.clone(),
            title: title.clone(),
            activity: c.last_msg_timestamp.or(c.conversation_timestamp).unwrap_or(0)
                .saturating_mul(1000).min(i64::MAX as u64) as i64,
        });
        if chats.len() > 100_000 { return Err("HISTORY_LIMIT_EXCEEDED".into()); }
        for history in &c.messages {
            let Some(web) = history.message.as_option() else {
                continue;
            };
            let key = &web.key;
            let (Some(id), Some(message)) = (key.id.as_ref(), web.message.as_option())
            else {
                continue;
            };
            let Some((body, kind, content, payload)) =
                content(message, web.ephemeral_duration.is_some_and(|v| v > 0))
            else {
                continue;
            };
            rows.push(Incoming {
                chat: c.id.clone(),
                title: title.clone(),
                sender: key
                    .participant
                    .clone()
                    .or(web.participant.clone())
                    .unwrap_or_else(|| c.id.clone()),
                sender_name: web.push_name.clone().unwrap_or_default(),
                id: id.clone(),
                from_me: key.from_me.unwrap_or(false),
                timestamp: web
                    .message_timestamp
                    .unwrap_or(0)
                    .saturating_mul(1000)
                    .min(i64::MAX as u64) as i64,
                body,
                kind,
                unread: false,
                content,
                payload,
            });
            if rows.len() > 100_000 {
                return Err("HISTORY_LIMIT_EXCEEDED".into());
            }
        }
    }
    if stream.skipped_conversations() > 0 {
        return Err("HISTORY_DECODE_FAILED".into());
    }
    let remainder = stream.remainder().map_err(|_| "HISTORY_DECODE_FAILED")?;
    let mut pairs = remainder.phone_number_to_lid_mappings.into_iter()
        .filter_map(|pair| Some((pair.lid_jid?, pair.pn_jid?))).collect::<Vec<_>>();
    // Authoritative bulk fields take precedence over conflicting conversation seeds.
    pairs.extend(conversation_pairs);
    let names = remainder.pushnames.into_iter().filter_map(|row| Some((row.id?, row.pushname?, 1))).collect();
    Ok(HistoryBatch { chats, messages: rows, pairs, names, privacy })
}

#[async_trait]
impl HistorySyncCaptureHook for Durability {
    async fn on_history_sync(
        &self,
        client: Arc<Client>,
        _message_id: &str,
        _sync_type: Option<wa::message::HistorySyncType>,
        compressed: &[u8],
    ) -> anyhow::Result<()> {
        bind_account(&self.store, &client)
            .await
            .map_err(|_| anyhow::anyhow!("ACCOUNT_STORE_MISMATCH"))?;
        let bytes = compressed.to_vec();
        let batch = tokio::task::spawn_blocking(move || decode_history(&bytes))
        .await
        .map_err(|_| anyhow::anyhow!("HISTORY_DECODE_FAILED"))?
        .map_err(|_| anyhow::anyhow!("HISTORY_DECODE_FAILED"))?;
        learn_pairs(&client, batch.pairs).await.map_err(|_| anyhow::anyhow!("CHAT_IDENTITY_LOOKUP_FAILED"))?;
        crate::conversation_tools::apply_history_privacy(&self.store, batch.privacy).await
            .map_err(|_| anyhow::anyhow!("CHAT_PRIVACY_STORE_FAILED"))?;
        let mut names = Vec::new();
        for (id, name, priority) in batch.names {
            if !visible_chat(&id) { continue; }
            let id = canonical(&client, &self.store, id).await.map_err(|_| anyhow::anyhow!("CHAT_IDENTITY_LOOKUP_FAILED"))?;
            names.push((id, name, priority));
        }
        self.store.names(names).await.map_err(|_| anyhow::anyhow!("CHAT_STORE_FAILED"))?;
        let rows = canonical_rows(&client, &self.store, batch.messages)
            .await
            .map_err(|_| anyhow::anyhow!("CHAT_IDENTITY_LOOKUP_FAILED"))?;
        let mut chats = Vec::with_capacity(batch.chats.len());
        for mut chat in batch.chats {
            let old = chat.id.clone();
            chat.id = canonical(&client, &self.store, chat.id).await
                .map_err(|_| anyhow::anyhow!("CHAT_IDENTITY_LOOKUP_FAILED"))?;
            if crate::chat_identity::fallback_title(&chat.title, &old) { chat.title = chat.id.clone(); }
            chats.push(chat);
        }
        self.store
            .import_history(chats, rows)
            .await
            .map_err(|_| anyhow::anyhow!("CHAT_STORE_FAILED"))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn ephemeral_and_view_once_never_retain_body_thumbnail_or_secret(){
        use whatsapp_rust::buffa::MessageField;
        let private=wa::Message{image_message:MessageField::some(wa::message::ImageMessage{caption:Some("Private fixture".into()),media_key:Some(vec![7;32]),jpeg_thumbnail:Some(vec![1,2,3]),..Default::default()}),..Default::default()};
        let row=content(&private,true).unwrap();assert!(row.0.is_empty()&&row.2.is_empty()&&row.3.is_empty());assert_eq!(row.1,"disappearing");
        for message in [wa::Message{view_once_message_v2:MessageField::some(wa::message::FutureProofMessage{message:MessageField::some(private.clone()),..Default::default()}),..Default::default()},wa::Message{view_once_message_v2_extension:MessageField::some(wa::message::FutureProofMessage{message:MessageField::some(private.clone()),..Default::default()}),..Default::default()}] {
            let row=content(&message,false).unwrap();assert_eq!(row.1,"view_once");assert!(row.0.is_empty()&&row.2.is_empty()&&row.3.is_empty());
        }
    }
    #[test]
    fn history_reads_nonconversation_names_and_identity_pairs_and_ignores_an_empty_display_name() {
        let batch = decode_history(include_bytes!("../tests/fixtures/history-identities.zlib")).unwrap();
        assert_eq!(batch.chats.len(), 1);
        assert_eq!(batch.chats[0].title, "Synced contact");
        assert!(batch.messages.is_empty());
        assert_eq!(batch.names, vec![("100000001@lid".into(), "Actual push name".into(), 1)]);
        assert!(batch.pairs.iter().all(|pair| pair.0 == "100000001@lid" && pair.1 == "12025550123@s.whatsapp.net"));
        assert!(!batch.pairs.is_empty());
    }
}
