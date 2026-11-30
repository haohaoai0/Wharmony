//! Account-scoped Updates, Channels and Communities. No simulated remote rows.
use crate::{Engine, chat, chat_store::{ChatStore, bump, ensure_chat, revision}};
use diesel::{prelude::*, connection::SimpleConnection, sql_types::{Text, BigInt, Integer, Binary}};
use serde::{Deserialize, Serialize};
use sha2::{Digest,Sha256};
use whatsapp_rust::buffa::{Message as ProtoMessage,MessageField};
use crate::chat_content::{RichContent,home_media_content,upload_message,home_media_download,create_message};
use std::{collections::HashSet, sync::Arc};
use whatsapp_rust::{Client, Jid, MessageId, StatusSendOptions, StatusPrivacySetting};
use whatsapp_rust::buffa::EnumValue;
use whatsapp_rust::{CommunityError, CreateCommunityOptions, GroupDescription, NewsletterMetadata, NewsletterRole};
use whatsapp_rust::{GroupMetadata,PreviousDescription};
use whatsapp_rust::GroupError;
use whatsapp_rust::request::IqError;
use whatsapp_rust::wacore::iq::spec::IqSpec;
use whatsapp_rust::wacore::iq::groups::{GroupCreateIq,GroupCreateOptions,GroupMetadataResponse,GroupParticipantOptions,GroupSubject};
use whatsapp_rust::wacore::request::InfoQuery;
use whatsapp_rust::wacore_binary::{NodeContent,NodeRef};
use whatsapp_rust::wacore::types::presence::ReceiptType;
use whatsapp_rust::wacore::types::call::ElsewhereOutcome;
use whatsapp_rust::wacore::iq::mex_operations::{fetch_newsletter_directory_search_results,fetch_recommended_newsletters};
use whatsapp_rust::wacore_binary::JidExt;
use whatsapp_rust::types::events::{Event, InboundMessage};
use whatsapp_rust::waproto::whatsapp as wa;

const DAY: i64 = 86_400_000;
#[derive(Clone, Default, Serialize, Deserialize)]
#[serde(rename_all="camelCase",default)]
pub struct HomeItem {
    pub id:String, pub parent:String, pub kind:String, pub title:String, pub body:String,
    pub content:String, pub message_id:String, pub timestamp:i64, pub expires_at:i64,
    pub from_me:bool, pub seen:bool, pub state:String, pub role:String,
    pub count:Option<u64>, pub duration:Option<i64>, pub photo_url:String,
    pub operation:String, pub color:u32,
    pub reactions:String,
    pub poll_votes:String, pub poll_selection:String, pub poll_selection_known:bool,
}
#[derive(Serialize)]
#[serde(rename_all="camelCase")]
struct HomeReaction {code:String,count:u64}
#[derive(Serialize)]
#[serde(rename_all="camelCase")]
struct HomeFeed {items:Vec<HomeItem>,next_cursor:String,revision:String,cached:bool,error_code:String}
#[derive(Clone, Default, Serialize, Deserialize)]
#[serde(rename_all="camelCase")]
struct ActionResult {state:String,resource_id:String,error_code:String}
#[derive(Default, Deserialize)]
#[serde(rename_all="camelCase",default)]
struct Options {parent:String,description:String,recipients:Vec<String>,message_id:String,server_id:String,color:u32,audience_token:String,poll_options:Vec<String>,poll_multiple:bool}
#[derive(QueryableByName)]
struct Cached {#[diesel(sql_type=Text)] payload:String,#[diesel(sql_type=Integer)] seen:i32}
#[derive(QueryableByName)]
struct Operation {#[diesel(sql_type=Text)] signature:String,#[diesel(sql_type=Text)] result:String}
#[derive(QueryableByName)]
struct SavedProto {#[diesel(sql_type=Binary)] proto:Vec<u8>}
#[derive(QueryableByName)]
struct StatusRecipients {#[diesel(sql_type=Text)] recipients:String,#[diesel(sql_type=Text)] mode:String}
fn json<T:Serialize>(value:&T)->Result<String,String>{serde_json::to_string(value).map_err(|_|"HOME_SERIALIZATION_FAILED".into())}

pub(crate) fn initialize(db:&mut SqliteConnection)->QueryResult<()> {
    db.batch_execute("CREATE TABLE IF NOT EXISTS home_items(scope TEXT NOT NULL,id TEXT NOT NULL,parent TEXT NOT NULL DEFAULT '',payload TEXT NOT NULL,timestamp INTEGER NOT NULL,expires INTEGER NOT NULL DEFAULT 0,seen INTEGER NOT NULL DEFAULT 0,proto BLOB NOT NULL DEFAULT X'',PRIMARY KEY(scope,parent,id));
      CREATE INDEX IF NOT EXISTS home_parent_time ON home_items(scope,parent,timestamp DESC);
      CREATE TABLE IF NOT EXISTS home_operations(operation TEXT PRIMARY KEY,signature TEXT NOT NULL,result TEXT NOT NULL,created INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS home_status_revoked(id TEXT PRIMARY KEY,expires INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS home_status_deletes(stanza TEXT PRIMARY KEY,target TEXT NOT NULL,expires INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS home_status_views(id TEXT NOT NULL,viewer TEXT NOT NULL,timestamp INTEGER NOT NULL,PRIMARY KEY(id,viewer));
      CREATE TABLE IF NOT EXISTS home_status_recipients(id TEXT PRIMARY KEY,recipients TEXT NOT NULL,mode TEXT NOT NULL,expires INTEGER NOT NULL);")?;
    let schema=diesel::sql_query("SELECT sql AS payload,0 AS seen FROM sqlite_master WHERE type='table' AND name='home_items'").get_result::<Cached>(db)?;
    if schema.payload.contains("PRIMARY KEY(scope,id)") {
        db.batch_execute("ALTER TABLE home_items RENAME TO home_items_legacy_v7;
          CREATE TABLE home_items(scope TEXT NOT NULL,id TEXT NOT NULL,parent TEXT NOT NULL DEFAULT '',payload TEXT NOT NULL,timestamp INTEGER NOT NULL,expires INTEGER NOT NULL DEFAULT 0,seen INTEGER NOT NULL DEFAULT 0,proto BLOB NOT NULL DEFAULT X'',PRIMARY KEY(scope,parent,id));
          INSERT INTO home_items SELECT * FROM home_items_legacy_v7;
          DROP TABLE home_items_legacy_v7;
          CREATE INDEX home_parent_time ON home_items(scope,parent,timestamp DESC);")?;
    }
    purge(db)
}
fn purge(db:&mut SqliteConnection)->QueryResult<()> {
    let now=chat::now();
    diesel::sql_query("DELETE FROM home_items WHERE expires>0 AND expires<=?").bind::<BigInt,_>(now).execute(db)?;
    diesel::sql_query("DELETE FROM home_status_revoked WHERE expires<=?").bind::<BigInt,_>(now).execute(db)?;
    diesel::sql_query("DELETE FROM home_status_recipients WHERE expires<=?").bind::<BigInt,_>(now).execute(db)?;
    diesel::sql_query("DELETE FROM home_operations WHERE created<? AND signature LIKE '[\"status_%'").bind::<BigInt,_>(now-DAY).execute(db)?;
    diesel::sql_query("DELETE FROM home_status_deletes WHERE expires<=?").bind::<BigInt,_>(now).execute(db)?;
    diesel::sql_query("DELETE FROM home_status_views WHERE id NOT IN (SELECT id FROM home_items WHERE scope='status')").execute(db)?;
    Ok(())
}
fn write(db:&mut SqliteConnection,scope:&str,item:&HomeItem,proto:&[u8])->QueryResult<()> {
    let payload=serde_json::to_string(item).map_err(|_|diesel::result::Error::RollbackTransaction)?;
    if scope=="status" {
        let revoked=diesel::sql_query("SELECT id AS payload,1 AS seen FROM home_status_revoked WHERE id=?").bind::<Text,_>(&item.id).load::<Cached>(db)?;
        if !revoked.is_empty(){return Ok(());}
    }
    if scope=="calls" {diesel::sql_query("DELETE FROM home_items WHERE scope='calls' AND id=? AND parent<>?").bind::<Text,_>(&item.id).bind::<Text,_>(&item.parent).execute(db)?;}
    diesel::sql_query("INSERT INTO home_items(scope,id,parent,payload,timestamp,expires,seen,proto) VALUES(?,?,?,?,?,?,?,?) ON CONFLICT(scope,parent,id) DO UPDATE SET payload=excluded.payload,timestamp=excluded.timestamp,expires=excluded.expires,proto=excluded.proto")
        .bind::<Text,_>(scope).bind::<Text,_>(&item.id).bind::<Text,_>(&item.parent).bind::<Text,_>(payload)
        .bind::<BigInt,_>(item.timestamp).bind::<BigInt,_>(item.expires_at).bind::<Integer,_>(i32::from(item.seen)).bind::<Binary,_>(proto).execute(db)?;
    Ok(())
}
impl ChatStore {
    async fn home_proto(self:&Arc<Self>,scope:String,id:String,parent:String)->Result<Vec<u8>,String> {
        self.call(move|db|{purge(db)?;let row=diesel::sql_query("SELECT proto FROM home_items WHERE scope=? AND id=? AND (?='' OR parent=?)").bind::<Text,_>(scope).bind::<Text,_>(id).bind::<Text,_>(&parent).bind::<Text,_>(&parent).get_result::<SavedProto>(db)?;Ok(row.proto)}).await
    }
    async fn home_replace(self:&Arc<Self>,scope:String,parent:String,items:Vec<(HomeItem,Vec<u8>)>,replace:bool)->Result<(),String> {
        self.call(move|db|db.transaction(|db|{
            purge(db)?;
            if replace {diesel::sql_query("DELETE FROM home_items WHERE scope=? AND parent=?").bind::<Text,_>(&scope).bind::<Text,_>(&parent).execute(db)?;}
            for (item,proto) in items {write(db,&scope,&item,&proto)?;} bump(db)?;Ok(())
        })).await
    }
    async fn home_read(self:&Arc<Self>,scope:String,parent:String,before:i64)->Result<(Vec<HomeItem>,String),String> {
        self.home_read_page(scope,parent,before,String::new()).await
    }
    async fn home_read_page(self:&Arc<Self>,scope:String,parent:String,before:i64,after:String)->Result<(Vec<HomeItem>,String),String> {
        self.call(move|db|db.transaction(|db|{
            purge(db)?;
            let rows=diesel::sql_query("SELECT payload,seen FROM home_items WHERE scope=? AND (?='' OR parent=?) AND (timestamp<? OR (?<>'' AND timestamp=? AND id>?)) ORDER BY timestamp DESC,id LIMIT 100")
                .bind::<Text,_>(scope).bind::<Text,_>(&parent).bind::<Text,_>(&parent).bind::<BigInt,_>(before).bind::<Text,_>(&after).bind::<BigInt,_>(before).bind::<Text,_>(&after).load::<Cached>(db)?;
            let items=rows.into_iter().map(|row|{
                let mut item=serde_json::from_str::<HomeItem>(&row.payload).map_err(|_|diesel::result::Error::RollbackTransaction)?;
                item.seen=row.seen!=0;Ok(item)
            }).collect::<QueryResult<Vec<_>>>()?;Ok((items,revision(db)?))
        })).await
    }
    async fn home_claim(self:&Arc<Self>,operation:String,signature:String)->Result<Option<ActionResult>,String> {
        self.call(move|db|db.transaction(|db|{
            if let Some(prior)=diesel::sql_query("SELECT signature,result FROM home_operations WHERE operation=?").bind::<Text,_>(&operation).get_result::<Operation>(db).optional()? {
                if prior.signature!=signature {return Err(diesel::result::Error::RollbackTransaction);}
                return serde_json::from_str(&prior.result).map(Some).map_err(|_|diesel::result::Error::RollbackTransaction);
            }
            let pending=serde_json::to_string(&ActionResult{state:"unknown".into(),error_code:"HOME_OPERATION_UNCONFIRMED".into(),..Default::default()}).map_err(|_|diesel::result::Error::RollbackTransaction)?;
            diesel::sql_query("INSERT INTO home_operations(operation,signature,result,created) VALUES(?,?,?,?)").bind::<Text,_>(operation).bind::<Text,_>(signature).bind::<Text,_>(pending).bind::<BigInt,_>(chat::now()).execute(db)?;Ok(None)
        })).await.map_err(|_|"HOME_OPERATION_CONFLICT".into())
    }
    async fn home_finish(self:&Arc<Self>,operation:String,result:&ActionResult,group_title:Option<String>)->Result<(),String> {
        let value=json(result)?;
        let id=result.resource_id.clone();
        self.call(move |db| db.transaction(|db| {
            if let Some(title) = group_title {
                ensure_chat(db, &id, &title, chat::now())?;
            }
            diesel::sql_query("UPDATE home_operations SET result=? WHERE operation=?")
                .bind::<Text,_>(value).bind::<Text,_>(operation).execute(db)?;
            bump(db)?;
            Ok(())
        })).await
    }
}
fn channel_item(row:NewsletterMetadata)->HomeItem {
    let role=match row.role {Some(NewsletterRole::Owner)=>"owner",Some(NewsletterRole::Admin)=>"admin",Some(NewsletterRole::Subscriber)=>"subscriber",Some(NewsletterRole::Guest)=>"guest",_=>"unknown"};
    // list_subscribed may omit the server count and deserialize it as zero; metadata lookup provides the real count.
    let count=if row.subscriber_count==0{None}else{Some(row.subscriber_count)};
    HomeItem{id:row.jid.to_string(),kind:"channel".into(),title:row.name,body:row.description.unwrap_or_default(),role:role.into(),count,
        photo_url:row.picture_url.or(row.preview_url).unwrap_or_default(),state:if row.muted==Some(true){"muted"}else{"active"}.into(),timestamp:chat::now(),..Default::default()}
}
fn group_role(client:&Client,metadata:&GroupMetadata)->&'static str {
    let own=vec![client.pn(),client.lid()].into_iter().flatten().map(|jid|jid.to_non_ad()).collect::<Vec<_>>();
    let participant=metadata.participants.iter().find(|row|own.iter().any(|id|row.jid.to_non_ad()==*id||row.phone_number.as_ref().is_some_and(|value|value.to_non_ad()==*id)||row.lid.as_ref().is_some_and(|value|value.to_non_ad()==*id)));
    match participant {Some(row) if row.is_super_admin()=>"owner",Some(row) if row.is_admin()=>"admin",Some(_)=>"member",None=>"unknown"}
}
async fn group_admin(client:&Client,id:&Jid)->Result<GroupMetadata,String> {
    let metadata=client.groups().fetch_metadata(id).await.map_err(|_|"COMMUNITY_METADATA_FAILED")?;
    if !["owner","admin"].contains(&group_role(client,&metadata)){return Err("COMMUNITY_ADMIN_REQUIRED".into());}
    Ok(metadata)
}
fn jid(value:&str,suffix:&str)->Result<Jid,String> {
    let parsed=value.parse::<Jid>().map_err(|_|"INVALID_HOME_ADDRESS")?.to_non_ad();
    if !parsed.to_string().ends_with(suffix){return Err("INVALID_HOME_ADDRESS".into());}Ok(parsed)
}
fn people(values:&[String])->Result<Vec<Jid>,String> {
    if values.is_empty()||values.len()>1000{return Err("STATUS_RECIPIENTS_REQUIRED".into());}
    let mut rows=Vec::new();for value in values {
        let row=value.parse::<Jid>().map_err(|_|"INVALID_STATUS_RECIPIENT")?.to_non_ad();
        if !row.is_pn()&&!row.is_lid(){return Err("INVALID_STATUS_RECIPIENT".into());}if !rows.contains(&row){rows.push(row);}
    }Ok(rows)
}
fn audience_mode(privacy:&wa::sync_action_value::StatusPrivacyAction,recipients:&[Jid])->Result<StatusPrivacySetting,String> {
    use wa::sync_action_value::status_privacy_action::StatusDistributionMode as Mode;
    if !privacy.custom_lists.is_empty()||privacy.modes.len()>1{return Err("STATUS_CUSTOM_AUDIENCE_REQUIRES_SELECTION".into());}
    if privacy.modes.iter().any(|mode|Some(mode)!=privacy.mode.as_ref()){return Err("STATUS_AUDIENCE_FORMAT_UNSUPPORTED".into());}
    let matched=|row:&Jid|privacy.user_jid.iter().any(|v|v.parse::<Jid>().is_ok_and(|id|id.to_non_ad()==*row));
    match privacy.mode.as_ref() {
        Some(EnumValue::Known(Mode::CONTACTS))=>Ok(StatusPrivacySetting::Contacts),
        Some(EnumValue::Known(Mode::DENY_LIST))=>{if recipients.iter().any(matched){return Err("STATUS_RECIPIENT_EXCLUDED".into());}Ok(StatusPrivacySetting::DenyList)},
        Some(EnumValue::Known(Mode::ALLOW_LIST))=>{if recipients.iter().any(|row|!matched(row)){return Err("STATUS_RECIPIENT_EXCLUDED".into());}Ok(StatusPrivacySetting::AllowList)},
        _=>return Err("STATUS_AUDIENCE_UNKNOWN".into()),
    }
}
async fn audience(client:&Client,selected:&[String],token:&str)->Result<(Vec<Jid>,StatusPrivacySetting),String> {
    let recipients=people(selected)?;let prior=client.status().audience().ok_or("STATUS_AUDIENCE_UNKNOWN")?;
    if crate::settings::audience_token(&prior)?!=token{return Err("STATUS_AUDIENCE_CHANGED".into());}
    let canonical=async|value:&Jid|->Result<Jid,String>{
        let mapped=client.get_lid_pn_entry(value).await.map_err(|_|"STATUS_IDENTITY_LOOKUP_FAILED")?;
        Ok(mapped.map(|row|Jid::pn(row.phone_number.to_string())).unwrap_or_else(||value.clone()))
    };
    let mut normalized=Vec::new();for row in &recipients {normalized.push(canonical(row).await?);}
    let mut privacy=(*prior).clone();let mut users=Vec::new();
    for value in &privacy.user_jid {let row=value.parse::<Jid>().map_err(|_|"STATUS_AUDIENCE_FORMAT_UNSUPPORTED")?.to_non_ad();users.push(canonical(&row).await?.to_string());}
    privacy.user_jid=users;let setting=audience_mode(&privacy,&normalized)?;
    Ok((recipients,setting))
}
impl Engine {
    pub async fn search_channels(&self,query:String,cursor:String)->Result<String,String> {
        self.ensure_chat_access().await?;
        if query.chars().count()>192||cursor.len()>2048||(query.trim().is_empty()&&!cursor.is_empty()){return Err("INVALID_CHANNEL_SEARCH".into());}
        let(client,generation)=self.settings_client()?;
        let response=if query.trim().is_empty(){
            let request=whatsapp_rust::mex_operation!(fetch_recommended_newsletters).request(fetch_recommended_newsletters::Variables{fetch_status_metadata:Some(false),input:Some(fetch_recommended_newsletters::Input{country_codes:None,limit:Some(20)})});
            tokio::time::timeout(std::time::Duration::from_secs(25),client.mex().execute(request)).await.map_err(|_|"HOME_REQUEST_TIMEOUT")?.map_err(|_|"CHANNEL_DIRECTORY_FAILED")?
        }else{
            let request=whatsapp_rust::mex_operation!(fetch_newsletter_directory_search_results).request(fetch_newsletter_directory_search_results::Variables{fetch_status_metadata:Some(false),input:Some(fetch_newsletter_directory_search_results::Input{categories:None,limit:Some(20),search_text:Some(query.trim().into()),start_cursor:if cursor.is_empty(){None}else{Some(cursor)}})});
            tokio::time::timeout(std::time::Duration::from_secs(25),client.mex().execute(request)).await.map_err(|_|"HOME_REQUEST_TIMEOUT")?.map_err(|_|"CHANNEL_DIRECTORY_FAILED")?
        };
        self.settings_current(&client,generation)?;
        let key=if query.trim().is_empty(){"xwa2_newsletters_recommended"}else{"xwa2_newsletters_directory_search"};
        let mut result=parse_directory(response.data.ok_or("CHANNEL_DIRECTORY_RESPONSE_INVALID")?,key)?;
        if query.trim().is_empty(){result.next_cursor.clear();}
        if response.errors.is_some_and(|rows|!rows.is_empty()){result.error_code="CHANNEL_DIRECTORY_PARTIAL".into();}
        json(&result)
    }
    pub async fn home_feed(&self,section:String,address:String,cursor:String,refresh:bool)->Result<String,String> {
        self.ensure_chat_access().await?;
        if !["updates","communities","subgroups","channels","channel_messages","calls","community_info","groups_linkable","status_viewers","channel_info"].contains(&section.as_str()){return Err("INVALID_HOME_SECTION".into());}
        if address.len()>512||cursor.len()>768{return Err("INVALID_HOME_QUERY".into());}
        let mut error_code=String::new();let mut next_cursor=String::new();let mut cached=true;
        if refresh&&(cursor.is_empty()||section=="channel_messages")&&section!="updates"&&section!="calls"&&section!="status_viewers" {match self.home_refresh(&section,&address,&cursor).await {Ok(cursor)=>{cached=false;next_cursor=cursor;},Err(error)=>error_code=error}}
        let scope=if section=="updates"{"status"}else{&section};
        let (before,after)=if cursor.is_empty(){(i64::MAX,String::new())}else if section=="channel_messages"{(cursor.parse::<i64>().map_err(|_|"INVALID_CURSOR")?,String::new())}else{
            let(time,id)=cursor.split_once('|').ok_or("INVALID_CURSOR")?;(time.parse::<i64>().map_err(|_|"INVALID_CURSOR")?,id.to_owned())
        };
        let (items,revision)=self.chat.store.home_read_page(scope.into(),address,before,after).await?;
        if section!="channel_messages"&&items.len()==100 {if let Some(row)=items.last(){next_cursor=format!("{}|{}",row.timestamp,row.id);}}
        json(&HomeFeed{items,next_cursor,revision,cached,error_code})
    }
    async fn home_refresh(&self,section:&str,address:&str,cursor:&str)->Result<String,String> {
        let (client,generation)=self.settings_client()?;
        let read=async {
            let mut next=String::new();let rows:Vec<(HomeItem,Vec<u8>)>=match section {
                "community_info"=>{
                    let metadata=client.groups().fetch_metadata(&jid(address,"@g.us")?).await.map_err(|_|"COMMUNITY_METADATA_FAILED")?;
                    if !metadata.is_parent_group{return Err("INVALID_COMMUNITY_ADDRESS".into());}
                    vec![(HomeItem{id:address.into(),parent:address.into(),title:metadata.subject.clone().unwrap_or_else(||address.into()),body:metadata.description.clone().unwrap_or_default(),kind:"community".into(),role:group_role(&client,&metadata).into(),count:metadata.participant_count.map(u64::from),timestamp:chat::now(),..Default::default()},Vec::new())]
                },
                "channel_info"=>{let mut item=channel_item(client.newsletter().get_metadata(&jid(address,"@newsletter")?).await.map_err(|_|"CHANNEL_LOOKUP_FAILED")?);item.parent=address.into();vec![(item,Vec::new())]},
                "groups_linkable"=>client.groups().list_participating().await.map_err(|_|"COMMUNITY_MEMBERSHIP_READ_FAILED")?.into_iter().filter(|row|!row.is_parent_group()&&row.parent_group_jid().is_none()).map(|row|(HomeItem{id:row.id.to_string(),title:row.subject.unwrap_or_else(||row.id.to_string()),kind:"group".into(),timestamp:chat::now(),..Default::default()},Vec::new())).collect(),
                "channels"=>client.newsletter().list_subscribed().await.map_err(|_|"CHANNEL_LIST_FAILED")?.into_iter().map(|row|(channel_item(row),Vec::new())).collect(),
                "communities"=>client.community().list_participating().await.map_err(|_|"COMMUNITY_LIST_FAILED")?.into_iter().map(|row|(HomeItem{id:row.id.to_string(),title:row.subject.unwrap_or_else(||row.id.to_string()),kind:"community".into(),count:row.participant_count.map(u64::from),timestamp:chat::now(),..Default::default()},Vec::new())).collect(),
                "subgroups"=>{
                    let subgroups=client.community().get_subgroups(&jid(address,"@g.us")?).await.map_err(|_|"COMMUNITY_GROUPS_FAILED")?;
                    let joined=client.groups().list_participating().await.map_err(|_|"COMMUNITY_MEMBERSHIP_READ_FAILED")?.into_iter().map(|row|row.id.to_string()).collect::<std::collections::HashSet<_>>();
                    subgroups.into_iter().map(|row|{let id=row.id.to_string();
                        (HomeItem{state:if joined.contains(&id){"joined"}else{"not_joined"}.into(),id,parent:address.into(),title:row.subject,kind:"subgroup".into(),count:row.participant_count.map(u64::from),role:if row.is_default_sub_group{"announcement"}else{"group"}.into(),timestamp:chat::now(),..Default::default()},Vec::new())
                    }).collect()
                },
                "channel_messages"=>{
                    // Polling the visible channel renews the server's finite lease.
                    let _=client.newsletter().subscribe_live_updates(jid(address,"@newsletter")?).await;
                    let before=if cursor.is_empty(){None}else{Some(cursor.parse::<u64>().map_err(|_|"INVALID_CURSOR")?)};
                    let messages=client.newsletter().get_messages(jid(address,"@newsletter")?,40,before).await.map_err(|_|"CHANNEL_HISTORY_FAILED")?;
                    let addon_rows=client.newsletter().get_my_addons(&jid(address,"@newsletter")?,1000).await.ok();
                    if messages.len()==40{next=messages.iter().map(|row|row.server_id).min().unwrap_or(0).to_string();}
                    messages.into_iter().map(|row|{
                        let (body,kind,content,proto)=row.message.as_ref().and_then(|m|chat::content(m,false)).unwrap_or_default();
                        let decoded=serde_json::from_str::<RichContent>(&content).unwrap_or_default();
                        let mut poll_votes=vec![0_u64;decoded.options.len()];
                        for vote in &row.votes { for (index,option) in decoded.options.iter().enumerate() {
                            if whatsapp_rust::wacore::poll::compute_option_hash(option)==vote.option_hash {poll_votes[index]=vote.count;}
                        }}
                        let mut poll_selection=Vec::<usize>::new();
                        if let Some(addons)=&addon_rows { if let Some(addon)=addons.iter().find(|item|item.server_id==row.server_id) {
                            if let Some(vote)=&addon.poll_vote { for (index,option) in decoded.options.iter().enumerate() {
                                if vote.option_hashes.contains(&whatsapp_rust::wacore::poll::compute_option_hash(option)) {poll_selection.push(index);}
                            }}
                        }}
                        let poll_selection_known=addon_rows.as_ref().map(|addons|addons.is_empty()||addons.iter().any(|item|item.server_id==row.server_id)||addons.iter().map(|item|item.server_id).min().is_some_and(|oldest|row.server_id>=oldest)).unwrap_or(false);
                        (HomeItem{id:row.server_id.to_string(),parent:address.into(),message_id:row.message_id.map(|id|id.to_string()).unwrap_or_default(),kind,body,content,from_me:row.is_sender,
                            timestamp:row.server_id.min(i64::MAX as u64) as i64,state:if row.message.is_none(){"revoked"}else{"published"}.into(),count:row.views_count,
                            reactions:json(&row.reactions.iter().map(|reaction|HomeReaction{code:reaction.code.clone(),count:reaction.count}).collect::<Vec<_>>()).unwrap_or_default(),
                            poll_votes:json(&poll_votes).unwrap_or_default(),poll_selection:json(&poll_selection).unwrap_or_default(),poll_selection_known,
                            duration:Some(row.timestamp.min(i64::MAX as u64/1000) as i64*1000),..Default::default()},proto)
                    }).collect()
                },_=>return Err("INVALID_HOME_SECTION".into()),
            };
            self.settings_current(&client,generation)?;self.chat.store.home_replace(section.into(),address.into(),rows,cursor.is_empty()).await?;Ok(next)
        };
        tokio::time::timeout(std::time::Duration::from_secs(25),read).await.map_err(|_|"HOME_REQUEST_TIMEOUT".to_string())?
    }
    pub async fn find_channel(&self,value:String)->Result<String,String> {
        let trimmed=value.trim();
        let link=trimmed.split(|character|character=='?'||character=='#').next().unwrap_or(trimmed).trim_end_matches('/');
        let code=link.strip_prefix("https://whatsapp.com/channel/").or_else(||link.strip_prefix("https://www.whatsapp.com/channel/")).unwrap_or(link);
        if code.is_empty()||code.len()>128||!code.bytes().all(|b|b.is_ascii_alphanumeric()||b==b'_'||b==b'-'){return Err("INVALID_CHANNEL_INVITE".into());}
        let (client,generation)=self.settings_client()?;
        let channel=tokio::time::timeout(std::time::Duration::from_secs(25),client.newsletter().get_metadata_by_invite(code)).await.map_err(|_|"HOME_REQUEST_TIMEOUT")?.map_err(|_|"CHANNEL_LOOKUP_FAILED")?;
        self.settings_current(&client,generation)?;json(&channel_item(channel))
    }
    pub async fn home_action(&self,action:String,target:String,body:String,options:String,operation:String)->Result<String,String> {
        self.home_action_media(action,target,body,options,operation,None).await
    }
    pub async fn send_home_media(&self,action:String,target:String,body:String,options:String,content:String,data:Vec<u8>,operation:String)->Result<String,String> {
        if action=="status_post"&&body.chars().count()>700{return Err("INVALID_STATUS_TEXT".into());}
        if action=="channel_post"&&body.chars().count()>4096{return Err("INVALID_CHANNEL_POST".into());}
        if action!="status_post"&&action!="channel_post"{return Err("UNSUPPORTED_HOME_MEDIA_ACTION".into());}
        let mut media=home_media_content(&content,&data)?;media.caption=body.clone();
        self.home_action_media(action,target,body,options,operation,Some((media,data))).await
    }
    pub async fn home_media(&self,scope:String,id:String,parent:String)->Result<Vec<u8>,String> {
        self.ensure_chat_access().await?;
        if !["status","channel_messages"].contains(&scope.as_str())||id.len()>512||parent.len()>256{return Err("INVALID_HOME_MEDIA".into());}
        let saved=self.chat.store.home_proto(scope.clone(),id.clone(),parent.clone()).await?;
        let message=wa::Message::decode(&mut saved.as_slice()).map_err(|_|"MESSAGE_PAYLOAD_INVALID")?;
        let(client,generation)=self.settings_client()?;
        let data=home_media_download(&client,&message).await?;
        self.settings_current(&client,generation)?;
        // Revocation, account change and expiry during download must withhold bytes.
        if self.chat.store.home_proto(scope,id,parent).await?!=saved{return Err("HOME_MEDIA_CHANGED".into());}
        Ok(data)
    }
    pub async fn home_entry(&self,scope:String,id:String,parent:String)->Result<String,String> {
        self.ensure_chat_access().await?;
        if !["status","channel_messages"].contains(&scope.as_str())||id.len()>512||parent.len()>256{return Err("INVALID_HOME_QUERY".into());}
        self.chat.store.call(move|db|{purge(db)?;let row=diesel::sql_query("SELECT payload,seen FROM home_items WHERE scope=? AND id=? AND parent=?").bind::<Text,_>(scope).bind::<Text,_>(id).bind::<Text,_>(parent).get_result::<Cached>(db).optional()?;
            let item=if let Some(row)=row{let mut item=serde_json::from_str::<HomeItem>(&row.payload).map_err(|_|diesel::result::Error::RollbackTransaction)?;item.seen=row.seen!=0;Some(item)}else{None};
            serde_json::to_string(&item).map_err(|_|diesel::result::Error::RollbackTransaction)
        }).await
    }
    async fn home_action_media(&self,action:String,target:String,body:String,options:String,operation:String,media:Option<(RichContent,Vec<u8>)>)->Result<String,String> {
        self.ensure_chat_access().await?;
        if operation.len()<12||operation.len()>96||!operation.bytes().all(|b|b.is_ascii_alphanumeric()||b==b'-'||b==b'_'){return Err("INVALID_OPERATION_ID".into());}
        if target.len()>256||body.len()>16384||options.len()>65536{return Err("INVALID_HOME_ACTION".into());}
        let parsed=serde_json::from_str::<Options>(&options).map_err(|_|"INVALID_HOME_OPTIONS")?;
        if !["group_create","community_create","community_create_group","community_join","community_leave","community_deactivate","community_description","community_link_group","community_unlink_group","channel_create","channel_follow","channel_unfollow","channel_mute","channel_post","channel_poll_post","channel_react","channel_poll_vote","channel_update","channel_delete","status_post","status_delete"].contains(&action.as_str()){return Err("UNSUPPORTED_HOME_ACTION".into());}
        let guard=self.settings_guard()?;let (client,generation)=self.settings_client()?;
        let fingerprint=media.as_ref().map(|(content,data)|(content,Sha256::digest(data).to_vec()));
        let signature=json(&(action.as_str(),target.as_str(),body.as_str(),options.as_str(),fingerprint))?;let store=self.chat.store.clone();
        if let Some(prior)=store.home_claim(operation.clone(),signature).await?{return json(&prior);}
        let shared=self.state.clone();
        self.settings_task(guard,async move{
            let result=execute(&store,&client,&action,&target,&body,parsed,&operation,media).await;
            let outcome=match result {Ok(result)=>result,Err(error)=>ActionResult{state:if local_rejection(&error){"rejected"}else{"unknown"}.into(),error_code:error,..Default::default()}};
            let group_title = (action == "group_create" && !outcome.resource_id.is_empty()).then(|| body.trim().to_owned());
            store.home_finish(operation,&outcome,group_title).await?;crate::settings::settings_current_state(&shared,&client,generation)?;json(&outcome)
        }).await
    }
    pub async fn mark_status_seen(&self,id:String)->Result<(),String> {
        self.ensure_chat_access().await?;
        let key=id.clone();
        let item=self.chat.store.call(move|db|{purge(db)?;let row=diesel::sql_query("SELECT payload,seen FROM home_items WHERE scope='status' AND id=?").bind::<Text,_>(&key).get_result::<Cached>(db)?;
            let item=serde_json::from_str::<HomeItem>(&row.payload).map_err(|_|diesel::result::Error::RollbackTransaction)?;
            diesel::sql_query("UPDATE home_items SET seen=1 WHERE scope='status' AND id=?").bind::<Text,_>(key).execute(db)?;bump(db)?;Ok(item)
        }).await?;
        if !item.from_me {let(client,generation)=self.settings_client()?;let sender=item.parent.parse::<Jid>().map_err(|_|"INVALID_STATUS_ID")?;
            tokio::time::timeout(std::time::Duration::from_secs(20),client.mark_as_read(&Jid::status_broadcast(),Some(&sender),&[item.message_id.as_str()])).await.map_err(|_|"STATUS_RECEIPT_TIMEOUT")?.map_err(|_|"STATUS_RECEIPT_FAILED")?;
            self.settings_current(&client,generation)?;
        }Ok(())
    }

}
fn parse_directory(data:serde_json::Value,key:&str)->Result<HomeFeed,String> {
    let page=data.get(key).filter(|row|row.is_object()).ok_or("CHANNEL_DIRECTORY_RESPONSE_INVALID")?;
    let results=page.get("result").and_then(|row|row.as_array()).ok_or("CHANNEL_DIRECTORY_RESPONSE_INVALID")?;
    let mut items=Vec::new();
    for row in results {
        let id=row.get("id").and_then(|row|row.as_str()).ok_or("CHANNEL_DIRECTORY_RESPONSE_INVALID")?;
        let id=jid(id,"@newsletter")?.to_string();
        let metadata=row.get("thread_metadata").ok_or("CHANNEL_DIRECTORY_RESPONSE_INVALID")?;
        let title=metadata.get("name").and_then(|row|row.get("text")).and_then(|row|row.as_str()).unwrap_or(&id).to_owned();
        let body=metadata.get("description").and_then(|row|row.get("text")).and_then(|row|row.as_str()).unwrap_or_default().to_owned();
        let count=metadata.get("subscribers_count").and_then(|row|row.as_u64().or_else(||row.as_str().and_then(|value|value.parse().ok())));
        items.push(HomeItem{id,title,body,count,kind:"channel".into(),role:"unknown".into(),timestamp:chat::now(),..Default::default()});
    }
    let page_info=page.get("page_info");
    let has_next=page_info.and_then(|row|row.get("hasNextPage")).is_some_and(|row|row.as_bool()==Some(true)||row.as_str().is_some_and(|value|value=="true"||value=="1"));
    let next_cursor=if has_next {page_info.and_then(|row|row.get("endCursor")).and_then(|row|row.as_str()).unwrap_or_default().to_owned()}else{String::new()};
    Ok(HomeFeed{items,next_cursor,revision:String::new(),cached:false,error_code:String::new()})
}
fn local_rejection(error:&str)->bool {
    let rejected=error.rsplit_once("_SERVER_REJECTED_").is_some_and(|(_,code)|code.parse::<u16>().is_ok_and(|code|(400..500).contains(&code)));
    rejected||error.starts_with("INVALID_")||error.ends_with("ADMIN_REQUIRED")||["STATUS_RECIPIENTS_REQUIRED","STATUS_RECIPIENT_EXCLUDED","STATUS_AUDIENCE_UNKNOWN","STATUS_AUDIENCE_CHANGED","STATUS_CUSTOM_AUDIENCE_REQUIRES_SELECTION","STATUS_AUDIENCE_FORMAT_UNSUPPORTED","CHANNEL_ADMIN_REQUIRED","STATUS_DELETE_RECIPIENTS_MISSING"].contains(&error)
}

// Match typed failures only. Error Display/Debug and rejection stanza contents
// may contain addresses or private payloads and must never cross this boundary.
fn community_iq_failure(operation:&str,error:&IqError)->String {
    match error {
        IqError::ServerError{code,..}=>format!("{operation}_SERVER_REJECTED_{code}"),
        IqError::Timeout=>format!("{operation}_UNCONFIRMED_TIMEOUT"),
        IqError::ParseError(_)|IqError::UnexpectedResponseType{..}=>format!("{operation}_UNCONFIRMED_RESPONSE_INVALID"),
        IqError::NotConnected|IqError::Disconnected(_)|IqError::InternalChannelClosed=>format!("{operation}_UNCONFIRMED_OFFLINE"),
        _=>format!("{operation}_UNCONFIRMED_REQUEST"),
    }
}
fn community_group_failure(operation:&str,error:&GroupError)->String {
    match error {
        GroupError::Iq(error)=>community_iq_failure(operation,error),
        GroupError::InvalidRequest(_)=>"INVALID_COMMUNITY_REQUEST".into(),
        GroupError::DescriptionConflict=>"COMMUNITY_DESCRIPTION_CONFLICT".into(),
        _=>format!("{operation}_UNCONFIRMED_GROUP"),
    }
}
fn community_failure(operation:&str,error:&CommunityError)->String {
    match error {
        CommunityError::Iq(error)=>community_iq_failure(operation,error),
        CommunityError::Group(error)=>community_group_failure(operation,error),
        CommunityError::InvalidRequest(_)=>"INVALID_COMMUNITY_REQUEST".into(),
        _=>format!("{operation}_UNCONFIRMED_RESPONSE"),
    }
}
fn community_create_options(name:&str,description:&str)->Result<CreateCommunityOptions,String> {
    if name.trim().is_empty(){return Err("INVALID_COMMUNITY_NAME".into());}
    let mut options=CreateCommunityOptions::new(name).map_err(|_|"INVALID_COMMUNITY_NAME")?;
    // Official APK D3Q.A00 emits parent@default_membership_approval_mode=
    // request_required. The pinned SDK's open-parent default omits the field.
    options.closed=true;
    if !description.is_empty(){options=options.with_description(GroupDescription::new(description).map_err(|_|"INVALID_COMMUNITY_DESCRIPTION")?);}
    Ok(options)
}
fn community_parent_group_options(options: &CreateCommunityOptions) -> GroupCreateOptions {
    let mut group = GroupCreateOptions::new(options.name.as_str());
    group.is_parent = true;
    group.closed = options.closed;
    group.allow_non_admin_sub_group_creation = options.allow_non_admin_sub_group_creation;
    group.create_general_chat = options.create_general_chat;
    // D3Q's parent branch skips ordinary group settings. Member-add is
    // conditional on a mobile experiment absent from the pinned web catalog.
    group.member_link_mode = None;
    group.member_add_mode = None;
    group.membership_approval_mode = None;
    group.ephemeral_expiration = None;
    group
}
fn temporary_group_key()->String {
    let mut uuid=rand::random::<[u8;16]>();uuid[6]=(uuid[6]&0x0f)|0x40;uuid[8]=(uuid[8]&0x3f)|0x80;
    use std::fmt::Write;
    let mut text=String::with_capacity(32);for byte in uuid{write!(&mut text,"{byte:02x}").expect("format UUID");}
    format!("{}-{text}@temp",chat::now())
}
// The pinned builder lacks the official create@key. Reuse its IQ and parser;
// restrict this adapter to empty groups so SDK LID/privacy-token preprocessing
// for invited participants is never bypassed. No wire body or key is logged.
struct KeyedGroupCreateIq {spec:GroupCreateIq,query:InfoQuery<'static>}
impl KeyedGroupCreateIq {
    fn new(options:GroupCreateOptions)->Result<Self,String> {
        if !options.participants.is_empty(){return Err("INVALID_KEYED_GROUP_PARTICIPANTS".into());}
        let spec=GroupCreateIq::new(options);let mut query=spec.build_iq();
        match query.content.as_mut() {
            Some(NodeContent::Nodes(nodes)) if nodes.len()==1&&nodes[0].tag=="create"=>{nodes[0].attrs.insert("key",temporary_group_key());},
            _=>return Err("INVALID_GROUP_CREATE_ADAPTER".into()),
        }
        Ok(Self{spec,query})
    }
}
impl IqSpec for KeyedGroupCreateIq {
    type Response=GroupMetadataResponse;
    fn build_iq(&self)->InfoQuery<'static>{self.query.clone()}
    fn parse_response(&self,response:&NodeRef<'_>)->whatsapp_rust::anyhow::Result<Self::Response>{self.spec.parse_response(response)}
}

async fn create_group(client: &Client, name: &str, recipients: &[String]) -> Result<ActionResult, String> {
    let name = name.trim();
    if name.is_empty() { return Err("INVALID_GROUP_NAME".into()); }
    let subject = GroupSubject::new(name).map_err(|_| "INVALID_GROUP_NAME")?;
    let recipients = people(recipients).map_err(|_| "INVALID_GROUP_MEMBERS")?;
    let own_pn = client.pn().map(|id| id.to_non_ad());
    let own_lid = client.lid().map(|id| id.to_non_ad());
    let mut participants = Vec::with_capacity(recipients.len());
    let mut selected_phone_numbers = HashSet::new();
    for id in recipients {
        let phone_number = if id.is_lid() {
            if own_lid.as_ref() == Some(&id) { return Err("INVALID_GROUP_SELF_MEMBER".into()); }
            let entry = client.get_lid_pn_entry(&id).await.map_err(|_| "INVALID_GROUP_MEMBER_IDENTITY")?
                .ok_or("INVALID_GROUP_MEMBER_IDENTITY")?;
            Jid::pn(&*entry.phone_number)
        } else {
            id.clone()
        };
        if own_pn.as_ref() == Some(&phone_number) { return Err("INVALID_GROUP_SELF_MEMBER".into()); }
        if selected_phone_numbers.insert(phone_number.clone()) {
            let participant = GroupParticipantOptions::new(id);
            participants.push(if participant.jid.is_lid() { participant.with_phone_number(phone_number) } else { participant });
        }
    }
    let options = GroupCreateOptions::new(subject.into_string()).with_participants(participants.clone());
    let created = client.groups().create_group(options).await.map_err(|error| match error {
        GroupError::Iq(error) => community_iq_failure("GROUP_CREATE", &error),
        GroupError::InvalidRequest(_) => "INVALID_GROUP_REQUEST".into(),
        _ => "GROUP_CREATE_UNCONFIRMED".into(),
    })?;
    let id = created.metadata.id;
    if !id.is_group() { return Err("GROUP_CREATE_UNCONFIRMED_RESPONSE_INVALID".into()); }

    // The create response can include entries for participants that were refused.
    let groups = client.groups();
    let error = match groups.fetch_metadata(&id).await {
        Ok(mut metadata) if metadata.id == id => {
            groups.resolve_participant_addresses(&mut metadata).await;
            let present: HashSet<Jid> = metadata.participants.iter().flat_map(|row| {
                std::iter::once(&row.jid).chain(row.phone_number.iter()).chain(row.lid.iter()).map(|jid| jid.to_non_ad())
            }).collect();
            if participants.iter().all(|row| present.contains(&row.jid) || row.phone_number.as_ref().is_some_and(|pn| present.contains(pn))) {
                ""
            } else if metadata.participants.iter().any(|row| row.jid.is_lid() && row.phone_number.is_none()) {
                "GROUP_CREATE_MEMBERS_UNVERIFIED"
            } else {
                "GROUP_CREATE_MEMBERS_PARTIAL"
            }
        }
        _ => "GROUP_CREATE_MEMBERS_UNVERIFIED",
    };
    Ok(ActionResult {
        state: if error.is_empty() { "confirmed" } else { "partial" }.into(),
        resource_id: id.to_string(),
        error_code: error.into(),
    })
}

async fn execute(store:&Arc<ChatStore>,client:&Arc<Client>,action:&str,target:&str,body:&str,options:Options,operation:&str,media:Option<(RichContent,Vec<u8>)>)->Result<ActionResult,String> {
    let mut state="confirmed";let mut resource_id=target.to_owned();
    if ["community_deactivate","community_description","community_link_group","community_unlink_group"].contains(&action){group_admin(client,&jid(target,"@g.us")?).await?;}
    match action {
        "group_create" => {
            if !target.is_empty() || media.is_some() { return Err("INVALID_GROUP_REQUEST".into()); }
            return create_group(client, body, &options.recipients).await;
        }
        "community_description"=>{let description=if body.is_empty(){None}else{Some(GroupDescription::new(body).map_err(|_|"INVALID_COMMUNITY_DESCRIPTION")?)};client.groups().set_description(jid(target,"@g.us")?,description,PreviousDescription::Resolve).await.map_err(|_|"COMMUNITY_DESCRIPTION_UNCONFIRMED")?;},
        "community_link_group"=>{let group=jid(body,"@g.us")?;let metadata=group_admin(client,&group).await?;if metadata.is_parent_group||metadata.parent_group_jid.is_some(){return Err("INVALID_SUBGROUP".into());}
            let result=client.community().link_subgroups(jid(target,"@g.us")?,&[group]).await.map_err(|_|"COMMUNITY_LINK_UNCONFIRMED")?;
            if !result.failed_groups.is_empty(){return Ok(ActionResult{state:if result.linked_jids.is_empty(){"rejected"}else{"partial"}.into(),resource_id,error_code:"COMMUNITY_LINK_PARTIAL".into()});}
        },
        "community_unlink_group"=>{let result=client.community().unlink_subgroups(jid(target,"@g.us")?,&[jid(body,"@g.us")?],false).await.map_err(|_|"COMMUNITY_UNLINK_UNCONFIRMED")?;
            if !result.failed_groups.is_empty(){return Ok(ActionResult{state:if result.unlinked_jids.is_empty(){"rejected"}else{"partial"}.into(),resource_id,error_code:"COMMUNITY_UNLINK_PARTIAL".into()});}
        },
        "channel_update"|"channel_delete"=>{let channel=jid(target,"@newsletter")?;let metadata=client.newsletter().get_metadata(&channel).await.map_err(|_|"CHANNEL_LOOKUP_FAILED")?;
            if !matches!(metadata.role,Some(NewsletterRole::Admin|NewsletterRole::Owner))||(action=="channel_delete"&&metadata.role!=Some(NewsletterRole::Owner)){return Err("CHANNEL_ADMIN_REQUIRED".into());}
            if action=="channel_delete"{client.newsletter().delete(&channel).await.map_err(|_|"CHANNEL_DELETE_UNCONFIRMED")?;}
            else{if body.trim().is_empty()||body.chars().count()>100{return Err("INVALID_CHANNEL_NAME".into());}client.newsletter().update(&channel,Some(body),Some(&options.description)).await.map_err(|_|"CHANNEL_UPDATE_UNCONFIRMED")?;}
        },
        "community_create"=>{
            let create=community_create_options(body,&options.description)?;
            let group = community_parent_group_options(&create);
            let metadata=client.execute(KeyedGroupCreateIq::new(group)?).await.map_err(|error|community_iq_failure("COMMUNITY_CREATE",&error))?;
            resource_id=metadata.id.to_string();
            if let Some(description)=create.description {
                if client.groups().set_description(metadata.id,Some(description),PreviousDescription::Absent).await.is_err(){
                    return Ok(ActionResult{state:"needs_configuration".into(),resource_id,error_code:"COMMUNITY_DESCRIPTION_NOT_SAVED".into()});
                }
            }
        },
        "community_create_group"=>{
            if body.trim().is_empty(){return Err("INVALID_GROUP_NAME".into());}
            let parent=jid(target,"@g.us")?;
            if options.recipients.is_empty(){
                let name=whatsapp_rust::GroupSubject::new(body).map_err(|_|"INVALID_GROUP_NAME")?;
                let mut group=GroupCreateOptions::new(name.into_string());group.linked_parent=Some(parent);
                resource_id=client.execute(KeyedGroupCreateIq::new(group)?).await.map_err(|error|community_iq_failure("COMMUNITY_GROUP_CREATE",&error))?.id.to_string();
            }else{
                resource_id=client.community().create_subgroup(body,&people(&options.recipients)?,parent).await.map_err(|error|community_failure("COMMUNITY_GROUP_CREATE",&error))?.metadata.id.to_string();
            }
        },
        "community_join"=>match client.community().join_subgroup(jid(&options.parent,"@g.us")?,jid(target,"@g.us")?).await {
            Ok(result)=>resource_id=result.id.to_string(),Err(CommunityError::MembershipApprovalRequired(id))=>{state="pending_approval";resource_id=id.to_string();},Err(_)=>return Err("COMMUNITY_JOIN_UNCONFIRMED".into()),
        },
        "community_leave"=>client.groups().leave(jid(target,"@g.us")?).await.map_err(|_|"COMMUNITY_LEAVE_UNCONFIRMED")?,
        "community_deactivate"=>client.community().deactivate(jid(target,"@g.us")?).await.map_err(|error|community_failure("COMMUNITY_DEACTIVATE",&error))?,
        "channel_create"=>{if body.trim().is_empty()||body.chars().count()>100{return Err("INVALID_CHANNEL_NAME".into());}resource_id=client.newsletter().create(body,Some(&options.description)).await.map_err(|_|"CHANNEL_CREATE_UNCONFIRMED")?.jid.to_string();},
        "channel_follow"=>{resource_id=client.newsletter().join(&jid(target,"@newsletter")?).await.map_err(|_|"CHANNEL_FOLLOW_UNCONFIRMED")?.jid.to_string();},
        "channel_unfollow"=>client.newsletter().leave(&jid(target,"@newsletter")?).await.map_err(|_|"CHANNEL_UNFOLLOW_UNCONFIRMED")?,
        "channel_mute"=>client.newsletter().set_follower_mute(&jid(target,"@newsletter")?,body=="true").await.map_err(|_|"CHANNEL_MUTE_UNCONFIRMED")?,
        "channel_post"=>{
            if (body.trim().is_empty()&&media.is_none())||body.chars().count()>4096{return Err("INVALID_CHANNEL_POST".into());}
            let channel=jid(target,"@newsletter")?;let metadata=client.newsletter().get_metadata(&channel).await.map_err(|_|"CHANNEL_LOOKUP_FAILED")?;
            if !matches!(metadata.role,Some(NewsletterRole::Admin|NewsletterRole::Owner)){return Err("CHANNEL_ADMIN_REQUIRED".into());}
            let message=if let Some((content,data))=media {upload_message(client,&content,data).await?}else{wa::Message{conversation:Some(body.into()),..Default::default()}};
            resource_id=client.send_message(channel,message).await.map_err(|_|"CHANNEL_POST_UNCONFIRMED")?.stanza_id().to_string();state="submitted";
        },
        "channel_poll_post"=>{
            if body.trim().is_empty()||body.chars().count()>255||!(2..=12).contains(&options.poll_options.len()){return Err("INVALID_CHANNEL_POLL".into());}
            let mut unique_options=Vec::<String>::new();
            for option in &options.poll_options {
                let trimmed=option.trim();
                if trimmed.is_empty()||trimmed.chars().count()>100||trimmed!=option||unique_options.iter().any(|prior|prior==trimmed){return Err("INVALID_CHANNEL_POLL".into());}
                unique_options.push(trimmed.to_string());
            }
            let channel=jid(target,"@newsletter")?;let metadata=client.newsletter().get_metadata(&channel).await.map_err(|_|"CHANNEL_LOOKUP_FAILED")?;
            if !matches!(metadata.role,Some(NewsletterRole::Admin|NewsletterRole::Owner)){return Err("CHANNEL_ADMIN_REQUIRED".into());}
            let message=create_message(RichContent{kind:"poll".into(),name:body.trim().into(),options:options.poll_options,multiple:options.poll_multiple,..Default::default()})?;
            resource_id=client.send_message(channel,message).await.map_err(|_|"CHANNEL_POLL_POST_UNCONFIRMED")?.stanza_id().to_string();state="submitted";
        },
        "channel_react"=>{client.newsletter().send_reaction_raw(&jid(target,"@newsletter")?,options.server_id.parse().map_err(|_|"INVALID_CHANNEL_MESSAGE")?,body).await.map_err(|_|"CHANNEL_REACTION_UNCONFIRMED")?;state="submitted";},
        "channel_poll_vote"=>{
            let selected=serde_json::from_str::<Vec<String>>(&body).map_err(|_|"INVALID_CHANNEL_POLL_SELECTION")?;
            if selected.len()>12||selected.iter().any(|option|option.trim().is_empty()||option.chars().count()>100)||selected.iter().enumerate().any(|(index,option)|selected[..index].iter().any(|prior|prior==option)){return Err("INVALID_CHANNEL_POLL_SELECTION".into());}
            let hashes=selected.iter().map(|option|whatsapp_rust::wacore::poll::compute_option_hash(option)).collect::<Vec<_>>();
            resource_id=client.newsletter().send_poll_vote_raw(&jid(target,"@newsletter")?,options.server_id.parse().map_err(|_|"INVALID_CHANNEL_MESSAGE")?,&hashes).await.map_err(|_|"CHANNEL_POLL_VOTE_UNCONFIRMED")?.to_string();state="submitted";
        },
        "status_post"=>{
            if media.is_none()&&(body.trim().is_empty()||body.chars().count()>700){return Err("INVALID_STATUS_TEXT".into());}
            let (recipients,privacy)=audience(client,&options.recipients,&options.audience_token).await?;let id=client.generate_message_id();
            let message=if let Some((content,data))=media {upload_message(client,&content,data).await?}else{wa::Message{extended_text_message:MessageField::some(wa::message::ExtendedTextMessage{text:Some(body.into()),background_argb:Some(if options.color==0{0xff075e54}else{options.color}),font:Some(wa::message::extended_text_message::FontType::SYSTEM),..Default::default()}),..Default::default()}};
            let (shown,kind,content,proto)=chat::content(&message,false).ok_or("INVALID_STATUS_CONTENT")?;
            let own=client.pn().ok_or("ACCOUNT_NOT_LINKED")?.to_non_ad().to_string();let now=chat::now();
            let row=HomeItem{id:format!("{own}|{id}"),parent:own,kind,body:shown,content,message_id:id.to_string(),from_me:true,timestamp:now,expires_at:now+DAY,state:"pending".into(),operation:operation.into(),color:options.color,..Default::default()};
            let key=row.id.clone();let saved_recipients=json(&recipients.iter().map(ToString::to_string).collect::<Vec<_>>())?;
            let mode=match privacy {StatusPrivacySetting::Contacts=>"contacts",StatusPrivacySetting::DenyList=>"except",_=>"only"};
            store.call(move|db|db.transaction(|db|{
                write(db,"status",&row,&proto)?;
                diesel::sql_query("INSERT INTO home_status_recipients(id,recipients,mode,expires) VALUES(?,?,?,?)").bind::<Text,_>(&row.id).bind::<Text,_>(saved_recipients).bind::<Text,_>(mode).bind::<BigInt,_>(now+DAY).execute(db)?;bump(db)?;Ok(())
            })).await?;
            let result=client.status().send_raw(message,&recipients,StatusSendOptions::default().with_privacy(privacy).with_message_id(id.clone())).await;
            let sent=result.is_ok();store.call(move|db|{
                diesel::sql_query("UPDATE home_items SET payload=json_set(payload,'$.state',?) WHERE scope='status' AND id=? AND json_extract(payload,'$.state')='pending'")
                    .bind::<Text,_>(if sent{"submitted"}else{"unknown"}).bind::<Text,_>(key).execute(db)?;bump(db)?;Ok(())
            }).await?;
            resource_id=result.map_err(|_|"STATUS_POST_UNCONFIRMED")?.stanza_id().to_string();state="submitted";
        },
        "status_delete"=>{
            let key=target.to_owned();
            let saved=store.call(move|db|{
                purge(db)?;
                diesel::sql_query("SELECT recipients,mode FROM home_status_recipients WHERE id=?").bind::<Text,_>(key).get_result::<StatusRecipients>(db)
            }).await.map_err(|_|"STATUS_DELETE_RECIPIENTS_MISSING")?;
            let recipients=people(&serde_json::from_str::<Vec<String>>(&saved.recipients).map_err(|_|"STATUS_DELETE_RECIPIENTS_MISSING")?)?;
            let message_id=target.split_once('|').ok_or("INVALID_STATUS_ID")?.1;
            let privacy=match saved.mode.as_str(){"contacts"=>StatusPrivacySetting::Contacts,"except"=>StatusPrivacySetting::DenyList,_=>StatusPrivacySetting::AllowList};
            let stanza=client.generate_message_id().to_string();let key=target.to_owned();let saved_stanza=stanza.clone();
            store.call(move|db|db.transaction(|db|{
                diesel::sql_query("INSERT INTO home_status_deletes(stanza,target,expires) VALUES(?,?,?)").bind::<Text,_>(saved_stanza).bind::<Text,_>(&key).bind::<BigInt,_>(chat::now()+DAY).execute(db)?;
                diesel::sql_query("UPDATE home_items SET payload=json_set(payload,'$.state','deleting') WHERE scope='status' AND id=?").bind::<Text,_>(key).execute(db)?;bump(db)?;Ok(())
            })).await?;
            client.status().revoke(MessageId::new(message_id).map_err(|_|"INVALID_STATUS_ID")?,&recipients,StatusSendOptions::default().with_privacy(privacy).with_stanza_id(whatsapp_rust::StanzaId::new(stanza).map_err(|_|"INVALID_STATUS_ID")?)).await.map_err(|_|"STATUS_DELETE_UNCONFIRMED")?;
            state="submitted";
        },_=>return Err("UNSUPPORTED_HOME_ACTION".into()),
    }Ok(ActionResult{state:state.into(),resource_id,error_code:String::new()})
}
fn revoke_status(db:&mut SqliteConnection,id:&str,expires:i64)->QueryResult<()> {
    diesel::sql_query("INSERT INTO home_status_revoked(id,expires) VALUES(?,?) ON CONFLICT(id) DO UPDATE SET expires=max(expires,excluded.expires)").bind::<Text,_>(id).bind::<BigInt,_>(expires).execute(db)?;
    diesel::sql_query("DELETE FROM home_items WHERE scope='status' AND id=?").bind::<Text,_>(id).execute(db)?;
    diesel::sql_query("DELETE FROM home_status_recipients WHERE id=?").bind::<Text,_>(id).execute(db)?;
    diesel::sql_query("DELETE FROM home_status_views WHERE id=?").bind::<Text,_>(id).execute(db)?;
    diesel::sql_query("DELETE FROM home_items WHERE scope='status_viewers' AND parent=?").bind::<Text,_>(id).execute(db)?;Ok(())
}
async fn ingest_channels(store:&Arc<ChatStore>,batch:&[InboundMessage])->Result<(),String> {
    let mut rows=Vec::new();
    for inbound in batch {
        if !inbound.info.source.chat.is_newsletter(){continue;}
        let Some(server_id)=inbound.info.newsletter_server_id else{continue;};
        let Some((body,kind,content,proto))=chat::content(&inbound.message,false)else{continue;};
        rows.push((HomeItem{id:server_id.to_string(),parent:inbound.info.source.chat.to_non_ad().to_string(),body,kind,content,message_id:inbound.info.id.to_string(),timestamp:server_id.min(i64::MAX as u64) as i64,duration:Some(inbound.info.timestamp.timestamp_millis()),state:"published".into(),..Default::default()},proto));
    }
    if rows.is_empty(){return Ok(());}
    store.call(move|db|db.transaction(|db|{for(item,proto)in rows{write(db,"channel_messages",&item,&proto)?;}bump(db)?;Ok(())})).await
}
pub(crate) async fn ingest_status(store:&Arc<ChatStore>,client:&Client,batch:&[InboundMessage])->Result<(),String> {
    let now=chat::now();let mut rows=Vec::new();let mut revoked=Vec::new();
    for inbound in batch {
        if !inbound.info.source.chat.is_status_broadcast(){continue;}
        let sender=if inbound.info.source.is_from_me {client.pn().ok_or("ACCOUNT_NOT_LINKED")?.to_non_ad().to_string()} else {
            let id=inbound.info.source.sender.to_non_ad();
            client.get_lid_pn_entry(&id).await.map_err(|_|"STATUS_IDENTITY_LOOKUP_FAILED")?.map(|row|Jid::pn(row.phone_number.to_string()).to_string()).unwrap_or_else(||id.to_string())
        };
        if let Some(protocol)=inbound.message.protocol_message.as_option(){if protocol.r#type==Some(wa::message::protocol_message::Type::REVOKE){if let Some(id)=protocol.key.as_option().and_then(|key|key.id.as_ref()){revoked.push(format!("{sender}|{id}"));}}continue;}
        let timestamp=inbound.info.timestamp.timestamp_millis();let expires=timestamp.saturating_add(DAY);if expires<=now||timestamp>now+300_000{continue;}
        let Some((body,kind,content,proto))=chat::content(&inbound.message,false)else{continue;};if kind=="view_once"||kind=="disappearing"{continue;}
        rows.push((HomeItem{id:format!("{sender}|{}",inbound.info.id),parent:sender,title:inbound.info.push_name.to_string(),body,kind,content,message_id:inbound.info.id.to_string(),timestamp,expires_at:expires,from_me:inbound.info.source.is_from_me,state:if inbound.info.source.is_from_me{"synced"}else{"received"}.into(),
            color:inbound.message.extended_text_message.as_option().and_then(|m|m.background_argb).unwrap_or(0xff075e54),..Default::default()},proto));
    }
    if rows.is_empty()&&revoked.is_empty(){return Ok(());}
    store.call(move|db|db.transaction(|db|{purge(db)?;for id in revoked{
        revoke_status(db,&id,now+DAY)?;
    }for(item,proto)in rows{write(db,"status",&item,&proto)?;}bump(db)?;Ok(())})).await
}
pub(crate) async fn event(store:&Arc<ChatStore>,client:&Client,event:&Event)->Result<(),String> {
    match event {
        Event::Messages(batch)=>{ingest_status(store,client,&batch.messages).await?;ingest_channels(store,&batch.messages).await},
        Event::NewsletterLiveUpdate(update)=>{
            let parent=update.newsletter_jid.to_non_ad().to_string();
            let rows=update.messages.iter().map(|row|(row.server_id.to_string(),serde_json::to_string(&row.reactions).unwrap_or_default())).collect::<Vec<_>>();
            store.call(move|db|{for(id,reactions)in rows{diesel::sql_query("UPDATE home_items SET payload=json_set(payload,'$.reactions',?) WHERE scope='channel_messages' AND parent=? AND id=?").bind::<Text,_>(reactions).bind::<Text,_>(&parent).bind::<Text,_>(id).execute(db)?;}bump(db)?;Ok(())}).await
        },
        Event::Receipt(receipt) if receipt.source.chat.is_status_broadcast()&&matches!(receipt.r#type,ReceiptType::Read|ReceiptType::Played)=>{
            let sender=receipt.source.sender.to_non_ad();
            let viewer=client.get_lid_pn_entry(&sender).await.map_err(|_|"STATUS_IDENTITY_LOOKUP_FAILED")?.map(|row|Jid::pn(row.phone_number.to_string()).to_string()).unwrap_or_else(||sender.to_string());
            let ids=receipt.message_ids.iter().map(ToString::to_string).collect::<Vec<_>>();let timestamp=receipt.timestamp.timestamp_millis();
            store.call(move|db|db.transaction(|db|{purge(db)?;for id in ids{
                let rows=diesel::sql_query("SELECT payload,seen FROM home_items WHERE scope='status' AND json_extract(payload,'$.messageId')=? AND json_extract(payload,'$.fromMe')=1").bind::<Text,_>(id).load::<Cached>(db)?;
                for row in rows {let status=serde_json::from_str::<HomeItem>(&row.payload).map_err(|_|diesel::result::Error::RollbackTransaction)?;
                    let item=HomeItem{id:format!("{}|{viewer}",status.id),parent:status.id.clone(),title:viewer.split('@').next().unwrap_or_default().into(),kind:"viewer".into(),timestamp,expires_at:status.expires_at,..Default::default()};
                    write(db,"status_viewers",&item,&[])?;
                    diesel::sql_query("UPDATE home_items SET payload=json_set(payload,'$.count',(SELECT COUNT(*) FROM home_items WHERE scope='status_viewers' AND parent=?)) WHERE scope='status' AND id=?").bind::<Text,_>(&status.id).bind::<Text,_>(&status.id).execute(db)?;
                }
            }bump(db)?;Ok(())})).await
        },
        Event::CallLogSync(call)=>record_call(store,client,&call.record,Some(call.from_me),Some(call.call_id.clone()),call.record.start_time.map(|v|v.saturating_mul(1000))).await,
        Event::CallLogHistory(call)=>record_call(store,client,&call.record,call.from_me,None,call.timestamp.map(|v|v.timestamp_millis())).await,
        Event::MissedCall(call)=>{
            let row=HomeItem{id:call.call_id.clone(),parent:call.from.to_non_ad().to_string(),kind:"audio".into(),role:"incoming".into(),state:"missed".into(),timestamp:call.timestamp.timestamp_millis(),..Default::default()};
            store.home_replace("calls".into(),String::new(),vec![(row,Vec::new())],false).await
        },
        Event::CallEndedElsewhere(call)=>{
            let state = match call.outcome {
                ElsewhereOutcome::Accepted => "answered_elsewhere",
                ElsewhereOutcome::Rejected => "rejected",
                _ => "unknown",
            };
            let row=HomeItem{id:call.call_id.clone(),parent:call.from.to_non_ad().to_string(),kind:"audio".into(),role:"incoming".into(),state:state.into(),timestamp:call.timestamp.timestamp_millis(),..Default::default()};
            store.home_replace("calls".into(),String::new(),vec![(row,Vec::new())],false).await
        },
        Event::ServerAck(ack)=>{if ack.class.as_deref()!=Some("message")||!ack.from.as_ref().is_some_and(|from|from.is_status_broadcast()){return Ok(());}
            let id=ack.id.clone();let failed=ack.error.is_some();store.call(move|db|db.transaction(|db|{
                let targets=diesel::sql_query("SELECT target AS payload,1 AS seen FROM home_status_deletes WHERE stanza=?").bind::<Text,_>(&id).load::<Cached>(db)?;
                for target in targets {
                    if failed {diesel::sql_query("UPDATE home_items SET payload=json_set(payload,'$.state','delete_failed') WHERE scope='status' AND id=?").bind::<Text,_>(target.payload).execute(db)?;}
                    else {revoke_status(db,&target.payload,chat::now()+DAY)?;}
                }
                diesel::sql_query("UPDATE home_items SET payload=json_set(payload,'$.state',?) WHERE scope='status' AND json_extract(payload,'$.messageId')=? AND json_extract(payload,'$.fromMe')=1")
                    .bind::<Text,_>(if failed{"failed"}else{"acknowledged"}).bind::<Text,_>(id).execute(db)?;bump(db)?;Ok(())
            })).await
        },_=>Ok(()),
    }
}

async fn record_call(store:&Arc<ChatStore>,client:&Client,record:&wa::CallLogRecord,from_me:Option<bool>,id:Option<String>,timestamp:Option<i64>)->Result<(),String> {
    let Some(id)=id.or_else(||record.call_id.clone()).filter(|id|!id.is_empty())else{return Ok(());};
    let own_pn=client.pn().map(|id|id.to_non_ad().to_string()).unwrap_or_default();
    let own_lid=client.lid().map(|id|id.to_non_ad().to_string()).unwrap_or_default();
    let peer=record.group_jid.clone().or_else(||record.participants.iter().filter_map(|row|row.user_jid.as_ref())
        .find(|value|**value!=own_pn&&**value!=own_lid).cloned()).or_else(||if from_me==Some(false){record.call_creator_jid.clone()}else{None}).unwrap_or_default();
    let state=match record.call_result.as_ref() {
        Some(wa::call_log_record::CallResult::CONNECTED)=>"completed",
        Some(wa::call_log_record::CallResult::MISSED)=>"missed",
        Some(wa::call_log_record::CallResult::REJECTED)=>"rejected",
        Some(wa::call_log_record::CallResult::CANCELLED)=>"cancelled",
        Some(wa::call_log_record::CallResult::ACCEPTEDELSEWHERE)=>"answered_elsewhere",
        _=>"unknown",
    };
    let row=HomeItem{id,parent:peer,kind:if record.is_video==Some(true){"video"}else{"audio"}.into(),
        role:match from_me{Some(true)=>"outgoing",Some(false)=>"incoming",None=>"unknown"}.into(),state:state.into(),timestamp:timestamp.unwrap_or(0),duration:record.duration,..Default::default()};
    store.home_replace("calls".into(),String::new(),vec![(row,Vec::new())],false).await
}
pub(crate) async fn record_live_call(store:&Arc<ChatStore>,snapshot:&crate::calls::CallSnapshot)->Result<(),String> {
    let now=chat::now();let row=HomeItem{id:snapshot.call_id.clone(),parent:snapshot.peer.clone(),kind:if snapshot.video{"video"}else{"audio"}.into(),title:snapshot.title.clone(),
        role:if snapshot.incoming{"incoming"}else{"outgoing"}.into(),state:"ended".into(),timestamp:if snapshot.started_at>0{snapshot.started_at}else{now},duration:if snapshot.started_at>0{Some((now-snapshot.started_at).max(0)/1000)}else{None},..Default::default()};
    store.call(move|db|db.transaction(|db|{let exists=diesel::sql_query("SELECT payload,seen FROM home_items WHERE scope='calls' AND id=? LIMIT 1").bind::<Text,_>(&row.id).get_result::<Cached>(db).optional()?.is_some();
        if !exists {write(db,"calls",&row,&[])?;bump(db)?;}Ok(())
    })).await
}

#[cfg(test)]
mod tests {
    use super::*;
    use wa::sync_action_value::status_privacy_action::StatusDistributionMode as Mode;
    #[test]
    fn keyed_creation_keeps_a_stable_official_temp_key_and_delegates_metadata_parsing() {
        use whatsapp_rust::wacore_binary::builder::NodeBuilder;
        let options = community_create_options("Validation", "").unwrap();
        let spec=KeyedGroupCreateIq::new(community_parent_group_options(&options)).unwrap();let mut previous=String::new();
        for attempt in 0..2 {
            let query=spec.build_iq();
            let Some(NodeContent::Nodes(nodes))=query.content else{panic!("create node missing")};
            let key=nodes[0].attrs.get("key").unwrap().as_str().into_owned();
            let (millis,uuid)=key.strip_suffix("@temp").unwrap().split_once('-').unwrap();
            assert!(millis.parse::<i64>().unwrap()>0);assert_eq!(uuid.len(),32);assert!(uuid.bytes().all(|byte|byte.is_ascii_hexdigit()));
            assert_eq!(uuid.as_bytes()[12],b'4');assert!(b"89ab".contains(&uuid.as_bytes()[16]));
            if attempt==0{previous=key;}else{assert_eq!(key,previous);}
        }
        let response=NodeBuilder::new("iq").children([NodeBuilder::new("group").attr("id","120363000000000001").attr("subject","Validation").build()]).build();
        let parsed=spec.parse_response(&response.as_node_ref()).unwrap();
        assert!(parsed.is_parent_group);assert!(parsed.parent_membership_approval_required);
    }
    #[test]
    fn keyed_creation_cannot_bypass_sdk_participant_identity_and_privacy_preprocessing() {
        let options=GroupCreateOptions::new("Validation").with_participants(vec![whatsapp_rust::GroupParticipantOptions::new(Jid::pn("15551234567"))]);
        assert!(matches!(KeyedGroupCreateIq::new(options),Err(error) if error=="INVALID_KEYED_GROUP_PARTICIPANTS"));
    }
    #[test]
    fn community_creation_has_only_parent_approval_and_sibling_general_chat() {
        use whatsapp_rust::wacore::iq::groups::build_create_group_node;
        let options=community_create_options("Validation community","Validation description").unwrap();
        let group = community_parent_group_options(&options);
        let node=build_create_group_node(&group);let view=node.as_node_ref();
        let parent=view.get_optional_child("parent").unwrap();
        assert_eq!(parent.attrs().optional_string("default_membership_approval_mode").as_deref(),Some("request_required"));
        let Some(NodeContent::Nodes(children)) = &node.content else { panic!("create children missing") };
        let tags: Vec<&str> = children.iter().map(|child| child.tag.as_ref()).collect();
        assert_eq!(tags, ["parent", "create_general_chat"]);
        assert!(children.iter().all(|child| child.content.is_none()));
        assert!(community_create_options("","").is_err());
    }
    #[test]
    fn community_diagnostics_preserve_server_codes_without_exposing_error_payloads() {
        use whatsapp_rust::wacore_binary::{OwnedNodeRef,builder::NodeBuilder};
        for code in [403u16,500u16] {
            let node=NodeBuilder::new("iq").attr("type","error").children([
                NodeBuilder::new("error").attr("code",code.to_string()).attr("text","private-stanza-body").build()
            ]).build();
            let mut bytes=whatsapp_rust::wacore_binary::marshal::marshal(&node).unwrap();bytes.remove(0);
            let error=CommunityError::Group(GroupError::Iq(IqError::ServerError{code,text:"private-error-text".into(),error_type:Some("private-type".into()),backoff:None,
                response:Arc::new(OwnedNodeRef::new(bytes).unwrap()).into()}));
            let actual=community_failure("COMMUNITY_CREATE",&error);
            assert_eq!(actual,format!("COMMUNITY_CREATE_SERVER_REJECTED_{code}"));
            assert!(!actual.contains("private"));assert_eq!(local_rejection(&actual),code==403);
        }
        let timeout=community_failure("COMMUNITY_CREATE",&CommunityError::Group(GroupError::Iq(IqError::Timeout)));
        assert_eq!(timeout,"COMMUNITY_CREATE_UNCONFIRMED_TIMEOUT");assert!(!local_rejection(&timeout));
        assert_eq!(community_failure("COMMUNITY_CREATE",&CommunityError::InvalidRequest("private-input".into())),"INVALID_COMMUNITY_REQUEST");
    }
    #[test]
    fn directory_uses_observed_names_counts_and_opaque_cursor_without_inventing_membership() {
        let data=serde_json::json!({"xwa2_newsletters_directory_search":{"result":[{"id":"123456789@newsletter","thread_metadata":{"name":{"text":"Observed channel"},"subscribers_count":"123"}}],"page_info":{"hasNextPage":true,"endCursor":"opaque-next"}}});
        let page=parse_directory(data,"xwa2_newsletters_directory_search").unwrap();
        assert_eq!(page.items[0].count,Some(123));assert_eq!(page.items[0].role,"unknown");assert_eq!(page.next_cursor,"opaque-next");
        assert!(parse_directory(serde_json::json!({"xwa2_newsletters_directory_search":null}),"xwa2_newsletters_directory_search").is_err());
    }
    #[test]
    fn channel_ids_are_scoped_pagination_keeps_timestamp_ties_and_revoke_erases_private_media() {
        tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap().block_on(async {
            let directory=std::env::temp_dir().join(format!("wharmony-home-isolation-{:032x}",rand::random::<u128>()));std::fs::create_dir_all(&directory).unwrap();
            let store=ChatStore::open(directory.join("app.db").to_string_lossy().into_owned()).await.unwrap();let now=chat::now();
            for parent in ["111111@newsletter","222222@newsletter"] {let row=HomeItem{id:"1".into(),parent:parent.into(),kind:"image".into(),body:parent.into(),timestamp:1,..Default::default()};store.home_replace("channel_messages".into(),parent.into(),vec![(row,parent.as_bytes().to_vec())],false).await.unwrap();}
            assert_eq!(store.home_proto("channel_messages".into(),"1".into(),"111111@newsletter".into()).await.unwrap(),b"111111@newsletter");
            assert_eq!(store.home_proto("channel_messages".into(),"1".into(),"222222@newsletter".into()).await.unwrap(),b"222222@newsletter");
            let rows=(0..205).map(|n|(HomeItem{id:format!("row-{n:03}"),kind:"community".into(),timestamp:now,..Default::default()},Vec::new())).collect();store.home_replace("communities".into(),String::new(),rows,true).await.unwrap();
            let first=store.home_read_page("communities".into(),String::new(),i64::MAX,String::new()).await.unwrap().0;assert_eq!(first.len(),100);
            let second=store.home_read_page("communities".into(),String::new(),now,first.last().unwrap().id.clone()).await.unwrap().0;assert_eq!(second.len(),100);assert_eq!(second[0].id,"row-100");
            let third=store.home_read_page("communities".into(),String::new(),now,second.last().unwrap().id.clone()).await.unwrap().0;assert_eq!(third.len(),5);
            let row=HomeItem{id:"author|private".into(),parent:"author".into(),kind:"image".into(),timestamp:now,expires_at:now+DAY,..Default::default()};store.home_replace("status".into(),String::new(),vec![(row.clone(),vec![7,8,9])],false).await.unwrap();
            store.call(move|db|{revoke_status(db,"author|private",now+DAY)?;Ok(())}).await.unwrap();
            assert!(store.home_proto("status".into(),row.id.clone(),row.parent.clone()).await.is_err());
            store.home_replace("status".into(),String::new(),vec![(row,vec![7,8,9])],false).await.unwrap();assert!(store.home_read("status".into(),String::new(),i64::MAX).await.unwrap().0.is_empty());
            drop(store);std::fs::remove_dir_all(directory).unwrap();
        });
    }
    #[test]
    fn status_audience_uses_protocol_enum_and_does_not_widen_unknown_or_excluded_recipients() {
        let chosen=vec![Jid::pn("15551234567")];
        let mut value=wa::sync_action_value::StatusPrivacyAction{mode:Some(Mode::ALLOW_LIST.into()),user_jid:vec![chosen[0].to_string()],..Default::default()};
        assert_eq!(audience_mode(&value,&chosen).unwrap(),StatusPrivacySetting::AllowList);
        assert!(audience_mode(&value,&[Jid::pn("15557654321")]).is_err());
        value.mode=Some(Mode::DENY_LIST.into());assert!(audience_mode(&value,&chosen).is_err());
        value.mode=Some(Mode::CONTACTS.into());assert_eq!(audience_mode(&value,&chosen).unwrap(),StatusPrivacySetting::Contacts);
        value.mode=Some(EnumValue::Unknown(99));assert!(audience_mode(&value,&chosen).is_err());
        value.mode=None;assert!(audience_mode(&value,&chosen).is_err());
        assert!(people(&[]).is_err());assert!(people(&["status@broadcast".into()]).is_err());
    }
    #[test]
    fn home_data_expiry_revocation_seen_and_operations_survive_replay_and_restart() {
        tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap().block_on(async {
            let directory=std::env::temp_dir().join(format!("wharmony-home-feed-{:032x}",rand::random::<u128>()));
            std::fs::create_dir_all(&directory).unwrap();let path=directory.join("app.db").to_string_lossy().into_owned();
            let store=ChatStore::open(path.clone()).await.unwrap();let now=chat::now();
            let row=HomeItem{id:"author|one".into(),parent:"author".into(),kind:"text".into(),body:"private-test-body".into(),timestamp:now,expires_at:now+DAY,..Default::default()};
            let expired=HomeItem{id:"author|expired".into(),expires_at:now-1,..row.clone()};
            store.home_replace("status".into(),String::new(),vec![(row.clone(),vec![1,2,3]),(expired,vec![4,5,6])],false).await.unwrap();
            let rows=store.home_read("status".into(),String::new(),i64::MAX).await.unwrap().0;
            assert_eq!(rows.len(),1);assert_eq!(rows[0].body,"private-test-body");
            store.call(|db|{diesel::sql_query("UPDATE home_items SET seen=1 WHERE id='author|one'").execute(db)?;Ok(())}).await.unwrap();
            store.home_replace("status".into(),String::new(),vec![(row.clone(),vec![])],false).await.unwrap();
            assert!(store.home_read("status".into(),String::new(),i64::MAX).await.unwrap().0[0].seen);
            store.call(move|db|{diesel::sql_query("INSERT INTO home_status_revoked VALUES('author|one',?)").bind::<BigInt,_>(now+DAY).execute(db)?;diesel::sql_query("DELETE FROM home_items WHERE id='author|one'").execute(db)?;Ok(())}).await.unwrap();
            store.home_replace("status".into(),String::new(),vec![(row,vec![7])],false).await.unwrap();
            assert!(store.home_read("status".into(),String::new(),i64::MAX).await.unwrap().0.is_empty());
            assert!(store.home_claim("operation-one".into(),"same-content".into()).await.unwrap().is_none());
            assert_eq!(store.home_claim("operation-one".into(),"same-content".into()).await.unwrap().unwrap().state,"unknown");
            assert!(store.home_claim("operation-one".into(),"different-content".into()).await.is_err());
            let created = ActionResult {
                state: "partial".into(), resource_id: "12345@g.us".into(),
                error_code: "GROUP_CREATE_MEMBERS_PARTIAL".into(),
            };
            store.home_finish("operation-one".into(), &created, Some("New group".into())).await.unwrap();
            drop(store);let reopened=ChatStore::open(path).await.unwrap();
            let result = reopened.home_claim("operation-one".into(), "same-content".into()).await.unwrap().unwrap();
            assert_eq!(result.resource_id, created.resource_id);
            assert_eq!(result.state, "partial");
            let groups = reopened.chats(String::new(), "group".into(), String::new(), 20).await.unwrap().items;
            assert_eq!(groups.len(), 1);
            assert_eq!(groups[0].id, created.resource_id);
            assert_eq!(groups[0].title, "New group");
            drop(reopened);std::fs::remove_dir_all(directory).unwrap();
        });
    }
}
