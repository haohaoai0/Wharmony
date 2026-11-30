//! Real VoIP signaling and bounded media ports. The host supplies microphone,
//! speaker and H.264 frames; an empty channel is never a successful media test.
use std::sync::{Arc, Mutex};
use tokio::sync::Mutex as AsyncMutex;
use serde::Serialize;
use whatsapp_rust::{Client,Jid,async_channel::{self,Receiver,Sender}};
use whatsapp_rust::types::events::Event;
use whatsapp_rust::wacore::types::call::{CallAction,IncomingCall};
use whatsapp_rust::voip::{CallHandle,CallEvent,VideoFrame};
use crate::Engine;

impl Engine {
    pub async fn prepare_call(&self,peer:String,video:bool,incoming:bool)->Result<String,String> {
        self.settings_client()?;
        serde_json::to_string(&self.calls.prepare(peer,video,incoming)?).map_err(|_|"CALL_SERIALIZATION_FAILED".into())
    }
    pub async fn start_call(&self,token:String)->Result<String,String> {
        let(client,generation)=self.settings_client()?;
        let result=self.calls.start(client.clone(),token).await?;
        self.settings_current(&client,generation)?;
        serde_json::to_string(&result).map_err(|_|"CALL_SERIALIZATION_FAILED".into())
    }
    pub async fn call_snapshot(&self)->Result<String,String> {
        self.ensure_open()?;
        let snapshot=self.calls.snapshot();
        if snapshot.phase=="ended"&&!snapshot.call_id.is_empty(){crate::home_feed::record_live_call(&self.chat.store,&snapshot).await?;}
        serde_json::to_string(&snapshot).map_err(|_|"CALL_SERIALIZATION_FAILED".into())
    }
    pub async fn control_call(&self,token:String,action:String)->Result<String,String> {
        self.ensure_open()?;
        let result=match action.as_str(){
            "hangup"=>self.calls.stop(&token).await?,
            "mute"=>self.calls.mute(&token,true).await?,
            "unmute"=>self.calls.mute(&token,false).await?,
            "reject"=>{let(client,_)=self.settings_client()?;self.calls.reject(&client,&token).await?},
            value if value.starts_with("rotate:")=>self.calls.orientation(&token,value[7..].parse::<u8>().map_err(|_|"INVALID_VIDEO_ORIENTATION")?).await?,
            _=>return Err("INVALID_CALL_ACTION".into()),
        };
        serde_json::to_string(&result).map_err(|_|"CALL_SERIALIZATION_FAILED".into())
    }
    pub fn push_call_audio(&self,token:String,data:Vec<u8>)->Result<(),String>{self.ensure_open()?;self.calls.push_audio(&token,&data)}
    pub fn pull_call_audio(&self,token:String)->Result<Vec<u8>,String>{self.ensure_open()?;self.calls.pull_audio(&token)}
    pub fn push_call_video(&self,token:String,data:Vec<u8>)->Result<(),String>{self.ensure_open()?;self.calls.push_video(&token,data)}
    pub fn pull_call_video(&self,token:String)->Result<Option<VideoFrame>,String>{self.ensure_open()?;self.calls.pull_video(&token)}
}

#[derive(Clone,Default,Serialize)]
#[serde(rename_all="camelCase")]
pub struct CallSnapshot {
    pub token:String,pub call_id:String,pub peer:String,pub title:String,pub phase:String,
    pub incoming:bool,pub video:bool,pub muted:bool,pub relay_ready:bool,
    pub error_code:String,pub started_at:i64,pub microphone_samples:u64,
    pub speaker_samples:u64,pub keyframe_requests:u32,
}
#[derive(Clone)]
struct Ports {
    microphone:Sender<Vec<i16>>,source:Receiver<Vec<i16>>,
    speaker:Sender<Vec<i16>>,playout:Receiver<Vec<i16>>,
    camera:Sender<Vec<u8>>,video_source:Receiver<Vec<u8>>,
    display:Sender<VideoFrame>,video_playout:Receiver<VideoFrame>,
    cancel:Sender<()>,cancelled:Receiver<()>,
}
impl Ports {
    fn new()->Self {
        let(microphone,source)=async_channel::bounded(8);let(speaker,playout)=async_channel::bounded(8);
        let(camera,video_source)=async_channel::bounded(3);let(display,video_playout)=async_channel::bounded(3);
        let(cancel,cancelled)=async_channel::bounded(1);
        Self{microphone,source,speaker,playout,camera,video_source,display,video_playout,cancel,cancelled}
    }
    fn close(&self){self.cancel.close();self.microphone.close();self.speaker.close();self.camera.close();self.display.close();}
}
#[derive(Default)]
struct State {
    snapshot:CallSnapshot,offer:Option<IncomingCall>,ports:Option<Ports>,handle:Option<Arc<CallHandle>>,pcm:Vec<i16>,starting:bool,
}
#[derive(Default)]
pub struct CallRuntime {state:Mutex<State>,operation:AsyncMutex<()>}
impl CallRuntime {
    pub fn new()->Arc<Self>{
        let runtime=Arc::new(Self::default());
        runtime.state.lock().unwrap_or_else(|e|e.into_inner()).snapshot.phase="idle".into();
        runtime
    }
    pub fn snapshot(&self)->CallSnapshot {self.state.lock().unwrap_or_else(|e|e.into_inner()).snapshot.clone()}
    pub fn prepare(&self,peer:String,video:bool,incoming:bool)->Result<CallSnapshot,String> {
        let mut state=self.state.lock().unwrap_or_else(|e|e.into_inner());
        if state.starting||state.handle.is_some(){return Err("CALL_ALREADY_ACTIVE".into());}
        let peer=if incoming {
            let offer=state.offer.as_ref().ok_or("CALL_NOT_RINGING")?;
            if offer.offline{return Err("CALL_NOT_RINGING".into());}offer.from.to_non_ad().to_string()
        }else{
            if state.offer.is_some(){return Err("CALL_ALREADY_ACTIVE".into());}
            let jid=peer.parse::<Jid>().map_err(|_|"INVALID_CALL_PEER")?.to_non_ad();
            if !jid.is_pn()&&!jid.is_lid(){return Err("INVALID_CALL_PEER".into());}jid.to_string()
        };
        if let Some(ports)=state.ports.take(){ports.close();}
        let call_id=if incoming {state.offer.as_ref().map(|row|row.action.call_id().to_owned()).unwrap_or_default()}else{String::new()};
        state.snapshot=CallSnapshot{token:format!("call-{:032x}",rand::random::<u128>()),call_id,peer,phase:"preparing".into(),incoming,video,..Default::default()};
        state.ports=Some(Ports::new());state.pcm.clear();Ok(state.snapshot.clone())
    }
    pub async fn start(self:&Arc<Self>,client:Arc<Client>,token:String)->Result<CallSnapshot,String> {
        let _guard=self.operation.lock().await;
        let(snapshot,ports,offer)={
            let mut state=self.state.lock().unwrap_or_else(|e|e.into_inner());
            if state.snapshot.token!=token{return Err("CALL_SESSION_CHANGED".into());}
            if state.starting||state.handle.is_some(){return Err("CALL_ALREADY_ACTIVE".into());}
            let ports=state.ports.clone().ok_or("CALL_MEDIA_NOT_PREPARED")?;
            state.starting=true;state.snapshot.phase="connecting".into();(state.snapshot.clone(),ports,state.offer.clone())
        };
        let peer=snapshot.peer.parse::<Jid>().map_err(|_|"INVALID_CALL_PEER")?;
        let establish=async {
            if snapshot.incoming {
                let offer=offer.as_ref().ok_or("CALL_NOT_RINGING")?;
                if snapshot.video {client.voip().accept(offer).audio(ports.source.clone(),ports.speaker.clone()).video(ports.video_source.clone(),ports.display.clone()).start().await.map_err(|_|"CALL_ACCEPT_FAILED")}
                else{client.voip().accept(offer).audio(ports.source.clone(),ports.speaker.clone()).start().await.map_err(|_|"CALL_ACCEPT_FAILED")}
            }else if snapshot.video {client.voip().call(&peer).audio(ports.source.clone(),ports.speaker.clone()).video(ports.video_source.clone(),ports.display.clone()).start().await.map_err(|_|"CALL_START_FAILED")}
            else{client.voip().call(&peer).audio(ports.source.clone(),ports.speaker.clone()).start().await.map_err(|_|"CALL_START_FAILED")}
        };
        let result=tokio::select! {
            _=ports.cancelled.recv()=>Err("CALL_CANCELLED"),
            result=tokio::time::timeout(std::time::Duration::from_secs(60),establish)=>result.unwrap_or(Err("CALL_SETUP_TIMEOUT")),
        };
        let handle=match result {
            Ok(handle)=>Arc::new(handle),Err(error)=>{
                let mut state=self.state.lock().unwrap_or_else(|e|e.into_inner());
                if state.snapshot.token==token {state.starting=false;state.snapshot.phase="ended".into();state.snapshot.error_code=error.into();if let Some(ports)=state.ports.take(){ports.close();}}
                return Err(error.into());
            }
        };
        let accepted={
            let mut state=self.state.lock().unwrap_or_else(|e|e.into_inner());
            if state.snapshot.token!=token||ports.cancelled.is_closed(){false}else{
                state.starting=false;state.snapshot.call_id=handle.call_id().to_owned();
                if state.snapshot.phase!="active" {state.snapshot.phase=if snapshot.incoming{"active"}else{"calling"}.into();}
                if snapshot.incoming&&state.snapshot.started_at==0{state.snapshot.started_at=crate::chat::now();}
                state.handle=Some(handle.clone());state.offer=None;true
            }
        };
        if !accepted {handle.hangup_local().await;return Err("CALL_SESSION_CHANGED".into());}
        let runtime=self.clone();let watched=handle.clone();
        tokio::spawn(async move{runtime.monitor(watched,ports,token).await;});
        Ok(self.snapshot())
    }
    async fn monitor(self:Arc<Self>,handle:Arc<CallHandle>,ports:Ports,token:String) {
        let mut events=handle.take_events();
        loop {
            let event=if let Some(events)=events.as_mut(){tokio::select!{
                _=ports.cancelled.recv()=>{handle.hangup_local().await;break;},
                _=handle.wait_ended()=>break,
                event=events.recv()=>match event{Ok(event)=>event,Err(_)=>break},
            }}else{handle.wait_ended().await;break;};
            let mut state=self.state.lock().unwrap_or_else(|e|e.into_inner());
            if state.snapshot.token!=token{break;}
            match event {
                CallEvent::RelayAllocated=>state.snapshot.relay_ready=true,
                CallEvent::VideoKeyframeNeeded=>state.snapshot.keyframe_requests=state.snapshot.keyframe_requests.saturating_add(1),
                CallEvent::RelayAllocateFailed(_)|CallEvent::RelayAllocateTimedOut|CallEvent::RelayReconnectTimedOut|CallEvent::MediaSetupFailed(_)=>{
                    state.snapshot.error_code="CALL_MEDIA_FAILED".into();ports.close();
                },
                CallEvent::AudioSilent{..}=>state.snapshot.error_code="CALL_AUDIO_SILENT".into(),
                _=>{},
            }
        }
        ports.close();let mut state=self.state.lock().unwrap_or_else(|e|e.into_inner());
        if state.snapshot.token==token {state.snapshot.phase="ended".into();state.handle=None;state.ports=None;state.pcm.clear();state.starting=false;}
    }
    pub async fn stop(self:&Arc<Self>,token:&str)->Result<CallSnapshot,String> {
        let handle={let mut state=self.state.lock().unwrap_or_else(|e|e.into_inner());
            if !token.is_empty()&&state.snapshot.token!=token{return Err("CALL_SESSION_CHANGED".into());}
            if let Some(ports)=state.ports.take(){ports.close();}state.offer=None;state.snapshot.phase="ended".into();state.pcm.clear();state.starting=false;state.handle.take()};
        if let Some(handle)=handle {
            let _=tokio::time::timeout(std::time::Duration::from_secs(8),handle.terminate()).await;
            handle.hangup_local().await;
        }Ok(self.snapshot())
    }
    pub fn stop_sync(self:&Arc<Self>,executor:&tokio::runtime::Handle) {
        let handle={let mut state=self.state.lock().unwrap_or_else(|e|e.into_inner());
            if let Some(ports)=state.ports.take(){ports.close();}state.offer=None;state.snapshot.phase="ended".into();state.pcm.clear();state.starting=false;state.handle.take()};
        if let Some(handle)=handle{executor.spawn(async move{handle.hangup_local().await;});}
    }
    pub async fn mute(&self,token:&str,muted:bool)->Result<CallSnapshot,String> {
        let handle={let state=self.state.lock().unwrap_or_else(|e|e.into_inner());if state.snapshot.token!=token{return Err("CALL_SESSION_CHANGED".into());}state.handle.clone().ok_or("CALL_NOT_ACTIVE")?};
        handle.set_muted(muted).await.map_err(|_|"CALL_MUTE_FAILED")?;
        let mut state=self.state.lock().unwrap_or_else(|e|e.into_inner());if state.snapshot.token!=token{return Err("CALL_SESSION_CHANGED".into());}state.snapshot.muted=muted;Ok(state.snapshot.clone())
    }
    pub async fn orientation(&self,token:&str,orientation:u8)->Result<CallSnapshot,String> {
        if orientation>3{return Err("INVALID_VIDEO_ORIENTATION".into());}
        let handle={let state=self.state.lock().unwrap_or_else(|e|e.into_inner());if state.snapshot.token!=token{return Err("CALL_SESSION_CHANGED".into());}state.handle.clone().ok_or("CALL_NOT_ACTIVE")?};
        handle.set_video_orientation(orientation).await.map_err(|_|"CALL_VIDEO_ORIENTATION_FAILED")?;Ok(self.snapshot())
    }
    pub fn push_audio(&self,token:&str,data:&[u8])->Result<(),String> {
        if data.len()%2!=0||data.len()>65536{return Err("INVALID_CALL_AUDIO".into());}
        let mut state=self.state.lock().unwrap_or_else(|e|e.into_inner());if state.snapshot.token!=token{return Err("CALL_SESSION_CHANGED".into());}
        let ports=state.ports.clone().ok_or("CALL_NOT_ACTIVE")?;
        state.pcm.extend(data.chunks_exact(2).map(|v|i16::from_le_bytes([v[0],v[1]])));
        while state.pcm.len()>=960 {let frame=state.pcm.drain(..960).collect::<Vec<_>>();if ports.microphone.try_send(frame).is_ok(){state.snapshot.microphone_samples=state.snapshot.microphone_samples.saturating_add(960);}}
        Ok(())
    }
    pub fn pull_audio(&self,token:&str)->Result<Vec<u8>,String> {
        let mut state=self.state.lock().unwrap_or_else(|e|e.into_inner());if state.snapshot.token!=token{return Err("CALL_SESSION_CHANGED".into());}
        let ports=state.ports.clone().ok_or("CALL_NOT_ACTIVE")?;let mut bytes=Vec::new();
        for _ in 0..8{let Ok(frame)=ports.playout.try_recv()else{break;};state.snapshot.speaker_samples=state.snapshot.speaker_samples.saturating_add(frame.len() as u64);for sample in frame{bytes.extend_from_slice(&sample.to_le_bytes());}}
        Ok(bytes)
    }
    pub fn push_video(&self,token:&str,data:Vec<u8>)->Result<(),String> {
        if data.len()>2*1024*1024||data.len()<4||!(data.starts_with(&[0,0,0,1])||data.starts_with(&[0,0,1])){return Err("INVALID_CALL_VIDEO".into());}
        let state=self.state.lock().unwrap_or_else(|e|e.into_inner());if state.snapshot.token!=token{return Err("CALL_SESSION_CHANGED".into());}
        state.ports.as_ref().ok_or("CALL_NOT_ACTIVE")?.camera.try_send(data).map_err(|_|"CALL_VIDEO_BACKPRESSURE".into())
    }
    pub fn pull_video(&self,token:&str)->Result<Option<VideoFrame>,String> {
        let state=self.state.lock().unwrap_or_else(|e|e.into_inner());if state.snapshot.token!=token{return Err("CALL_SESSION_CHANGED".into());}
        Ok(state.ports.as_ref().ok_or("CALL_NOT_ACTIVE")?.video_playout.try_recv().ok())
    }
    pub fn event(&self,event:&Event) {
        if let Event::CallEndedElsewhere(call) = event {
            let mut state = self.state.lock().unwrap_or_else(|e| e.into_inner());
            if state.snapshot.incoming
                && !call.call_id.is_empty()
                && state.snapshot.call_id == call.call_id
                && state.handle.is_none()
            {
                if let Some(ports) = state.ports.take() {
                    ports.close();
                }
                *state = State {
                    snapshot: CallSnapshot { phase: "idle".into(), ..Default::default() },
                    ..Default::default()
                };
            }
            return;
        }
        let Event::IncomingCall(call)=event else{return;};
        let call_id = call.action.call_id();
        if call_id.is_empty() {
            return;
        }
        let mut state=self.state.lock().unwrap_or_else(|e|e.into_inner());
        if state.snapshot.call_id==call_id&&state.offer.is_some(){
            if matches!(call.action,CallAction::Offer{..}){return;}
        }
        match &call.action {
            CallAction::Offer{is_video,..} if !call.offline&&state.handle.is_none()&&!state.starting&&state.ports.is_none()=>{
                state.snapshot=CallSnapshot{token:format!("call-{:032x}",rand::random::<u128>()),call_id:call_id.into(),peer:call.from.to_non_ad().to_string(),title:call.notify.clone().unwrap_or_default(),phase:"ringing".into(),incoming:true,video:*is_video,..Default::default()};state.offer=Some((**call).clone());
            },
            CallAction::Accept { .. } if !state.snapshot.incoming => {
                let matches_handle = state.handle.is_some() && state.snapshot.call_id == call_id;
                let matches_connecting = state.starting
                    && state.snapshot.phase == "connecting"
                    && state.snapshot.peer == call.from.to_non_ad().to_string();
                if matches_handle || matches_connecting {
                    state.snapshot.phase = "active".into();
                    if state.snapshot.started_at == 0 {
                        state.snapshot.started_at = crate::chat::now();
                    }
                }
            },
            CallAction::Terminate{..}|CallAction::Reject{..} if state.snapshot.call_id==call_id&&state.handle.is_none()=>{
                state.snapshot.phase="ended".into();state.offer=None;if let Some(ports)=state.ports.as_ref(){ports.close();}
            },_=>{},
        }
    }
    pub async fn reject(&self,client:&Client,token:&str)->Result<CallSnapshot,String> {
        let offer={let state=self.state.lock().unwrap_or_else(|e|e.into_inner());if state.snapshot.token!=token{return Err("CALL_SESSION_CHANGED".into());}state.offer.clone().ok_or("CALL_NOT_RINGING")?};
        tokio::time::timeout(std::time::Duration::from_secs(8),client.voip().reject(&offer)).await.map_err(|_|"CALL_REJECT_FAILED")?.map_err(|_|"CALL_REJECT_FAILED")?;
        let mut state=self.state.lock().unwrap_or_else(|e|e.into_inner());if state.snapshot.token==token{state.offer=None;state.snapshot.phase="ended".into();if let Some(ports)=state.ports.take(){ports.close();}state.starting=false;}Ok(state.snapshot.clone())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use whatsapp_rust::wacore::stanza::call::parse_call_stanza;
    use whatsapp_rust::wacore::types::call::{CallEndedElsewhere, ElsewhereOutcome};
    use whatsapp_rust::wacore_binary::builder::NodeBuilder;

    const PEER: &str = "15551234567@s.whatsapp.net";

    fn signal(action: &'static str, call_id: &str) -> Event {
        let node = NodeBuilder::new("call")
            .attr("from", PEER)
            .attr("id", "test-stanza")
            .attr("t", "1766847151")
            .children([NodeBuilder::new(action)
                .attr("call-id", call_id)
                .attr("call-creator", PEER)
                .build()])
            .build();
        Event::IncomingCall(Box::new(parse_call_stanza(&node.as_node_ref()).unwrap().unwrap()))
    }

    #[test]
    fn accept_signal_does_not_activate_an_unanswered_or_ended_incoming_call() {
        let runtime = CallRuntime::new();
        runtime.event(&signal("offer", "incoming"));
        runtime.event(&signal("accept", "incoming"));
        assert_eq!(runtime.snapshot().phase, "ringing");
        assert_eq!(runtime.snapshot().started_at, 0);

        runtime.event(&signal("terminate", "incoming"));
        runtime.event(&signal("accept", "incoming"));
        assert_eq!(runtime.snapshot().phase, "ended");
    }

    #[test]
    fn call_ended_elsewhere_cancels_only_the_matching_incoming_setup() {
        let runtime = CallRuntime::new();
        runtime.event(&signal("offer", "incoming"));
        let prepared = runtime.prepare(String::new(), false, true).unwrap();
        let ports = runtime.state.lock().unwrap().ports.clone().unwrap();
        let elsewhere = |call_id: &str| Event::CallEndedElsewhere(CallEndedElsewhere::new(
            PEER.parse().unwrap(),
            call_id.into(),
            "2026-11-16T00:00:00Z".parse().unwrap(),
            ElsewhereOutcome::Accepted,
        ));

        runtime.event(&elsewhere("unrelated"));
        assert_eq!(runtime.snapshot().token, prepared.token);
        assert!(!ports.cancelled.is_closed());

        runtime.event(&elsewhere("incoming"));
        runtime.event(&signal("terminate", "incoming"));
        runtime.event(&signal("accept", "incoming"));
        assert_eq!(runtime.snapshot().phase, "idle");
        assert!(runtime.snapshot().token.is_empty());
        assert!(ports.cancelled.is_closed());
        assert!(runtime.prepare(PEER.into(), false, false).is_ok());
    }

    #[test]
    fn callee_accept_can_arrive_before_the_outgoing_call_handle() {
        let runtime = CallRuntime::new();
        runtime.prepare(PEER.into(), false, false).unwrap();
        {
            let mut state = runtime.state.lock().unwrap();
            state.starting = true;
            state.snapshot.phase = "connecting".into();
        }
        runtime.event(&signal("accept", "outgoing"));
        assert_eq!(runtime.snapshot().phase, "active");
        assert!(runtime.snapshot().started_at > 0);
    }

    #[test]
    fn call_media_is_bounded_frame_correct_and_fenced_by_the_prepared_session() {
        let runtime=CallRuntime::new();
        assert!(runtime.prepare("status@broadcast".into(),false,false).is_err());
        assert!(runtime.prepare(String::new(),false,true).is_err());
        let first=runtime.prepare("15551234567@s.whatsapp.net".into(),false,false).unwrap();
        assert_eq!(first.phase,"preparing");assert!(first.call_id.is_empty());assert!(!first.relay_ready);
        let samples=(0..960).map(|n|n as i16).collect::<Vec<_>>();
        let bytes=samples.iter().flat_map(|sample|sample.to_le_bytes()).collect::<Vec<_>>();
        runtime.push_audio(&first.token,&bytes[..1000]).unwrap();
        assert!(runtime.state.lock().unwrap().ports.as_ref().unwrap().source.try_recv().is_err());
        runtime.push_audio(&first.token,&bytes[1000..]).unwrap();
        let ports=runtime.state.lock().unwrap().ports.clone().unwrap();
        assert_eq!(ports.source.try_recv().unwrap(),samples);
        ports.speaker.try_send(samples).unwrap();assert_eq!(runtime.pull_audio(&first.token).unwrap(),bytes);
        assert!(runtime.push_audio(&first.token,&[1]).is_err());
        assert!(runtime.push_video(&first.token,vec![1,2,3,4]).is_err());
        for _ in 0..20{runtime.push_audio(&first.token,&bytes).unwrap();}
        assert_eq!(ports.source.len(),8);
        let second=runtime.prepare("15557654321@s.whatsapp.net".into(),false,false).unwrap();
        assert_ne!(first.token,second.token);assert!(ports.source.is_closed());
        assert!(runtime.push_audio(&first.token,&bytes).is_err());assert!(runtime.pull_audio(&first.token).is_err());
        assert_eq!(runtime.snapshot().microphone_samples,0);
    }
}
