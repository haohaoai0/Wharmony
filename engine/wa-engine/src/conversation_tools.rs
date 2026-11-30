//! Conversation read models and confirmed app-state actions. No UI database.
use crate::{Engine, chat, chat_identity, chat_store::{ChatRow, ChatStore, MessageRow, Page, CHAT_SELECT, MESSAGE_SELECT, bump, revision}};
use diesel::{prelude::*, connection::SimpleConnection, sql_types::{BigInt, Integer, Text}};
use serde::Serialize;
use std::{sync::Arc, time::Duration};
use whatsapp_rust::{AppStateResyncMode, Client, Jid, MessageId, MessageRef, WAPatchName, types::events::Event};
use whatsapp_rust::buffa::{Message as ProtoMessage,MessageField};
use whatsapp_rust::waproto::whatsapp as wa;
use whatsapp_rust::wacore::stanza::groups::GroupNotificationAction;
use whatsapp_rust::wacore_binary::JidExt;

pub(crate) fn initialize(db: &mut SqliteConnection) -> QueryResult<()> {
    db.batch_execute("CREATE TABLE IF NOT EXISTS message_stars(message_row INTEGER PRIMARY KEY REFERENCES messages(row_id) ON DELETE CASCADE);
        CREATE TABLE IF NOT EXISTS chat_preferences(chat_id TEXT PRIMARY KEY REFERENCES chats(id) ON DELETE CASCADE,muted_until BIGINT NOT NULL DEFAULT 0,mute_stamp BIGINT NOT NULL DEFAULT -1);
        CREATE TABLE IF NOT EXISTS chat_privacy(chat_id TEXT PRIMARY KEY REFERENCES chats(id) ON DELETE CASCADE,locked INTEGER,lock_stamp BIGINT NOT NULL DEFAULT -1,ephemeral BIGINT,advanced INTEGER);
        CREATE TABLE IF NOT EXISTS cleared_message_keys(chat_id TEXT NOT NULL,sender TEXT NOT NULL,message_id TEXT NOT NULL,PRIMARY KEY(chat_id,sender,message_id));
        CREATE TABLE IF NOT EXISTS message_star_keys(chat_id TEXT NOT NULL,message_id TEXT NOT NULL,sender TEXT NOT NULL,from_me INTEGER NOT NULL,starred INTEGER NOT NULL,stamp BIGINT NOT NULL,PRIMARY KEY(chat_id,message_id,sender,from_me));")?;
    // Upgrade the already-created development product table without discarding observations.
    let columns = diesel::sql_query("SELECT name FROM pragma_table_info('chat_privacy')").load::<Column>(db)?;
    for (name, declaration) in [("ephemeral_stamp", "BIGINT NOT NULL DEFAULT -1"), ("advanced_stamp", "BIGINT NOT NULL DEFAULT -1"), ("pending_ephemeral", "BIGINT"), ("pending_advanced", "INTEGER"), ("pending_ephemeral_stamp", "BIGINT NOT NULL DEFAULT -1"), ("pending_advanced_stamp", "BIGINT NOT NULL DEFAULT -1")] {
        if !columns.iter().any(|column| column.name == name) {
            db.batch_execute(&format!("ALTER TABLE chat_privacy ADD COLUMN {name} {declaration};"))?;
        }
    }
    Ok(())
}

#[derive(QueryableByName)]
struct Column { #[diesel(sql_type=Text)] name:String }

#[derive(QueryableByName)]
struct Count { #[diesel(sql_type=BigInt)] value: i64 }
#[derive(QueryableByName, Serialize)]
#[serde(rename_all="camelCase")]
struct Counts {
    #[diesel(sql_type=BigInt)] messages:i64, #[diesel(sql_type=BigInt)] media:i64,
    #[diesel(sql_type=BigInt)] links:i64, #[diesel(sql_type=BigInt)] documents:i64,
    #[diesel(sql_type=BigInt)] starred:i64, #[diesel(sql_type=BigInt)] bytes:i64,
}
#[derive(Serialize)]
#[serde(rename_all="camelCase")]
struct ConversationDetails {
    chat:ChatRow, phone:String, messages:i64,media:i64,links:i64,documents:i64,starred:i64,bytes:i64,muted_until:i64,favorite:bool,
}
#[derive(QueryableByName)]
struct PrivacyValues {
    #[diesel(sql_type=diesel::sql_types::Nullable<Integer>)] locked:Option<i32>,
    #[diesel(sql_type=diesel::sql_types::Nullable<BigInt>)] ephemeral:Option<i64>,
    #[diesel(sql_type=diesel::sql_types::Nullable<Integer>)] advanced:Option<i32>,
    #[diesel(sql_type=diesel::sql_types::Nullable<BigInt>)] pending_ephemeral:Option<i64>,
    #[diesel(sql_type=diesel::sql_types::Nullable<Integer>)] pending_advanced:Option<i32>,
}
#[derive(Serialize)]
#[serde(rename_all="camelCase")]
pub(crate) struct ConversationPrivacy {
    pub locked:Option<bool>, pub ephemeral:Option<i64>, pub advanced:Option<bool>,
    pub state:String, pub pending_ephemeral:Option<i64>, pub pending_advanced:Option<bool>,
}
fn encode<T:Serialize>(value:&T)->Result<String,String>{serde_json::to_string(value).map_err(|_|"CHAT_SERIALIZATION_FAILED".into())}
fn row_id(value:&str)->Result<i64,String>{let id=value.parse::<i64>().map_err(|_|"INVALID_MESSAGE_ID")?;if id<1||id.to_string()!=value{return Err("INVALID_MESSAGE_ID".into());}Ok(id)}

#[derive(Clone, Copy)]
enum PrivacyField { Ephemeral, Advanced }
impl PrivacyField {
    fn column(self)->&'static str { match self { Self::Ephemeral=>"ephemeral", Self::Advanced=>"advanced" } }
}
fn observe_privacy(db:&mut SqliteConnection,address:&str,field:PrivacyField,value:i64,stamp:i64)->QueryResult<()> {
    let address=chat_identity::resolve(db,address)?;
    crate::chat_store::ensure_chat(db,&address,&address,0)?;
    let column=field.column();
    // Timestamps belong to the protocol action, not to the time this replay was delivered.
    let n=diesel::sql_query(format!("INSERT INTO chat_privacy(chat_id,{column},{column}_stamp) VALUES(?,?,?) ON CONFLICT(chat_id) DO UPDATE SET {column}=excluded.{column},{column}_stamp=excluded.{column}_stamp WHERE excluded.{column}_stamp>=chat_privacy.{column}_stamp"))
        .bind::<Text,_>(&address).bind::<BigInt,_>(value).bind::<BigInt,_>(stamp).execute(db)?;
    if n>0 {
        diesel::sql_query(format!("UPDATE chat_privacy SET pending_{column}=NULL WHERE chat_id=? AND pending_{column}=? AND pending_{column}_stamp<=?"))
            .bind::<Text,_>(&address).bind::<BigInt,_>(value).bind::<BigInt,_>(stamp).execute(db)?;
        bump(db)?;
    }
    Ok(())
}

/// Protocol control messages carry chat policy even though they have no visible message body.
pub(crate) async fn reduce_event(store:&Arc<ChatStore>,event:&Event,_client:&Arc<Client>)->Result<(),String> {
    match event {
        Event::Messages(batch)=>{
            for inbound in batch.messages.iter() {
                let address=inbound.info.source.chat.to_non_ad().to_string();
                if chat::chat_address(&address).is_err(){continue;}
                let Some(protocol)=inbound.message.protocol_message.as_option() else{continue;};
                if protocol.r#type==Some(wa::message::protocol_message::Type::EphemeralSetting) {
                    if let (Some(duration),Some(seconds))=(protocol.ephemeral_expiration,protocol.ephemeral_setting_timestamp) {
                        if seconds<0 {continue;}
                        let stamp=seconds.saturating_mul(1000);
                        store.call(move|db|db.transaction(|db|observe_privacy(db,&address,PrivacyField::Ephemeral,i64::from(duration),stamp))).await?;
                    }
                } else if protocol.r#type==Some(wa::message::protocol_message::Type::LimitSharing) {
                    if let Some(limit)=protocol.limit_sharing.as_option() {
                        if let (Some(enabled),Some(stamp))=(limit.sharing_limited,limit.limit_sharing_setting_timestamp) {
                            if stamp<0 {continue;}
                            store.call(move|db|db.transaction(|db|observe_privacy(db,&address,PrivacyField::Advanced,i64::from(enabled),stamp))).await?;
                        }
                    }
                }
            }
            Ok(())
        },
        Event::GroupUpdate(update)=>{
            let address=update.group_jid.to_non_ad().to_string();let stamp=update.timestamp.timestamp_millis();
            let observation=match update.action.as_ref() {
                GroupNotificationAction::Ephemeral{expiration,..}=>Some((PrivacyField::Ephemeral,i64::from(*expiration))),
                GroupNotificationAction::LimitSharingEnabled{..}=>Some((PrivacyField::Advanced,1)),
                _=>None,
            };
            if let Some((field,value))=observation {store.call(move|db|db.transaction(|db|observe_privacy(db,&address,field,value,stamp))).await?;}
            Ok(())
        },
        _=>Ok(())
    }
}

pub(crate) fn hydrate_stars(db:&mut SqliteConnection)->QueryResult<()> {
    db.batch_execute("DELETE FROM message_stars WHERE message_row IN(SELECT m.row_id FROM messages m JOIN message_star_keys k ON k.chat_id=m.chat_id AND k.message_id=m.message_id AND k.from_me=m.from_me AND (k.sender='' OR k.sender=m.sender) WHERE k.starred=0);
        INSERT OR IGNORE INTO message_stars SELECT m.row_id FROM messages m JOIN message_star_keys k ON k.chat_id=m.chat_id AND k.message_id=m.message_id AND k.from_me=m.from_me AND (k.sender='' OR k.sender=m.sender) WHERE k.starred=1;")
}
/// Called in the same transaction as the PN/LID merge, before the alias chat is deleted.
pub(crate) fn merge_tools(db:&mut SqliteConnection,alias:&str,canonical:&str)->QueryResult<()> {
    diesel::sql_query("INSERT INTO chat_preferences(chat_id,muted_until,mute_stamp) SELECT ?,muted_until,mute_stamp FROM chat_preferences WHERE chat_id=? ON CONFLICT(chat_id) DO UPDATE SET muted_until=excluded.muted_until,mute_stamp=excluded.mute_stamp WHERE excluded.mute_stamp>chat_preferences.mute_stamp")
        .bind::<Text,_>(canonical).bind::<Text,_>(alias).execute(db)?;
    diesel::sql_query("INSERT INTO chat_privacy(chat_id,locked,lock_stamp,ephemeral,ephemeral_stamp,advanced,advanced_stamp,pending_ephemeral,pending_ephemeral_stamp,pending_advanced,pending_advanced_stamp) SELECT ?,locked,lock_stamp,ephemeral,ephemeral_stamp,advanced,advanced_stamp,pending_ephemeral,pending_ephemeral_stamp,pending_advanced,pending_advanced_stamp FROM chat_privacy WHERE chat_id=? ON CONFLICT(chat_id) DO UPDATE SET locked=CASE WHEN excluded.lock_stamp>chat_privacy.lock_stamp THEN excluded.locked ELSE chat_privacy.locked END,lock_stamp=MAX(chat_privacy.lock_stamp,excluded.lock_stamp),ephemeral=CASE WHEN excluded.ephemeral_stamp>chat_privacy.ephemeral_stamp THEN excluded.ephemeral ELSE chat_privacy.ephemeral END,ephemeral_stamp=MAX(chat_privacy.ephemeral_stamp,excluded.ephemeral_stamp),advanced=CASE WHEN excluded.advanced_stamp>chat_privacy.advanced_stamp THEN excluded.advanced ELSE chat_privacy.advanced END,advanced_stamp=MAX(chat_privacy.advanced_stamp,excluded.advanced_stamp),pending_ephemeral=CASE WHEN excluded.pending_ephemeral_stamp>chat_privacy.pending_ephemeral_stamp AND excluded.pending_ephemeral_stamp>=chat_privacy.ephemeral_stamp THEN excluded.pending_ephemeral ELSE chat_privacy.pending_ephemeral END,pending_ephemeral_stamp=MAX(chat_privacy.pending_ephemeral_stamp,excluded.pending_ephemeral_stamp),pending_advanced=CASE WHEN excluded.pending_advanced_stamp>chat_privacy.pending_advanced_stamp AND excluded.pending_advanced_stamp>=chat_privacy.advanced_stamp THEN excluded.pending_advanced ELSE chat_privacy.pending_advanced END,pending_advanced_stamp=MAX(chat_privacy.pending_advanced_stamp,excluded.pending_advanced_stamp)")
        .bind::<Text,_>(canonical).bind::<Text,_>(alias).execute(db)?;
    diesel::sql_query("INSERT INTO message_star_keys(chat_id,message_id,sender,from_me,starred,stamp) SELECT CASE WHEN chat_id=? THEN ? ELSE chat_id END,message_id,CASE WHEN sender=? THEN ? ELSE sender END,from_me,starred,stamp FROM message_star_keys WHERE chat_id=? OR sender=? ON CONFLICT(chat_id,message_id,sender,from_me) DO UPDATE SET starred=excluded.starred,stamp=excluded.stamp WHERE excluded.stamp>message_star_keys.stamp")
        .bind::<Text,_>(alias).bind::<Text,_>(canonical).bind::<Text,_>(alias).bind::<Text,_>(canonical).bind::<Text,_>(alias).bind::<Text,_>(alias).execute(db)?;
    diesel::sql_query("DELETE FROM message_star_keys WHERE chat_id=? OR sender=?").bind::<Text,_>(alias).bind::<Text,_>(alias).execute(db)?;
    diesel::sql_query("INSERT OR IGNORE INTO cleared_message_keys(chat_id,sender,message_id) SELECT CASE WHEN chat_id=? THEN ? ELSE chat_id END,CASE WHEN sender=? THEN ? ELSE sender END,message_id FROM cleared_message_keys WHERE chat_id=? OR sender=?")
        .bind::<Text,_>(alias).bind::<Text,_>(canonical).bind::<Text,_>(alias).bind::<Text,_>(canonical).bind::<Text,_>(alias).bind::<Text,_>(alias).execute(db)?;
    diesel::sql_query("DELETE FROM cleared_message_keys WHERE chat_id=? OR sender=?").bind::<Text,_>(alias).bind::<Text,_>(alias).execute(db)?;
    Ok(())
}

pub(crate) struct PrivacySnapshot {
    pub address:String, pub ephemeral:Option<u32>, pub ephemeral_stamp:Option<i64>,
    pub advanced:Option<bool>, pub advanced_stamp:Option<i64>,
}
pub(crate) async fn apply_history_privacy(store:&Arc<ChatStore>,snapshots:Vec<PrivacySnapshot>)->Result<(),String> {
    store.call(move|db|db.transaction(|db|{
        for snapshot in snapshots {
            if let(Some(value),Some(stamp))=(snapshot.ephemeral,snapshot.ephemeral_stamp) {
                if stamp>=0 {observe_privacy(db,&snapshot.address,PrivacyField::Ephemeral,i64::from(value),stamp.saturating_mul(1000))?;}
            }
            if let(Some(value),Some(stamp))=(snapshot.advanced,snapshot.advanced_stamp) {
                if stamp>=0 {observe_privacy(db,&snapshot.address,PrivacyField::Advanced,i64::from(value),stamp)?;}
            }
        }
        Ok(())
    })).await
}
pub(crate) async fn apply_event(store:&Arc<ChatStore>,event:&Event)->Result<(),String>{
    match event {
        Event::MuteUpdate(update) => {
            let Some(muted)=update.action.muted else{return Ok(());};
            let Some(stamp)=update.action_timestamp.map(|v|v.timestamp_millis()) else{return Ok(());};
            let until=if muted {update.action.mute_end_timestamp.unwrap_or(i64::MAX)}else{0};
            let address=update.jid.to_non_ad().to_string();
            store.call(move|db|db.transaction(|db|{
                let address=chat_identity::resolve(db,&address)?;
                crate::chat_store::ensure_chat(db,&address,&address,0)?;
                let n=diesel::sql_query("INSERT INTO chat_preferences(chat_id,muted_until,mute_stamp) VALUES(?,?,?) ON CONFLICT(chat_id) DO UPDATE SET muted_until=excluded.muted_until,mute_stamp=excluded.mute_stamp WHERE excluded.mute_stamp>=chat_preferences.mute_stamp")
                    .bind::<Text,_>(address).bind::<BigInt,_>(until).bind::<BigInt,_>(stamp).execute(db)?;
                if n>0{bump(db)?;}Ok(())
            })).await
        },
        Event::LockChatUpdate(update)=>{
            let Some(locked)=update.action.locked else{return Ok(());};
            let Some(stamp)=update.action_timestamp.map(|v|v.timestamp_millis()) else{return Ok(());};
            let address=update.jid.to_non_ad().to_string();
            store.call(move|db|db.transaction(|db|{
                let address=chat_identity::resolve(db,&address)?;crate::chat_store::ensure_chat(db,&address,&address,0)?;
                diesel::sql_query("INSERT INTO chat_privacy(chat_id,locked,lock_stamp) VALUES(?,?,?) ON CONFLICT(chat_id) DO UPDATE SET locked=excluded.locked,lock_stamp=excluded.lock_stamp WHERE excluded.lock_stamp>=chat_privacy.lock_stamp")
                    .bind::<Text,_>(address).bind::<Integer,_>(i32::from(locked)).bind::<BigInt,_>(stamp).execute(db)?;bump(db)?;Ok(())
            })).await
        },
        Event::StarUpdate(update)=>{
            let Some(starred)=update.action.starred else{return Ok(());};
            let Some(stamp)=update.action_timestamp.map(|v|v.timestamp_millis()) else{return Ok(());};
            if update.chat_jid.is_group()&&!update.from_me&&update.participant_jid.is_none(){return Ok(());}
            let address=update.chat_jid.to_non_ad().to_string();let from_me=update.from_me;
            let sender=update.participant_jid.as_ref().map(|j|j.to_non_ad().to_string()).unwrap_or_default();let id=update.message_id.clone();
            store.call(move|db|db.transaction(|db|{
                let address=chat_identity::resolve(db,&address)?;let sender=if from_me{"@self".into()}else{chat_identity::resolve(db,&sender)?};
                diesel::sql_query("INSERT INTO message_star_keys(chat_id,message_id,sender,from_me,starred,stamp) VALUES(?,?,?,?,?,?) ON CONFLICT(chat_id,message_id,sender,from_me) DO UPDATE SET starred=excluded.starred,stamp=excluded.stamp WHERE excluded.stamp>=message_star_keys.stamp")
                    .bind::<Text,_>(address).bind::<Text,_>(id).bind::<Text,_>(sender).bind::<Integer,_>(i32::from(from_me)).bind::<Integer,_>(i32::from(starred)).bind::<BigInt,_>(stamp).execute(db)?;
                hydrate_stars(db)?;bump(db)?;Ok(())
            })).await
        },
        _=>Ok(())
    }
}
impl ChatStore {
    pub(crate) async fn tool_details(self:&Arc<Self>,address:String)->Result<String,String>{
        self.call(move|db|db.transaction(|db|{
            let address=chat_identity::resolve(db,&address)?;
            let chat=diesel::sql_query(format!("{CHAT_SELECT} WHERE c.id=?")).bind::<Text,_>(&address).get_result::<ChatRow>(db)?;
            let counts=diesel::sql_query("SELECT COUNT(*) AS messages,COALESCE(SUM(kind IN('image','video','audio','sticker')),0) AS media,COALESCE(SUM(kind='text' AND (instr(lower(body),'https://')>0 OR instr(lower(body),'http://')>0)),0) AS links,COALESCE(SUM(kind='document'),0) AS documents,(SELECT COUNT(*) FROM message_stars s JOIN messages sm ON sm.row_id=s.message_row WHERE sm.chat_id=?) AS starred,COALESCE(SUM(length(CAST(body AS BLOB))),0) AS bytes FROM messages WHERE chat_id=?")
                .bind::<Text,_>(&address).bind::<Text,_>(&address).get_result::<Counts>(db)?;
            let muted=diesel::sql_query("SELECT COALESCE((SELECT muted_until FROM chat_preferences WHERE chat_id=?),0) AS value").bind::<Text,_>(&address).get_result::<Count>(db)?.value;
            let favorite=diesel::sql_query("SELECT COUNT(*) AS value FROM chat_list_members WHERE list_id=1 AND chat_id=?").bind::<Text,_>(&address).get_result::<Count>(db)?.value>0;
            let phone=if address.ends_with("@s.whatsapp.net"){address.split('@').next().unwrap_or_default().to_owned()}else{String::new()};
            Ok(encode(&ConversationDetails{chat,phone,messages:counts.messages,media:counts.media,links:counts.links,documents:counts.documents,starred:counts.starred,bytes:counts.bytes,muted_until:muted,favorite}))
        })).await?
    }
    pub(crate) async fn tool_query(self:&Arc<Self>,address:String,query:String,category:String,cursor:String,limit:u32)->Result<Page<MessageRow>,String>{
        if query.len()>256||!["search","media","links","documents","starred"].contains(&category.as_str()){return Err("INVALID_MESSAGE_QUERY".into());}
        let (time,row)=if cursor.is_empty(){(i64::MAX,i64::MAX)}else{let(a,b)=cursor.split_once(':').ok_or("INVALID_CURSOR")?;(a.parse::<i64>().map_err(|_|"INVALID_CURSOR")?,b.parse::<i64>().map_err(|_|"INVALID_CURSOR")?)};
        let limit=limit.clamp(1,100);
        self.call(move|db|db.transaction(|db|{
            let address=chat_identity::resolve(db,&address)?;
            let mut items=diesel::sql_query(format!("{MESSAGE_SELECT} WHERE chat_id=? AND (?='' OR instr(lower(body),lower(?))>0 OR instr(lower(sender_name),lower(?))>0) AND (?='search' OR (?='media' AND kind IN('image','video','audio','sticker')) OR (?='links' AND kind='text' AND (instr(lower(body),'https://')>0 OR instr(lower(body),'http://')>0)) OR (?='documents' AND kind='document') OR (?='starred' AND EXISTS(SELECT 1 FROM message_stars WHERE message_row=messages.row_id))) AND (timestamp<? OR(timestamp=? AND row_id<?)) ORDER BY timestamp DESC,row_id DESC LIMIT ?"))
                .bind::<Text,_>(address).bind::<Text,_>(&query).bind::<Text,_>(&query).bind::<Text,_>(&query)
                .bind::<Text,_>(&category).bind::<Text,_>(&category).bind::<Text,_>(&category).bind::<Text,_>(&category).bind::<Text,_>(&category)
                .bind::<BigInt,_>(time).bind::<BigInt,_>(time).bind::<BigInt,_>(row).bind::<BigInt,_>(i64::from(limit)+1).load::<MessageRow>(db)?;
            let next_cursor=if items.len()>limit as usize{items.pop();items.last().map(|m|format!("{}:{}",m.timestamp,m.row_id)).unwrap_or_default()}else{String::new()};
            Ok(Page{items,next_cursor,revision:revision(db)?})
        })).await
    }
    pub(crate) async fn tool_message(self:&Arc<Self>,address:String,row:i64)->Result<MessageRow,String>{
        self.call(move|db|{let address=chat_identity::resolve(db,&address)?;diesel::sql_query(format!("{MESSAGE_SELECT} WHERE chat_id=? AND row_id=?")).bind::<Text,_>(address).bind::<BigInt,_>(row).get_result(db)}).await
    }
    pub(crate) async fn tool_muted(self:&Arc<Self>,address:String)->Result<i64,String>{
        self.call(move|db|{let address=chat_identity::resolve(db,&address)?;diesel::sql_query("SELECT COALESCE((SELECT muted_until FROM chat_preferences WHERE chat_id=?),0) AS value").bind::<Text,_>(address).get_result::<Count>(db).map(|r|r.value)}).await
    }
    pub(crate) async fn tool_privacy(self:&Arc<Self>,address:String)->Result<ConversationPrivacy,String>{
        self.call(move|db|{
            let address=chat_identity::resolve(db,&address)?;
            let values=diesel::sql_query("SELECT locked,ephemeral,advanced,pending_ephemeral,pending_advanced FROM chat_privacy WHERE chat_id=?")
                .bind::<Text,_>(address).get_result::<PrivacyValues>(db).optional()?;
            let values=values.unwrap_or(PrivacyValues{locked:None,ephemeral:None,advanced:None,pending_ephemeral:None,pending_advanced:None});
            let pending=values.pending_ephemeral.is_some()||values.pending_advanced.is_some();
            let state=if pending{"pending"}else if values.locked.is_some()||values.ephemeral.is_some()||values.advanced.is_some(){"observed"}else{"unknown"};
            Ok(ConversationPrivacy{locked:values.locked.map(|v|v!=0),ephemeral:values.ephemeral,advanced:values.advanced.map(|v|v!=0),state:state.into(),pending_ephemeral:values.pending_ephemeral,pending_advanced:values.pending_advanced.map(|v|v!=0)})
        }).await
    }
    /// A requested enabling timer is conservative immediately; a requested disabling timer
    /// keeps the observed retention policy until confirmed. Never enqueue normal text during it.
    pub(crate) async fn tool_ephemeral(self:&Arc<Self>,address:String)->Result<Option<u32>,String>{
        let privacy=self.tool_privacy(address).await?;
        let active=privacy.ephemeral.unwrap_or(0).max(privacy.pending_ephemeral.unwrap_or(0));
        if privacy.ephemeral.is_none()&&privacy.pending_ephemeral.is_none(){return Ok(None);}
        Ok(Some(u32::try_from(active).map_err(|_|"INVALID_DISAPPEARING_DURATION")?))
    }
    pub(crate) async fn tool_advanced(self:&Arc<Self>,address:String)->Result<bool,String>{
        let privacy=self.tool_privacy(address).await?;
        Ok(privacy.advanced==Some(true)||privacy.pending_advanced==Some(true))
    }
    async fn tool_observe_privacy(self:&Arc<Self>,address:String,field:PrivacyField,value:i64,stamp:i64)->Result<(),String>{
        self.call(move|db|db.transaction(|db|observe_privacy(db,&address,field,value,stamp))).await
    }
    async fn tool_begin_privacy(self:&Arc<Self>,address:String,field:PrivacyField,value:i64,stamp:i64)->Result<(),String>{
        self.call(move|db|db.transaction(|db|{
            let address=chat_identity::resolve(db,&address)?;crate::chat_store::ensure_chat(db,&address,&address,0)?;
            let column=field.column();
            diesel::sql_query(format!("INSERT INTO chat_privacy(chat_id,pending_{column},pending_{column}_stamp) VALUES(?,?,?) ON CONFLICT(chat_id) DO UPDATE SET pending_{column}=excluded.pending_{column},pending_{column}_stamp=excluded.pending_{column}_stamp"))
                .bind::<Text,_>(&address).bind::<BigInt,_>(value).bind::<BigInt,_>(stamp).execute(db)?;
            if matches!(field,PrivacyField::Ephemeral)&&value>0 {
                diesel::sql_query("UPDATE chats SET draft='' WHERE id=?").bind::<Text,_>(address).execute(db)?;
            }
            bump(db)?;Ok(())
        })).await
    }
    async fn tool_find_chat(self:&Arc<Self>,address:String)->Result<ChatRow,String>{
        self.call(move|db|{let address=chat_identity::resolve(db,&address)?;diesel::sql_query(format!("{CHAT_SELECT} WHERE c.id=?")).bind::<Text,_>(address).get_result(db)}).await
    }
    pub(crate) async fn tool_clear(self:&Arc<Self>,address:String,keep_starred:bool)->Result<(),String>{
        let cleared=self.call(move|db|db.transaction(|db|{
            let address=chat_identity::resolve(db,&address)?;
            let pending=diesel::sql_query("SELECT (SELECT COUNT(*) FROM messages WHERE chat_id=? AND operation_id<>'' AND status IN('queued','submitting','unknown','failed'))+(SELECT COUNT(*) FROM message_actions WHERE chat_id=? AND status IN('submitting','submitted','unknown')) AS value")
                .bind::<Text,_>(&address).bind::<Text,_>(&address).get_result::<Count>(db)?.value;
            if pending>0{return Ok(false);}
            diesel::sql_query("INSERT OR IGNORE INTO cleared_message_keys SELECT chat_id,sender,message_id FROM messages WHERE chat_id=? AND (?=0 OR row_id NOT IN(SELECT message_row FROM message_stars))")
                .bind::<Text,_>(&address).bind::<Integer,_>(i32::from(keep_starred)).execute(db)?;
            for table in ["message_mutations", "message_reactions"] {
                diesel::sql_query(format!("DELETE FROM {table} WHERE EXISTS(SELECT 1 FROM cleared_message_keys k WHERE k.chat_id={table}.chat_id AND k.sender={table}.sender AND k.message_id={table}.message_id)")).execute(db)?;
            }
            diesel::sql_query("UPDATE message_actions SET value='' WHERE message_row IN(SELECT row_id FROM messages m WHERE EXISTS(SELECT 1 FROM cleared_message_keys k WHERE k.chat_id=m.chat_id AND k.sender=m.sender AND k.message_id=m.message_id))").execute(db)?;
            diesel::sql_query("DELETE FROM messages WHERE chat_id=? AND (?=0 OR row_id NOT IN(SELECT message_row FROM message_stars))").bind::<Text,_>(&address).bind::<Integer,_>(i32::from(keep_starred)).execute(db)?;
            diesel::sql_query("DELETE FROM notification_events WHERE message_row NOT IN(SELECT row_id FROM messages)").execute(db)?;
            diesel::sql_query("UPDATE chats SET unread=(SELECT COUNT(*) FROM messages WHERE chat_id=? AND unread<>0) WHERE id=?").bind::<Text,_>(&address).bind::<Text,_>(&address).execute(db)?;bump(db)?;Ok(true)
        })).await?;if cleared{Ok(())}else{Err("CHAT_HAS_PENDING_MESSAGES".into())}
    }
}

async fn sync(client:&Client,collection:WAPatchName)->Result<(),String>{
    let report=client.resync_app_state([collection],AppStateResyncMode::Incremental).await.map_err(|_|"CHAT_SETTINGS_SYNC_FAILED")?;
    if report.all_synced(){Ok(())}else{Err("CHAT_SETTINGS_SYNC_INCOMPLETE".into())}
}
impl Engine {
    /// Called only after the contact-info UI explicitly describes and confirms disclosure.
    /// Descriptor bytes never cross the bridge and no report payload is logged.
    pub async fn report_conversation(&self,address:String)->Result<String,String>{
        self.ensure_chat_access().await?;
        let address=self.chat.store.resolve(chat::chat_address(&address)?).await?;
        let guard=self.settings_guard()?;let(client,generation)=self.settings_client()?;
        let store=self.chat.store.clone();let state=self.state.clone();
        self.settings_task(guard,async move{
            let target=address.parse::<Jid>().map_err(|_|"INVALID_ADDRESS")?;
            let rows=store.call(move|db|diesel::sql_query(format!("{MESSAGE_SELECT} WHERE chat_id=? AND from_me=0 AND kind NOT IN('view_once','disappearing') ORDER BY timestamp DESC,row_id DESC LIMIT 5"))
                .bind::<Text,_>(address).load::<MessageRow>(db)).await?;
            if rows.is_empty(){return Err("NO_REPORTABLE_MESSAGES".into());}
            let total=rows.len();let mut submitted=0;
            for message in rows {
                crate::settings::settings_current_state(&state,&client,generation)?;
                let sender=message.sender.parse::<Jid>().map_err(|_|"INVALID_MESSAGE_REFERENCE")?;
                #[derive(QueryableByName)]
                struct Raw {#[diesel(sql_type=diesel::sql_types::Binary)] value:Vec<u8>}
                let row_id=message.row_id;
                let raw=if message.kind=="text" {
                    Some(wa::Message{conversation:Some(message.body),..Default::default()}.encode_to_vec())
                }else{
                    store.call(move|db|diesel::sql_query("SELECT proto AS value FROM message_payloads WHERE message_row=? AND length(proto)>0")
                        .bind::<BigInt,_>(row_id).get_result::<Raw>(db).optional()).await?.map(|row|row.value)
                };
                let request=whatsapp_rust::SpamReportRequest{
                    message_id:message.message_id,message_timestamp:(message.timestamp.max(0)/1000) as u64,
                    from_jid:Some(sender.clone()),
                    participant_jid:if target.is_group(){Some(sender)}else{None},
                    group_jid:if target.is_group(){Some(target.clone())}else{None},
                    spam_flow:if target.is_group(){whatsapp_rust::SpamFlow::GroupInfoReport}else{whatsapp_rust::SpamFlow::ContactInfo},
                    raw_message:raw,
                    media_type:if message.kind=="text"{None}else{Some(message.kind.clone())},
                    local_message_type:Some(message.kind),
                    ..Default::default()
                };
                match tokio::time::timeout(Duration::from_secs(30),client.send_spam_report(request)).await {
                    Ok(Ok(_))=>submitted+=1,
                    _ if submitted==0=>return Err("REPORT_SUBMISSION_FAILED".into()),
                    _=>break,
                }
            }
            crate::settings::settings_current_state(&state,&client,generation)?;
            #[derive(Serialize)]
            struct ReportResult {state:&'static str,submitted:usize,total:usize}
            encode(&ReportResult{state:if submitted==total{"submitted"}else{"partial"},submitted,total})
        }).await
    }
    pub async fn conversation_details(&self,address:String)->Result<String,String>{self.ensure_chat_access().await?;self.chat.store.tool_details(chat::chat_address(&address)?).await}
    pub async fn query_messages(&self,address:String,query:String,category:String,cursor:String,limit:u32)->Result<String,String>{self.ensure_chat_access().await?;encode(&self.chat.store.tool_query(chat::chat_address(&address)?,query,category,cursor,limit).await?)}
    pub async fn clear_conversation(&self,address:String,keep_starred:bool)->Result<(),String>{self.ensure_chat_access().await?;self.chat.store.tool_clear(chat::chat_address(&address)?,keep_starred).await}
    pub async fn set_conversation_favorite(&self,address:String,favorite:bool)->Result<(),String>{
        self.ensure_chat_access().await?;let address=chat::chat_address(&address)?;
        self.chat.store.call(move|db|db.transaction(|db|{let address=chat_identity::resolve(db,&address)?;
            if favorite{diesel::sql_query("INSERT OR IGNORE INTO chat_list_members(list_id,chat_id) VALUES(1,?)").bind::<Text,_>(address).execute(db)?;}
            else{diesel::sql_query("DELETE FROM chat_list_members WHERE list_id=1 AND chat_id=?").bind::<Text,_>(address).execute(db)?;}bump(db)?;Ok(())})).await
    }
    pub async fn set_conversation_muted(&self,address:String,until:f64)->Result<(),String>{
        self.ensure_chat_access().await?;let address=self.chat.store.resolve(chat::chat_address(&address)?).await?;
        if !until.is_finite()||until.fract()!=0.0||until<0.0||until>9007199254740991.0{return Err("INVALID_MUTE_DURATION".into());}
        let until=until as i64;let guard=self.settings_guard()?;let(client,generation)=self.settings_client()?;let store=self.chat.store.clone();let state=self.state.clone();
        self.settings_task(guard,async move{
            let jid=address.parse::<Jid>().map_err(|_|"INVALID_ADDRESS")?;
            let result=if until==0{client.chat_actions().unmute_chat(&jid).await}else{client.chat_actions().mute_chat_until(&jid,until).await};result.map_err(|_|"CHAT_MUTE_WRITE_FAILED")?;
            crate::settings::settings_current_state(&state,&client,generation)?;sync(&client,WAPatchName::RegularHigh).await?;
            for _ in 0..30{if store.tool_muted(address.clone()).await?==until{return Ok(());}tokio::time::sleep(Duration::from_millis(100)).await;}
            Err("SETTINGS_SAVE_NOT_CONFIRMED".into())
        }).await
    }
    pub async fn rename_conversation(&self,address:String,name:String)->Result<String,String>{
        if name.trim().is_empty()||name.chars().count()>100||name.chars().any(char::is_control){return Err("INVALID_CONTACT_NAME".into());}
        self.ensure_chat_access().await?;let address=self.chat.store.resolve(chat::chat_address(&address)?).await?;
        if !address.ends_with("@s.whatsapp.net"){return Err("CONTACT_PHONE_NOT_KNOWN".into());}
        let guard=self.settings_guard()?;let(client,generation)=self.settings_client()?;let store=self.chat.store.clone();let state=self.state.clone();
        self.settings_task(guard,async move{
            let jid=address.parse::<Jid>().map_err(|_|"INVALID_ADDRESS")?;
            client.chat_actions().save_contact(&jid,Some(name.clone()),None,true).await.map_err(|_|"CONTACT_WRITE_FAILED")?;
            crate::settings::settings_current_state(&state,&client,generation)?;sync(&client,WAPatchName::CriticalUnblockLow).await?;
            for _ in 0..30{let chat=store.tool_find_chat(address.clone()).await?;
                if chat.title==name{return encode(&chat);}tokio::time::sleep(Duration::from_millis(100)).await;}
            Err("SETTINGS_SAVE_NOT_CONFIRMED".into())
        }).await
    }
    pub async fn set_message_starred(&self,address:String,row:String,starred:bool)->Result<(),String>{
        self.ensure_chat_access().await?;let address=chat::chat_address(&address)?;let row=row_id(&row)?;let message=self.chat.store.tool_message(address,row).await?;
        let guard=self.settings_guard()?;let(client,generation)=self.settings_client()?;let store=self.chat.store.clone();let state=self.state.clone();
        self.settings_task(guard,async move{
            let jid=message.chat_id.parse::<Jid>().map_err(|_|"INVALID_ADDRESS")?;
            let sender=if message.from_me!=0{None}else{Some(message.sender.parse::<Jid>().map_err(|_|"INVALID_ADDRESS")?)};
            let target=MessageRef::new(&jid,MessageId::new(&message.message_id).map_err(|_|"INVALID_MESSAGE_ID")?,sender.as_ref(),message.from_me!=0).map_err(|_|"INVALID_MESSAGE_REFERENCE")?;
            if starred{client.chat_actions().star_message(&target).await}else{client.chat_actions().unstar_message(&target).await}.map_err(|_|"MESSAGE_STAR_WRITE_FAILED")?;
            crate::settings::settings_current_state(&state,&client,generation)?;sync(&client,WAPatchName::RegularHigh).await?;
            for _ in 0..30{let actual=store.tool_message(message.chat_id.clone(),row).await?;if (actual.starred!=0)==starred{return Ok(());}tokio::time::sleep(Duration::from_millis(100)).await;}
            Err("SETTINGS_SAVE_NOT_CONFIRMED".into())
        }).await
    }
    pub async fn get_conversation_privacy(&self,address:String)->Result<String,String>{
        self.ensure_chat_access().await?;let address=self.chat.store.resolve(chat::chat_address(&address)?).await?;
        if address.ends_with("@g.us") {
            // This is a current server metadata query, not routing_info's lifetime cache.
            if let Ok((client,generation))=self.settings_client() {
                let jid=address.parse::<Jid>().map_err(|_|"INVALID_ADDRESS")?;
                if let Ok(Ok(metadata))=tokio::time::timeout(Duration::from_secs(20),client.groups().fetch_metadata(&jid)).await {
                    self.settings_current(&client,generation)?;
                    let stamp=chat::now();
                    if let Some(expiration)=metadata.ephemeral.and_then(|entry|entry.expiration) {self.chat.store.tool_observe_privacy(address.clone(),PrivacyField::Ephemeral,i64::from(expiration),stamp).await?;}
                    self.chat.store.tool_observe_privacy(address.clone(),PrivacyField::Advanced,i64::from(metadata.is_limit_sharing_enabled),stamp).await?;
                }
            }
        }
        encode(&self.chat.store.tool_privacy(address).await?)
    }
    pub async fn set_conversation_privacy(&self,address:String,setting:String,value:String)->Result<String,String>{
        self.ensure_chat_access().await?;let address=self.chat.store.resolve(chat::chat_address(&address)?).await?;
        if !["locked","ephemeral","advanced"].contains(&setting.as_str()) {return Err("INVALID_CONVERSATION_PRIVACY".into());}
        let duration=if setting=="ephemeral"{value.parse::<u32>().map_err(|_|"INVALID_DISAPPEARING_DURATION")?}else{0};
        if setting=="ephemeral"&&! [0,86400,604800,7776000].contains(&duration){return Err("INVALID_DISAPPEARING_DURATION".into());}
        if setting!="ephemeral"&&!["true","false"].contains(&value.as_str()){return Err("INVALID_CONVERSATION_PRIVACY".into());}
        let desired=value=="true";let guard=self.settings_guard()?;let(client,generation)=self.settings_client()?;let store=self.chat.store.clone();let state=self.state.clone();
        self.settings_task(guard,async move{
            let jid=address.parse::<Jid>().map_err(|_|"INVALID_ADDRESS")?;
            if setting=="locked" {
                if desired{client.chat_actions().lock_chat(&jid).await}else{client.chat_actions().unlock_chat(&jid).await}.map_err(|_|"CHAT_LOCK_WRITE_FAILED")?;
                crate::settings::settings_current_state(&state,&client,generation)?;sync(&client,WAPatchName::RegularLow).await?;
                for _ in 0..30{let mut actual=store.tool_privacy(address.clone()).await?;if actual.locked==Some(desired){actual.state="confirmed".into();return encode(&actual);}tokio::time::sleep(Duration::from_millis(100)).await;}
                return Err("SETTINGS_SAVE_NOT_CONFIRMED".into());
            }
            let field=if setting=="ephemeral"{PrivacyField::Ephemeral}else{PrivacyField::Advanced};
            let number=if setting=="ephemeral"{i64::from(duration)}else{i64::from(desired)};
            let stamp=if setting=="ephemeral"{chat::now()/1000*1000}else{chat::now()};
            store.tool_begin_privacy(address.clone(),field,number,stamp).await?;
            if jid.is_group() {
                if setting=="ephemeral" {client.groups().set_ephemeral(jid.clone(),duration).await.map_err(|_|"CHAT_PRIVACY_WRITE_FAILED")?;}
                else {client.groups().set_limit_sharing(&jid,desired).await.map_err(|_|"CHAT_PRIVACY_WRITE_FAILED")?;}
                crate::settings::settings_current_state(&state,&client,generation)?;
                // Query after the write; an absent timer is unknown, never silently disabled.
                let metadata=client.groups().fetch_metadata(&jid).await.map_err(|_|"SETTINGS_SAVED_REFRESH_FAILED")?;
                if let Some(expiration)=metadata.ephemeral.and_then(|entry|entry.expiration){store.tool_observe_privacy(address.clone(),PrivacyField::Ephemeral,i64::from(expiration),chat::now()).await?;}
                store.tool_observe_privacy(address.clone(),PrivacyField::Advanced,i64::from(metadata.is_limit_sharing_enabled),chat::now()).await?;
            } else if setting=="ephemeral" {
                client.set_chat_disappearing_timer(jid,duration).await.map_err(|_|"CHAT_PRIVACY_WRITE_FAILED")?;
            } else {
                let message=wa::Message{protocol_message:MessageField::some(wa::message::ProtocolMessage{
                    r#type:Some(wa::message::protocol_message::Type::LimitSharing),
                    limit_sharing:MessageField::some(wa::LimitSharing{sharing_limited:Some(desired),trigger:Some(wa::limit_sharing::TriggerType::ChatSetting),limit_sharing_setting_timestamp:Some(stamp),initiated_by_me:Some(true),..Default::default()}),..Default::default()}),..Default::default()};
                client.send_message(&jid,message).await.map_err(|_|"CHAT_PRIVACY_WRITE_FAILED")?;
            }
            crate::settings::settings_current_state(&state,&client,generation)?;
            let mut actual=store.tool_privacy(address).await?;
            if actual.pending_ephemeral.is_none()&&actual.pending_advanced.is_none(){actual.state="confirmed".into();}
            // A sent protocol stanza is not proof that the peer changed its setting.
            encode(&actual)
        }).await
    }
}
