import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
const require=createRequire(import.meta.url);
const ts=require('D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const compile=(file,name,cut)=>{
  const original=readFileSync(new URL(file,import.meta.url),'utf8').replace(/\r\n/g,'\n');
  const source=original.slice(0,original.indexOf(cut)).replace('export struct '+name,'export class '+name)+'\n}\n';
  const result=ts.transpileModule(source,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true},reportDiagnostics:true});
  assert(!result.diagnostics?.some(row=>row.category===ts.DiagnosticCategory.Error));return result.outputText;
};
const panelSource=compile('../entry/src/main/ets/components/HomeFeedPanel.ets','HomeFeedPanel','  @Builder');
const editorSource=compile('../entry/src/main/ets/components/HomeEditorPage.ets','HomeEditorPage','  build() {');
function deferred(){let resolve;const promise=new Promise(done=>{resolve=done;});return{promise,resolve};}
const feed=items=>({items,nextCursor:'',revision:'1',cached:false,errorCode:''});
function harness(editor=false){
  const state={calls:[],actions:[],foreground:true,observers:[],removed:[],timers:[],next:0,response:feed([]),pending:null,result:{state:'confirmed',resourceId:'real-result',errorCode:''}};
  const engine={isForeground:()=>state.foreground,observeForeground:fn=>{state.observers.push(fn);return state.observers.length;},removeForegroundObserver:id=>state.removed.push(id)};
  const service={feed:async(...args)=>{state.calls.push(args);return state.pending?.promise??state.response;},operation:()=>'home-operation-'+(++state.next),
    action:async(...args)=>{state.actions.push(args);if(state.actionError)throw state.actionError;return state.result;},sendMedia:async(...args)=>{state.actions.push(['media',...args]);return state.result;}};
  const exports={};
  vm.runInNewContext(editor?editorSource:panelSource,{exports,require:name=>{
    if(name.endsWith('HomeFeedService'))return{homeFeedService:service,homeFailure:code=>code};
    if(name.endsWith('WaEngineService'))return{waEngineService:engine};
    if(name.endsWith('HomeFeedModels'))return{emptyHomeOptions:()=>({parent:'',description:'',recipients:[],messageId:'',serverId:'',color:0,audienceToken:''})};
    if(name.endsWith('WharmonyChrome'))return{ChromeMetrics:class{load(){}}};
    if(name.endsWith('ChatModels'))return{shortTime:()=>'',messagePlaceholder:()=>''};
    if(name.endsWith('AccountSettingsService'))return{accountSettingsService:{audience:async()=>({observed:true,editable:true,token:'audience-v1'})}};
    if(name.endsWith('ChatContentService'))return{chooseChatAttachment:async()=>null};
    throw Error('Unexpected dependency '+name);
  },Component:value=>value,Prop:()=>()=>{},Watch:()=>()=>{},State:()=>{},StorageProp:()=>()=>{},Scroller:class{},$r:id=>({id}),
  setInterval:fn=>{state.timers.push(fn);return state.timers.length;},clearInterval:()=>{}});
  const instance=editor?new exports.HomeEditorPage():new exports.HomeFeedPanel();
  instance.getUIContext=()=>({getHostContext:()=>({})});return{state,instance};
}
test('preview and unlinked home tabs cannot query, create or populate fake remote content',async()=>{
  const{state,instance}=harness();instance.preview=true;instance.linked=true;instance.aboutToAppear();await Promise.resolve();
  assert.equal(state.calls.length,0);assert.equal(instance.items.length,0);
  instance.preview=false;instance.linked=false;instance.changed();assert.equal(state.calls.length,0);
  instance.aboutToDisappear();assert.deepEqual(state.removed,[1]);
});
test('a hidden tab or account revocation fences the late private feed and stops polling',async()=>{
  const{state,instance}=harness();instance.section='communities';instance.linked=true;state.pending=deferred();instance.aboutToAppear();
  instance.active=false;instance.changed();state.pending.resolve(feed([{id:'old-account-community'}]));
  await new Promise(resolve=>setImmediate(resolve));assert.equal(instance.items.length,0);assert.equal(instance.timer,-1);
  instance.active=true;state.pending=null;state.response=feed([{id:'current-community'}]);instance.changed();
  await new Promise(resolve=>setImmediate(resolve));assert.equal(instance.items[0].id,'current-community');
  instance.linked=false;instance.changed();assert.equal(instance.items.length,0);instance.aboutToDisappear();
});
test('home refresh retains real cached rows while exposing the actual read failure',async()=>{
  const{state,instance}=harness();instance.section='communities';instance.linked=true;
  state.response={...feed([{id:'cached-real-community'}]),cached:true,errorCode:'ACCOUNT_OFFLINE'};instance.aboutToAppear();
  await new Promise(resolve=>setImmediate(resolve));assert.equal(instance.items[0].id,'cached-real-community');assert.equal(instance.errorCode,'ACCOUNT_OFFLINE');
  instance.aboutToDisappear();
});
test('uncertain non-idempotent creation cannot be resent by another submit click',async()=>{
  const{state,instance}=harness(true);instance.aboutToAppear();instance.visible=true;instance.body='Community';
  state.result={state:'unknown',resourceId:'',errorCode:'COMMUNITY_CREATE_UNCONFIRMED'};
  await instance.submit();await instance.submit();assert.equal(state.actions.length,1);assert.equal(instance.frozen(),true);
});
test('status publication keeps explicit recipients and the synced audience token',async()=>{
  const{state,instance}=harness(true);instance.aboutToAppear();instance.visible=true;instance.action='status_post';
  instance.body='Private status';instance.audienceToken='audience-v1';instance.recipients=[{id:'15551234567@s.whatsapp.net',kind:'direct',title:'Selected contact'}];
  await instance.submit();const action=state.actions[0];assert.equal(action[0],'status_post');assert.deepEqual(Array.from(action[3].recipients),['15551234567@s.whatsapp.net']);assert.equal(action[3].audienceToken,'audience-v1');
});

test('an attachment can be published without a text body, while an uncertain media send remains frozen',async()=>{
  const{state,instance}=harness(true);instance.aboutToAppear();instance.visible=true;instance.action='status_post';
  instance.recipients=[{id:'15551234567@s.whatsapp.net',kind:'direct'}];instance.audienceToken='observed-token';
  instance.attachment={content:{kind:'image',mime:'image/jpeg'},data:new Uint8Array([255,216,255]).buffer};
  state.result={state:'unknown',resourceId:'',errorCode:'STATUS_POST_UNCONFIRMED'};
  await instance.submit();await instance.submit();assert.equal(state.actions.length,1);assert.equal(state.actions[0][0],'media');
  assert.equal(state.actions[0][4].audienceToken,'observed-token');assert.equal(instance.frozen(),true);
});

test('new group requires a name and members, supports toggling and keeps a partial result open', async () => {
  const { state, instance } = harness(true);
  instance.action = 'group_create';
  instance.aboutToAppear();
  instance.visible = true;
  instance.picker = true;
  instance.body = '  Weekend  ';
  const first = { id: '15551234567@s.whatsapp.net', kind: 'direct' };
  const second = { id: '15557654321@s.whatsapp.net', kind: 'direct' };
  await instance.submit();
  assert.equal(state.actions.length, 0);
  instance.select(first);
  instance.select(second);
  instance.select(first);
  instance.select({ id: '12345@g.us', kind: 'group' });
  assert.equal(instance.picker, true);
  assert.deepEqual(Array.from(instance.recipients, chat => chat.id), [second.id]);
  instance.picker = false;
  state.result = { state: 'partial', resourceId: '12345@g.us', errorCode: 'GROUP_CREATE_MEMBERS_PARTIAL' };
  const saved = [];
  instance.onSaved = result => saved.push(result);
  await instance.submit();
  await instance.submit();
  assert.equal(state.actions.length, 1);
  assert.equal(state.actions[0][0], 'group_create');
  assert.equal(state.actions[0][2], 'Weekend');
  assert.deepEqual(Array.from(state.actions[0][3].recipients), [second.id]);
  assert.equal(instance.createdId, '12345@g.us');
  assert.equal(instance.frozen(), true);
  assert.deepEqual(saved, []);
});

test('new group keeps an ambiguous bridge failure from submitting again', async () => {
  const { state, instance } = harness(true);
  instance.action = 'group_create';
  instance.aboutToAppear();
  instance.visible = true;
  instance.body = 'Weekend';
  instance.select({ id: '15551234567@s.whatsapp.net', kind: 'direct' });
  state.actionError = new Error('CHAT_STORE_FAILED');
  await instance.submit();
  await instance.submit();
  assert.equal(instance.resultState, 'unknown');
  assert.equal(state.actions.length, 1);
});
