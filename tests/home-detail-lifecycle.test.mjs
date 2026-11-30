import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
const require=createRequire(import.meta.url);
const ts=require('D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const original=readFileSync(new URL('../entry/src/main/ets/components/HomeDetailPage.ets',import.meta.url),'utf8').replace(/\r\n/g,'\n');
const source=original.slice(0,original.indexOf('  build()')).replace('export struct HomeDetailPage','export class HomeDetailPage')+'\n}';
const compiled=ts.transpileModule(source,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true}}).outputText;
function deferred(){let resolve;const promise=new Promise(done=>{resolve=done;});return{promise,resolve};}
const empty=()=>({id:'',parent:'',kind:'',title:'',body:'',expiresAt:0,reactions:'[]'});
function harness(){
 const state={reads:0,result:null,pending:null,foreground:true};const exports={};
 vm.runInNewContext(compiled,{exports,require:name=>{
  if(name.endsWith('HomeFeedModels'))return{emptyHomeItem:empty,emptyHomeOptions:()=>({})};
  if(name.endsWith('HomeFeedService'))return{homeFeedService:{entry:async()=>{state.reads++;return state.pending?.promise??state.result;},seen:async()=>{}},homeFailure:code=>code};
  if(name.endsWith('WaEngineService'))return{waEngineService:{isForeground:()=>state.foreground,observeForeground:()=>1,removeForegroundObserver(){}}};
  if(name.endsWith('WharmonyChrome'))return{ChromeMetrics:class{load(){}}};
  if(name.endsWith('ChatContentModels'))return{readChatContent(){throw Error('Unexpected channel poll parsing during status refresh');}};
  throw Error(name);
 },Component:value=>value,Prop:()=>()=>{},State:()=>{},StorageProp:()=>()=>{},Scroller:class{},setInterval:()=>1,clearInterval(){},$r:id=>id});
 const page=new exports.HomeDetailPage();page.getUIContext=()=>({});page.aboutToAppear();page.visible=true;page.linked=true;
 page.item={...empty(),id:'author|status-id',parent:'author',kind:'text',body:'private caption',expiresAt:Date.now()+100000};
 return{state,page};
}
test('an expired open status immediately removes its body and never downloads media again',async()=>{
 const{state,page}=harness();page.item.expiresAt=Date.now()-1;await page.refreshInfo();
 assert.equal(page.gone,true);assert.equal(page.item.body,'');assert.equal(state.reads,0);page.aboutToDisappear();
});
test('revocation from the authoritative store removes the open status and its media subtree',async()=>{
 const{state,page}=harness();state.result=null;await page.refreshInfo();
 assert.equal(page.gone,true);assert.equal(page.item.body,'');page.aboutToDisappear();
});
test('a late detail read cannot restore content after the destination is hidden',async()=>{
 const{state,page}=harness();state.pending=deferred();const pending=page.refreshInfo();page.visible=false;page.generation++;
 state.pending.resolve({...page.item,body:'late private content'});await pending;
 assert.equal(page.item.body,'private caption');assert.equal(page.gone,false);page.aboutToDisappear();
});
