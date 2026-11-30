import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';
const require = createRequire(import.meta.url);
const ts = require(process.env.WHARMONY_TYPESCRIPT_PATH || 'D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const file = fileURLToPath(new URL('../entry/src/main/ets/services/NotificationSettingsService.ets', import.meta.url));
const compiled = ts.transpileModule(readFileSync(file,'utf8'), { fileName:file, compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true });
assert(!compiled.diagnostics?.some(item=>item.category===ts.DiagnosticCategory.Error));
const base = fields => ({version:2,enabled:true,preview:true,direct:true,groups:true,...fields});
const event = fields => ({id:'13',chatId:'chat@lid',title:'Actual sender',body:'Actual body',kind:'text',timestamp:100,...fields});
const plain = value=>JSON.parse(JSON.stringify(value));
function harness(initial) {
  const state = {cache:initial,disk:initial,queue:[event()],published:[],acks:[],permitted:true,flushFailures:0,publishFailures:0,getHook:null,permitHook:null,targetHook:null,timers:0,api26:true,settingsWithResult:0,legacySettings:0,avatarAvailable:false,avatarFailure:false,avatarHook:null,avatarRequests:[],avatarReleases:0};
  const exports={};
  const api={ getNotificationEvents:async()=>{if(state.getHook)await state.getHook();return JSON.stringify(state.queue);},
    acknowledgeNotifications:async ids=>{const values=JSON.parse(ids);state.acks.push(...values);state.queue=state.queue.filter(row=>!values.includes(row.id));} };
  const manager={SlotType:{SOCIAL_COMMUNICATION:1},ContentType:{NOTIFICATION_CONTENT_BASIC_TEXT:0},
    isNotificationEnabled:async()=>{if(state.permitHook)await state.permitHook();return state.permitted;},
    publish:async request=>{state.published.push(plain(request));if(state.publishFailures-->0)throw Error('fixture publish failed');},
    requestEnableNotification:async()=>{state.permitted=true;},openNotificationSettingsWithResult:async()=>{state.settingsWithResult++;state.permitted=false;},
    openNotificationSettings:async()=>{state.legacySettings++;state.permitted=false;}};
  const prefs={getSync:(_,fallback)=>state.cache??fallback,putSync:(_,value)=>{state.cache=value;},flushSync:()=>{if(state.flushFailures-->0)throw Error('fixture disk failed');state.disk=state.cache;}};
  vm.runInNewContext(compiled.outputText,{exports,require:name=>{
    if(name==='wa_native')return api;
    if(name==='./NotificationAvatarService')return {notificationAvatar:async chat=>{
      state.avatarRequests.push(chat);if(state.avatarHook)await state.avatarHook();if(state.avatarFailure)throw Error('photo unavailable');
      return state.avatarAvailable?{fixturePhoto:chat,release:async()=>state.avatarReleases++}:null;
    }};
    if(name==='../models/ChatModels')return {messagePlaceholder:kind=>({id:'message_'+kind})};
    if(name==='@kit.NotificationKit')return {notificationManager:manager};
    if(name==='@kit.BasicServicesKit')return {deviceInfo:{apiAvailable:version=>{assert.equal(version,'26.0.0');return state.api26;}}};
    if(name==='@kit.ArkData')return {preferences:{getPreferencesSync:()=>prefs}};
    if(name==='@kit.AbilityKit')return {wantAgent:{getWantAgent:async info=>{if(state.targetHook)await state.targetHook();return {fixtureTarget:info};},OperationType:{START_ABILITY:1},WantAgentFlags:{UPDATE_PRESENT_FLAG:1}}};
    throw Error(name);
  },$r:name=>({id:name}),setInterval:()=>++state.timers,clearInterval:()=>state.timers--,Number},{filename:file});
  const service=exports.notificationSettingsService;
  const context={abilityInfo:{bundleName:'com.wharmony.fixture'},resourceManager:{getStringSync:id=>id.endsWith('brand_name')?'Wharmony':id.endsWith('notification_test_body')?'Explicit test':id.startsWith('message_')?'['+id.slice(8)+']':'New message'}};
  service.initialize(context);service.setLinked(true);
  return {state,service};
}
test('publish failure keeps durable event and retries the same ID before acknowledgment',async()=>{
  const {state,service}=harness();state.publishFailures=1;
  await service.deliver();assert.deepEqual(state.acks,[]);assert.equal(state.queue.length,1);
  await service.deliver();assert.deepEqual(state.acks,['13']);assert.equal(state.queue.length,0);
  assert.deepEqual(state.published.map(row=>row.id),[13,13]);
  assert(state.published.every(row=>row.isAlertOnce && row.wantAgent.fixtureTarget.wants[0].abilityName==='EntryAbility'));
  assert.equal(state.published[0].content.normal.title,'Actual sender');assert.equal(state.published[0].content.normal.text,'Actual body');
  await service.deliver();assert.equal(state.published.length,2);
});
test('preview preference shows actual message text and media gets its localized kind without private contents',async()=>{
  const {state,service}=harness();service.save(base({preview:true}));
  await service.deliver();assert.deepEqual(state.published[0].content.normal,{title:'Actual sender',text:'Actual body'});
  state.queue=[event({id:'14',kind:'view_once',body:'must not display'})];await service.deliver();
  assert.equal(state.published[1].content.normal.text,'[view_once]');
  service.save(base({preview:false}));state.queue=[event({id:'15'})];await service.deliver();
  assert.deepEqual(state.published[2].content.normal,{title:'Wharmony',text:'New message'});
  assert.equal(state.avatarRequests.length,2);
});
test('disabled settings, denied system permission and active chat consume without publishing',async()=>{
  for(const option of ['all','group','direct','permission','active']){
    const {state,service}=harness();
    if(option==='all')service.save(base({enabled:false}));
    if(option==='group'){service.save(base({groups:false}));state.queue=[event({chatId:'group@g.us'})];}
    if(option==='direct')service.save(base({direct:false}));
    if(option==='permission')state.permitted=false;
    if(option==='active')service.setActiveChat('chat@lid');
    await service.deliver();assert.equal(state.published.length,0,option);assert.deepEqual(state.acks,['13'],option);
  }
});
test('preference or account lifecycle changes fence an outstanding read before publication/ack',async()=>{
  for(const change of ['save','stop','unlink']){
    const {state,service}=harness();let resume;state.getHook=()=>new Promise(resolve=>{resume=resolve;});
    const pending=service.deliver();await Promise.resolve();
    if(change==='save')service.save(base({enabled:false}));if(change==='stop')service.stop();if(change==='unlink')service.setLinked(false);
    resume();await pending;assert.equal(state.published.length,0);assert.deepEqual(state.acks,[]);
    state.getHook=null;if(change==='save'){await service.deliver();assert.deepEqual(state.acks,['13']);}
  }
});
test('only one delivery loop runs; stop during permission read cannot publish or acknowledge',async()=>{
  const {state,service}=harness();let resume;state.permitHook=()=>new Promise(resolve=>{resume=resolve;});
  const pending=service.deliver();while(!resume)await Promise.resolve();
  await service.deliver();service.stop();resume();await pending;assert.equal(state.published.length,0);assert.deepEqual(state.acks,[]);
});
test('flush rollback keeps the actual consumer preferences and later saves isolated',()=>{
  const {state,service}=harness(JSON.stringify(base()));state.flushFailures=1;
  assert.throws(()=>service.save(base({preview:false})),/SAVE_FAILED/);assert.equal(service.snapshot().preview,true);
  assert.deepEqual(JSON.parse(state.disk),base());service.save(base({groups:false}));assert.deepEqual(JSON.parse(state.disk),base({groups:false}));
  const value=service.snapshot();value.preview=false;assert.equal(service.snapshot().preview,true);
  state.flushFailures=2;assert.throws(()=>service.save(base({enabled:false})),/RECOVERY_REQUIRED/);
});
test('a privacy preference change during WantAgent creation prevents stale preview publication',async()=>{
 const {state,service}=harness(JSON.stringify(base({preview:true})));let resume;
 state.targetHook=()=>new Promise(resolve=>{resume=resolve;});
 const pending=service.deliver();while(!resume)await Promise.resolve();
 service.save(base({preview:false}));resume();await pending;
 assert.equal(state.published.length,0);assert.deepEqual(state.acks,[]);
 state.targetHook=null;await service.deliver();assert.equal(state.published[0].content.normal.text,'New message');
});
test('permission and explicit test operations use system APIs and cannot be mistaken for chat delivery',async()=>{
  const {state,service}=harness();state.permitted=false;await assert.rejects(service.testNotification(),/PERMISSION_REQUIRED/);
  assert.equal(await service.requestPermission(),true);await service.testNotification();
  assert.equal(state.published[0].id,2147483000);assert.equal(state.published[0].content.normal.text,'Explicit test');assert.deepEqual(state.acks,[]);
  assert.equal(await service.openSystemSettings(),false);
  assert.equal(state.settingsWithResult,1);assert.equal(state.legacySettings,0);
});
test('API 24 uses the supported notification settings entry and reads actual permission without calling API 26',async()=>{
  const {state,service}=harness();state.api26=false;
  assert.equal(await service.openSystemSettings(),false);
  assert.equal(state.legacySettings,1);assert.equal(state.settingsWithResult,0);assert.equal(state.published.length,0);assert.deepEqual(state.acks,[]);
});
test('fresh and legacy settings enable previews, v2 preserves an explicit hidden-preview choice, unlinked never reads',async()=>{
  assert.equal(harness(JSON.stringify(base({version:1,preview:false}))).service.snapshot().preview,true);
  assert.equal(harness(JSON.stringify(base({preview:false}))).service.snapshot().preview,false);
  for(const initial of ['broken',JSON.stringify(base({preview:'true'}))]){
    const {service,state}=harness(initial);assert.equal(service.snapshot().preview,true);service.setLinked(false);
    state.getHook=()=>{throw Error('must not pull');};await service.deliver();assert.deepEqual(state.acks,[]);assert.equal(state.published.length,0);
  }
});

test('real contact bitmap accompanies text and is released after publish; photo errors still deliver text',async()=>{
 for(const failure of [false,true]){
  const {state,service}=harness();state.avatarAvailable=true;state.avatarFailure=failure;
  await service.deliver();assert.deepEqual(state.acks,['13']);assert.deepEqual(state.avatarRequests,['chat@lid']);
  assert.equal(state.published[0].content.normal.text,'Actual body');
  assert.equal(state.published[0].largeIcon?.fixturePhoto,failure?undefined:'chat@lid');
  assert.equal(state.avatarReleases,failure?0:1);
 }
 const {state,service}=harness();state.avatarAvailable=true;state.publishFailures=1;
 await service.deliver();assert.deepEqual(state.acks,[]);assert.equal(state.avatarReleases,1);
});

test('privacy/account/active-chat changes while a photo loads prevent stale notification and release its pixels',async()=>{
 for(const change of ['privacy','unlink','active']){
  const {state,service}=harness();state.avatarAvailable=true;let resume;
  state.avatarHook=()=>new Promise(resolve=>{resume=resolve;});
  const pending=service.deliver();while(!resume)await Promise.resolve();
  if(change==='privacy')service.save(base({preview:false}));
  if(change==='unlink')service.setLinked(false);
  if(change==='active')service.setActiveChat('chat@lid');
  resume();await pending;assert.deepEqual(state.acks,[]);assert.equal(state.published.length,0);assert.equal(state.avatarReleases,1);
 }
});
test('notification ID rollover never produces an invalid zero or stalls subsequent events',async()=>{
 const {state,service}=harness();state.queue=[event({id:'2000000000'}),event({id:'2000000001'})];
 await service.deliver();assert.deepEqual(state.published.map(row=>row.id),[2000000000,1]);assert.deepEqual(state.acks,['2000000000','2000000001']);
});

test('an open old LID thread suppresses notifications after the Rust store merges it into its PN address',async()=>{
 const {state,service}=harness();service.setActiveChat('old@lid');state.queue=[event({chatId:'12025550123@s.whatsapp.net',aliases:'old@lid'})];
 await service.deliver();assert.equal(state.published.length,0);assert.deepEqual(state.acks,['13']);assert.deepEqual(state.avatarRequests,[]);
});
