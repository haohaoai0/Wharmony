//! Rich message persistence and protocol adaptation. Secret-bearing protobufs
//! remain in Rust; only the explicit display DTO crosses the NAPI boundary.
use crate::chat_store::{ChatStore, MessageRow, MESSAGE_SELECT, bump, ensure_chat};
use crate::chat_identity::resolve;
use crate::Engine;
use diesel::prelude::*;
use diesel::sql_types::{BigInt, Binary, Text};
use serde::{Deserialize, Serialize};
use std::io::{Cursor, Seek, SeekFrom, Write};
use std::sync::Arc;
use std::time::Duration;
use whatsapp_rust::buffa::{Message as ProtoMessage, MessageField};
use whatsapp_rust::download::{DownloadWriter, Downloadable, MediaType};
use whatsapp_rust::waproto::whatsapp as wa;
use whatsapp_rust::{Client,MessageId,SendOptions,SendRequest};

pub const MAX_MEDIA: usize = 32 * 1024 * 1024;
const MAX_PROTO: usize = 4 * 1024 * 1024;

#[derive(Default, Clone, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct RichContent {
    pub kind: String,
    pub name: String,
    pub caption: String,
    pub mime: String,
    pub size: u64,
    pub seconds: u32,
    pub ptt: bool,
    pub phone: String,
    pub latitude: Option<f64>,
    pub longitude: Option<f64>,
    pub options: Vec<String>,
    pub multiple: bool,
    pub start: Option<i64>,
    pub end: Option<i64>,
    pub description: String,
    pub location: String,
}

fn encode<T: Serialize>(value: &T) -> Result<String, String> {
    serde_json::to_string(value).map_err(|_| "CHAT_SERIALIZATION_FAILED".into())
}
fn text_valid(value: &str, max: usize) -> bool {
    value.chars().count() <= max && !value.chars().any(|c| c.is_control() && c != '\n' && c != '\t')
}
fn is_media(kind: &str) -> bool { ["image", "video", "audio", "document", "sticker"].contains(&kind) }
fn operation_valid(value: &str) -> bool {
    (8..=100).contains(&value.len()) && value.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-')
}

impl RichContent {
    fn validate(&mut self, data: &[u8]) -> Result<(), String> {
        if !text_valid(&self.name, 255) || !text_valid(&self.caption, 4000) || !text_valid(&self.description, 2048)
            || !text_valid(&self.location, 255) || self.mime.len() > 120 || self.mime.contains(['\r','\n']) {
            return Err("INVALID_MESSAGE_CONTENT".into());
        }
        self.name = self.name.trim().to_owned();
        if self.kind=="event" && self.end==Some(0) {self.end=None;}
        self.size = data.len() as u64;
        if is_media(&self.kind) {
            if data.is_empty() || data.len() > MAX_MEDIA { return Err("MEDIA_SIZE_LIMIT".into()); }
            if self.name.contains(['/', '\\']) { return Err("INVALID_MEDIA_NAME".into()); }
            let valid = match self.kind.as_str() {
                "image" => match self.mime.as_str() {
                    "image/jpeg" => data.starts_with(&[0xff,0xd8,0xff]),
                    "image/png" => data.starts_with(b"\x89PNG\r\n\x1a\n"),
                    "image/gif" => data.starts_with(b"GIF87a") || data.starts_with(b"GIF89a"),
                    "image/webp" => data.starts_with(b"RIFF") && data.get(8..12) == Some(b"WEBP"),
                    _ => false,
                },
                "video" => self.mime == "video/mp4" && data.get(4..8) == Some(b"ftyp"),
                "audio" => match self.mime.as_str() {
                    "audio/amr-wb" => data.starts_with(b"#!AMR-WB\n"),
                    "audio/amr" => data.starts_with(b"#!AMR\n"),
                    "audio/ogg" | "audio/ogg; codecs=opus" => data.starts_with(b"OggS"),
                    "audio/mp4" | "audio/m4a" => data.get(4..8) == Some(b"ftyp"),
                    "audio/mpeg" => data.starts_with(b"ID3") || data.first() == Some(&0xff),
                    _ => false,
                },
                "document" => !self.mime.trim().is_empty() && !self.name.is_empty(),
                _ => false,
            };
            if !valid { return Err("INVALID_MEDIA_FORMAT".into()); }
            if self.ptt && !["audio/amr-wb", "audio/amr", "audio/ogg", "audio/ogg; codecs=opus"].contains(&self.mime.as_str()) {
                return Err("INVALID_VOICE_FORMAT".into());
            }
            if self.seconds > 86400 { return Err("INVALID_MEDIA_DURATION".into()); }
            return Ok(());
        }
        if !data.is_empty() { return Err("INVALID_MESSAGE_CONTENT".into()); }
        match self.kind.as_str() {
            "contact" => {
                if self.name.is_empty() || !(6..=15).contains(&self.phone.len()) || !self.phone.bytes().all(|b|b.is_ascii_digit()) {
                    return Err("INVALID_CONTACT_MESSAGE".into());
                }
            },
            "location" => {
                if !self.latitude.is_some_and(|n| n.is_finite() && (-90.0..=90.0).contains(&n))
                    || !self.longitude.is_some_and(|n| n.is_finite() && (-180.0..=180.0).contains(&n)) { return Err("INVALID_LOCATION_MESSAGE".into()); }
            },
            "poll" => {
                if self.name.is_empty() || self.name.chars().count()>255 || !(2..=12).contains(&self.options.len()) { return Err("INVALID_POLL_MESSAGE".into()); }
                let mut seen = std::collections::HashSet::new();
                for option in &self.options { if option.trim().is_empty() || !text_valid(option,100) || !seen.insert(option.trim().to_owned()) { return Err("INVALID_POLL_OPTIONS".into()); } }
                self.options = self.options.iter().map(|v|v.trim().to_owned()).collect();
            },
            "event" => {
                if self.name.is_empty() || !self.start.is_some_and(|n| n>0) || self.end.is_some_and(|n| n<=self.start.unwrap_or(0)) {
                    return Err("INVALID_EVENT_MESSAGE".into());
                }
            },
            _ => return Err("INVALID_MESSAGE_KIND".into()),
        }
        Ok(())
    }
    fn body(&self) -> String {
        if !self.caption.is_empty() { self.caption.clone() } else { self.name.clone() }
    }
}

fn vcard_escape(value: &str) -> String {
    value.replace('\\', "\\\\").replace(';', "\\;").replace(',', "\\,").replace('\n', "\\n").replace('\r', "")
}
fn creation_secret(message: &mut wa::Message) {
    message.message_context_info = MessageField::some(wa::MessageContextInfo {
        message_secret: Some(rand::random::<[u8;32]>().to_vec()), ..Default::default()
    });
}
fn simple_message(c: &RichContent) -> Result<wa::Message, String> {
    let mut message = wa::Message::default();
    match c.kind.as_str() {
        "contact" => { message.contact_message = MessageField::some(wa::message::ContactMessage {
            display_name: Some(c.name.clone()),
            vcard: Some(format!("BEGIN:VCARD\r\nVERSION:3.0\r\nFN:{}\r\nTEL;type=CELL;type=VOICE;waid={}:{}\r\nEND:VCARD",vcard_escape(&c.name),c.phone,c.phone)),
            ..Default::default()
        }); },
        "location" => { message.location_message = MessageField::some(wa::message::LocationMessage {
            degrees_latitude: c.latitude, degrees_longitude:c.longitude,
            name: (!c.name.is_empty()).then(||c.name.clone()), address: (!c.location.is_empty()).then(||c.location.clone()),
            ..Default::default()
        }); },
        "poll" => {
            let poll = wa::message::PollCreationMessage {
                name: Some(c.name.clone()), options: c.options.iter().map(|name|wa::message::poll_creation_message::Option { option_name:Some(name.clone()), option_hash:None }).collect(),
                selectable_options_count: Some(if c.multiple {c.options.len() as u32} else {1}),
                poll_content_type:Some(wa::message::PollContentType::TEXT), ..Default::default()
            };
            if c.multiple {message.poll_creation_message=MessageField::some(poll);} else {message.poll_creation_message_v3=MessageField::some(poll);}
            creation_secret(&mut message);
        },
        "event" => {
            message.event_message = MessageField::some(wa::message::EventMessage {
                name:Some(c.name.clone()), description:Some(c.description.clone()), start_time:c.start.map(|n|n/1000), end_time:c.end.map(|n|n/1000),
                location: if c.location.is_empty() {MessageField::none()} else {MessageField::some(wa::message::LocationMessage {name:Some(c.location.clone()),..Default::default()})},
                extra_guests_allowed:Some(c.multiple), ..Default::default()
            });
            creation_secret(&mut message);
        },
        _ => return Err("INVALID_MESSAGE_KIND".into()),
    }
    Ok(message)
}

pub(crate) fn create_message(mut content: RichContent) -> Result<wa::Message, String> {
    content.validate(&[])?;
    simple_message(&content)
}

/// Normalize incoming display metadata. Ephemeral and view-once envelopes are
/// handled before this function and never get a retained protobuf or thumbnail.
pub fn display_content(message: &wa::Message) -> Option<(String, String, String, Vec<u8>)> {
    let mut c = RichContent::default();
    if let Some(m)=message.image_message.as_option() {
        c.kind="image".into(); c.caption=m.caption.clone().unwrap_or_default(); c.mime=m.mimetype.clone().unwrap_or_default(); c.size=m.file_length.unwrap_or(0);
    } else if let Some(m)=message.video_message.as_option() {
        c.kind="video".into(); c.caption=m.caption.clone().unwrap_or_default(); c.mime=m.mimetype.clone().unwrap_or_default(); c.size=m.file_length.unwrap_or(0); c.seconds=m.seconds.unwrap_or(0);
    } else if let Some(m)=message.audio_message.as_option() {
        c.kind="audio".into(); c.mime=m.mimetype.clone().unwrap_or_default(); c.size=m.file_length.unwrap_or(0); c.seconds=m.seconds.unwrap_or(0); c.ptt=m.ptt.unwrap_or(false);
    } else if let Some(m)=message.document_message.as_option() {
        c.kind="document".into(); c.name=m.file_name.clone().or(m.title.clone()).unwrap_or_default(); c.caption=m.caption.clone().unwrap_or_default(); c.mime=m.mimetype.clone().unwrap_or_default(); c.size=m.file_length.unwrap_or(0);
    } else if let Some(m)=message.sticker_message.as_option() {
        c.kind="sticker".into(); c.mime=m.mimetype.clone().unwrap_or_else(||"image/webp".into()); c.size=m.file_length.unwrap_or(0);
    } else if let Some(m)=message.contact_message.as_option() {
        c.kind="contact".into(); c.name=m.display_name.clone().unwrap_or_default();
        c.phone=m.vcard.as_deref().and_then(|card|card.lines().find(|line|line.starts_with("TEL")).and_then(|line|line.split_once(':')).map(|(_,value)|value.chars().filter(char::is_ascii_digit).collect())).unwrap_or_default();
    } else if let Some(m)=message.location_message.as_option() {
        c.kind="location".into(); c.name=m.name.clone().unwrap_or_default(); c.location=m.address.clone().unwrap_or_default(); c.latitude=m.degrees_latitude; c.longitude=m.degrees_longitude;
    } else if let Some(m)=message.poll_creation_message_v3.as_option().or(message.poll_creation_message_v2.as_option()).or(message.poll_creation_message.as_option()) {
        c.kind="poll".into(); c.name=m.name.clone().unwrap_or_default(); c.options=m.options.iter().filter_map(|v|v.option_name.clone()).collect(); c.multiple=m.selectable_options_count.is_some_and(|n|n>1);
    } else if let Some(m)=message.event_message.as_option() {
        c.kind="event".into(); c.name=m.name.clone().unwrap_or_default(); c.description=m.description.clone().unwrap_or_default(); c.start=m.start_time.map(|n|n.saturating_mul(1000)); c.end=m.end_time.map(|n|n.saturating_mul(1000)); c.location=m.location.as_option().and_then(|l|l.name.clone()).unwrap_or_default(); c.multiple=m.extra_guests_allowed.unwrap_or(false);
    } else { return None; }
    let payload=message.encode_to_vec();
    if payload.len()>MAX_PROTO { return Some((String::new(),"unsupported".into(),String::new(),Vec::new())); }
    let content=serde_json::to_string(&c).ok()?;
    Some((c.body(),c.kind,content,payload))
}

#[derive(QueryableByName)]
struct Payload {
    #[diesel(sql_type=Binary)] proto: Vec<u8>,
    #[diesel(sql_type=Binary)] asset: Vec<u8>,
    #[diesel(sql_type=Text)] request: String,
}

impl ChatStore {
    async fn reserve_ephemeral(self:&Arc<Self>,chat:String,operation:String)->Result<MessageRow,String> {
        let id=format!("3EB0{:028X}",rand::random::<u128>()&((1u128<<112)-1));
        self.call(move|db|db.transaction(|db|{
            let chat=resolve(db,&chat)?;
            ensure_chat(db,&chat,&chat,crate::chat::now())?;
            // A spent operation is never resent: no content survives to compare
            // or retry, and returning success would invent an acknowledgement.
            diesel::sql_query("INSERT INTO messages(chat_id,message_id,sender,sender_name,from_me,timestamp,body,kind,status,operation_id) VALUES(?,?,'@self','',1,?,'','disappearing','submitting',?)")
                .bind::<Text,_>(&chat).bind::<Text,_>(id).bind::<BigInt,_>(crate::chat::now()).bind::<Text,_>(&operation).execute(db)?;
            diesel::sql_query("UPDATE chats SET draft='' WHERE id=?").bind::<Text,_>(chat).execute(db)?;
            bump(db)?;
            diesel::sql_query(format!("{MESSAGE_SELECT} WHERE operation_id=?")).bind::<Text,_>(operation).get_result(db)
        })).await
    }
    pub(crate) async fn erase_ephemeral_content(self:&Arc<Self>,row:i64)->Result<(),String>{
        self.call(move|db|db.transaction(|db|{
            diesel::sql_query("UPDATE messages SET body='',kind='disappearing' WHERE row_id=?").bind::<BigInt,_>(row).execute(db)?;
            diesel::sql_query("DELETE FROM message_payloads WHERE message_row=?").bind::<BigInt,_>(row).execute(db)?;
            diesel::sql_query("DELETE FROM message_stars WHERE message_row=?").bind::<BigInt,_>(row).execute(db)?;
            bump(db)?;Ok(())
        })).await
    }
    async fn rich_payload(self:&Arc<Self>, chat:String, row:i64) -> Result<Payload,String> {
        self.call(move |db| {
            let chat=resolve(db,&chat)?;
            diesel::sql_query("SELECT p.proto,p.content,p.asset,p.request FROM message_payloads p JOIN messages m ON m.row_id=p.message_row WHERE m.chat_id=? AND m.row_id=? AND m.kind NOT IN ('view_once','disappearing','revoked')")
                .bind::<Text,_>(chat).bind::<BigInt,_>(row).get_result(db)
        }).await
    }
    async fn queue_content(self:&Arc<Self>,chat:String,c:RichContent,asset:Vec<u8>,operation:String,id:String) -> Result<MessageRow,String> {
        let request=encode(&c)?;
        let proto=if is_media(&c.kind) {Vec::new()} else {simple_message(&c)?.encode_to_vec()};
        let now=crate::chat::now();
        self.call(move |db|db.transaction(|db| {
            let chat=resolve(db,&chat)?;
            if let Some(existing)=diesel::sql_query(format!("{MESSAGE_SELECT} WHERE operation_id=?")).bind::<Text,_>(&operation).get_result::<MessageRow>(db).optional()? {
                let saved=diesel::sql_query("SELECT proto,content,asset,request FROM message_payloads WHERE message_row=?").bind::<BigInt,_>(existing.row_id).get_result::<Payload>(db)?;
                if existing.chat_id!=chat || saved.request!=request || saved.asset!=asset {return Err(diesel::result::Error::RollbackTransaction);}
                return Ok(existing);
            }
            ensure_chat(db,&chat,&chat,now)?;
            diesel::sql_query("INSERT INTO messages(chat_id,message_id,sender,sender_name,from_me,timestamp,body,kind,status,operation_id) VALUES(?,?,'@self','',1,?,?,?,'queued',?)")
                .bind::<Text,_>(&chat).bind::<Text,_>(id).bind::<BigInt,_>(now).bind::<Text,_>(c.body()).bind::<Text,_>(&c.kind).bind::<Text,_>(&operation).execute(db)?;
            diesel::sql_query("INSERT INTO message_payloads(message_row,proto,content,asset,request) VALUES(last_insert_rowid(),?,?,?,?)")
                .bind::<Binary,_>(proto).bind::<Text,_>(&request).bind::<Binary,_>(asset).bind::<Text,_>(&request).execute(db)?;
            bump(db)?;
            diesel::sql_query(format!("{MESSAGE_SELECT} WHERE operation_id=?")).bind::<Text,_>(operation).get_result(db)
        })).await
    }
    async fn save_rich_proto(self:&Arc<Self>,row:i64,proto:Vec<u8>) -> Result<(),String> {
        self.call(move |db|diesel::sql_query("UPDATE message_payloads SET proto=? WHERE message_row=? AND length(proto)=0")
            .bind::<Binary,_>(proto).bind::<BigInt,_>(row).execute(db)).await.map(|_|())
    }
    async fn save_media_asset(self:&Arc<Self>,chat:String,row:i64,asset:Vec<u8>) -> Result<(),String> {
        self.call(move |db| {
            let chat=resolve(db,&chat)?;
            diesel::sql_query("UPDATE message_payloads SET asset=? WHERE message_row=? AND EXISTS(SELECT 1 FROM messages WHERE row_id=? AND chat_id=?)")
                .bind::<Binary,_>(asset).bind::<BigInt,_>(row).bind::<BigInt,_>(row).bind::<Text,_>(chat).execute(db)
        }).await.map(|_|())
    }
}

pub(crate) async fn upload_message(client:&Client,c:&RichContent,data:Vec<u8>) -> Result<wa::Message,String> {
    let media_type=match c.kind.as_str() {"image"=>MediaType::Image,"video"=>MediaType::Video,"audio"=>MediaType::Audio,"document"=>MediaType::Document,_=>return Err("INVALID_MESSAGE_KIND".into())};
    let u=tokio::time::timeout(Duration::from_secs(120),client.upload(data,media_type,Default::default())).await.map_err(|_|"MEDIA_UPLOAD_TIMEOUT")?.map_err(|_|"MEDIA_UPLOAD_FAILED")?;
    let mut message=wa::Message::default();
    macro_rules! upload_fields { ($ty:ident, $($field:ident : $value:expr),* $(,)?) => { wa::message::$ty {
        url:Some(u.url),direct_path:Some(u.direct_path),media_key:Some(u.media_key.to_vec()),file_sha256:Some(u.file_sha256.to_vec()),file_enc_sha256:Some(u.file_enc_sha256.to_vec()),file_length:Some(u.file_length),mimetype:Some(c.mime.clone()),$($field:$value,)* ..Default::default()
    } }; }
    match c.kind.as_str() {
        "image"=>message.image_message=MessageField::some(upload_fields!(ImageMessage,caption:Some(c.caption.clone()))),
        "video"=>message.video_message=MessageField::some(upload_fields!(VideoMessage,caption:Some(c.caption.clone()),seconds:Some(c.seconds))),
        "document"=>message.document_message=MessageField::some(upload_fields!(DocumentMessage,file_name:Some(c.name.clone()),caption:Some(c.caption.clone()))),
        "audio"=>message.audio_message=MessageField::some(upload_fields!(AudioMessage,ptt:Some(c.ptt),seconds:Some(c.seconds))),
        _=>return Err("INVALID_MESSAGE_KIND".into()),
    }
    Ok(message)
}

pub async fn outbox_message(store:&Arc<ChatStore>,client:&Client,row:&MessageRow,ephemeral:bool) -> Result<wa::Message,String> {
    if row.kind=="text" {
        let saved = store.stored_message_proto(row.row_id).await?;
        if ephemeral {store.erase_ephemeral_content(row.row_id).await?;}
        if let Some(saved) = saved {
            return wa::Message::decode(&mut saved.as_slice()).map_err(|_| "MESSAGE_PAYLOAD_INVALID".into());
        }
        return Ok(wa::Message{conversation:Some(row.body.clone()),..Default::default()});
    }
    let saved=store.rich_payload(row.chat_id.clone(),row.row_id).await?;
    if ephemeral {store.erase_ephemeral_content(row.row_id).await?;}
    if !saved.proto.is_empty() {return wa::Message::decode(&mut saved.proto.as_slice()).map_err(|_|"MESSAGE_PAYLOAD_INVALID".into());}
    let c:RichContent=serde_json::from_str(&saved.request).map_err(|_|"MESSAGE_PAYLOAD_INVALID")?;
    let message=upload_message(client,&c,saved.asset).await?;
    if !ephemeral {store.save_rich_proto(row.row_id,message.encode_to_vec()).await?;}
    Ok(message)
}

/// Limits the decrypted sink even when the remote file-length field is wrong.
/// The downloader authenticates MAC and both hashes before exposing these bytes.
struct BoundedMedia(Cursor<Vec<u8>>);
impl Write for BoundedMedia {
    fn write(&mut self,data:&[u8])->std::io::Result<usize> {
        let end=self.0.position().checked_add(data.len() as u64).ok_or_else(||std::io::Error::other("MEDIA_SIZE_LIMIT"))?;
        if end>MAX_MEDIA as u64 {return Err(std::io::Error::other("MEDIA_SIZE_LIMIT"));} self.0.write(data)
    }
    fn flush(&mut self)->std::io::Result<()> {self.0.flush()}
}
impl Seek for BoundedMedia {fn seek(&mut self,p:SeekFrom)->std::io::Result<u64>{self.0.seek(p)}}
impl DownloadWriter for BoundedMedia {
    fn truncate(&mut self,len:u64)->std::io::Result<()> {self.0.get_mut().truncate(len.min(MAX_MEDIA as u64) as usize);Ok(())}
}
fn downloadable(message:&wa::Message)->Option<&dyn Downloadable> {
    if let Some(m)=message.image_message.as_option(){Some(m)}
    else if let Some(m)=message.video_message.as_option(){Some(m)}
    else if let Some(m)=message.document_message.as_option(){Some(m)}
    else if let Some(m)=message.audio_message.as_option(){Some(m)}
    else if let Some(m)=message.sticker_message.as_option(){Some(m)} else {None}
}

pub(crate) fn home_media_content(content:&str,data:&[u8])->Result<RichContent,String> {
    let mut content=serde_json::from_str::<RichContent>(content).map_err(|_|"INVALID_MEDIA_CONTENT")?;
    if !["image","video"].contains(&content.kind.as_str()){return Err("INVALID_MEDIA_CONTENT".into());}
    content.validate(data)?;Ok(content)
}
pub(crate) async fn home_media_download(client:&Client,message:&wa::Message)->Result<Vec<u8>,String> {
    let media=downloadable(message).ok_or("MESSAGE_HAS_NO_MEDIA")?;
    if media.file_length().is_some_and(|n|n>MAX_MEDIA as u64){return Err("MEDIA_SIZE_LIMIT".into());}
    let sink=tokio::time::timeout(Duration::from_secs(120),client.download_to_writer(media,BoundedMedia(Cursor::new(Vec::new()))))
        .await.map_err(|_|"MEDIA_DOWNLOAD_TIMEOUT")?.map_err(|_|"MEDIA_DOWNLOAD_FAILED")?;
    Ok(sink.0.into_inner())
}

impl Engine {
    async fn transmit_ephemeral(&self,chat:String,row:MessageRow,client:Arc<Client>,generation:u32,message:wa::Message,ttl:u32)->Result<String,String>{
        if let Err(error)=self.settings_current(&client,generation) {
            self.chat.store.advance(Some(chat),vec![row.message_id],"unknown").await?;
            return Err(error);
        }
        let jid=chat.parse::<whatsapp_rust::Jid>().map_err(|_|"INVALID_ADDRESS")?;
        let id=MessageId::new(&row.message_id).map_err(|_|"INVALID_MESSAGE_ID")?;
        let request=SendRequest::new(&jid,message).with_options(SendOptions::default().with_message_id(id).with_ephemeral_expiration(ttl));
        let result=tokio::time::timeout(Duration::from_secs(60),client.send(request)).await;
        let status=if matches!(result,Ok(Ok(_))){"submitted"}else{"unknown"};
        self.chat.store.advance(Some(chat.clone()),vec![row.message_id],status).await?;
        encode(&self.chat.store.tool_message(chat,row.row_id).await?)
    }
    pub(crate) async fn send_ephemeral_text(&self,chat:String,body:String,operation:String,ttl:u32)->Result<String,String>{
        let (client,generation)=self.settings_client()?;
        let chat=self.chat.store.resolve(chat).await?;
        let row=self.chat.store.reserve_ephemeral(chat.clone(),operation).await?;
        self.transmit_ephemeral(chat,row,client,generation,wa::Message{conversation:Some(body),..Default::default()},ttl).await
    }
    pub async fn send_content(&self,address:String,content:String,data:Vec<u8>,operation:String)->Result<String,String> {
        self.ensure_chat_access().await?;
        if content.len()>32768 || !operation_valid(&operation) {return Err("INVALID_MESSAGE_CONTENT".into());}
        let mut c:RichContent=serde_json::from_str(&content).map_err(|_|"INVALID_MESSAGE_CONTENT")?;
        c.validate(&data)?;
        let chat=crate::chat::chat_address(&address)?;
        if let Some(ttl)=self.chat.store.tool_ephemeral(chat.clone()).await?.filter(|n|*n>0) {
            let (client,generation)=self.settings_client()?;
            let chat=self.chat.store.resolve(chat).await?;
            let row=self.chat.store.reserve_ephemeral(chat.clone(),operation).await?;
            let message=if is_media(&c.kind) {upload_message(&client,&c,data).await} else {simple_message(&c)};
            let message=match message {Ok(message)=>message,Err(error)=>{
                self.chat.store.advance(Some(chat),vec![row.message_id],"failed").await?;return Err(error);
            }};
            return self.transmit_ephemeral(chat,row,client,generation,message,ttl).await;
        }
        let id=format!("3EB0{:028X}",rand::random::<u128>()&((1u128<<112)-1));
        let row=self.chat.store.queue_content(chat,c,data,operation,id).await?;
        self.kick_outbox(); encode(&row)
    }
    pub async fn message_media(&self,address:String,row:String)->Result<Vec<u8>,String> {
        self.ensure_chat_access().await?;
        let row=row.parse::<i64>().ok().filter(|n|*n>0).ok_or("INVALID_MESSAGE_ROW")?;
        let address=crate::chat::chat_address(&address)?;
        let saved=self.chat.store.rich_payload(address.clone(),row).await?;
        if !saved.asset.is_empty() {if saved.asset.len()>MAX_MEDIA {return Err("MEDIA_SIZE_LIMIT".into());}return Ok(saved.asset);}
        let message=wa::Message::decode(&mut saved.proto.as_slice()).map_err(|_|"MESSAGE_PAYLOAD_INVALID")?;
        let media=downloadable(&message).ok_or("MESSAGE_HAS_NO_MEDIA")?;
        if media.file_length().is_some_and(|n|n>MAX_MEDIA as u64) {return Err("MEDIA_SIZE_LIMIT".into());}
        let (client,generation)=self.settings_client()?;
        let sink=tokio::time::timeout(Duration::from_secs(120),client.download_to_writer(media,BoundedMedia(Cursor::new(Vec::new()))))
            .await.map_err(|_|"MEDIA_DOWNLOAD_TIMEOUT")?.map_err(|_|"MEDIA_DOWNLOAD_FAILED")?;
        self.settings_current(&client,generation)?;
        let bytes=sink.0.into_inner();
        self.chat.store.save_media_asset(address,row,bytes.clone()).await?;
        Ok(bytes)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn run(f:impl std::future::Future<Output=()>){tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap().block_on(f);}
    #[test] fn rejects_duplicate_poll_options_and_invalid_coordinates(){
        let mut c=RichContent{kind:"poll".into(),name:"Question".into(),options:vec!["Yes".into()," Yes ".into()],..Default::default()};assert!(c.validate(&[]).is_err());
        let mut c=RichContent{kind:"location".into(),latitude:Some(91.0),longitude:Some(0.0),..Default::default()};assert!(c.validate(&[]).is_err());
    }
    #[test] fn poll_and_event_creation_preserve_private_secrets_only_in_proto(){
        for c in [RichContent{kind:"poll".into(),name:"Question".into(),options:vec!["Yes".into(),"No".into()],..Default::default()},RichContent{kind:"event".into(),name:"Meeting".into(),start:Some(1900000000000),..Default::default()}] {
            let message=simple_message(&c).unwrap();assert_eq!(message.message_context_info.as_option().unwrap().message_secret.as_ref().unwrap().len(),32);
            let (_,kind,json,payload)=display_content(&message).unwrap();assert_eq!(kind,c.kind);assert!(!json.contains("secret"));assert!(wa::Message::decode(&mut payload.as_slice()).is_ok());
        }
    }
    #[test] fn rich_outbox_is_durable_idempotent_and_scoped(){run(async {
        let path=std::env::temp_dir().join(format!("wharmony-rich-{}.sqlite",rand::random::<u64>()));
        let store=ChatStore::open(path.to_string_lossy().to_string()).await.unwrap();
        let c=RichContent{kind:"contact".into(),name:"Contact".into(),phone:"12345678901".into(),..Default::default()};
        let a=store.queue_content("a@lid".into(),c.clone(),Vec::new(),"operation-rich-one".into(),"A".into()).await.unwrap();
        let b=store.queue_content("a@lid".into(),c.clone(),Vec::new(),"operation-rich-one".into(),"B".into()).await.unwrap();assert_eq!(a.row_id,b.row_id);
        assert!(store.queue_content("b@lid".into(),c,Vec::new(),"operation-rich-one".into(),"C".into()).await.is_err());
        assert!(store.rich_payload("b@lid".into(),a.row_id).await.is_err());
        let proto=store.rich_payload("a@lid".into(),a.row_id).await.unwrap().proto;assert!(!proto.is_empty());drop(store);
        let store=ChatStore::open(path.to_string_lossy().to_string()).await.unwrap();assert_eq!(store.rich_payload("a@lid".into(),a.row_id).await.unwrap().proto,proto);drop(store);
        let _=std::fs::remove_file(path);
    });}
    #[test] fn bounded_writer_rejects_untrusted_overflow_and_truncates(){
        let mut writer=BoundedMedia(Cursor::new(vec![1,2,3]));writer.seek(SeekFrom::Start(MAX_MEDIA as u64)).unwrap();assert!(writer.write(&[1]).is_err());writer.truncate(0).unwrap();assert!(writer.0.get_ref().is_empty());
    }
}
