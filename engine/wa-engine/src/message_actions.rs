//! Durable message references and actions. The bridge never accepts caller-supplied authors.
use crate::{
    Engine, chat, chat_identity,
    chat_store::{ChatStore, MESSAGE_SELECT, MessageRow, Page, bump, ensure_chat, revision},
};
use diesel::{
    connection::SimpleConnection,
    prelude::*,
    sql_types::{BigInt, Binary, Text},
};
use serde::Serialize;
use std::{sync::Arc, time::Duration};
use whatsapp_rust::buffa::Message as ProtoMessage;
use whatsapp_rust::proto_helpers::{MessageBuilderExt, MessageExt, build_quote_context_with_info};
use whatsapp_rust::store::DeviceStore;
use whatsapp_rust::types::events::InboundMessage;
use whatsapp_rust::waproto::whatsapp as wa;
use whatsapp_rust::{Client, EditRequest, Jid, MessageId, MessageRef, SendError};

pub(crate) fn initialize(db: &mut SqliteConnection) -> QueryResult<()> {
    db.batch_execute("CREATE TABLE IF NOT EXISTS message_annotations(message_row INTEGER PRIMARY KEY REFERENCES messages(row_id) ON DELETE CASCADE,reply TEXT NOT NULL DEFAULT '',edited INTEGER NOT NULL DEFAULT 0);
        CREATE TABLE IF NOT EXISTS message_mutations(chat_id TEXT NOT NULL,sender TEXT NOT NULL,message_id TEXT NOT NULL,body TEXT NOT NULL,kind TEXT NOT NULL,content TEXT NOT NULL,proto BLOB NOT NULL,stamp BIGINT NOT NULL,PRIMARY KEY(chat_id,sender,message_id));
        CREATE TABLE IF NOT EXISTS message_reactions(chat_id TEXT NOT NULL,sender TEXT NOT NULL,message_id TEXT NOT NULL,actor TEXT NOT NULL,emoji TEXT NOT NULL,stamp BIGINT NOT NULL,PRIMARY KEY(chat_id,sender,message_id,actor));
        CREATE TABLE IF NOT EXISTS message_actions(operation TEXT PRIMARY KEY,message_row INTEGER REFERENCES messages(row_id) ON DELETE SET NULL,chat_id TEXT NOT NULL,action TEXT NOT NULL,value TEXT NOT NULL,status TEXT NOT NULL,envelope_id TEXT NOT NULL DEFAULT '',created_at BIGINT NOT NULL);
        CREATE INDEX IF NOT EXISTS message_action_target ON message_actions(message_row,created_at DESC);
        CREATE INDEX IF NOT EXISTS message_action_envelope ON message_actions(chat_id,envelope_id);
        CREATE TABLE IF NOT EXISTS message_action_acks(chat_id TEXT NOT NULL,envelope_id TEXT NOT NULL,status TEXT NOT NULL,stamp BIGINT NOT NULL,PRIMARY KEY(chat_id,envelope_id));
        UPDATE message_actions SET status='unknown' WHERE status IN('submitting','submitted');")
}

fn encode<T: Serialize>(value: &T) -> Result<String, String> {
    serde_json::to_string(value).map_err(|_| "MESSAGE_SERIALIZATION_FAILED".into())
}
fn operation_valid(value: &str) -> bool {
    (8..=100).contains(&value.len())
        && value
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-')
}
fn row_id(value: &str) -> Result<i64, String> {
    value
        .parse::<i64>()
        .ok()
        .filter(|v| *v > 0 && v.to_string() == value)
        .ok_or("INVALID_MESSAGE_ROW".into())
}
fn text_valid(value: &str) -> bool {
    !value.trim().is_empty() && value.len() <= 16384
}
fn usable(row: &MessageRow) -> Result<(), String> {
    if ["view_once", "disappearing", "revoked", "unsupported"].contains(&row.kind.as_str()) {
        return Err("MESSAGE_ACTION_UNAVAILABLE".into());
    }
    if row.from_me != 0
        && !["acknowledged", "delivered", "read", "synced"].contains(&row.status.as_str())
    {
        return Err("MESSAGE_NOT_CONFIRMED".into());
    }
    Ok(())
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct ReplySummary {
    message_id: String,
    sender: String,
    body: String,
    kind: String,
}

pub(crate) fn reply_summary(bytes: &[u8]) -> String {
    let Ok(message) = wa::Message::decode(&mut &*bytes) else {
        return String::new();
    };
    let Some(context) = message.context_info() else {
        return String::new();
    };
    let Some(id) = context.stanza_id.as_ref().filter(|s| !s.is_empty()) else {
        return String::new();
    };
    let (body, kind) = context
        .quoted_message
        .as_option()
        .and_then(|m| chat::content(m, false))
        .map(|(body, kind, _, _)| (body.chars().take(240).collect(), kind))
        .unwrap_or_default();
    encode(&ReplySummary {
        message_id: id.clone(),
        sender: context.participant.clone().unwrap_or_default(),
        body,
        kind,
    })
    .unwrap_or_default()
}

#[derive(QueryableByName)]
struct Raw {
    #[diesel(sql_type=Binary)]
    proto: Vec<u8>,
}
#[derive(QueryableByName)]
struct SavedRequest {
    #[diesel(sql_type=Text)]
    request: String,
}
#[derive(QueryableByName, Serialize)]
#[serde(rename_all = "camelCase")]
struct Action {
    #[diesel(sql_type=Text)]
    operation: String,
    #[diesel(sql_type=Text)]
    chat_id: String,
    #[diesel(sql_type=Text)]
    action: String,
    #[diesel(sql_type=Text)]
    #[serde(skip_serializing)]
    value: String,
    #[diesel(sql_type=Text)]
    status: String,
    #[diesel(sql_type=Text)]
    envelope_id: String,
    #[diesel(sql_type=BigInt)]
    created_at: i64,
}
const ACTION_SELECT: &str =
    "SELECT operation,chat_id,action,value,status,envelope_id,created_at FROM message_actions";

fn observe(
    db: &mut SqliteConnection,
    chat: &str,
    sender: &str,
    id: &str,
    body: &str,
    kind: &str,
    content: &str,
    proto: &[u8],
    stamp: i64,
) -> QueryResult<usize> {
    if cleared(db, chat, sender, id)? {
        return Ok(0);
    }
    diesel::sql_query("INSERT INTO message_mutations(chat_id,sender,message_id,body,kind,content,proto,stamp) VALUES(?,?,?,?,?,?,?,?) ON CONFLICT(chat_id,sender,message_id) DO UPDATE SET body=excluded.body,kind=excluded.kind,content=excluded.content,proto=excluded.proto,stamp=excluded.stamp WHERE message_mutations.kind<>'revoked' AND (excluded.kind='revoked' OR excluded.stamp>message_mutations.stamp)")
        .bind::<Text,_>(chat).bind::<Text,_>(sender).bind::<Text,_>(id).bind::<Text,_>(body).bind::<Text,_>(kind)
        .bind::<Text,_>(content).bind::<Binary,_>(proto).bind::<BigInt,_>(stamp).execute(db)
}

#[derive(QueryableByName)]
struct Mutation {
    #[diesel(sql_type=BigInt)]
    row_id: i64,
    #[diesel(sql_type=Text)]
    chat_id: String,
    #[diesel(sql_type=Text)]
    body: String,
    #[diesel(sql_type=Text)]
    kind: String,
    #[diesel(sql_type=Text)]
    content: String,
    #[diesel(sql_type=Binary)]
    proto: Vec<u8>,
}
/// Replayed history cannot undo a revoke/edit received before its original body.
pub(crate) fn hydrate(db: &mut SqliteConnection) -> QueryResult<bool> {
    let rows = diesel::sql_query("SELECT m.row_id,m.chat_id,u.body,u.kind,u.content,u.proto FROM messages m JOIN message_mutations u ON u.chat_id=m.chat_id AND u.sender=m.sender AND u.message_id=m.message_id WHERE m.kind<>'revoked' AND (u.kind='revoked' OR (m.kind NOT IN('disappearing','view_once') AND (m.body<>u.body OR m.kind<>u.kind OR NOT EXISTS(SELECT 1 FROM message_annotations a WHERE a.message_row=m.row_id AND a.edited=1))))").load::<Mutation>(db)?;
    let changed = !rows.is_empty();
    for row in rows {
        diesel::sql_query("UPDATE messages SET body=?,kind=?,unread=CASE WHEN ?='revoked' THEN 0 ELSE unread END WHERE row_id=?")
            .bind::<Text,_>(row.body).bind::<Text,_>(&row.kind).bind::<Text,_>(&row.kind).bind::<BigInt,_>(row.row_id).execute(db)?;
        if row.kind == "revoked" {
            for table in [
                "message_payloads",
                "message_stars",
                "notification_events",
                "message_annotations",
            ] {
                diesel::sql_query(format!("DELETE FROM {table} WHERE message_row=?"))
                    .bind::<BigInt, _>(row.row_id)
                    .execute(db)?;
            }
            diesel::sql_query(
                "UPDATE message_actions SET value='' WHERE message_row=? AND action='edit'",
            )
            .bind::<BigInt, _>(row.row_id)
            .execute(db)?;
            diesel::sql_query("UPDATE chats SET unread=(SELECT COUNT(*) FROM messages WHERE chat_id=? AND unread<>0) WHERE id=?")
                .bind::<Text,_>(&row.chat_id).bind::<Text,_>(&row.chat_id).execute(db)?;
        } else {
            diesel::sql_query("INSERT INTO message_payloads(message_row,proto,content) VALUES(?,?,?) ON CONFLICT(message_row) DO UPDATE SET proto=excluded.proto,content=excluded.content,asset=X''")
                .bind::<BigInt,_>(row.row_id).bind::<Binary,_>(row.proto).bind::<Text,_>(row.content).execute(db)?;
            diesel::sql_query("INSERT INTO message_annotations(message_row,edited) VALUES(?,1) ON CONFLICT(message_row) DO UPDATE SET edited=1")
                .bind::<BigInt,_>(row.row_id).execute(db)?;
        }
    }
    Ok(changed)
}

pub(crate) fn merge(db: &mut SqliteConnection, alias: &str, canonical: &str) -> QueryResult<()> {
    diesel::sql_query("INSERT INTO message_mutations(chat_id,sender,message_id,body,kind,content,proto,stamp) SELECT CASE WHEN chat_id=? THEN ? ELSE chat_id END,CASE WHEN sender=? THEN ? ELSE sender END,message_id,body,kind,content,proto,stamp FROM message_mutations WHERE chat_id=? OR sender=? ON CONFLICT(chat_id,sender,message_id) DO UPDATE SET body=excluded.body,kind=excluded.kind,content=excluded.content,proto=excluded.proto,stamp=excluded.stamp WHERE message_mutations.kind<>'revoked' AND (excluded.kind='revoked' OR excluded.stamp>message_mutations.stamp)")
        .bind::<Text,_>(alias).bind::<Text,_>(canonical).bind::<Text,_>(alias).bind::<Text,_>(canonical).bind::<Text,_>(alias).bind::<Text,_>(alias).execute(db)?;
    diesel::sql_query("DELETE FROM message_mutations WHERE chat_id=? OR sender=?")
        .bind::<Text, _>(alias)
        .bind::<Text, _>(alias)
        .execute(db)?;
    diesel::sql_query("INSERT INTO message_reactions(chat_id,sender,message_id,actor,emoji,stamp) SELECT CASE WHEN chat_id=? THEN ? ELSE chat_id END,CASE WHEN sender=? THEN ? ELSE sender END,message_id,CASE WHEN actor=? THEN ? ELSE actor END,emoji,stamp FROM message_reactions WHERE chat_id=? OR sender=? OR actor=? ON CONFLICT(chat_id,sender,message_id,actor) DO UPDATE SET emoji=excluded.emoji,stamp=excluded.stamp WHERE excluded.stamp>message_reactions.stamp")
        .bind::<Text,_>(alias).bind::<Text,_>(canonical).bind::<Text,_>(alias).bind::<Text,_>(canonical).bind::<Text,_>(alias).bind::<Text,_>(canonical).bind::<Text,_>(alias).bind::<Text,_>(alias).bind::<Text,_>(alias).execute(db)?;
    diesel::sql_query("DELETE FROM message_reactions WHERE chat_id=? OR sender=? OR actor=?")
        .bind::<Text, _>(alias)
        .bind::<Text, _>(alias)
        .bind::<Text, _>(alias)
        .execute(db)?;
    diesel::sql_query("UPDATE message_actions SET chat_id=? WHERE chat_id=?")
        .bind::<Text, _>(canonical)
        .bind::<Text, _>(alias)
        .execute(db)?;
    diesel::sql_query("INSERT OR IGNORE INTO message_action_acks SELECT ?,envelope_id,status,stamp FROM message_action_acks WHERE chat_id=?")
        .bind::<Text,_>(canonical).bind::<Text,_>(alias).execute(db)?;
    diesel::sql_query("DELETE FROM message_action_acks WHERE chat_id=?")
        .bind::<Text, _>(alias)
        .execute(db)?;
    hydrate(db)?;
    Ok(())
}

impl ChatStore {
    pub(crate) async fn stored_message_proto(
        self: &Arc<Self>,
        id: i64,
    ) -> Result<Option<Vec<u8>>, String> {
        self.call(move |db| {
            diesel::sql_query(
                "SELECT proto FROM message_payloads WHERE message_row=? AND length(proto)>0",
            )
            .bind::<BigInt, _>(id)
            .get_result::<Raw>(db)
            .optional()
        })
        .await
        .map(|row| row.map(|r| r.proto))
    }
    async fn action_proto(self: &Arc<Self>, row: &MessageRow) -> Result<wa::Message, String> {
        let raw = self.stored_message_proto(row.row_id).await?;
        if let Some(raw) = raw {
            return wa::Message::decode(&mut raw.as_slice())
                .map_err(|_| "MESSAGE_PAYLOAD_INVALID".into());
        }
        if row.kind == "text" {
            return Ok(wa::Message::text(row.body.clone()));
        }
        Err("MESSAGE_PAYLOAD_MISSING".into())
    }
    async fn queue_prepared(
        self: &Arc<Self>,
        address: String,
        message: wa::Message,
        operation: String,
        request: String,
    ) -> Result<MessageRow, String> {
        let (body, kind, content, _) =
            chat::content(&message, false).ok_or("MESSAGE_ACTION_UNAVAILABLE")?;
        let proto = message.encode_to_vec();
        if proto.len() > 2 * 1024 * 1024 {
            return Err("MESSAGE_PAYLOAD_TOO_LARGE".into());
        }
        let reply = reply_summary(&proto);
        self.call(move |db| db.transaction(|db| {
            let address = chat_identity::resolve(db, &address)?;
            if let Some(row) = diesel::sql_query(format!("{MESSAGE_SELECT} WHERE operation_id=?")).bind::<Text,_>(&operation).get_result::<MessageRow>(db).optional()? {
                let saved = diesel::sql_query("SELECT request FROM message_payloads WHERE message_row=?").bind::<BigInt,_>(row.row_id).get_result::<SavedRequest>(db)?;
                if row.chat_id != address || saved.request != request { return Err(diesel::result::Error::RollbackTransaction); }
                return Ok(row);
            }
            ensure_chat(db, &address, &address, chat::now())?;
            let id = format!("3EB0{:028X}", rand::random::<u128>() & ((1u128 << 112) - 1));
            diesel::sql_query("INSERT INTO messages(chat_id,message_id,sender,sender_name,from_me,timestamp,body,kind,status,operation_id) VALUES(?,?,'@self','',1,?,?,?,'queued',?)")
                .bind::<Text,_>(&address).bind::<Text,_>(id).bind::<BigInt,_>(chat::now()).bind::<Text,_>(body).bind::<Text,_>(kind).bind::<Text,_>(&operation).execute(db)?;
            diesel::sql_query("INSERT INTO message_payloads(message_row,proto,content,request) VALUES(last_insert_rowid(),?,?,?)")
                .bind::<Binary,_>(proto).bind::<Text,_>(content).bind::<Text,_>(request).execute(db)?;
            diesel::sql_query("INSERT INTO message_annotations(message_row,reply) SELECT row_id,? FROM messages WHERE operation_id=?")
                .bind::<Text,_>(reply).bind::<Text,_>(&operation).execute(db)?;
            diesel::sql_query("UPDATE chats SET draft='' WHERE id=?").bind::<Text,_>(address).execute(db)?;
            bump(db)?;
            diesel::sql_query(format!("{MESSAGE_SELECT} WHERE operation_id=?")).bind::<Text,_>(operation).get_result(db)
        })).await
    }
    async fn reserve_action(
        self: &Arc<Self>,
        row: &MessageRow,
        action: String,
        value: String,
        operation: String,
    ) -> Result<(Action, bool), String> {
        let id = row.row_id;
        let address = row.chat_id.clone();
        self.call(move |db| db.transaction(|db| {
            if let Some(saved) = diesel::sql_query(format!("{ACTION_SELECT} WHERE operation=?")).bind::<Text,_>(&operation).get_result::<Action>(db).optional()? {
                #[derive(QueryableByName)] struct Target { #[diesel(sql_type=diesel::sql_types::Nullable<BigInt>)] message_row: Option<i64> }
                let target = diesel::sql_query("SELECT message_row FROM message_actions WHERE operation=?").bind::<Text,_>(&operation).get_result::<Target>(db)?;
                if saved.chat_id != address || saved.action != action || saved.value != value || target.message_row != Some(id) { return Ok(Err("MESSAGE_OPERATION_CONFLICT")); }
                return Ok(Ok((saved, false)));
            }
            // An indeterminate action must be reconciled, never silently repeated with a new ID.
            #[derive(QueryableByName)] struct Count { #[diesel(sql_type=BigInt)] value: i64 }
            if diesel::sql_query("SELECT COUNT(*) AS value FROM message_actions WHERE message_row=? AND action=? AND status IN('submitting','submitted','unknown')")
                .bind::<BigInt,_>(id).bind::<Text,_>(&action).get_result::<Count>(db)?.value > 0 { return Ok(Err("MESSAGE_ACTION_PENDING")); }
            diesel::sql_query("INSERT INTO message_actions(operation,message_row,chat_id,action,value,status,created_at) VALUES(?,?,?,?,?,'submitting',?)")
                .bind::<Text,_>(&operation).bind::<BigInt,_>(id).bind::<Text,_>(address).bind::<Text,_>(action).bind::<Text,_>(value).bind::<BigInt,_>(chat::now()).execute(db)?;
            bump(db)?;
            Ok(Ok((diesel::sql_query(format!("{ACTION_SELECT} WHERE operation=?")).bind::<Text,_>(operation).get_result(db)?, true)))
        })).await?.map_err(str::to_owned)
    }
    #[cfg(test)]
    async fn finish_action(
        self: &Arc<Self>,
        operation: String,
        envelope: String,
        submitted: bool,
    ) -> Result<Action, String> {
        self.finish_action_status(
            operation,
            envelope,
            if submitted { "submitted" } else { "unknown" },
        )
        .await
    }
    async fn finish_action_status(
        self: &Arc<Self>,
        operation: String,
        envelope: String,
        status: &'static str,
    ) -> Result<Action, String> {
        self.call(move |db| db.transaction(|db| {
            diesel::sql_query("UPDATE message_actions SET envelope_id=?,status=? WHERE operation=? AND status='submitting'")
                .bind::<Text,_>(envelope).bind::<Text,_>(status).bind::<Text,_>(&operation).execute(db)?;
            reconcile_acks(db)?; bump(db)?;
            diesel::sql_query(format!("{ACTION_SELECT} WHERE operation=?")).bind::<Text,_>(operation).get_result(db)
        })).await
    }
}

/// ACKs may arrive before the send future publishes its envelope ID.
fn reconcile_acks(db: &mut SqliteConnection) -> QueryResult<()> {
    let rows = diesel::sql_query(format!("{ACTION_SELECT} WHERE status IN('submitting','submitted','unknown') AND EXISTS(SELECT 1 FROM message_action_acks a WHERE a.chat_id=message_actions.chat_id AND a.envelope_id=message_actions.envelope_id)" )).load::<Action>(db)?;
    #[derive(QueryableByName)]
    struct Ack {
        #[diesel(sql_type=Text)]
        status: String,
    }
    for row in rows {
        let ack = diesel::sql_query(
            "SELECT status FROM message_action_acks WHERE chat_id=? AND envelope_id=?",
        )
        .bind::<Text, _>(&row.chat_id)
        .bind::<Text, _>(&row.envelope_id)
        .get_result::<Ack>(db)?;
        diesel::sql_query("UPDATE message_actions SET status=? WHERE operation=?")
            .bind::<Text, _>(&ack.status)
            .bind::<Text, _>(&row.operation)
            .execute(db)?;
        if ack.status != "acknowledged" {
            continue;
        }
        let target = diesel::sql_query(format!("{MESSAGE_SELECT} WHERE row_id=(SELECT message_row FROM message_actions WHERE operation=?)"))
            .bind::<Text,_>(&row.operation).get_result::<MessageRow>(db).optional()?;
        let Some(target) = target else {
            continue;
        };
        if row.action == "edit" || row.action == "revoke" {
            let kind = if row.action == "revoke" {
                "revoked"
            } else {
                "text"
            };
            let proto = if kind == "text" {
                wa::Message::text(row.value.clone()).encode_to_vec()
            } else {
                Vec::new()
            };
            observe(
                db,
                &target.chat_id,
                &target.sender,
                &target.message_id,
                if kind == "text" { &row.value } else { "" },
                kind,
                "",
                &proto,
                row.created_at,
            )?;
        } else if row.action == "react" {
            observe_reaction(
                db,
                &target.chat_id,
                &target.sender,
                &target.message_id,
                "@self",
                &row.value,
                row.created_at,
            )?;
        }
    }
    hydrate(db)?;
    Ok(())
}
pub(crate) async fn acknowledge(
    store: &Arc<ChatStore>,
    address: String,
    envelope: String,
    rejected: bool,
) -> Result<(), String> {
    store.call(move |db| db.transaction(|db| {
        let address = chat_identity::resolve(db, &address)?;
        diesel::sql_query("INSERT INTO message_action_acks(chat_id,envelope_id,status,stamp) VALUES(?,?,?,?) ON CONFLICT(chat_id,envelope_id) DO UPDATE SET status='failed' WHERE excluded.status='failed'")
            .bind::<Text,_>(address).bind::<Text,_>(envelope).bind::<Text,_>(if rejected {"failed"} else {"acknowledged"}).bind::<BigInt,_>(chat::now()).execute(db)?;
        reconcile_acks(db)?;
        diesel::sql_query("DELETE FROM message_action_acks WHERE stamp<? OR rowid NOT IN(SELECT rowid FROM message_action_acks ORDER BY stamp DESC LIMIT 5000)")
            .bind::<BigInt,_>(chat::now() - 86400000).execute(db)?;
        bump(db)?; Ok(())
    })).await
}
fn observe_reaction(
    db: &mut SqliteConnection,
    chat: &str,
    sender: &str,
    id: &str,
    actor: &str,
    emoji: &str,
    stamp: i64,
) -> QueryResult<usize> {
    if cleared(db, chat, sender, id)? {
        return Ok(0);
    }
    diesel::sql_query("INSERT INTO message_reactions(chat_id,sender,message_id,actor,emoji,stamp) VALUES(?,?,?,?,?,?) ON CONFLICT(chat_id,sender,message_id,actor) DO UPDATE SET emoji=excluded.emoji,stamp=excluded.stamp WHERE excluded.stamp>message_reactions.stamp")
        .bind::<Text,_>(chat).bind::<Text,_>(sender).bind::<Text,_>(id).bind::<Text,_>(actor).bind::<Text,_>(emoji).bind::<BigInt,_>(stamp).execute(db)
}
fn cleared(db: &mut SqliteConnection, chat: &str, sender: &str, id: &str) -> QueryResult<bool> {
    #[derive(QueryableByName)]
    struct Count {
        #[diesel(sql_type=BigInt)]
        value: i64,
    }
    Ok(diesel::sql_query("SELECT COUNT(*) AS value FROM cleared_message_keys WHERE chat_id=? AND sender=? AND message_id=?")
        .bind::<Text,_>(chat).bind::<Text,_>(sender).bind::<Text,_>(id).get_result::<Count>(db)?.value > 0)
}
fn observe_remote_action(
    db: &mut SqliteConnection,
    chat: &str,
    sender: &str,
    id: &str,
    action: &str,
    value: &str,
    stamp: i64,
) -> QueryResult<usize> {
    diesel::sql_query("UPDATE message_actions SET status=CASE WHEN value=? THEN 'observed' ELSE 'superseded' END WHERE action=? AND created_at<=? AND status IN('submitting','submitted','unknown') AND message_row IN(SELECT row_id FROM messages WHERE chat_id=? AND sender=? AND message_id=?)")
        .bind::<Text,_>(value).bind::<Text,_>(action).bind::<BigInt,_>(stamp).bind::<Text,_>(chat).bind::<Text,_>(sender).bind::<Text,_>(id).execute(db)
}

/// Reduce controls before the durability hook allows a transport ACK. Original-author scope
/// is derived from the authenticated envelope; incoming key.fromMe is the sender's frame.
pub(crate) async fn reduce(
    store: &Arc<ChatStore>,
    client: &Client,
    batch: &[InboundMessage],
) -> Result<(), String> {
    let own = [client.pn(), client.lid()]
        .into_iter()
        .flatten()
        .map(|j| j.to_non_ad().to_string())
        .collect::<Vec<_>>();
    reduce_with_own(store, &own, batch).await
}
async fn reduce_with_own(
    store: &Arc<ChatStore>,
    own: &[String],
    batch: &[InboundMessage],
) -> Result<(), String> {
    for inbound in batch {
        if inbound.ephemeral_expiration.is_some_and(|n| n > 0) {
            continue;
        }
        let address = inbound.info.source.chat.to_non_ad().to_string();
        if chat::chat_address(&address).is_err() {
            continue;
        }
        let message = &inbound.message;
        if message.ephemeral_message.is_set()
            || message.view_once_message.is_set()
            || message.view_once_message_v2.is_set()
            || message.view_once_message_v2_extension.is_set()
        {
            continue;
        }
        // Never unwrap a view-once/disappearing envelope to retrieve its controls or secrets.
        let protocol = message.protocol_message.as_option();
        let reaction = message.reaction_message.as_option();
        let key = if let Some(r) = reaction {
            r.key.as_option()
        } else {
            protocol.and_then(|p| p.key.as_option())
        };
        let Some(key) = key else {
            continue;
        };
        let Some(id) = key
            .id
            .clone()
            .filter(|id| !id.is_empty() && id.len() <= 128)
        else {
            continue;
        };
        let actor = if inbound.info.source.is_from_me {
            "@self".into()
        } else {
            inbound.info.source.sender.to_non_ad().to_string()
        };
        let address = store.resolve(address).await?;
        if let Some(remote) = key.remote_jid.as_ref() {
            let Ok(remote) = chat::chat_address(remote) else {
                continue;
            };
            if store.resolve(remote).await? != address {
                continue;
            }
        }
        let mut target =
            if let Some(participant) = key.participant.as_ref().filter(|s| !s.is_empty()) {
                let Ok(jid) = participant.parse::<Jid>() else {
                    continue;
                };
                let value = jid.to_non_ad().to_string();
                if own.contains(&value) {
                    "@self".into()
                } else {
                    value
                }
            } else if key.from_me == Some(true) {
                actor.clone()
            } else if !address.ends_with("@g.us") {
                if inbound.info.source.is_from_me {
                    address.clone()
                } else {
                    "@self".into()
                }
            } else {
                continue;
            };
        target = store.resolve(target).await?;
        let actor = store.resolve(actor).await?;
        let stamp = inbound.info.timestamp.timestamp_millis();
        if let Some(reaction) = reaction {
            let emoji = reaction.text.clone().unwrap_or_default();
            if emoji.len() > 64 {
                continue;
            }
            let stamp = reaction
                .sender_timestamp_ms
                .filter(|t| *t >= 0)
                .unwrap_or(stamp);
            store
                .call(move |db| {
                    db.transaction(|db| {
                        let mut changed =
                            observe_reaction(db, &address, &target, &id, &actor, &emoji, stamp)?
                                > 0;
                        if actor == "@self" {
                            changed |= observe_remote_action(
                                db, &address, &target, &id, "react", &emoji, stamp,
                            )? > 0;
                        }
                        if changed {
                            bump(db)?;
                        }
                        Ok(())
                    })
                })
                .await?;
        } else if let Some(protocol) = protocol {
            let revoked = protocol.r#type == Some(wa::message::protocol_message::Type::Revoke);
            let edited = protocol.r#type == Some(wa::message::protocol_message::Type::MessageEdit);
            if !revoked && !edited {
                continue;
            }
            // Sender revokes and edits only. An unverified group participant cannot mutate
            // another author's record; admin revokes require a roster-verified path.
            if target != actor {
                continue;
            }
            let (body, kind, content, proto) = if revoked {
                (String::new(), "revoked".into(), String::new(), Vec::new())
            } else {
                let Some(edited) = protocol.edited_message.as_option() else {
                    continue;
                };
                let Some(value) = chat::content(edited, false) else {
                    continue;
                };
                value
            };
            if ["view_once", "disappearing"].contains(&kind.as_str()) {
                continue;
            }
            let stamp = protocol.timestamp_ms.filter(|t| *t >= 0).unwrap_or(stamp);
            store
                .call(move |db| {
                    db.transaction(|db| {
                        let mut changed = observe(
                            db, &address, &actor, &id, &body, &kind, &content, &proto, stamp,
                        )? > 0;
                        if actor == "@self" {
                            changed |= observe_remote_action(
                                db,
                                &address,
                                &actor,
                                &id,
                                if revoked { "revoke" } else { "edit" },
                                &body,
                                stamp,
                            )? > 0;
                        }
                        if changed {
                            hydrate(db)?;
                            bump(db)?;
                        }
                        Ok(())
                    })
                })
                .await?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::chat_store::Incoming;
    use whatsapp_rust::buffa::MessageField;
    use whatsapp_rust::wacore::types::message::{MessageInfo, MessageSource};

    fn run(f: impl std::future::Future<Output = ()>) {
        tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap()
            .block_on(f);
    }
    fn incoming(chat: &str, sender: &str, id: &str, own: bool) -> Incoming {
        Incoming {
            chat: chat.into(),
            title: chat.into(),
            sender: sender.into(),
            sender_name: String::new(),
            id: id.into(),
            from_me: own,
            timestamp: 1000,
            body: "original".into(),
            kind: "text".into(),
            unread: !own,
            content: String::new(),
            payload: wa::Message::text("original").encode_to_vec(),
        }
    }
    async fn row(store: &Arc<ChatStore>, chat: &str) -> MessageRow {
        store
            .messages(chat.into(), String::new(), 50)
            .await
            .unwrap()
            .items
            .remove(0)
    }
    fn control(
        chat: &str,
        actor: &str,
        target: Option<&str>,
        id: &str,
        action: &str,
        value: &str,
        stamp: i64,
    ) -> InboundMessage {
        let key = wa::MessageKey {
            remote_jid: Some(chat.into()),
            participant: target.map(str::to_owned),
            id: Some(id.into()),
            from_me: Some(true),
            ..Default::default()
        };
        let message = if action == "react" {
            wa::Message {
                reaction_message: MessageField::some(wa::message::ReactionMessage {
                    key: MessageField::some(key),
                    text: Some(value.into()),
                    sender_timestamp_ms: Some(stamp),
                    ..Default::default()
                }),
                ..Default::default()
            }
        } else {
            wa::Message {
                protocol_message: MessageField::some(wa::message::ProtocolMessage {
                    key: MessageField::some(key),
                    r#type: Some(if action == "edit" {
                        wa::message::protocol_message::Type::MessageEdit
                    } else {
                        wa::message::protocol_message::Type::Revoke
                    }),
                    edited_message: if action == "edit" {
                        MessageField::some(wa::Message::text(value))
                    } else {
                        MessageField::none()
                    },
                    timestamp_ms: Some(stamp),
                    ..Default::default()
                }),
                ..Default::default()
            }
        };
        InboundMessage::builder()
            .message(Arc::new(message))
            .info(Arc::new(MessageInfo {
                id: format!("CONTROL-{stamp}").into(),
                source: MessageSource {
                    chat: chat.parse().unwrap(),
                    sender: actor.parse().unwrap(),
                    is_group: chat.ends_with("@g.us"),
                    is_from_me: false,
                    ..Default::default()
                },
                ..Default::default()
            }))
            .build()
    }
    #[test]
    fn prepared_reply_and_forward_keep_protocol_and_operation_scope_across_restart() {
        run(async {
            let path = std::env::temp_dir()
                .join(format!("wharmony-actions-{}.sqlite", rand::random::<u64>()));
            let store = ChatStore::open(path.to_string_lossy().into())
                .await
                .unwrap();
            let chat = "123456789@s.whatsapp.net";
            let jid = chat.parse::<Jid>().unwrap();
            let context = build_quote_context_with_info(
                "ORIGINAL",
                &jid,
                &jid,
                &jid,
                &wa::Message::text("quoted"),
            );
            let message = wa::Message::text_with_context("answer", context);
            let first = store
                .queue_prepared(
                    chat.into(),
                    message.clone(),
                    "reply-fixture-op".into(),
                    "reply-scope".into(),
                )
                .await
                .unwrap();
            assert!(first.reply.contains("quoted"));
            let same = store
                .queue_prepared(
                    chat.into(),
                    message.clone(),
                    "reply-fixture-op".into(),
                    "reply-scope".into(),
                )
                .await
                .unwrap();
            assert_eq!(first.row_id, same.row_id);
            assert!(
                store
                    .queue_prepared(
                        "987654321@s.whatsapp.net".into(),
                        message,
                        "reply-fixture-op".into(),
                        "reply-scope".into()
                    )
                    .await
                    .is_err()
            );
            drop(store);
            let store = ChatStore::open(path.to_string_lossy().into())
                .await
                .unwrap();
            let actual = store.action_proto(&row(&store, chat).await).await.unwrap();
            assert_eq!(
                actual.context_info().unwrap().stanza_id.as_deref(),
                Some("ORIGINAL")
            );
            let forwarded = actual.prepare_for_forward();
            assert!(
                forwarded
                    .context_info()
                    .unwrap()
                    .is_forwarded
                    .unwrap_or(false)
            );
            assert!(forwarded.context_info().unwrap().stanza_id.is_none());
            drop(store);
            let _ = std::fs::remove_file(path);
        });
    }
    #[test]
    fn ack_before_send_completion_and_wrong_chat_ack_never_apply_the_wrong_target() {
        run(async {
            let store = ChatStore::open(":memory:".into()).await.unwrap();
            let chat = "123456789@s.whatsapp.net";
            store
                .ingest(vec![incoming(chat, chat, "A", true)])
                .await
                .unwrap();
            let message = row(&store, chat).await;
            assert!(
                store
                    .reserve_action(
                        &message,
                        "edit".into(),
                        "changed".into(),
                        "action-one-fixture".into()
                    )
                    .await
                    .unwrap()
                    .1
            );
            acknowledge(&store, "other@lid".into(), "OUTER".into(), false)
                .await
                .unwrap();
            let result = store
                .finish_action("action-one-fixture".into(), "OUTER".into(), true)
                .await
                .unwrap();
            assert_eq!(result.status, "submitted");
            assert_eq!(row(&store, chat).await.body, "original");
            acknowledge(&store, chat.into(), "OUTER".into(), false)
                .await
                .unwrap();
            assert_eq!(row(&store, chat).await.body, "changed");
            assert_eq!(row(&store, chat).await.edited, 1);
            acknowledge(&store, chat.into(), "SECOND".into(), true)
                .await
                .unwrap();
            let message = row(&store, chat).await;
            store
                .reserve_action(
                    &message,
                    "revoke".into(),
                    String::new(),
                    "action-two-fixture".into(),
                )
                .await
                .unwrap();
            let result = store
                .finish_action("action-two-fixture".into(), "SECOND".into(), true)
                .await
                .unwrap();
            assert_eq!(result.status, "failed");
            assert_eq!(row(&store, chat).await.kind, "text");
        });
    }
    #[test]
    fn uncertain_actions_survive_restart_without_resend_and_preserve_intent_scope() {
        run(async {
            let path = std::env::temp_dir()
                .join(format!("wharmony-actions-{}.sqlite", rand::random::<u64>()));
            let chat = "123456789@s.whatsapp.net";
            let store = ChatStore::open(path.to_string_lossy().into())
                .await
                .unwrap();
            store
                .ingest(vec![incoming(chat, chat, "A", true)])
                .await
                .unwrap();
            let message = row(&store, chat).await;
            store
                .reserve_action(
                    &message,
                    "edit".into(),
                    "changed".into(),
                    "uncertain-action-op".into(),
                )
                .await
                .unwrap();
            drop(store);
            let store = ChatStore::open(path.to_string_lossy().into())
                .await
                .unwrap();
            let message = row(&store, chat).await;
            assert_eq!(message.action_status, "unknown");
            assert_eq!(message.body, "original");
            let (result, fresh) = store
                .reserve_action(
                    &message,
                    "edit".into(),
                    "changed".into(),
                    "uncertain-action-op".into(),
                )
                .await
                .unwrap();
            assert!(!fresh);
            assert_eq!(result.status, "unknown");
            assert!(
                store
                    .reserve_action(
                        &message,
                        "edit".into(),
                        "different".into(),
                        "uncertain-action-op".into()
                    )
                    .await
                    .is_err()
            );
            assert!(
                store
                    .reserve_action(
                        &message,
                        "edit".into(),
                        "changed".into(),
                        "second-action-op".into()
                    )
                    .await
                    .is_err()
            );
            drop(store);
            let _ = std::fs::remove_file(path);
        });
    }
    #[test]
    fn controls_before_original_and_duplicate_history_cannot_restore_revoked_content() {
        run(async {
            let store = ChatStore::open(":memory:".into()).await.unwrap();
            let chat = "123456789@s.whatsapp.net";
            reduce_with_own(
                &store,
                &[],
                &[control(chat, chat, None, "A", "revoke", "", 2000)],
            )
            .await
            .unwrap();
            store
                .ingest(vec![incoming(chat, chat, "A", false)])
                .await
                .unwrap();
            let message = row(&store, chat).await;
            assert_eq!(message.kind, "revoked");
            assert!(message.body.is_empty());
            assert!(
                store
                    .stored_message_proto(message.row_id)
                    .await
                    .unwrap()
                    .is_none()
            );
            store
                .ingest(vec![incoming(chat, chat, "A", false)])
                .await
                .unwrap();
            reduce_with_own(
                &store,
                &[],
                &[control(
                    chat,
                    chat,
                    None,
                    "A",
                    "edit",
                    "must not reappear",
                    3000,
                )],
            )
            .await
            .unwrap();
            let message = row(&store, chat).await;
            assert_eq!(message.kind, "revoked");
            assert!(message.body.is_empty());
            assert!(
                store
                    .stored_message_proto(message.row_id)
                    .await
                    .unwrap()
                    .is_none()
            );
            assert_eq!(
                store
                    .chats(String::new(), "all".into(), String::new(), 50)
                    .await
                    .unwrap()
                    .items[0]
                    .unread,
                0
            );
        });
    }
    #[test]
    fn group_controls_scope_authors_and_reaction_removal_survives_out_of_order_replay() {
        run(async {
            let store = ChatStore::open(":memory:".into()).await.unwrap();
            let group = "100000@g.us";
            let alice = "100001@lid";
            let bob = "100002@lid";
            store
                .ingest(vec![
                    incoming(group, alice, "SAME", false),
                    incoming(group, bob, "SAME", false),
                ])
                .await
                .unwrap();
            reduce_with_own(
                &store,
                &[],
                &[
                    control(group, bob, Some(alice), "SAME", "edit", "forged", 2000),
                    control(group, alice, Some(alice), "SAME", "edit", "correct", 3000),
                ],
            )
            .await
            .unwrap();
            let rows = store
                .messages(group.into(), String::new(), 50)
                .await
                .unwrap()
                .items;
            assert_eq!(
                rows.iter().find(|m| m.sender == alice).unwrap().body,
                "correct"
            );
            assert_eq!(
                rows.iter().find(|m| m.sender == bob).unwrap().body,
                "original"
            );
            reduce_with_own(
                &store,
                &[],
                &[
                    control(group, bob, Some(alice), "SAME", "react", "👍", 4000),
                    control(group, bob, Some(alice), "SAME", "react", "", 5000),
                    control(group, bob, Some(alice), "SAME", "react", "👍", 4000),
                ],
            )
            .await
            .unwrap();
            let rows = store
                .messages(group.into(), String::new(), 50)
                .await
                .unwrap()
                .items;
            assert_eq!(
                rows.iter().find(|m| m.sender == alice).unwrap().reactions,
                "[]"
            );
        });
    }
    #[test]
    fn identity_merge_preserves_mutations_and_action_ack_scope() {
        run(async {
            let store = ChatStore::open(":memory:".into()).await.unwrap();
            let lid = "111111@lid";
            let pn = "123456789@s.whatsapp.net";
            store
                .ingest(vec![
                    incoming(lid, lid, "A", true),
                    incoming(lid, lid, "B", false),
                ])
                .await
                .unwrap();
            let own = store
                .messages(lid.into(), String::new(), 50)
                .await
                .unwrap()
                .items
                .into_iter()
                .find(|m| m.from_me != 0)
                .unwrap();
            store
                .reserve_action(
                    &own,
                    "edit".into(),
                    "changed".into(),
                    "merge-action-op".into(),
                )
                .await
                .unwrap();
            store
                .finish_action("merge-action-op".into(), "OUTER".into(), true)
                .await
                .unwrap();
            reduce_with_own(
                &store,
                &[],
                &[control(lid, lid, None, "B", "edit", "peer edited", 2000)],
            )
            .await
            .unwrap();
            store
                .merge_identities(vec![(lid.into(), pn.into())])
                .await
                .unwrap();
            acknowledge(&store, lid.into(), "OUTER".into(), false)
                .await
                .unwrap();
            let rows = store
                .messages(pn.into(), String::new(), 50)
                .await
                .unwrap()
                .items;
            assert!(rows.iter().any(|m| m.body == "changed"));
            assert!(rows.iter().any(|m| m.body == "peer edited"));
            assert!(rows.iter().all(|m| m.chat_id == pn));
        });
    }
}

#[cfg(test)]
mod reconciliation_tests {
    use super::*;
    #[test]
    fn clearing_removes_action_content_and_ignores_late_controls() {
        tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap().block_on(async {
            let store = ChatStore::open(":memory:".into()).await.unwrap();
            let chat = "100000@lid";
            store.ingest(vec![crate::chat_store::Incoming {chat:chat.into(),title:chat.into(),sender:chat.into(),sender_name:String::new(),id:"A".into(),from_me:false,timestamp:1000,body:"original".into(),kind:"text".into(),unread:true,content:String::new(),payload:Vec::new()}]).await.unwrap();
            let row = store.messages(chat.into(),String::new(),50).await.unwrap().items.remove(0);
            store.call(move |db| db.transaction(|db| {
                observe(db,chat,chat,"A","edited","text","",&wa::Message::text("edited").encode_to_vec(),2000)?;
                observe_reaction(db,chat,chat,"A","other@lid","👍",2000)?;
                hydrate(db)?; Ok(())
            })).await.unwrap();
            store.reserve_action(&row,"react".into(),"👍".into(),"clear-operation-id".into()).await.unwrap();
            assert_eq!(store.tool_clear(chat.into(),false).await.err().as_deref(),Some("CHAT_HAS_PENDING_MESSAGES"));
            acknowledge(&store,chat.into(),"OUTER".into(),false).await.unwrap();
            store.finish_action("clear-operation-id".into(),"OUTER".into(),true).await.unwrap();
            store.tool_clear(chat.into(),false).await.unwrap();
            store.call(move |db| {
                assert_eq!(observe(db,chat,chat,"A","late content","text","",&wa::Message::text("late content").encode_to_vec(),3000)?,0);
                assert_eq!(observe_reaction(db,chat,chat,"A","other@lid","👍",3000)?,0);
                #[derive(QueryableByName)] struct Count {#[diesel(sql_type=BigInt)] value:i64}
                assert_eq!(diesel::sql_query("SELECT (SELECT COUNT(*) FROM message_mutations)+(SELECT COUNT(*) FROM message_reactions) AS value").get_result::<Count>(db)?.value,0);
                let saved=diesel::sql_query(format!("{ACTION_SELECT} WHERE operation='clear-operation-id'")).get_result::<Action>(db)?;assert!(saved.value.is_empty());Ok(())
            }).await.unwrap();
        });
    }
    #[test]
    fn self_sync_reconciles_unknown_actions_without_sending_them_again() {
        tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap()
            .block_on(async {
                let store = ChatStore::open(":memory:".into()).await.unwrap();
                let chat = "100000@lid";
                store
                    .ingest(vec![crate::chat_store::Incoming {
                        chat: chat.into(),
                        title: chat.into(),
                        sender: chat.into(),
                        sender_name: String::new(),
                        id: "A".into(),
                        from_me: true,
                        timestamp: 1000,
                        body: "original".into(),
                        kind: "text".into(),
                        unread: false,
                        content: String::new(),
                        payload: Vec::new(),
                    }])
                    .await
                    .unwrap();
                let row = store
                    .messages(chat.into(), String::new(), 50)
                    .await
                    .unwrap()
                    .items
                    .remove(0);
                store
                    .reserve_action(
                        &row,
                        "edit".into(),
                        "updated".into(),
                        "self-sync-operation".into(),
                    )
                    .await
                    .unwrap();
                store
                    .finish_action("self-sync-operation".into(), String::new(), false)
                    .await
                    .unwrap();
                store
                    .call(move |db| {
                        db.transaction(|db| {
                            assert_eq!(
                                observe_remote_action(
                                    db,
                                    chat,
                                    "@self",
                                    "A",
                                    "edit",
                                    "updated",
                                    i64::MAX
                                )?,
                                1
                            );
                            Ok(())
                        })
                    })
                    .await
                    .unwrap();
                let row = store
                    .messages(chat.into(), String::new(), 50)
                    .await
                    .unwrap()
                    .items
                    .remove(0);
                assert_eq!(row.action_status, "observed");
                assert!(
                    store
                        .reserve_action(
                            &row,
                            "edit".into(),
                            "next".into(),
                            "self-sync-next-op".into()
                        )
                        .await
                        .unwrap()
                        .1
                );
            });
    }
}

impl Engine {
    pub async fn reply_text(
        &self,
        address: String,
        row: String,
        body: String,
        operation: String,
    ) -> Result<String, String> {
        self.ensure_chat_access().await?;
        if !text_valid(&body) || !operation_valid(&operation) {
            return Err("INVALID_MESSAGE_TEXT".into());
        }
        let address = chat::chat_address(&address)?;
        if self
            .chat
            .store
            .tool_ephemeral(address.clone())
            .await?
            .is_some_and(|n| n > 0)
        {
            return Err("MESSAGE_ACTION_UNAVAILABLE".into());
        }
        let original = self.chat.store.tool_message(address, row_id(&row)?).await?;
        usable(&original)?;
        let proto = self.chat.store.action_proto(&original).await?;
        let jid = original
            .chat_id
            .parse::<Jid>()
            .map_err(|_| "INVALID_ADDRESS")?;
        let sender = if original.from_me != 0 {
            self.store
                .load()
                .await
                .map_err(|_| "ACCOUNT_STORE_FAILED")?
                .and_then(|d| d.pn)
                .ok_or("ACCOUNT_NOT_LINKED")?
        } else {
            original
                .sender
                .parse::<Jid>()
                .map_err(|_| "INVALID_ADDRESS")?
        };
        let context =
            build_quote_context_with_info(&original.message_id, &sender, &jid, &jid, &proto);
        let request = encode(&("reply", original.row_id, &body))?;
        let row = self
            .chat
            .store
            .queue_prepared(
                original.chat_id,
                wa::Message::text_with_context(body, context),
                operation,
                request,
            )
            .await?;
        self.kick_outbox();
        encode(&row)
    }
    pub async fn forward_message(
        &self,
        address: String,
        row: String,
        destination: String,
        operation: String,
    ) -> Result<String, String> {
        self.ensure_chat_access().await?;
        if !operation_valid(&operation) {
            return Err("INVALID_OPERATION_ID".into());
        }
        let original = self
            .chat
            .store
            .tool_message(chat::chat_address(&address)?, row_id(&row)?)
            .await?;
        usable(&original)?;
        if self
            .chat
            .store
            .tool_advanced(original.chat_id.clone())
            .await?
        {
            return Err("ADVANCED_CHAT_PRIVACY_ENABLED".into());
        }
        if ![
            "text", "image", "video", "audio", "document", "sticker", "contact", "location",
        ]
        .contains(&original.kind.as_str())
        {
            return Err("MESSAGE_ACTION_UNAVAILABLE".into());
        }
        let destination = chat::chat_address(&destination)?;
        if self
            .chat
            .store
            .tool_ephemeral(destination.clone())
            .await?
            .is_some_and(|n| n > 0)
        {
            return Err("MESSAGE_ACTION_UNAVAILABLE".into());
        }
        let proto = self
            .chat
            .store
            .action_proto(&original)
            .await?
            .prepare_for_forward();
        let request = encode(&("forward", original.row_id))?;
        let row = self
            .chat
            .store
            .queue_prepared(destination, proto, operation, request)
            .await?;
        self.kick_outbox();
        encode(&row)
    }
    pub async fn act_on_message(
        &self,
        address: String,
        row: String,
        action: String,
        value: String,
        operation: String,
    ) -> Result<String, String> {
        self.ensure_chat_access().await?;
        if !operation_valid(&operation) {
            return Err("INVALID_OPERATION_ID".into());
        }
        let message = self
            .chat
            .store
            .tool_message(chat::chat_address(&address)?, row_id(&row)?)
            .await?;
        usable(&message)?;
        match action.as_str() {
            "edit" if message.from_me != 0 && message.kind == "text" && text_valid(&value) => {}
            "revoke" if message.from_me != 0 && value.is_empty() => {}
            "react" if ["", "👍", "❤️", "😂", "😮", "😢", "🙏"].contains(&value.as_str()) =>
                {}
            _ => return Err("MESSAGE_ACTION_UNAVAILABLE".into()),
        }
        let guard = self.settings_guard()?;
        let (client, generation) = self.settings_client()?;
        let store = self.chat.store.clone();
        let state = self.state.clone();
        self.settings_task(guard, async move {
            crate::settings::settings_current_state(&state, &client, generation)?;
            let chat = message
                .chat_id
                .parse::<Jid>()
                .map_err(|_| "INVALID_ADDRESS")?;
            let sender = if message.from_me != 0 {
                None
            } else {
                Some(
                    message
                        .sender
                        .parse::<Jid>()
                        .map_err(|_| "INVALID_ADDRESS")?,
                )
            };
            let target = MessageRef::new(
                &chat,
                MessageId::new(&message.message_id).map_err(|_| "INVALID_MESSAGE_ID")?,
                sender.as_ref(),
                message.from_me != 0,
            )
            .map_err(|_| "INVALID_MESSAGE_REFERENCE")?;
            let replacement = if action == "edit" {
                let original = store.action_proto(&message).await?;
                if let Some(context) = original.context_info() {
                    wa::Message::text_with_context(value.clone(), context.clone())
                } else {
                    wa::Message::text(value.clone())
                }
            } else {
                wa::Message::default()
            };
            let (saved, fresh) = store
                .reserve_action(&message, action.clone(), value.clone(), operation.clone())
                .await?;
            if !fresh {
                return encode(&saved);
            }
            if let Err(error) = crate::settings::settings_current_state(&state, &client, generation)
            {
                store
                    .finish_action_status(operation, String::new(), "rejected")
                    .await?;
                return Err(error);
            }
            let work = async {
                match action.as_str() {
                    "edit" => {
                        client
                            .edit_message(EditRequest::new(target, replacement))
                            .await
                    }
                    "revoke" => client.revoke_message(&target).await,
                    _ => client.send_reaction(&target, &value).await,
                }
            };
            let sent = tokio::time::timeout(Duration::from_secs(60), work).await;
            // Only typed pre-send failures are rejected. A transport error/timeout can
            // follow a socket write, so retain unknown instead of blindly resending.
            let (status, envelope) = match sent {
                Ok(Ok(result)) => ("submitted", result.message_id.to_string()),
                Ok(Err(
                    SendError::MessageRef(_)
                    | SendError::InvalidSecret(_)
                    | SendError::InvalidRequest(_)
                    | SendError::NotLoggedIn
                    | SendError::NoRecipientDevice(_)
                    | SendError::PrimaryDeviceRejected(_),
                )) => ("rejected", String::new()),
                _ => ("unknown", String::new()),
            };
            let result = store
                .finish_action_status(operation, envelope, status)
                .await?;
            crate::settings::settings_current_state(&state, &client, generation)?;
            encode(&result)
        })
        .await
    }
    pub async fn refresh_message_rows(
        &self,
        address: String,
        rows: String,
    ) -> Result<String, String> {
        self.ensure_chat_access().await?;
        if rows.len() > 300000 {
            return Err("INVALID_MESSAGE_QUERY".into());
        }
        let ids: Vec<i64> = serde_json::from_str(&rows).map_err(|_| "INVALID_MESSAGE_QUERY")?;
        if ids.len() > 20000 || ids.iter().any(|n| *n < 1) {
            return Err("INVALID_MESSAGE_QUERY".into());
        }
        let address = chat::chat_address(&address)?;
        let rows = self.chat.store.call(move |db| db.transaction(|db| {
            let address = chat_identity::resolve(db, &address)?;
            diesel::sql_query(format!("{MESSAGE_SELECT} WHERE chat_id=? AND row_id IN(SELECT value FROM json_each(?)) ORDER BY timestamp,row_id"))
                .bind::<Text,_>(address).bind::<Text,_>(rows).load::<MessageRow>(db)
        })).await?;
        encode(&rows)
    }
    pub async fn list_starred_messages(
        &self,
        query: String,
        cursor: String,
        limit: u32,
    ) -> Result<String, String> {
        self.ensure_chat_access().await?;
        if query.len() > 256 {
            return Err("INVALID_MESSAGE_QUERY".into());
        }
        let (time, row) = if cursor.is_empty() {
            (i64::MAX, i64::MAX)
        } else {
            let (a, b) = cursor.split_once(':').ok_or("INVALID_CURSOR")?;
            (
                a.parse::<i64>().map_err(|_| "INVALID_CURSOR")?,
                b.parse::<i64>().map_err(|_| "INVALID_CURSOR")?,
            )
        };
        let page = self.chat.store.call(move |db| db.transaction(|db| {
            let mut items = diesel::sql_query(format!("{MESSAGE_SELECT} WHERE EXISTS(SELECT 1 FROM message_stars WHERE message_row=messages.row_id) AND kind NOT IN('revoked','disappearing','view_once') AND (?='' OR instr(lower(body),lower(?))>0 OR instr(lower(sender_name),lower(?))>0) AND (timestamp<? OR(timestamp=? AND row_id<?)) ORDER BY timestamp DESC,row_id DESC LIMIT ?"))
                .bind::<Text,_>(&query).bind::<Text,_>(&query).bind::<Text,_>(&query).bind::<BigInt,_>(time).bind::<BigInt,_>(time).bind::<BigInt,_>(row).bind::<BigInt,_>(i64::from(limit.clamp(1,100))+1).load::<MessageRow>(db)?;
            let next_cursor = if items.len() > limit.clamp(1,100) as usize {items.pop(); items.last().map(|m| format!("{}:{}",m.timestamp,m.row_id)).unwrap_or_default()} else {String::new()};
            Ok(Page {items,next_cursor,revision:revision(db)?})
        })).await?;
        encode(&page)
    }
}
