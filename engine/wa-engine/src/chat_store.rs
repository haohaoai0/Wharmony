//! Product data is owned by Rust. This development store is not encrypted at rest.
//! Never derive Debug or log these rows: they contain private conversation content.
use diesel::connection::SimpleConnection;
use diesel::prelude::*;
use diesel::sql_types::{BigInt, Integer, Text, Binary};
use serde::Serialize;
use std::sync::{Arc, Mutex};
use crate::chat_identity::{fallback_title, resolve, save_name};

type StoreResult<T> = Result<T, String>;

#[derive(Clone, Serialize, QueryableByName)]
#[serde(rename_all = "camelCase")]
pub struct ChatRow {
    #[diesel(sql_type = Text)]
    pub id: String,
    #[diesel(sql_type = Text)]
    pub title: String,
    #[diesel(sql_type = Text)]
    pub kind: String,
    #[diesel(sql_type = BigInt)]
    pub activity: i64,
    #[diesel(sql_type = Integer)]
    pub unread: i32,
    #[diesel(sql_type = Text)]
    pub draft: String,
    #[diesel(sql_type = Text)]
    pub preview: String,
    #[diesel(sql_type = Text)]
    pub preview_kind: String,
    #[diesel(sql_type = Text)]
    pub aliases: String,
}

#[derive(Clone, Serialize, QueryableByName)]
#[serde(rename_all = "camelCase")]
pub struct MessageRow {
    #[diesel(sql_type = BigInt)]
    pub row_id: i64,
    #[diesel(sql_type = Text)]
    pub chat_id: String,
    #[diesel(sql_type = Text)]
    pub message_id: String,
    #[diesel(sql_type = Text)]
    pub sender: String,
    #[diesel(sql_type = Text)]
    pub sender_name: String,
    #[diesel(sql_type = Integer)]
    pub from_me: i32,
    #[diesel(sql_type = BigInt)]
    pub timestamp: i64,
    #[diesel(sql_type = Text)]
    pub body: String,
    #[diesel(sql_type = Text)]
    pub kind: String,
    #[diesel(sql_type = Text)]
    pub status: String,
    #[diesel(sql_type = Text)]
    pub operation_id: String,
    #[diesel(sql_type = Text)]
    pub content: String,
    #[diesel(sql_type = Integer)]
    pub starred: i32,
    #[diesel(sql_type = Text)]
    pub reply: String,
    #[diesel(sql_type = Text)]
    pub reactions: String,
    #[diesel(sql_type = Integer)]
    pub edited: i32,
    #[diesel(sql_type = Text)]
    pub action: String,
    #[diesel(sql_type = Text)]
    pub action_status: String,
}

pub struct Incoming {
    pub chat: String,
    pub title: String,
    pub sender: String,
    pub sender_name: String,
    pub id: String,
    pub from_me: bool,
    pub timestamp: i64,
    pub body: String,
    pub kind: String,
    pub unread: bool,
    pub content: String,
    pub payload: Vec<u8>,
}

// A history conversation can exist without a supported message. Never invent a message to show it.
pub struct ConversationMetadata {
    pub id: String,
    pub title: String,
    pub activity: i64,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Page<T: Serialize> {
    pub items: Vec<T>,
    pub next_cursor: String,
    pub revision: String,
}

#[derive(QueryableByName)]
struct Number {
    #[diesel(sql_type = BigInt)]
    value: i64,
}
#[derive(QueryableByName)]
struct Owner {
    #[diesel(sql_type = Text)]
    value: String,
}

pub(crate) const CHAT_SELECT: &str = "SELECT c.id,c.title,c.kind,c.activity,c.unread,c.draft,COALESCE((SELECT body FROM messages WHERE chat_id=c.id ORDER BY timestamp DESC,row_id DESC LIMIT 1),'') AS preview,COALESCE((SELECT kind FROM messages WHERE chat_id=c.id ORDER BY timestamp DESC,row_id DESC LIMIT 1),'') AS preview_kind,COALESCE((SELECT group_concat(alias,',') FROM chat_aliases WHERE canonical=c.id),'') AS aliases FROM chats c";
pub(crate) const MESSAGE_SELECT: &str = "SELECT row_id,chat_id,message_id,sender,sender_name,from_me,timestamp,body,kind,status,operation_id,COALESCE((SELECT content FROM message_payloads WHERE message_row=messages.row_id),'') AS content,COALESCE((SELECT 1 FROM message_stars WHERE message_row=messages.row_id),0) AS starred,COALESCE((SELECT reply FROM message_annotations WHERE message_row=messages.row_id),'') AS reply,COALESCE((SELECT json_group_array(json_object('sender',actor,'emoji',emoji)) FROM message_reactions r WHERE r.chat_id=messages.chat_id AND r.sender=messages.sender AND r.message_id=messages.message_id AND r.emoji<>''),'[]') AS reactions,COALESCE((SELECT edited FROM message_annotations WHERE message_row=messages.row_id),0) AS edited,COALESCE((SELECT action FROM message_actions WHERE message_row=messages.row_id ORDER BY created_at DESC,rowid DESC LIMIT 1),'') AS action,COALESCE((SELECT status FROM message_actions WHERE message_row=messages.row_id ORDER BY created_at DESC,rowid DESC LIMIT 1),'') AS action_status FROM messages";

// Priority 3 is a synced contact name. Push names from group participants alone
// do not make those participants contacts. Identity reconciliation resolves known
// LIDs to phone JIDs before this member picker query runs.
const GROUP_CONTACTS_SELECT: &str = r"
    WITH candidates(id, title, activity) AS (
        SELECT id, title, activity FROM chats WHERE kind='direct'
        UNION ALL
        SELECT s.id, s.name, 0 FROM contacts s
        WHERE s.priority=3 AND NOT EXISTS(SELECT 1 FROM chats WHERE id=s.id)
    )
    SELECT c.id, c.title, 'direct' AS kind, c.activity, 0 AS unread,
           '' AS draft, '' AS preview, '' AS preview_kind,
           COALESCE((SELECT group_concat(alias, ',') FROM chat_aliases WHERE canonical=c.id), '') AS aliases
    FROM candidates c
    WHERE c.id LIKE '%@s.whatsapp.net'
      AND NOT EXISTS(SELECT 1 FROM account_owner WHERE value=c.id)
      AND (c.title LIKE ? ESCAPE '\' OR c.id LIKE ? ESCAPE '\')
      AND (c.activity<? OR (c.activity=? AND c.id>?))
    ORDER BY c.activity DESC, c.id ASC LIMIT ?";

fn search_pattern(value: &str) -> String {
    format!("%{}%", value.replace('\\', "\\\\").replace('%', "\\%").replace('_', "\\_"))
}

pub(crate) fn bump(db: &mut SqliteConnection) -> QueryResult<usize> {
    diesel::sql_query("UPDATE meta SET value=value+1 WHERE id=1").execute(db)
}
pub(crate) fn revision(db: &mut SqliteConnection) -> QueryResult<String> {
    Ok(diesel::sql_query("SELECT value FROM meta WHERE id=1")
        .get_result::<Number>(db)?
        .value
        .to_string())
}
pub(crate) fn ensure_chat(db: &mut SqliteConnection, id: &str, title: &str, time: i64) -> QueryResult<usize> {
    let title = if fallback_title(title, id) { id } else { title };
    diesel::sql_query("INSERT INTO chats(id,title,kind,activity) VALUES(?,COALESCE((SELECT name FROM contacts WHERE id=?),?),?,?) ON CONFLICT(id) DO UPDATE SET title=CASE WHEN excluded.title<>excluded.id AND excluded.title<>'' THEN excluded.title ELSE chats.title END,activity=MAX(chats.activity,excluded.activity) WHERE excluded.activity>chats.activity OR (excluded.title<>excluded.id AND excluded.title<>'' AND excluded.title<>chats.title)")
        .bind::<Text,_>(id).bind::<Text,_>(id).bind::<Text,_>(title).bind::<Text,_>(if id.ends_with("@g.us") {"group"} else {"direct"}).bind::<BigInt,_>(time).execute(db)
}
fn ingest_rows(db: &mut SqliteConnection, messages: Vec<Incoming>) -> QueryResult<bool> {
    let mut changed = false;
    for mut m in messages {
        let original = m.chat.clone();
        m.chat = resolve(db, &m.chat)?;
        m.sender = resolve(db, &m.sender)?;
        if fallback_title(&m.title, &original) { m.title = m.chat.clone(); }
        let sender = if m.from_me { "@self" } else { m.sender.as_str() };
        if diesel::sql_query("SELECT COUNT(*) AS value FROM cleared_message_keys WHERE chat_id=? AND sender=? AND message_id=?")
            .bind::<Text,_>(&m.chat).bind::<Text,_>(sender).bind::<Text,_>(&m.id).get_result::<Number>(db)?.value > 0 { continue; }
        if !m.from_me {
            changed |= save_name(db, &m.sender, &m.sender_name, 1)?;
        }
        changed |= ensure_chat(db, &m.chat, &m.title, m.timestamp)? > 0;
        let n = diesel::sql_query("INSERT OR IGNORE INTO messages(chat_id,message_id,sender,sender_name,from_me,timestamp,body,kind,status,unread) VALUES(?,?,?,?,?,?,?,?,?,?)")
            .bind::<Text,_>(&m.chat).bind::<Text,_>(&m.id).bind::<Text,_>(sender).bind::<Text,_>(m.sender_name).bind::<Integer,_>(i32::from(m.from_me)).bind::<BigInt,_>(m.timestamp).bind::<Text,_>(m.body).bind::<Text,_>(m.kind).bind::<Text,_>(if m.from_me {"synced"} else {"received"}).bind::<Integer,_>(i32::from(m.unread && !m.from_me)).execute(db)?;
        if n > 0 && m.unread && !m.from_me {
            diesel::sql_query("INSERT INTO notification_events(message_row,created_at) VALUES(last_insert_rowid(),?)").bind::<BigInt,_>(crate::chat::now()).execute(db)?;
            diesel::sql_query("DELETE FROM notification_events WHERE id NOT IN (SELECT id FROM notification_events ORDER BY id DESC LIMIT 2000)").execute(db)?;
            diesel::sql_query("UPDATE chats SET unread=unread+1 WHERE id=?").bind::<Text,_>(&m.chat).execute(db)?;
        }
        if !m.payload.is_empty() {
            let reply = crate::message_actions::reply_summary(&m.payload);
            let payload_count = diesel::sql_query("INSERT OR IGNORE INTO message_payloads(message_row,proto,content) SELECT row_id,?,? FROM messages WHERE chat_id=? AND sender=? AND message_id=? AND kind NOT IN('view_once','disappearing','revoked')")
                .bind::<Binary,_>(m.payload).bind::<Text,_>(m.content).bind::<Text,_>(&m.chat).bind::<Text,_>(sender).bind::<Text,_>(&m.id).execute(db)?;
            if !reply.is_empty() {
                diesel::sql_query("INSERT OR IGNORE INTO message_annotations(message_row,reply) SELECT row_id,? FROM messages WHERE chat_id=? AND sender=? AND message_id=? AND kind NOT IN('view_once','disappearing','revoked')")
                    .bind::<Text,_>(reply).bind::<Text,_>(&m.chat).bind::<Text,_>(sender).bind::<Text,_>(&m.id).execute(db)?;
            }
            changed |= payload_count > 0;
        }
        changed |= n > 0;
    }
    crate::conversation_tools::hydrate_stars(db)?;
    changed |= crate::message_actions::hydrate(db)?;
    Ok(changed)
}
fn cursor(value: &str) -> StoreResult<(i64, i64)> {
    if value.is_empty() {
        return Ok((i64::MAX, i64::MAX));
    }
    let (a, b) = value.split_once(':').ok_or("INVALID_CURSOR")?;
    Ok((
        a.parse().map_err(|_| "INVALID_CURSOR")?,
        b.parse().map_err(|_| "INVALID_CURSOR")?,
    ))
}

pub struct ChatStore {
    db: Mutex<SqliteConnection>,
}
impl ChatStore {
    pub async fn open(path: String) -> StoreResult<Arc<Self>> {
        tokio::task::spawn_blocking(move || {
            let mut db=SqliteConnection::establish(&path).map_err(|_|"CHAT_STORE_OPEN_FAILED")?;
            db.batch_execute("PRAGMA journal_mode=WAL; PRAGMA busy_timeout=5000; PRAGMA foreign_keys=ON;
                CREATE TABLE IF NOT EXISTS meta(id INTEGER PRIMARY KEY CHECK(id=1),value INTEGER NOT NULL);
                INSERT OR IGNORE INTO meta VALUES(1,0);
                CREATE TABLE IF NOT EXISTS account_owner(id INTEGER PRIMARY KEY CHECK(id=1),value TEXT NOT NULL);
                CREATE TABLE IF NOT EXISTS contacts(id TEXT PRIMARY KEY,name TEXT NOT NULL);
                CREATE TABLE IF NOT EXISTS chat_aliases(alias TEXT PRIMARY KEY,canonical TEXT NOT NULL,draft TEXT NOT NULL DEFAULT '');
                CREATE INDEX IF NOT EXISTS chat_alias_canonical ON chat_aliases(canonical);
                CREATE TABLE IF NOT EXISTS chats(id TEXT PRIMARY KEY,title TEXT NOT NULL,kind TEXT NOT NULL,activity INTEGER NOT NULL DEFAULT 0,unread INTEGER NOT NULL DEFAULT 0,draft TEXT NOT NULL DEFAULT '');
                CREATE TABLE IF NOT EXISTS messages(row_id INTEGER PRIMARY KEY AUTOINCREMENT,chat_id TEXT NOT NULL REFERENCES chats(id),message_id TEXT NOT NULL,sender TEXT NOT NULL,sender_name TEXT NOT NULL,from_me INTEGER NOT NULL,timestamp INTEGER NOT NULL,body TEXT NOT NULL,kind TEXT NOT NULL,status TEXT NOT NULL,operation_id TEXT NOT NULL DEFAULT '',UNIQUE(chat_id,sender,message_id));
                CREATE INDEX IF NOT EXISTS message_page ON messages(chat_id,timestamp,row_id);
                CREATE INDEX IF NOT EXISTS message_sender ON messages(sender);
                CREATE UNIQUE INDEX IF NOT EXISTS operation_key ON messages(operation_id) WHERE operation_id<>'';
                CREATE INDEX IF NOT EXISTS chat_activity ON chats(activity DESC,id);
                CREATE TABLE IF NOT EXISTS chat_lists(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL);
                INSERT OR IGNORE INTO chat_lists(id,name) VALUES(1,'');
                CREATE TABLE IF NOT EXISTS chat_list_members(list_id INTEGER NOT NULL REFERENCES chat_lists(id) ON DELETE CASCADE,chat_id TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,PRIMARY KEY(list_id,chat_id));
                CREATE TABLE IF NOT EXISTS notification_events(id INTEGER PRIMARY KEY AUTOINCREMENT,message_row INTEGER NOT NULL UNIQUE REFERENCES messages(row_id) ON DELETE CASCADE,created_at INTEGER NOT NULL);
                CREATE TABLE IF NOT EXISTS product_migrations(id TEXT PRIMARY KEY);
                CREATE TABLE IF NOT EXISTS message_payloads(message_row INTEGER PRIMARY KEY REFERENCES messages(row_id) ON DELETE CASCADE,proto BLOB NOT NULL DEFAULT X'',content TEXT NOT NULL DEFAULT '',asset BLOB NOT NULL DEFAULT X'',request TEXT NOT NULL DEFAULT '');
                UPDATE messages SET status='unknown' WHERE status IN ('submitting','submitted');
                UPDATE meta SET value=value+1 WHERE id=1;").map_err(|_|"CHAT_STORE_MIGRATION_FAILED")?;
            db.transaction::<_, diesel::result::Error, _>(|db| {
                crate::home_feed::initialize(db)?;
                crate::conversation_tools::initialize(db)?;
                crate::message_actions::initialize(db)?;
                if diesel::sql_query("SELECT COUNT(*) AS value FROM pragma_table_info('contacts') WHERE name='priority'").get_result::<Number>(db)?.value == 0 {
                    db.batch_execute("ALTER TABLE contacts ADD COLUMN priority INTEGER NOT NULL DEFAULT 3;")?;
                }
                if diesel::sql_query("SELECT COUNT(*) AS value FROM pragma_table_info('messages') WHERE name='unread'").get_result::<Number>(db)?.value == 0 {
                    db.batch_execute("ALTER TABLE messages ADD COLUMN unread INTEGER NOT NULL DEFAULT 0;
                        UPDATE messages SET unread=1 WHERE row_id IN (SELECT row_id FROM (SELECT m.row_id,c.unread,ROW_NUMBER() OVER(PARTITION BY m.chat_id ORDER BY m.timestamp DESC,m.row_id DESC) AS position FROM messages m JOIN chats c ON c.id=m.chat_id WHERE m.from_me=0 AND c.unread>0) WHERE position<=unread);")?;
                }
                if diesel::sql_query("SELECT COUNT(*) AS value FROM product_migrations WHERE id='identity-names-v1'").get_result::<Number>(db)?.value == 0 {
                    db.batch_execute("INSERT OR IGNORE INTO contacts(id,name,priority)
                        SELECT sender,sender_name,1 FROM (SELECT sender,sender_name,ROW_NUMBER() OVER(PARTITION BY sender ORDER BY timestamp DESC,row_id DESC) AS position FROM messages WHERE from_me=0 AND sender_name<>'' AND sender_name<>sender AND sender_name<>substr(sender,1,instr(sender,'@')-1)) WHERE position=1;
                        INSERT OR IGNORE INTO contacts(id,name,priority) SELECT id,title,1 FROM chats WHERE kind='direct' AND title<>'' AND title<>id AND title<>substr(id,1,instr(id,'@')-1);
                        UPDATE chats SET title=(SELECT name FROM contacts WHERE id=chats.id) WHERE EXISTS(SELECT 1 FROM contacts WHERE id=chats.id);
                        INSERT INTO product_migrations(id) VALUES('identity-names-v1');")?;
                }
                Ok(())
            }).map_err(|_| "CHAT_STORE_MIGRATION_FAILED")?;
            Ok(Arc::new(Self{db:Mutex::new(db)}))
        }).await.map_err(|_|"CHAT_STORE_OPEN_FAILED".to_string())?
    }
    pub async fn call<T: Send + 'static>(
        self: &Arc<Self>,
        f: impl FnOnce(&mut SqliteConnection) -> QueryResult<T> + Send + 'static,
    ) -> StoreResult<T> {
        let store = self.clone();
        tokio::task::spawn_blocking(move || {
            let mut db = store.db.lock().map_err(|_| "CHAT_STORE_LOCK_FAILED")?;
            f(&mut db).map_err(|_| "CHAT_STORE_FAILED".to_string())
        })
        .await
        .map_err(|_| "CHAT_STORE_FAILED".to_string())?
    }
    pub async fn revision(self: &Arc<Self>) -> StoreResult<String> {
        self.call(revision).await
    }
    pub async fn bind_owner(self: &Arc<Self>, owner: String) -> StoreResult<()> {
        let matches = self
            .call(move |db| {
                db.transaction(|db| {
                    diesel::sql_query("INSERT OR IGNORE INTO account_owner(id,value) VALUES(1,?)")
                        .bind::<Text, _>(&owner)
                        .execute(db)?;
                    let stored = diesel::sql_query("SELECT value FROM account_owner WHERE id=1")
                        .get_result::<Owner>(db)?;
                    Ok(stored.value == owner)
                })
            })
            .await?;
        if matches {
            Ok(())
        } else {
            Err("ACCOUNT_STORE_MISMATCH".into())
        }
    }
    pub async fn chats(
        self: &Arc<Self>,
        query: String,
        filter: String,
        after: String,
        limit: u32,
    ) -> StoreResult<Page<ChatRow>> {
        let list_id = crate::local_settings::list_filter(&filter)?;
        let (time, id) = if after.is_empty() {
            (i64::MAX, String::new())
        } else {
            let (a, b) = after.split_once(':').ok_or("INVALID_CURSOR")?;
            (a.parse().map_err(|_| "INVALID_CURSOR")?, b.to_string())
        };
        self.call(move |db| db.transaction(|db| {
            let limit = limit.clamp(1, 100);
            let mut items = if filter == "contacts" {
                let query = query.trim();
                let number = query.replace(['+', ' ', '-', '(', ')'], "");
                let address = if !number.is_empty() && number.bytes().all(|b| b.is_ascii_digit()) { &number } else { query };
                diesel::sql_query(GROUP_CONTACTS_SELECT)
                    .bind::<Text,_>(search_pattern(query)).bind::<Text,_>(search_pattern(address))
                    .bind::<BigInt,_>(time).bind::<BigInt,_>(time).bind::<Text,_>(id)
                    .bind::<BigInt,_>(i64::from(limit) + 1).load::<ChatRow>(db)?
            } else {
                diesel::sql_query(format!("{CHAT_SELECT} WHERE (c.title LIKE ? OR c.id LIKE ?) AND (?<>'unread' OR c.unread>0) AND (?<>'group' OR c.kind='group') AND (?=0 OR EXISTS(SELECT 1 FROM chat_list_members lm WHERE lm.list_id=? AND lm.chat_id=c.id)) AND (c.activity<? OR (c.activity=? AND c.id>?)) ORDER BY c.activity DESC,c.id ASC LIMIT ?"))
                    .bind::<Text,_>(format!("%{query}%")).bind::<Text,_>(format!("%{query}%"))
                    .bind::<Text,_>(&filter).bind::<Text,_>(&filter).bind::<BigInt,_>(list_id).bind::<BigInt,_>(list_id)
                    .bind::<BigInt,_>(time).bind::<BigInt,_>(time).bind::<Text,_>(id)
                    .bind::<BigInt,_>(i64::from(limit) + 1).load::<ChatRow>(db)?
            };
            let next_cursor=if items.len()>limit as usize { items.pop();items.last().map(|r|format!("{}:{}",r.activity,r.id)).unwrap_or_default() } else {String::new()};
            Ok(Page{items,next_cursor,revision:revision(db)?})
        })).await
    }
    pub async fn messages(
        self: &Arc<Self>,
        chat: String,
        before: String,
        limit: u32,
    ) -> StoreResult<Page<MessageRow>> {
        let (time, row) = cursor(&before)?;
        self.call(move |db| db.transaction(|db| {
            let chat = resolve(db, &chat)?;
            let mut items=diesel::sql_query(format!("{MESSAGE_SELECT} WHERE chat_id=? AND (timestamp<? OR (timestamp=? AND row_id<?)) ORDER BY timestamp DESC,row_id DESC LIMIT ?"))
                .bind::<Text,_>(chat).bind::<BigInt,_>(time).bind::<BigInt,_>(time).bind::<BigInt,_>(row).bind::<BigInt,_>(i64::from(limit.clamp(1,100))+1).load::<MessageRow>(db)?;
            let next_cursor=if items.len()>limit.clamp(1,100) as usize {items.pop();items.last().map(|r|format!("{}:{}",r.timestamp,r.row_id)).unwrap_or_default()} else {String::new()};
            items.reverse(); Ok(Page{items,next_cursor,revision:revision(db)?})
        })).await
    }
    pub async fn create_chat(self: &Arc<Self>, chat: String, now: i64) -> StoreResult<ChatRow> {
        self.call(move |db| {
            db.transaction(|db| {
                let chat = resolve(db, &chat)?;
                ensure_chat(db, &chat, &chat, now)?;
                bump(db)?;
                diesel::sql_query(format!("{CHAT_SELECT} WHERE c.id=?"))
                    .bind::<Text, _>(chat)
                    .get_result(db)
            })
        })
        .await
    }
    pub async fn draft(self: &Arc<Self>, chat: String, text: String) -> StoreResult<()> {
        if text.len() > 65536 {
            return Err("INVALID_DRAFT".into());
        }
        self.call(move |db| {
            db.transaction(|db| {
                let chat = resolve(db, &chat)?;
                let changed = diesel::sql_query("UPDATE chats SET draft=? WHERE id=? AND draft<>?")
                    .bind::<Text, _>(&text)
                    .bind::<Text, _>(chat)
                    .bind::<Text, _>(&text)
                    .execute(db)?;
                if changed > 0 { bump(db)?; }
                Ok(())
            })
        })
        .await
    }
    /// Reading here changes only the local unread badge; no server read receipt is invented.
    pub async fn mark_read(self: &Arc<Self>, chat: String) -> StoreResult<()> {
        self.call(move |db| {
            db.transaction(|db| {
                let chat = resolve(db, &chat)?;
                diesel::sql_query("UPDATE messages SET unread=0 WHERE chat_id=? AND unread<>0").bind::<Text,_>(&chat).execute(db)?;
                diesel::sql_query("DELETE FROM notification_events WHERE message_row IN (SELECT row_id FROM messages WHERE chat_id=?)")
                    .bind::<Text,_>(&chat).execute(db)?;
                let n = diesel::sql_query("UPDATE chats SET unread=0 WHERE id=? AND unread<>0")
                    .bind::<Text, _>(chat)
                    .execute(db)?;
                if n > 0 {
                    bump(db)?;
                }
                Ok(())
            })
        })
        .await
    }
    pub async fn ingest(self: &Arc<Self>, messages: Vec<Incoming>) -> StoreResult<()> {
        self.call(move |db| db.transaction(|db| {
            let changed = ingest_rows(db, messages)?;
            if changed {bump(db)?;} Ok(())
        })).await
    }
    pub async fn import_history(self: &Arc<Self>, chats: Vec<ConversationMetadata>, messages: Vec<Incoming>) -> StoreResult<()> {
        self.call(move |db| db.transaction(|db| {
            let mut changed = false;
            for chat in chats {
                let id = resolve(db, &chat.id)?;
                let title = if fallback_title(&chat.title, &chat.id) { id.as_str() } else { &chat.title };
                if !id.ends_with("@g.us") { changed |= save_name(db, &id, title, 2)?; }
                changed |= ensure_chat(db, &id, title, chat.activity)? > 0;
            }
            changed |= ingest_rows(db, messages)?;
            if changed { bump(db)?; }
            Ok(())
        })).await
    }
    pub async fn contact_name(self: &Arc<Self>, id: String, name: String) -> StoreResult<()> {
        // A contact sync never creates an empty address-book conversation.
        self.names(vec![(id, name, 3)]).await
    }
    pub async fn remove_contact(self: &Arc<Self>, id: String) -> StoreResult<()> {
        self.call(move |db| db.transaction(|db| {
            let id = resolve(db, &id)?;
            let removed = diesel::sql_query("DELETE FROM contacts WHERE id=? AND priority=3")
                .bind::<Text,_>(id).execute(db)?;
            if removed > 0 { bump(db)?; }
            Ok(())
        })).await
    }
    pub async fn group_name(self: &Arc<Self>, id: String, name: String) -> StoreResult<()> {
        if name.trim().is_empty() { return Ok(()); }
        self.call(move |db| db.transaction(|db| {
            let changed = diesel::sql_query("UPDATE chats SET title=? WHERE id=? AND title<>?")
                .bind::<Text,_>(&name).bind::<Text,_>(&id).bind::<Text,_>(&name).execute(db)?;
            if changed > 0 { bump(db)?; }
            Ok(())
        })).await
    }
    pub async fn queue(
        self: &Arc<Self>,
        chat: String,
        body: String,
        operation: String,
        id: String,
        now: i64,
    ) -> StoreResult<MessageRow> {
        self.call(move |db| db.transaction(|db| {
            let chat = resolve(db, &chat)?;
            if let Some(existing)=diesel::sql_query(format!("{MESSAGE_SELECT} WHERE operation_id=?")).bind::<Text,_>(&operation).get_result::<MessageRow>(db).optional()? {
                if existing.chat_id!=chat || existing.body!=body || existing.kind!="text" {return Err(diesel::result::Error::RollbackTransaction);}
                return Ok(existing);
            }
            ensure_chat(db,&chat,&chat,now)?;
            diesel::sql_query("INSERT INTO messages(chat_id,message_id,sender,sender_name,from_me,timestamp,body,kind,status,operation_id) VALUES(?,?,'@self','',1,?,?,'text','queued',?)")
                .bind::<Text,_>(&chat).bind::<Text,_>(id).bind::<BigInt,_>(now).bind::<Text,_>(body).bind::<Text,_>(&operation).execute(db)?;
            diesel::sql_query("UPDATE chats SET draft='' WHERE id=?").bind::<Text,_>(chat).execute(db)?;bump(db)?;
            diesel::sql_query(format!("{MESSAGE_SELECT} WHERE operation_id=?")).bind::<Text,_>(operation).get_result(db)
        })).await
    }
    pub async fn claim(self: &Arc<Self>) -> StoreResult<Option<MessageRow>> {
        self.call(|db| db.transaction(|db| {
            let row=diesel::sql_query(format!("{MESSAGE_SELECT} WHERE status='queued' ORDER BY row_id LIMIT 1")).get_result::<MessageRow>(db).optional()?;
            if let Some(row)=&row {diesel::sql_query("UPDATE messages SET status='submitting' WHERE row_id=? AND status='queued'").bind::<BigInt,_>(row.row_id).execute(db)?;bump(db)?;} Ok(row)
        })).await
    }
    pub async fn retry(self: &Arc<Self>, chat: String, id: String) -> StoreResult<()> {
        let count=self.call(move |db| db.transaction(|db| {
            let chat = resolve(db, &chat)?;
            let n=diesel::sql_query("UPDATE messages SET status='queued' WHERE chat_id=? AND message_id=? AND operation_id<>'' AND kind NOT IN ('disappearing','view_once') AND status IN ('unknown','failed')").bind::<Text,_>(chat).bind::<Text,_>(id).execute(db)?;
            if n>0{bump(db)?;}Ok(n)
        })).await?;
        if count == 0 {
            return Err("MESSAGE_NOT_RETRYABLE".into());
        }
        Ok(())
    }
    pub async fn advance(
        self: &Arc<Self>,
        chat: Option<String>,
        ids: Vec<String>,
        status: &'static str,
    ) -> StoreResult<()> {
        self.call(move |db| db.transaction(|db| {
            let chat = chat.map(|id| resolve(db, &id)).transpose()?;
            let mut count=0;
            for id in ids {
                count+=diesel::sql_query("UPDATE messages SET status=? WHERE from_me=1 AND message_id=? AND (?='' OR chat_id=?) AND (status<>'failed' OR ?<>'submitted') AND ((?='failed' AND status NOT IN ('delivered','read')) OR (CASE status WHEN 'read' THEN 6 WHEN 'delivered' THEN 5 WHEN 'acknowledged' THEN 4 WHEN 'submitted' THEN 3 ELSE 0 END)<(CASE ? WHEN 'read' THEN 6 WHEN 'delivered' THEN 5 WHEN 'acknowledged' THEN 4 WHEN 'submitted' THEN 3 ELSE 1 END))")
                    .bind::<Text,_>(status).bind::<Text,_>(id).bind::<Text,_>(chat.clone().unwrap_or_default()).bind::<Text,_>(chat.clone().unwrap_or_default()).bind::<Text,_>(status).bind::<Text,_>(status).bind::<Text,_>(status).execute(db)?;
            }
            if count>0{bump(db)?;}Ok(())
        })).await
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn run(f: impl std::future::Future<Output = ()>) {
        tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap()
            .block_on(f);
    }
    fn incoming(chat: &str, sender: &str, id: &str, time: i64, own: bool) -> Incoming {
        Incoming {
            chat: chat.into(),
            title: chat.into(),
            sender: sender.into(),
            sender_name: String::new(),
            id: id.into(),
            from_me: own,
            timestamp: time,
            body: "fixture".into(),
            kind: "text".into(),
            unread: !own,
            content: String::new(),
            payload: Vec::new(),
        }
    }
    #[test]
    fn history_preserves_named_empty_conversations_without_fabricating_messages() {
        run(async {
            let s = ChatStore::open(":memory:".into()).await.unwrap();
            s.import_history(vec![ConversationMetadata {
                id: "history@g.us".into(), title: "History group".into(), activity: 50,
            }], vec![]).await.unwrap();
            let page = s.chats("History".into(), "all".into(), String::new(), 50).await.unwrap();
            assert_eq!(page.items.len(), 1);
            assert_eq!(page.items[0].kind, "group");
            assert_eq!(page.items[0].activity, 50);
            assert!(page.items[0].preview_kind.is_empty());
            assert!(s.messages("history@g.us".into(), String::new(), 50).await.unwrap().items.is_empty());
            let before = s.revision().await.unwrap();
            s.import_history(vec![ConversationMetadata {
                id: "history@g.us".into(), title: "History group".into(), activity: 40,
            }], vec![]).await.unwrap();
            assert_eq!(s.revision().await.unwrap(), before);
        });
    }
    #[test]
    fn group_contacts_page_combines_direct_chats_and_synced_contacts() {
        run(async {
            let store = ChatStore::open(":memory:".into()).await.unwrap();
            let owner = "15550000001@s.whatsapp.net";
            let recent = "15550000234@s.whatsapp.net";
            let saved = "15550000678@s.whatsapp.net";
            let second_saved = "15550000987@s.whatsapp.net";
            store.bind_owner(owner.into()).await.unwrap();
            store.create_chat("123@g.us".into(), 50).await.unwrap();
            store.create_chat(owner.into(), 40).await.unwrap();
            store.create_chat(recent.into(), 30).await.unwrap();
            store.contact_name(recent.into(), "Recent contact".into()).await.unwrap();
            store.contact_name("4242@lid".into(), "已同步联系人".into()).await.unwrap();
            store.merge_identities(vec![("4242@lid".into(), saved.into())]).await.unwrap();
            store.contact_name(second_saved.into(), "Name_2".into()).await.unwrap();
            store.contact_name("7272@lid".into(), "Unmapped contact".into()).await.unwrap();
            store.names(vec![("15550000123@s.whatsapp.net".into(), "Group sender".into(), 1)]).await.unwrap();
            store.draft(recent.into(), "Draft".into()).await.unwrap();

            let first = store.chats("".into(), "contacts".into(), "".into(), 2).await.unwrap();
            assert_eq!(first.items.iter().map(|row| row.id.as_str()).collect::<Vec<_>>(), [recent, saved]);
            assert!(first.items[0].draft.is_empty());
            assert_eq!(first.items[1].title, "已同步联系人");
            assert_eq!(first.items[1].aliases, "4242@lid");
            let next = store.chats("".into(), "contacts".into(), first.next_cursor, 2).await.unwrap();
            assert_eq!(next.items.iter().map(|row| row.id.as_str()).collect::<Vec<_>>(), [second_saved]);
            assert!(next.next_cursor.is_empty());
            assert_eq!(first.revision, next.revision);

            for (query, expected) in [("同步", saved), ("+1 (555) 000-0678", saved), ("_", second_saved)] {
                let page = store.chats(query.into(), "contacts".into(), "".into(), 50).await.unwrap();
                assert_eq!(page.items.iter().map(|row| row.id.as_str()).collect::<Vec<_>>(), [expected]);
            }
            let chats = store.chats("".into(), "all".into(), "".into(), 50).await.unwrap();
            assert_eq!(chats.items.iter().map(|row| row.id.as_str()).collect::<Vec<_>>(), ["123@g.us", owner, recent]);
            assert_eq!(chats.items[2].draft, "Draft");

            store.remove_contact("4242@lid".into()).await.unwrap();
            assert_ne!(next.revision, store.revision().await.unwrap());
            store.remove_contact(recent.into()).await.unwrap();
            let page = store.chats("".into(), "contacts".into(), "".into(), 50).await.unwrap();
            assert_eq!(page.items.iter().map(|row| row.id.as_str()).collect::<Vec<_>>(), [recent, second_saved]);
        });
    }
    #[test]
    fn metadata_revision_and_saved_contact_name_survive_duplicate_replay() {
        run(async {
            let s = ChatStore::open(":memory:".into()).await.unwrap();
            s.contact_name("a@lid".into(), "Saved name".into()).await.unwrap();
            assert!(s.chats(String::new(), "all".into(), String::new(), 50).await.unwrap().items.is_empty());
            let mut row = incoming("a@lid", "x@lid", "ID1", 10, false);
            row.title = "Push name".into();
            s.ingest(vec![row]).await.unwrap();
            let before = s.revision().await.unwrap();
            s.ingest(vec![incoming("a@lid", "x@lid", "ID1", 10, false)]).await.unwrap();
            assert_eq!(s.revision().await.unwrap(), before);
            assert_eq!(s.chats(String::new(), "all".into(), String::new(), 50).await.unwrap().items[0].title, "Saved name");
            s.contact_name("a@lid".into(), "Updated saved name".into()).await.unwrap();
            assert_ne!(s.revision().await.unwrap(), before);
            assert_eq!(s.chats(String::new(), "all".into(), String::new(), 50).await.unwrap().items[0].unread, 1);
            s.ingest(vec![incoming("g@g.us", "x@lid", "ID2", 20, false)]).await.unwrap();
            let before = s.revision().await.unwrap();
            let mut replay = incoming("g@g.us", "x@lid", "ID2", 20, false);
            replay.title = "Synced group title".into();
            s.ingest(vec![replay]).await.unwrap();
            assert_ne!(s.revision().await.unwrap(), before);
            s.group_name("g@g.us".into(), "Renamed group".into()).await.unwrap();
            assert_eq!(s.chats("Renamed".into(), "group".into(), String::new(), 50).await.unwrap().items.len(), 1);
        });
    }
    #[test]
    fn dedup_scopes_sender_and_chat_and_unread() {
        run(async {
            let s = ChatStore::open(":memory:".into()).await.unwrap();
            s.ingest(vec![
                incoming("a@lid", "x@lid", "same", 5, false),
                incoming("a@lid", "x@lid", "same", 5, false),
                incoming("a@lid", "y@lid", "same", 5, false),
                incoming("b@lid", "x@lid", "same", 5, false),
            ])
            .await
            .unwrap();
            assert_eq!(
                s.messages("a@lid".into(), String::new(), 50)
                    .await
                    .unwrap()
                    .items
                    .len(),
                2
            );
            let page = s
                .chats(String::new(), "all".into(), String::new(), 50)
                .await
                .unwrap();
            assert_eq!(
                page.items.iter().find(|c| c.id == "a@lid").unwrap().unread,
                2
            );
        });
    }
    #[test]
    fn account_owner_cannot_be_rebound() {
        run(async {
            let s = ChatStore::open(":memory:".into()).await.unwrap();
            s.bind_owner("fixture-account-a".into()).await.unwrap();
            s.bind_owner("fixture-account-a".into()).await.unwrap();
            assert_eq!(
                s.bind_owner("fixture-account-b".into()).await.unwrap_err(),
                "ACCOUNT_STORE_MISMATCH"
            );
        });
    }
    #[test]
    fn stable_cursor_preserves_equal_timestamps() {
        run(async {
            let s = ChatStore::open(":memory:".into()).await.unwrap();
            for i in 0..7 {
                s.ingest(vec![incoming("a@lid", "x@lid", &i.to_string(), 50, false)])
                    .await
                    .unwrap();
            }
            let p = s.messages("a@lid".into(), String::new(), 3).await.unwrap();
            let q = s.messages("a@lid".into(), p.next_cursor, 3).await.unwrap();
            let r = s.messages("a@lid".into(), q.next_cursor, 3).await.unwrap();
            assert_eq!((p.items.len(), q.items.len(), r.items.len()), (3, 3, 1));
            assert!(q.items.last().unwrap().row_id < p.items.first().unwrap().row_id);
            assert!(r.next_cursor.is_empty());
        });
    }
    #[test]
    fn outbox_idempotent_echo_and_monotonic_receipts() {
        run(async {
            let s = ChatStore::open(":memory:".into()).await.unwrap();
            s.queue(
                "a@lid".into(),
                "fixture".into(),
                "operation-1".into(),
                "ID1".into(),
                10,
            )
            .await
            .unwrap();
            let again = s
                .queue(
                    "a@lid".into(),
                    "fixture".into(),
                    "operation-1".into(),
                    "ID2".into(),
                    11,
                )
                .await
                .unwrap();
            assert_eq!(again.message_id, "ID1");
            assert!(
                s.queue(
                    "b@lid".into(),
                    "fixture".into(),
                    "operation-1".into(),
                    "ID3".into(),
                    11
                )
                .await
                .is_err()
            );
            s.ingest(vec![incoming("a@lid", "self-device@lid", "ID1", 10, true)])
                .await
                .unwrap();
            assert_eq!(
                s.messages("a@lid".into(), String::new(), 50)
                    .await
                    .unwrap()
                    .items
                    .len(),
                1
            );
            s.advance(Some("a@lid".into()), vec!["ID1".into()], "read")
                .await
                .unwrap();
            s.advance(Some("a@lid".into()), vec!["ID1".into()], "submitted")
                .await
                .unwrap();
            assert_eq!(
                s.messages("a@lid".into(), String::new(), 50)
                    .await
                    .unwrap()
                    .items[0]
                    .status,
                "read"
            );
        });
    }
    #[test]
    fn nack_overrides_submission_and_late_submission_cannot_hide_it() {run(async {
        let s=ChatStore::open(":memory:".into()).await.unwrap();
        s.queue("a@lid".into(),"fixture".into(),"operation-nack".into(),"NACK1".into(),10).await.unwrap();
        s.advance(Some("a@lid".into()),vec!["NACK1".into()],"submitted").await.unwrap();
        s.advance(Some("a@lid".into()),vec!["NACK1".into()],"failed").await.unwrap();
        s.advance(Some("a@lid".into()),vec!["NACK1".into()],"submitted").await.unwrap();
        assert_eq!(s.messages("a@lid".into(),String::new(),50).await.unwrap().items[0].status,"failed");
        s.retry("a@lid".into(),"NACK1".into()).await.unwrap();
        assert_eq!(s.claim().await.unwrap().unwrap().message_id,"NACK1");
    });}
    #[test]
    fn reopen_marks_ambiguous_send_and_preserves_draft() {
        run(async {
            let path =
                std::env::temp_dir().join(format!("wharmony-chat-{}.db", rand::random::<u64>()));
            let name = path.to_string_lossy().into_owned();
            let s = ChatStore::open(name.clone()).await.unwrap();
            s.queue(
                "a@lid".into(),
                "fixture".into(),
                "operation-1".into(),
                "ID1".into(),
                10,
            )
            .await
            .unwrap();
            s.draft("a@lid".into(), "draft fixture".into())
                .await
                .unwrap();
            assert!(s.claim().await.unwrap().is_some());
            drop(s);
            let s = ChatStore::open(name).await.unwrap();
            assert_eq!(
                s.messages("a@lid".into(), String::new(), 50)
                    .await
                    .unwrap()
                    .items[0]
                    .status,
                "unknown"
            );
            assert_eq!(
                s.chats(String::new(), "all".into(), String::new(), 50)
                    .await
                    .unwrap()
                    .items[0]
                    .draft,
                "draft fixture"
            );
            assert!(s.claim().await.unwrap().is_none());
            s.retry("a@lid".into(), "ID1".into()).await.unwrap();
            assert_eq!(s.claim().await.unwrap().unwrap().message_id, "ID1");
            drop(s);
            let _ = std::fs::remove_file(path);
        });
    }
}
