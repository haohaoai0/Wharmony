import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import {fileURLToPath} from 'node:url';
import vm from 'node:vm';
const require=createRequire(import.meta.url),ts=require(process.env.WHARMONY_TYPESCRIPT_PATH||'D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const file=fileURLToPath(new URL('../entry/src/main/ets/services/ChatSettingsService.ets',import.meta.url));
const compiled=ts.transpileModule(readFileSync(file,'utf8'),{fileName:file,compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
assert(!compiled.diagnostics?.some(row=>row.category===ts.DiagnosticCategory.Error));
function harness(){
 const state={json:JSON.stringify({messages:[{body:'中文 😀 fixture'}]}),nativeFail:false,paths:['file://chosen/document.json'],opens:[],pickerCalls:0,bytes:[],maxWrite:3,failWrite:false,failSync:false,closed:0,synced:0};
 const io={OpenMode:{CREATE:1,READ_WRITE:2,TRUNC:4},open:async(path,mode)=>{state.opens.push({path,mode});return{fd:7};},
  write:async(fd,buffer)=>{assert.equal(fd,7);if(state.failWrite)return 0;const bytes=new Uint8Array(buffer),count=Math.min(state.maxWrite,bytes.length);state.bytes.push(...bytes.slice(0,count));return count;},
  fsync:async()=>{if(state.failSync)throw Error('fixture sync failed');state.synced++;},close:async()=>state.closed++};
 const exports={};vm.runInNewContext(compiled.outputText,{exports,require:name=>{
  if(name==='wa_native')return{exportConversation:async address=>{assert.equal(address,'chat@lid');if(state.nativeFail)throw Error('fixture native export failed');return state.json;}};
  if(name==='@kit.CoreFileKit')return{fileIo:io,picker:{DocumentViewPicker:class{async save(options){state.pickerCalls++;assert(options.newFileNames[0].endsWith('.json'));return state.paths;}}}};
  if(name==='@kit.ArkTS')return{util:{TextEncoder:class{encodeInto(value){return new TextEncoder().encode(value);}}}};
  throw Error(name);
 }},{filename:file});return{state,service:exports.chatSettingsService};
}
test('exports UTF8 with short writes only to the user selected URI and fsyncs before success',async()=>{
 const {state,service}=harness();assert.equal(await service.export({},'chat@lid',()=>true),true);
 assert.deepEqual(state.opens,[{path:'file://chosen/document.json',mode:7}]);assert.equal(new TextDecoder().decode(new Uint8Array(state.bytes)),state.json);assert.equal(state.synced,1);assert.equal(state.closed,1);
});
test('native read failure and leaving before picker cannot create an output file',async()=>{
 const a=harness();a.state.nativeFail=true;await assert.rejects(a.service.export({},'chat@lid',()=>true));assert.equal(a.state.pickerCalls,0);assert.deepEqual(a.state.opens,[]);
 const b=harness();assert.equal(await b.service.export({},'chat@lid',()=>false),false);assert.equal(b.state.pickerCalls,0);assert.deepEqual(b.state.opens,[]);
});
test('picker cancellation or page leaving after picker does not open a destination',async()=>{
 const a=harness();a.state.paths=[];assert.equal(await a.service.export({},'chat@lid',()=>true),false);assert.deepEqual(a.state.opens,[]);
 const b=harness();let calls=0;assert.equal(await b.service.export({},'chat@lid',()=>++calls===1),false);assert.deepEqual(b.state.opens,[]);
});
test('zero write or fsync failure closes the selected file and never returns saved',async()=>{
 for(const failure of ['failWrite','failSync']){const {state,service}=harness();state[failure]=true;await assert.rejects(service.export({},'chat@lid',()=>true));assert.equal(state.closed,1);}
});
