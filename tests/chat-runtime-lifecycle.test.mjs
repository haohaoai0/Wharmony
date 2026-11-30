import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
const require=createRequire(import.meta.url);
const ts=require('D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const original=readFileSync(new URL('../entry/src/main/ets/components/ChatShell.ets',import.meta.url),'utf8').replace(/\r\n/g,'\n');
const source=original.slice(0,original.indexOf('  @Builder')).replace('export struct ChatShell','export class ChatShell')+'\n}\n';
const compiled=ts.transpileModule(source,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true},reportDiagnostics:true});
assert(!compiled.diagnostics?.some(row=>row.category===ts.DiagnosticCategory.Error));
function harness() {
  const calls={started:0,cleared:[],observers:[],removed:[],loads:0,ticks:0,active:[],nextTimer:0};
  class Empty {load(){} unbindScroller(){}}
  class Data {constructor(){this.rows=[];}replace(rows){this.rows=rows;}values(){return this.rows.slice();}}
  class Paths {constructor(){this.clears=0;}clear(){this.clears++;}size(){return 0;}}
  const engine={isForeground:()=>true,observeForeground:callback=>{calls.observers.push(callback);return calls.observers.length;},removeForegroundObserver:id=>calls.removed.push(id)};
  const modules={
    '@kit.UIDesignKit':{HdsTabsController:Empty},'@kit.BasicServicesKit':{deviceInfo:{}},
    '../models/ChatModels':{EMPTY_CONVERSATION:{id:'',title:''}},
    '../utils/SnapshotDataSource':{SnapshotDataSource:Data},
    '../theme/SystemMaterial':{ControlMaterialCache:Empty,OverlayMaterialCache:Empty},
    '../theme/WharmonyChrome':{ChromeMetrics:Empty},
    '../services/WaEngineService':{waEngineService:engine},
    '../services/NotificationSettingsService':{notificationSettingsService:{setActiveChat:value=>calls.active.push(value)}},
    '../services/InlineMediaService':{mediaPlayback:{stopAll(){}}},
    '../services/CallService':{callService:{},callFailure:()=>''},
    '../services/ChatAvatarStore':{chatAvatarStore:{clear(){}}},
    '../theme/AccentColors':{},'../services/MaterialSettingsStore':{},'../services/ClientSettingsStore':{},
    '../services/InterfaceStyleStore':{},'../services/ChatService':{},'../services/ChatSettingsService':{},
    '../services/ConversationSnapshotReader':{},'../services/ConversationToolsService':{},
    '../models/ChatContentModels':{}
    ,'../models/HomeFeedModels':{emptyHomeItem:()=>({id:'',kind:''})}
  };
  const exports={};
  vm.runInNewContext(compiled.outputText,{exports,require:name=>{assert(Object.hasOwn(modules,name),'Unexpected runtime dependency '+name);return modules[name];},
    Component:value=>value,Prop:()=>{},State:()=>{},Watch:()=>()=>{},StorageProp:()=>()=>{},
    NavPathStack:Paths,Scroller:Empty,$r:id=>id,
    setInterval:callback=>{calls.started++;calls.timer=callback;return ++calls.nextTimer;},clearInterval:id=>calls.cleared.push(id),clearTimeout(){}});
  const shell=new exports.ChatShell();shell.getUIContext=()=>({getHostContext:()=>undefined});shell.onWindowChanged=()=>{};
  shell.reload=()=>{calls.loads++;};shell.tick=async()=>{calls.ticks++;};
  return {shell,calls};
}
test('the real shell starts refresh after asynchronous account restoration, not only at first mount',async()=>{
  const {shell,calls}=harness();shell.linked=false;shell.aboutToAppear();
  assert.equal(calls.started,0);assert.equal(calls.observers.length,1);
  shell.linked=true;shell.onLinkedChanged();assert.equal(calls.loads,1);assert.equal(calls.started,1);
  calls.timer();await Promise.resolve();assert.equal(calls.ticks,1);
  shell.onLinkedChanged();assert.equal(calls.started,1,'cannot install a second polling loop');
  shell.aboutToDisappear();assert.equal(shell.timer,-1);assert.deepEqual(calls.removed,[1]);
});
test('revocation clears the old account snapshot, stops refresh and permits a later real restore',()=>{
  const {shell,calls}=harness();shell.linked=true;shell.aboutToAppear();
  shell.data.replace([{id:'old@lid'}]);shell.count=1;shell.selected={id:'old@lid'};shell.detailActive=true;
  shell.linked=false;shell.onLinkedChanged();assert.equal(shell.data.values().length,0);assert.equal(shell.count,0);assert.equal(shell.selected.id,'');assert.equal(shell.detailActive,false);assert.equal(shell.timer,-1);
  shell.linked=true;shell.onLinkedChanged();assert.equal(calls.started,2);
  shell.aboutToDisappear();shell.aboutToAppear();assert.equal(calls.started,3);assert.equal(calls.observers.length,2);
});
