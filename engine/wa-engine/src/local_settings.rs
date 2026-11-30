//! Local settings which reference the authoritative Rust conversation store.
//! Lists are device-local; this is not WhatsApp app-state synchronization.
use crate::chat_store::{ChatStore, MessageRow, CHAT_SELECT, MESSAGE_SELECT, revision};
use crate::Engine;
use diesel::prelude::*;
use diesel::sql_types::{BigInt, Text};
use serde::Serialize;
use std::sync::Arc;

#[derive(Serialize, QueryableByName)]
#[serde(rename_all = "camelCase")]
pub struct ChatList {
    #[diesel(sql_type = Text)] pub id: String,
    #[diesel(sql_type = Text)] pub name: String,
    #[diesel(sql_type = BigInt)] pub count: i64,
}
#[derive(QueryableByName)]
struct Id { #[diesel(sql_type = Text)] value: String }
#[derive(QueryableByName)]
struct Count { #[diesel(sql_type = BigInt)] value: i64 }
#[derive(Serialize, QueryableByName)]
#[serde(rename_all = "camelCase")]
pub struct ChatStatistics {
    #[diesel(sql_type = BigInt)] pub conversations: i64,
    #[diesel(sql_type = BigInt)] pub messages: i64,
    #[diesel(sql_type = BigInt)] pub text_bytes: i64,
    #[diesel(sql_type = BigInt)] pub pending: i64,
}
#[derive(Serialize, QueryableByName)]
#[serde(rename_all = "camelCase")]
pub struct NotificationEvent {
    #[diesel(sql_type = Text)] pub id: String,
    #[diesel(sql_type = Text)] pub chat_id: String,
    #[diesel(sql_type = Text)] pub title: String,
    #[diesel(sql_type = Text)] pub body: String,
    #[diesel(sql_type = Text)] pub kind: String,
    #[diesel(sql_type = BigInt)] pub timestamp: i64,
    #[diesel(sql_type = Text)] pub aliases: String,
}
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct ExportMessage { id: String, sender: String, from_me: bool, timestamp: i64, body: String, kind: String, status: String }
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct ConversationExport { version: u8, chat_id: String, title: String, revision: String, messages: Vec<ExportMessage> }

fn id(value: &str) -> Result<i64, String> {
    let number = value.parse::<i64>().map_err(|_| "INVALID_LIST_ID")?;
    if number < 1 || number.to_string() != value { return Err("INVALID_LIST_ID".into()); }
    Ok(number)
}
pub(crate) fn list_filter(value: &str) -> Result<i64, String> {
    if ["all", "group", "unread", "contacts"].contains(&value) { return Ok(0); }
    id(value.strip_prefix("list:").ok_or("INVALID_CHAT_QUERY")?)
}
fn list_name(value: &str) -> Result<(), String> {
    if value.trim().is_empty() || value.chars().count() > 30 || value.chars().any(char::is_control) {
        return Err("INVALID_LIST_NAME".into());
    }
    Ok(())
}
fn encode<T: Serialize>(value: &T) -> Result<String, String> {
    serde_json::to_string(value).map_err(|_| "SETTINGS_SERIALIZATION_FAILED".into())
}
impl ChatStore {
    pub async fn lists(self: &Arc<Self>) -> Result<Vec<ChatList>, String> {
        self.call(|db| diesel::sql_query("SELECT CAST(l.id AS TEXT) AS id,l.name,COUNT(m.chat_id) AS count FROM chat_lists l LEFT JOIN chat_list_members m ON m.list_id=l.id GROUP BY l.id ORDER BY l.id").load(db)).await
    }
    pub async fn list_members(self: &Arc<Self>, list: String) -> Result<Vec<String>, String> {
        let list = id(&list)?;
        self.call(move |db| diesel::sql_query("SELECT chat_id AS value FROM chat_list_members WHERE list_id=? ORDER BY chat_id")
            .bind::<BigInt,_>(list).load::<Id>(db)).await.map(|rows| rows.into_iter().map(|row|row.value).collect())
    }
    pub async fn save_list(self: &Arc<Self>, list: String, name: String, members: Vec<String>) -> Result<String, String> {
        if members.len() > 1000 { return Err("LIST_TOO_LARGE".into()); }
        let existing = if list.is_empty() { None } else { Some(id(&list)?) };
        if existing != Some(1) { list_name(&name)?; }
        self.call(move |db| db.transaction(|db| {
            let list = match existing {
                Some(value) => {
                    let exists = diesel::sql_query("SELECT COUNT(*) AS value FROM chat_lists WHERE id=?").bind::<BigInt,_>(value).get_result::<Count>(db)?.value;
                    if exists != 1 { return Err(diesel::result::Error::RollbackTransaction); }
                    if value != 1 { diesel::sql_query("UPDATE chat_lists SET name=? WHERE id=?").bind::<Text,_>(&name).bind::<BigInt,_>(value).execute(db)?; }
                    value
                },
                None => {
                    let count = diesel::sql_query("SELECT COUNT(*) AS value FROM chat_lists").get_result::<Count>(db)?.value;
                    if count >= 50 { return Err(diesel::result::Error::RollbackTransaction); }
                    diesel::sql_query("INSERT INTO chat_lists(name) VALUES(?)").bind::<Text,_>(&name).execute(db)?;
                    diesel::sql_query("SELECT last_insert_rowid() AS value").get_result::<Count>(db)?.value
                }
            };
            diesel::sql_query("DELETE FROM chat_list_members WHERE list_id=?").bind::<BigInt,_>(list).execute(db)?;
            // FK failures roll back the entire rename and membership replacement.
            for member in members { let member = crate::chat_identity::resolve(db, &member)?; diesel::sql_query("INSERT OR IGNORE INTO chat_list_members(list_id,chat_id) VALUES(?,?)").bind::<BigInt,_>(list).bind::<Text,_>(member).execute(db)?; }
            diesel::sql_query("UPDATE meta SET value=value+1 WHERE id=1").execute(db)?;
            Ok(list.to_string())
        })).await
    }
    pub async fn delete_list(self: &Arc<Self>, list: String) -> Result<(), String> {
        let list = id(&list)?;
        if list == 1 { return Err("BUILTIN_LIST".into()); }
        self.call(move |db| db.transaction(|db| {
            let count = diesel::sql_query("DELETE FROM chat_lists WHERE id=?").bind::<BigInt,_>(list).execute(db)?;
            if count == 0 { return Err(diesel::result::Error::RollbackTransaction); }
            diesel::sql_query("UPDATE meta SET value=value+1 WHERE id=1").execute(db)?;
            Ok(())
        })).await
    }
    pub async fn statistics(self: &Arc<Self>) -> Result<ChatStatistics, String> {
        self.call(|db| diesel::sql_query("SELECT (SELECT COUNT(*) FROM chats) AS conversations,COUNT(*) AS messages,COALESCE(SUM(length(CAST(body AS BLOB))),0) AS text_bytes,COALESCE(SUM(CASE WHEN status IN ('queued','submitting','unknown','failed') AND operation_id<>'' THEN 1 ELSE 0 END),0) AS pending FROM messages").get_result(db)).await
    }
    pub async fn export_conversation(self: &Arc<Self>, chat: String) -> Result<String, String> {
        self.call(move |db| db.transaction(|db| {
            let chat = crate::chat_identity::resolve(db, &chat)?;
            let title = diesel::sql_query(format!("{CHAT_SELECT} WHERE c.id=?")).bind::<Text,_>(&chat).get_result::<crate::chat_store::ChatRow>(db)?.title;
            let count = diesel::sql_query("SELECT COUNT(*) AS value FROM messages WHERE chat_id=?").bind::<Text,_>(&chat).get_result::<Count>(db)?.value;
            let size = diesel::sql_query("SELECT COALESCE(SUM(length(CAST(body AS BLOB))),0) AS value FROM messages WHERE chat_id=?").bind::<Text,_>(&chat).get_result::<Count>(db)?.value;
            if count > 20000 || size > 8*1024*1024 { return Ok(Err("CHAT_EXPORT_TOO_LARGE".to_string())); }
            let rows = diesel::sql_query(format!("{MESSAGE_SELECT} WHERE chat_id=? ORDER BY timestamp,row_id")).bind::<Text,_>(&chat).load::<MessageRow>(db)?;
            let messages = rows.into_iter().map(|row| ExportMessage { id: row.message_id, sender: row.sender, from_me: row.from_me != 0,
                timestamp: row.timestamp, body: row.body, kind: row.kind, status: row.status }).collect();
            Ok(encode(&ConversationExport { version: 1, chat_id: chat, title, revision: revision(db)?, messages }))
        })).await?
    }
    pub async fn notification_events(self: &Arc<Self>) -> Result<Vec<NotificationEvent>, String> {
        self.call(|db| db.transaction(|db| {
            diesel::sql_query("DELETE FROM notification_events WHERE created_at<?").bind::<BigInt,_>(crate::chat::now()-86400000).execute(db)?;
            diesel::sql_query("SELECT CAST(e.id AS TEXT) AS id,m.chat_id,substr(c.title,1,128) AS title,substr(m.body,1,512) AS body,m.kind,m.timestamp,COALESCE((SELECT group_concat(alias,',') FROM chat_aliases WHERE canonical=c.id),'') AS aliases FROM notification_events e JOIN messages m ON m.row_id=e.message_row JOIN chats c ON c.id=m.chat_id WHERE c.unread>0 AND m.unread=1 ORDER BY e.id LIMIT 50").load(db)
        })).await
    }
    pub async fn acknowledge_notifications(self: &Arc<Self>, ids: Vec<String>) -> Result<(), String> {
        if ids.len() > 50 { return Err("INVALID_NOTIFICATION_ACK".into()); }
        let ids: Vec<i64> = ids.iter().map(|value| id(value)).collect::<Result<_,_>>()?;
        self.call(move |db| db.transaction(|db| {
            for value in ids { diesel::sql_query("DELETE FROM notification_events WHERE id=?").bind::<BigInt,_>(value).execute(db)?; }
            Ok(())
        })).await
    }
}
impl Engine {
    pub async fn chat_lists(&self) -> Result<String, String> { self.ensure_chat_access().await?; encode(&self.chat.store.lists().await?) }
    pub async fn chat_list_members(&self, id: String) -> Result<String, String> { self.ensure_chat_access().await?; encode(&self.chat.store.list_members(id).await?) }
    pub async fn save_chat_list(&self, id: String, name: String, members: String) -> Result<String, String> {
        self.ensure_chat_access().await?;
        if members.len() > 100000 { return Err("LIST_TOO_LARGE".into()); }
        let members: Vec<String> = serde_json::from_str(&members).map_err(|_| "INVALID_LIST_MEMBERS")?;
        let members = members.iter().map(|row| crate::chat::chat_address(row)).collect::<Result<Vec<_>,_>>()?;
        self.chat.store.save_list(id,name,members).await
    }
    pub async fn delete_chat_list(&self, id: String) -> Result<(), String> { self.ensure_chat_access().await?; self.chat.store.delete_list(id).await }
    pub async fn chat_statistics(&self) -> Result<String, String> { self.ensure_chat_access().await?; encode(&self.chat.store.statistics().await?) }
    pub async fn export_conversation(&self, address: String) -> Result<String, String> { self.ensure_chat_access().await?; self.chat.store.export_conversation(crate::chat::chat_address(&address)?).await }
    pub async fn notification_events(&self) -> Result<String, String> { self.ensure_chat_access().await?; encode(&self.chat.store.notification_events().await?) }
    pub async fn acknowledge_notifications(&self, ids: String) -> Result<(), String> {
        self.ensure_chat_access().await?;
        if ids.len() > 2048 { return Err("INVALID_NOTIFICATION_ACK".into()); }
        let ids: Vec<String> = serde_json::from_str(&ids).map_err(|_| "INVALID_NOTIFICATION_ACK")?;
        self.chat.store.acknowledge_notifications(ids).await
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn run(f: impl std::future::Future<Output=()>) { tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap().block_on(f); }
    #[test] fn lists_replace_members_atomically_filter_real_chats_and_protect_favorites() { run(async {
        let s=ChatStore::open(":memory:".into()).await.unwrap();
        s.create_chat("a@lid".into(),1).await.unwrap(); s.create_chat("b@lid".into(),2).await.unwrap();
        let list=s.save_list("".into(),"工作".into(),vec!["a@lid".into()]).await.unwrap();
        assert_eq!(s.chats("".into(),format!("list:{list}"),"".into(),50).await.unwrap().items[0].id,"a@lid");
        let before=s.revision().await.unwrap();
        assert!(s.save_list(list.clone(),"Wrong".into(),vec!["missing@lid".into()]).await.is_err());
        assert_eq!(s.revision().await.unwrap(),before); assert_eq!(s.lists().await.unwrap()[1].name,"工作");
        assert_eq!(s.list_members(list.clone()).await.unwrap(),vec!["a@lid"]);
        s.save_list(list.clone(),"改名".into(),vec!["b@lid".into(),"b@lid".into()]).await.unwrap();
        assert_eq!(s.lists().await.unwrap()[1].count,1);
        assert!(s.delete_list("1".into()).await.is_err());
        s.save_list("1".into(),"Ignored".into(),vec!["a@lid".into()]).await.unwrap(); assert_eq!(s.lists().await.unwrap()[0].name,"");
        s.delete_list(list).await.unwrap(); assert_eq!(s.lists().await.unwrap().len(),1);
        assert!(list_filter("list:1 OR 1=1").is_err()); assert!(list_filter("list:01").is_err());
        assert!(list_name("\n").is_err());
    }); }
    fn incoming(id: &str, unread: bool, from_me: bool) -> crate::chat_store::Incoming {
        crate::chat_store::Incoming { chat:"a@lid".into(), title:"Actual title".into(), sender:"b@lid".into(), sender_name:"Sender".into(), id:id.into(), from_me,
            timestamp:100,body:"Actual body".into(),kind:"text".into(),unread,content:String::new(),payload:Vec::new() }
    }
    #[test] fn notifications_only_follow_new_unread_inbound_and_survive_failed_delivery() { run(async {
        let s=ChatStore::open(":memory:".into()).await.unwrap();
        s.ingest(vec![incoming("history",false,false),incoming("own",true,true),incoming("live",true,false)]).await.unwrap();
        let first=s.notification_events().await.unwrap(); assert_eq!(first.len(),1); assert_eq!(first[0].body,"Actual body");
        assert_eq!(s.notification_events().await.unwrap()[0].id,first[0].id);
        s.ingest(vec![incoming("live",true,false)]).await.unwrap(); assert_eq!(s.notification_events().await.unwrap().len(),1);
        s.acknowledge_notifications(vec![first[0].id.clone()]).await.unwrap(); assert!(s.notification_events().await.unwrap().is_empty());
        s.ingest(vec![incoming("live2",true,false)]).await.unwrap(); s.mark_read("a@lid".into()).await.unwrap(); assert!(s.notification_events().await.unwrap().is_empty());
    }); }
    #[test] fn export_is_a_consistent_visible_message_snapshot_without_protocol_keys_or_drafts() { run(async {
        let s=ChatStore::open(":memory:".into()).await.unwrap();
        s.ingest(vec![incoming("visible",true,false)]).await.unwrap(); s.draft("a@lid".into(),"Private unsent draft".into()).await.unwrap();
        let value=s.export_conversation("a@lid".into()).await.unwrap();
        let json:serde_json::Value=serde_json::from_str(&value).unwrap();
        assert_eq!(json["messages"][0]["body"],"Actual body"); assert_eq!(json["revision"],s.revision().await.unwrap());
        assert!(!value.contains("Private unsent draft")); assert!(!value.contains("operationId")); assert_eq!(json.as_object().unwrap().len(),5);
        let stats=s.statistics().await.unwrap(); assert_eq!(stats.messages,1); assert_eq!(stats.text_bytes,11);
    }); }
}
