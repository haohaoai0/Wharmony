import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
const require=createRequire(import.meta.url);
const ts=require('D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const compile=path=>ts.transpileModule(readFileSync(new URL(path,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
const empty=()=>({token:'',callId:'',peer:'',title:'',phase:'idle',incoming:false,video:false,muted:false,relayReady:false,errorCode:'',startedAt:0,microphoneSamples:0,speakerSamples:0,keyframeRequests:0});
const turn=()=>new Promise(resolve=>setImmediate(resolve));
function deferred(){let resolve,reject;const promise=new Promise((yes,no)=>{resolve=yes;reject=no;});return{promise,resolve,reject};}
function harness(){
 const state={foreground:true,events:[],observers:[],native:empty(),prepare:null,audio:null,snapshot:null,failAudio:false,failVideo:false,attach:false,storage:[]};
 let service;
 class Audio {
  async open(context,token){state.events.push('audio.open');if(state.attach){service.attachVideoSurface(token,'100',false);service.attachVideoSurface(token,'101',true);}if(state.failAudio)throw Error('CALL_AUDIO_SETUP_FAILED');if(state.audio)await state.audio.promise;}
  async close(){state.events.push('audio.close');}
 }
 class Video {async open(){state.events.push('video.open');if(state.failVideo)throw Error('CALL_VIDEO_UNSUPPORTED');}async close(){state.events.push('video.close');}async requestKeyframe(){}orientation(){return 1;}}
 const native={
  async prepareCall(peer,video,incoming){state.events.push('prepare');if(state.prepare)await state.prepare.promise;state.native={...empty(),token:'session-1',peer,video,incoming,phase:'preparing'};return JSON.stringify(state.native);},
  async startCall(token){state.events.push('start');state.native={...state.native,token,phase:'calling',callId:'actual-call-id'};return JSON.stringify(state.native);},
  async getCallSnapshot(){return state.snapshot?state.snapshot.promise:JSON.stringify(state.native);},
  async controlCall(token,action){state.events.push(action);state.native={...state.native,token,phase:action==='mute'||action==='unmute'?state.native.phase:'ended',muted:action==='mute'};return JSON.stringify(state.native);}
 };
 const exports={};
 vm.runInNewContext(compile('../entry/src/main/ets/services/CallService.ets'),{exports,require:name=>{
  if(name==='wa_native')return native;
  if(name==='@kit.AudioKit')return{audio:{CommunicationDeviceType:{SPEAKER:2},getAudioManager:()=>({getRoutingManager:()=>({setCommunicationDevice:async(type,enabled)=>state.events.push('speaker:'+enabled)})})}};
  if(name.endsWith('CallModels'))return{emptyCallSnapshot:empty};
  if(name.endsWith('CallAudioHost'))return{CallAudioHost:Audio};
  if(name.endsWith('CallVideoHost'))return{CallVideoHost:Video};
  if(name.endsWith('WaEngineService'))return{waEngineService:{isForeground:()=>state.foreground,observeForeground:fn=>{state.observers.push(fn);return state.observers.length;},removeForegroundObserver(){}}};
  throw Error(name);
 },AppStorage:{setOrCreate:(key,value)=>state.storage.push(value)},setInterval:()=>1,clearInterval(){},setTimeout,$r:key=>key});
 service=new exports.CallService();service.initialize({});service.setLinked(true);
 return{state,service,callFailure:exports.callFailure};
}
test('a device without a video encoder releases media before any remote video offer',async()=>{
 const{state,service,callFailure}=harness();await turn();state.attach=true;state.failVideo=true;
 await assert.rejects(service.place('15551234567@s.whatsapp.net',true),/CALL_VIDEO_UNSUPPORTED/);
 assert(!state.events.includes('start'));assert(state.events.includes('hangup'));
 assert.equal(service.snapshot().phase,'ended');assert.equal(service.snapshot().errorCode,'CALL_VIDEO_UNSUPPORTED');
 assert.equal(callFailure(service.snapshot().errorCode),'app.string.call_video_unavailable');await service.release();
});
test('microphone failure releases platform resources and never starts a remote call',async()=>{
 const{state,service}=harness();await turn();state.failAudio=true;
 await assert.rejects(service.place('15551234567@s.whatsapp.net'),/CALL_AUDIO_SETUP_FAILED/);
 assert(!state.events.includes('start'));assert(state.events.includes('hangup'));
 assert.equal(service.snapshot().phase,'ended');assert.equal(service.snapshot().relayReady,false);
 assert(state.events.filter(value=>value==='audio.close').length>0);await service.release();
});
test('hanging up while microphone permission is pending fences the late setup',async()=>{
 const{state,service}=harness();await turn();state.audio=deferred();
 const pending=service.place('15551234567@s.whatsapp.net');const observed=assert.rejects(pending,/CALL_SESSION_CHANGED/);await turn();
 assert.equal(service.snapshot().phase,'preparing');await service.hangup();state.audio.resolve();await observed;
 assert(!state.events.includes('start'));assert.equal(service.snapshot().phase,'ended');await service.release();
});
test('an account change cannot publish a late preparation or start media for the previous account',async()=>{
 const{state,service}=harness();await turn();state.prepare=deferred();
 const pending=service.place('15551234567@s.whatsapp.net');const observed=assert.rejects(pending,/CALL_SESSION_CHANGED/);await turn();
 service.setLinked(false);state.prepare.resolve();await observed;
 assert.equal(service.snapshot().phase,'idle');assert(!state.events.includes('start'));assert(!state.events.includes('audio.open'));await service.release();
});
test('a delayed incoming-call poll cannot survive account detachment',async()=>{
 const{state,service}=harness();await turn();state.snapshot=deferred();
 const pending=service.refresh();service.setLinked(false);
 state.snapshot.resolve(JSON.stringify({...empty(),token:'old-offer',phase:'ringing',incoming:true}));await pending;
 assert.equal(service.snapshot().phase,'idle');await service.release();
});
test('an incoming call ending elsewhere fences pending microphone setup',async()=>{
 const{state,service}=harness();await turn();
 state.native={...empty(),token:'incoming-1',peer:'15551234567@s.whatsapp.net',phase:'ringing',incoming:true};
 await service.refresh();state.audio=deferred();
 const pending=service.accept();const observed=assert.rejects(pending,/CALL_SESSION_CHANGED/);await turn();
 assert.equal(service.snapshot().phase,'preparing');
 state.native=empty();await service.refresh();
 state.audio.resolve();await observed;
 assert.equal(service.snapshot().phase,'idle');assert(!state.events.includes('start'));await service.release();
});
test('video capture and rendering surfaces are prepared before sending the video offer',async()=>{
 const{state,service}=harness();await turn();state.attach=true;
 await service.place('15551234567@s.whatsapp.net',true);
 assert(state.events.indexOf('audio.open')<state.events.indexOf('video.open'));
 assert(state.events.indexOf('video.open')<state.events.indexOf('start'));assert.equal(service.snapshot().video,true);
 assert.equal(service.snapshot().relayReady,false);await service.release();
});
test('backgrounding declines a ringing offer and releases media; it does not leave a silent active call',async()=>{
 const{state,service}=harness();await turn();state.native={...empty(),token:'incoming-1',peer:'15551234567@s.whatsapp.net',phase:'ringing',incoming:true};
 await service.refresh();state.foreground=false;state.observers[0](false);await turn();
 assert(state.events.includes('reject'));assert(state.events.includes('hangup'));assert.equal(service.snapshot().phase,'ended');await service.release();
});
