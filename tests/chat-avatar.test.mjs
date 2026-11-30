import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import {fileURLToPath} from 'node:url';
import vm from 'node:vm';
const require=createRequire(import.meta.url),ts=require(process.env.WHARMONY_TYPESCRIPT_PATH||'D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const file=fileURLToPath(new URL('../entry/src/main/ets/services/ChatAvatarStore.ets',import.meta.url));
const compiled=ts.transpileModule(readFileSync(file,'utf8'),{fileName:file,compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
assert(!compiled.diagnostics?.some(row=>row.category===ts.DiagnosticCategory.Error));
function harness(){
 const state={now:0,requests:[],response:{state:'found',url:'https://fixture.invalid/photo'},fail:false,wait:false};const exports={};
 vm.runInNewContext(compiled.outputText,{exports,Date:{now:()=>state.now},require:name=>{
  if(name==='./ChatService')return {chatService:{photo:async id=>{state.requests.push(id);if(state.wait)return new Promise(resolve=>{state.resume=resolve;});if(state.fail)throw Error('offline');return state.response;}}};throw Error(name);
 }},{filename:file});return{state,store:exports.chatAvatarStore};
}
test('visible chat and notification share one in-flight photo request and failed URLs can be invalidated',async()=>{
 const {state,store}=harness();state.wait=true;
 const a=store.load('a@lid'),b=store.load('a@lid');assert.deepEqual(state.requests,['a@lid']);state.resume(state.response);
 assert.equal(await a,state.response.url);assert.equal(await b,state.response.url);await store.load('a@lid');assert.equal(state.requests.length,1);
 store.invalidate('a@lid');state.wait=false;await store.load('a@lid');assert.equal(state.requests.length,2);
});
test('late photo completion after account cache clear cannot restore the old account image',async()=>{
 const {state,store}=harness();state.wait=true;const pending=store.load('a@lid');store.clear();state.resume(state.response);
 assert.equal(await pending,'');state.wait=false;state.response={state:'found',url:'https://fixture.invalid/new-account'};
 assert.equal(await store.load('a@lid'),state.response.url);assert.equal(state.requests.length,2);
});
test('transient errors and privacy-hidden photos have bounded negative cache and retry after expiry',async()=>{
 const {state,store}=harness();state.fail=true;assert.equal(await store.load('a@lid'),'');await store.load('a@lid');assert.equal(state.requests.length,1);
 state.now=5001;state.fail=false;state.response={state:'hidden',url:''};await store.load('a@lid');assert.equal(state.requests.length,2);
 state.now+=10000;await store.load('a@lid');assert.equal(state.requests.length,2);
 state.now+=30000;state.response={state:'found',url:'https://fixture.invalid/visible'};assert.equal(await store.load('a@lid'),state.response.url);
});
