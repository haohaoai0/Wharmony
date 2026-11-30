//! Durable product identities. Only protocol-confirmed LID/PN pairs may enter here.
use crate::chat_store::{ChatRow, ChatStore, MessageRow, CHAT_SELECT, MESSAGE_SELECT, bump, ensure_chat};
use diesel::prelude::*;
use diesel::sql_types::{BigInt, Integer, Text};
use std::sync::Arc;

#[derive(QueryableByName)]
struct Value {
    #[diesel(sql_type = Text)]
    value: String,
}
#[derive(QueryableByName)]
struct Number {
    #[diesel(sql_type = BigInt)]
    value: i64,
}
#[derive(QueryableByName)]
struct Name {
    #[diesel(sql_type = Text)]
    name: String,
    #[diesel(sql_type = Integer)]
    priority: i32,
}

pub(crate) fn resolve(db: &mut SqliteConnection, id: &str) -> QueryResult<String> {
    Ok(diesel::sql_query("SELECT canonical AS value FROM chat_aliases WHERE alias=?")
        .bind::<Text, _>(id)
        .get_result::<Value>(db)
        .optional()?
        .map(|row| row.value)
        .unwrap_or_else(|| id.to_owned()))
}

pub(crate) fn fallback_title(title: &str, id: &str) -> bool {
    title.trim().is_empty() || title == id || Some(title) == id.split('@').next()
}

pub(crate) fn save_name(db: &mut SqliteConnection, id: &str, name: &str, priority: i32) -> QueryResult<bool> {
    let id = resolve(db, id)?;
    if fallback_title(name, &id) { return Ok(false); }
    let mut changed = diesel::sql_query("INSERT INTO contacts(id,name,priority) VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name,priority=excluded.priority WHERE excluded.priority>=contacts.priority AND (contacts.name<>excluded.name OR contacts.priority<>excluded.priority)")
        .bind::<Text, _>(&id).bind::<Text, _>(name).bind::<Integer, _>(priority).execute(db)? > 0;
    changed |= diesel::sql_query("UPDATE chats SET title=(SELECT name FROM contacts WHERE id=?) WHERE id=? AND title<>(SELECT name FROM contacts WHERE id=?)")
        .bind::<Text, _>(&id).bind::<Text, _>(&id).bind::<Text, _>(&id).execute(db)? > 0;
    Ok(changed)
}

fn delivery_rank(status: &str) -> u8 {
    match status { "read" => 6, "delivered" => 5, "acknowledged" => 4, "submitted" => 3, _ => 0 }
}

fn merge_messages(db: &mut SqliteConnection, alias: &str, canonical: &str) -> QueryResult<bool> {
    let rows = diesel::sql_query(format!("{MESSAGE_SELECT} WHERE chat_id=? OR sender=? ORDER BY row_id"))
        .bind::<Text, _>(alias).bind::<Text, _>(alias).load::<MessageRow>(db)?;
    let changed = !rows.is_empty();
    let affected = rows.iter().map(|row| if row.chat_id == alias { canonical.to_owned() } else { row.chat_id.clone() }).collect::<std::collections::HashSet<_>>();
    for old in rows {
        // A previous collision in this transaction may already have consumed this row.
        let Some(row) = diesel::sql_query(format!("{MESSAGE_SELECT} WHERE row_id=?"))
            .bind::<BigInt, _>(old.row_id).get_result::<MessageRow>(db).optional()? else { continue; };
        let chat = if row.chat_id == alias { canonical } else { &row.chat_id };
        let sender = if row.sender == alias { canonical } else { &row.sender };
        let other = diesel::sql_query(format!("{MESSAGE_SELECT} WHERE chat_id=? AND sender=? AND message_id=? AND row_id<>?"))
            .bind::<Text, _>(chat).bind::<Text, _>(sender).bind::<Text, _>(&row.message_id)
            .bind::<BigInt, _>(row.row_id).get_result::<MessageRow>(db).optional()?;
        if let Some(other) = other {
            // Never discard an independent local send operation on an unexpected ID collision.
            if !row.operation_id.is_empty() && !other.operation_id.is_empty() && row.operation_id != other.operation_id {
                return Err(diesel::result::Error::RollbackTransaction);
            }
            let (keep, drop) = if !row.operation_id.is_empty() || (other.operation_id.is_empty() && row.row_id < other.row_id) {
                (&row, &other)
            } else { (&other, &row) };
            let unread = diesel::sql_query("SELECT CAST(MAX(unread) AS BIGINT) AS value FROM messages WHERE row_id=? OR row_id=?")
                .bind::<BigInt, _>(keep.row_id).bind::<BigInt, _>(drop.row_id).get_result::<Number>(db)?.value;
            let status = if delivery_rank(&drop.status) > delivery_rank(&keep.status) { &drop.status } else { &keep.status };
            diesel::sql_query("UPDATE OR IGNORE notification_events SET message_row=? WHERE message_row=?")
                .bind::<BigInt, _>(keep.row_id).bind::<BigInt, _>(drop.row_id).execute(db)?;
            // Keep secret-bearing descriptors and local stars with the surviving
            // row before FK cascading deletes the duplicate.
            diesel::sql_query("INSERT OR IGNORE INTO message_payloads(message_row,proto,content,asset,request) SELECT ?,proto,content,asset,request FROM message_payloads WHERE message_row=?")
                .bind::<BigInt,_>(keep.row_id).bind::<BigInt,_>(drop.row_id).execute(db)?;
            diesel::sql_query("UPDATE message_payloads SET asset=(SELECT asset FROM message_payloads WHERE message_row=?) WHERE message_row=? AND length(asset)=0 AND EXISTS(SELECT 1 FROM message_payloads WHERE message_row=? AND length(asset)>0)")
                .bind::<BigInt,_>(drop.row_id).bind::<BigInt,_>(keep.row_id).bind::<BigInt,_>(drop.row_id).execute(db)?;
            diesel::sql_query("INSERT OR IGNORE INTO message_stars(message_row) SELECT ? FROM message_stars WHERE message_row=?")
                .bind::<BigInt,_>(keep.row_id).bind::<BigInt,_>(drop.row_id).execute(db)?;
            diesel::sql_query("INSERT OR IGNORE INTO message_annotations(message_row,reply,edited) SELECT ?,reply,edited FROM message_annotations WHERE message_row=?")
                .bind::<BigInt,_>(keep.row_id).bind::<BigInt,_>(drop.row_id).execute(db)?;
            diesel::sql_query("UPDATE message_actions SET message_row=? WHERE message_row=?")
                .bind::<BigInt,_>(keep.row_id).bind::<BigInt,_>(drop.row_id).execute(db)?;
            diesel::sql_query("DELETE FROM messages WHERE row_id=?").bind::<BigInt, _>(drop.row_id).execute(db)?;
            diesel::sql_query("UPDATE messages SET chat_id=?,sender=?,unread=?,status=?,sender_name=CASE WHEN sender_name='' THEN ? ELSE sender_name END WHERE row_id=?")
                .bind::<Text, _>(chat).bind::<Text, _>(sender).bind::<BigInt, _>(unread)
                .bind::<Text, _>(status).bind::<Text, _>(&drop.sender_name).bind::<BigInt, _>(keep.row_id).execute(db)?;
        } else {
            diesel::sql_query("UPDATE messages SET chat_id=?,sender=? WHERE row_id=?")
                .bind::<Text, _>(chat).bind::<Text, _>(sender).bind::<BigInt, _>(row.row_id).execute(db)?;
        }
    }
    for chat in affected {
        diesel::sql_query("UPDATE chats SET unread=(SELECT COUNT(*) FROM messages WHERE chat_id=chats.id AND unread=1) WHERE id=?")
            .bind::<Text, _>(chat).execute(db)?;
    }
    Ok(changed)
}

fn merge(db: &mut SqliteConnection, alias: &str, canonical: &str) -> QueryResult<bool> {
    if resolve(db, alias)? == canonical { return Ok(false); }
    let mut changed = diesel::sql_query("INSERT INTO chat_aliases(alias,canonical) VALUES(?,?) ON CONFLICT(alias) DO UPDATE SET canonical=excluded.canonical WHERE canonical<>excluded.canonical")
        .bind::<Text, _>(alias).bind::<Text, _>(canonical).execute(db)? > 0;
    if let Some(name) = diesel::sql_query("SELECT name,priority FROM contacts WHERE id=?")
        .bind::<Text, _>(alias).get_result::<Name>(db).optional()? {
        // Equal-priority names already held by the canonical contact take precedence.
        changed |= diesel::sql_query("INSERT INTO contacts(id,name,priority) VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name,priority=excluded.priority WHERE excluded.priority>contacts.priority")
            .bind::<Text, _>(canonical).bind::<Text, _>(name.name).bind::<Integer, _>(name.priority).execute(db)? > 0;
        changed |= diesel::sql_query("DELETE FROM contacts WHERE id=?").bind::<Text, _>(alias).execute(db)? > 0;
    }
    let old = diesel::sql_query(format!("{CHAT_SELECT} WHERE c.id=?"))
        .bind::<Text, _>(alias).get_result::<ChatRow>(db).optional()?;
    if let Some(old) = old {
        let title = if fallback_title(&old.title, alias) { canonical } else { &old.title };
        let target = diesel::sql_query(format!("{CHAT_SELECT} WHERE c.id=?"))
            .bind::<Text, _>(canonical).get_result::<ChatRow>(db).optional()?;
        let title = target.as_ref().filter(|chat| !fallback_title(&chat.title, canonical)).map(|chat| chat.title.as_str()).unwrap_or(title);
        ensure_chat(db, canonical, title, old.activity)?;
        // Preserve both conflicting drafts; the canonical editor keeps its current draft.
        diesel::sql_query("UPDATE chat_aliases SET draft=? WHERE alias=? AND ?<>'' AND EXISTS(SELECT 1 FROM chats WHERE id=? AND draft<>'' AND draft<>?)")
            .bind::<Text, _>(&old.draft).bind::<Text, _>(alias).bind::<Text, _>(&old.draft)
            .bind::<Text, _>(canonical).bind::<Text, _>(&old.draft).execute(db)?;
        diesel::sql_query("UPDATE chats SET draft=CASE WHEN draft='' THEN ? ELSE draft END WHERE id=?")
            .bind::<Text, _>(&old.draft).bind::<Text, _>(canonical).execute(db)?;
        diesel::sql_query("INSERT OR IGNORE INTO chat_list_members(list_id,chat_id) SELECT list_id,? FROM chat_list_members WHERE chat_id=?")
            .bind::<Text, _>(canonical).bind::<Text, _>(alias).execute(db)?;
        changed = true;
    }
    changed |= merge_messages(db, alias, canonical)?;
    crate::conversation_tools::merge_tools(db, alias, canonical)?;
    crate::message_actions::merge(db, alias, canonical)?;
    if changed {
        diesel::sql_query("DELETE FROM chats WHERE id=?").bind::<Text, _>(alias).execute(db)?;
        diesel::sql_query("UPDATE chats SET unread=(SELECT COUNT(*) FROM messages WHERE chat_id=chats.id AND unread=1),title=COALESCE((SELECT name FROM contacts WHERE id=chats.id),title) WHERE id=?")
            .bind::<Text, _>(canonical).execute(db)?;
    }
    Ok(changed)
}

impl ChatStore {
    pub async fn resolve(self: &Arc<Self>, id: String) -> Result<String, String> {
        self.call(move |db| resolve(db, &id)).await
    }
    pub async fn merge_identities(self: &Arc<Self>, pairs: Vec<(String, String)>) -> Result<(), String> {
        // No heuristics based on names, avatar URLs, or similar-looking user IDs.
        for (lid, pn) in &pairs {
            let lid = lid.parse::<whatsapp_rust::Jid>().map_err(|_| "INVALID_IDENTITY_PAIR")?;
            let pn = pn.parse::<whatsapp_rust::Jid>().map_err(|_| "INVALID_IDENTITY_PAIR")?;
            if !lid.is_lid() || !pn.is_pn() || lid.device != 0 || pn.device != 0 { return Err("INVALID_IDENTITY_PAIR".into()); }
        }
        if pairs.is_empty() { return Ok(()); }
        self.call(move |db| db.transaction(|db| {
            let mut changed = false;
            for (lid, pn) in pairs { changed |= merge(db, &lid, &pn)?; }
            if changed { bump(db)?; }
            Ok(())
        })).await
    }
    pub async fn names(self: &Arc<Self>, rows: Vec<(String, String, i32)>) -> Result<(), String> {
        self.call(move |db| db.transaction(|db| {
            let mut changed = false;
            for (id, name, priority) in rows { changed |= save_name(db, &id, &name, priority)?; }
            if changed { bump(db)?; }
            Ok(())
        })).await
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::chat_store::{Incoming, ConversationMetadata};
    const LID: &str = "100000001@lid";
    const PN: &str = "12025550123@s.whatsapp.net";
    fn run(f: impl std::future::Future<Output = ()>) {
        tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap().block_on(f);
    }
    fn message(chat: &str, sender: &str, id: &str, time: i64) -> Incoming {
        Incoming { chat: chat.into(), title: chat.into(), sender: sender.into(), sender_name: "Actual push name".into(),
            id: id.into(), from_me: false, timestamp: time, body: "Actual body".into(), kind: "text".into(), unread: true, content:String::new(),payload:Vec::new() }
    }
    fn pair() -> Vec<(String, String)> { vec![(LID.into(), PN.into())] }

    #[test]
    fn late_identity_merges_existing_threads_messages_unread_lists_and_notifications_atomically() { run(async {
        let s = ChatStore::open(":memory:".into()).await.unwrap();
        s.contact_name(LID.into(), "Saved contact".into()).await.unwrap();
        s.ingest(vec![message(LID,LID,"shared",10), message(PN,PN,"shared",10), message(PN,PN,"new",20)]).await.unwrap();
        s.draft(LID.into(), "Unsent draft".into()).await.unwrap();
        s.save_list("1".into(), String::new(), vec![LID.into(),PN.into()]).await.unwrap();
        assert_eq!(s.statistics().await.unwrap().conversations,2);
        let before=s.revision().await.unwrap();
        s.merge_identities(pair()).await.unwrap();
        let page=s.chats(String::new(),"all".into(),String::new(),50).await.unwrap();
        assert_eq!(page.items.len(),1); let chat=&page.items[0];
        assert_eq!(chat.id,PN);assert_eq!(chat.title,"Saved contact");assert_eq!(chat.activity,20);
        assert_eq!(chat.unread,2);assert_eq!(chat.draft,"Unsent draft");assert_eq!(chat.aliases,LID);
        assert_eq!(s.list_members("1".into()).await.unwrap(),vec![PN]);
        assert_eq!(s.notification_events().await.unwrap().len(),2);
        assert!(s.notification_events().await.unwrap().iter().all(|row|row.chat_id==PN && row.title=="Saved contact"));
        assert_eq!(s.messages(LID.into(),String::new(),50).await.unwrap().items.len(),2);
        assert_ne!(before,s.revision().await.unwrap());
        let after=s.revision().await.unwrap();s.merge_identities(pair()).await.unwrap();assert_eq!(after,s.revision().await.unwrap());
        // Late replay through either address cannot recreate a thread or an unread event.
        s.ingest(vec![message(LID,LID,"shared",10)]).await.unwrap();
        assert_eq!(s.statistics().await.unwrap().conversations,1);assert_eq!(s.notification_events().await.unwrap().len(),2);
        s.mark_read(LID.into()).await.unwrap();assert!(s.notification_events().await.unwrap().is_empty());
        assert_eq!(s.create_chat(LID.into(),30).await.unwrap().id,PN);
        assert_eq!(s.chats(String::new(),"all".into(),String::new(),50).await.unwrap().items[0].unread,0);
    }); }

    #[test]
    fn identity_dedup_preserves_local_send_operation_and_receipts_and_scopes_group_authors() { run(async {
        let s=ChatStore::open(":memory:".into()).await.unwrap();
        s.queue(LID.into(),"Outgoing".into(),"operation-fixture".into(),"outgoing".into(),5).await.unwrap();
        let mut echo=message(PN,PN,"outgoing",5);echo.from_me=true;echo.body="Outgoing".into();
        s.ingest(vec![echo,message("one@g.us",LID,"group-id",10),message("one@g.us",PN,"group-id",10),
            message("one@g.us","other@lid","group-id",10),message("two@g.us",LID,"group-id",10)]).await.unwrap();
        s.advance(Some(PN.into()),vec!["outgoing".into()],"read").await.unwrap();
        s.merge_identities(pair()).await.unwrap();
        let rows=s.messages(LID.into(),String::new(),50).await.unwrap().items;
        assert_eq!(rows.len(),1);assert_eq!(rows[0].operation_id,"operation-fixture");assert_eq!(rows[0].status,"read");
        let same=s.queue(LID.into(),"Outgoing".into(),"operation-fixture".into(),"new-id".into(),6).await.unwrap();
        assert_eq!(same.message_id,"outgoing");assert_eq!(same.chat_id,PN);
        assert_eq!(s.messages("one@g.us".into(),String::new(),50).await.unwrap().items.len(),2);
        assert_eq!(s.chats("one@g.us".into(),"all".into(),String::new(),50).await.unwrap().items[0].unread,2);
        assert_eq!(s.messages("two@g.us".into(),String::new(),50).await.unwrap().items.len(),1);
        assert_eq!(s.notification_events().await.unwrap().len(),3);
    }); }

    #[test]
    fn saved_names_outrank_history_and_push_names_and_unknown_identities_stay_separate() { run(async {
        let s=ChatStore::open(":memory:".into()).await.unwrap();
        s.ingest(vec![message(LID,LID,"lid",1),message(PN,PN,"pn",2)]).await.unwrap();
        assert_eq!(s.statistics().await.unwrap().conversations,2);
        s.merge_identities(vec![("group@g.us".into(),PN.into())]).await.unwrap_err();
        s.names(vec![(LID.into(),"History push name".into(),1)]).await.unwrap();
        s.import_history(vec![ConversationMetadata{id:LID.into(),title:"Phone address book".into(),activity:1}],vec![]).await.unwrap();
        s.contact_name(LID.into(),"Saved contact".into()).await.unwrap();
        s.names(vec![(LID.into(),"Stale history name".into(),1)]).await.unwrap();
        s.merge_identities(pair()).await.unwrap();
        s.ingest(vec![message(LID,LID,"new",3)]).await.unwrap();
        assert_eq!(s.chats(String::new(),"all".into(),String::new(),50).await.unwrap().items[0].title,"Saved contact");
    }); }

    #[test]
    fn aliases_and_both_conflicting_drafts_survive_restart_and_stale_address_writes() { run(async {
        let path=std::env::temp_dir().join(format!("wharmony-identities-{}.db",rand::random::<u64>()));
        let name=path.to_string_lossy().into_owned();
        let s=ChatStore::open(name.clone()).await.unwrap();
        s.ingest(vec![message(LID,LID,"old",1),message(PN,PN,"new",2)]).await.unwrap();
        s.draft(LID.into(),"Old draft".into()).await.unwrap();s.draft(PN.into(),"Current draft".into()).await.unwrap();
        s.merge_identities(pair()).await.unwrap();drop(s);
        let s=ChatStore::open(name).await.unwrap();
        assert_eq!(s.resolve(LID.into()).await.unwrap(),PN);
        assert_eq!(s.call(|db|diesel::sql_query("SELECT draft AS value FROM chat_aliases").get_result::<Value>(db)).await.unwrap().value,"Old draft");
        assert_eq!(s.chats(String::new(),"all".into(),String::new(),50).await.unwrap().items[0].draft,"Current draft");
        s.draft(LID.into(),"Edited draft".into()).await.unwrap();
        assert_eq!(s.chats(String::new(),"all".into(),String::new(),50).await.unwrap().items[0].draft,"Edited draft");
        drop(s);let _=std::fs::remove_file(path);
    }); }

    #[test]
    fn an_existing_v4_database_backfills_real_names_and_unread_before_the_first_identity_merge() { run(async {
        let path=std::env::temp_dir().join(format!("wharmony-legacy-identities-{}.db",rand::random::<u64>()));
        let name=path.to_string_lossy().into_owned();
        let mut db=SqliteConnection::establish(&name).unwrap();
        use diesel::connection::SimpleConnection;
        db.batch_execute("CREATE TABLE contacts(id TEXT PRIMARY KEY,name TEXT NOT NULL);
            CREATE TABLE chats(id TEXT PRIMARY KEY,title TEXT NOT NULL,kind TEXT NOT NULL,activity INTEGER NOT NULL DEFAULT 0,unread INTEGER NOT NULL DEFAULT 0,draft TEXT NOT NULL DEFAULT '');
            CREATE TABLE messages(row_id INTEGER PRIMARY KEY AUTOINCREMENT,chat_id TEXT NOT NULL REFERENCES chats(id),message_id TEXT NOT NULL,sender TEXT NOT NULL,sender_name TEXT NOT NULL,from_me INTEGER NOT NULL,timestamp INTEGER NOT NULL,body TEXT NOT NULL,kind TEXT NOT NULL,status TEXT NOT NULL,operation_id TEXT NOT NULL DEFAULT '',UNIQUE(chat_id,sender,message_id));
            INSERT INTO chats(id,title,kind,activity,unread) VALUES('100000001@lid','100000001','direct',10,1),('12025550123@s.whatsapp.net','12025550123','direct',20,1);
            INSERT INTO messages(chat_id,message_id,sender,sender_name,from_me,timestamp,body,kind,status) VALUES
            ('100000001@lid','old','100000001@lid','Recovered name',0,10,'Stored body','text','received'),
            ('12025550123@s.whatsapp.net','new','12025550123@s.whatsapp.net','',0,20,'New body','text','received');").unwrap();
        drop(db);
        let s=ChatStore::open(name.clone()).await.unwrap();s.merge_identities(pair()).await.unwrap();
        let page=s.chats(String::new(),"all".into(),String::new(),50).await.unwrap();
        assert_eq!(page.items.len(),1);assert_eq!(page.items[0].title,"Recovered name");assert_eq!(page.items[0].unread,2);
        s.mark_read(LID.into()).await.unwrap();drop(s);
        let s=ChatStore::open(name).await.unwrap();
        assert_eq!(s.chats(String::new(),"all".into(),String::new(),50).await.unwrap().items[0].unread,0);
        drop(s);let _=std::fs::remove_file(path);
    }); }
}
