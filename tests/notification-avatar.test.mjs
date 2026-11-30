import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import {fileURLToPath} from 'node:url';
import vm from 'node:vm';
const require=createRequire(import.meta.url),ts=require(process.env.WHARMONY_TYPESCRIPT_PATH||'D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const file=fileURLToPath(new URL('../entry/src/main/ets/services/NotificationAvatarService.ets',import.meta.url));
const compiled=ts.transpileModule(readFileSync(file,'utf8'),{fileName:file,compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
assert(!compiled.diagnostics?.some(row=>row.category===ts.DiagnosticCategory.Error));
function harness(options={}){
 const state={url:'https://fixture.invalid/photo',responseCode:200,result:new ArrayBuffer(128),requested:[],destroyed:0,released:0,decoded:0,networkFailure:false,decodeFailure:false,sourceReleaseFailure:false,waitUrl:false,...options};
 const bitmap={fixturePixels:true};const exports={};
 vm.runInNewContext(compiled.outputText,{exports,ArrayBuffer,Promise,setTimeout:callback=>{state.timeout=callback;return 1;},clearTimeout:()=>{state.timeout=null;},require:name=>{
  if(name==='./ChatAvatarStore')return {chatAvatarStore:{load:async()=>state.waitUrl?new Promise(resolve=>{state.finishUrl=resolve;}):state.url}};
  if(name==='@kit.NetworkKit')return {http:{HttpDataType:{ARRAY_BUFFER:2},createHttp:()=>({request:async(url,options)=>{state.requested.push({url,options});if(state.networkFailure)throw Error('network');return{responseCode:state.responseCode,result:state.result};},destroy:()=>state.destroyed++})}};
  if(name==='@kit.ImageKit')return {image:{createImageSource:bytes=>{assert.equal(bytes,state.result);return{createPixelMap:async options=>{state.decoded++;assert.deepEqual(JSON.parse(JSON.stringify(options)),{desiredSize:{width:128,height:128}});if(state.decodeFailure)throw Error('decode');return bitmap;},release:async()=>{state.released++;if(state.sourceReleaseFailure)throw Error('release');}};}}};
  throw Error(name);
 }},{filename:file});return{state,load:()=>exports.notificationAvatar('contact@lid'),bitmap};
}
test('system notification avatar decodes a real bounded HTTP response and releases source, leaving caller-owned pixels',async()=>{
 const {state,load,bitmap}=harness();assert.equal(await load(),bitmap);assert.equal(state.destroyed,1);assert.equal(state.released,1);
 const request=state.requested[0];assert.equal(request.url,state.url);assert.equal(request.options.expectDataType,2);assert.equal(request.options.maxLimit,512*1024);
 assert(request.options.connectTimeout<=1500&&request.options.readTimeout<=1500);
});
test('hidden, unsafe, slow, oversized and failed photos return no bitmap, so text delivery can proceed',async()=>{
 for(const options of [{url:''},{url:'http://fixture.invalid'},{responseCode:403},{result:'not bytes'},{result:new ArrayBuffer(512*1024+1)},{networkFailure:true},{decodeFailure:true}]){
  const {state,load}=harness(options);assert.equal(await load(),null);
  assert.equal(state.destroyed,state.requested.length);if(options.decodeFailure)assert.equal(state.released,1);
 }
 const {state,load}=harness({waitUrl:true});const pending=load();state.timeout();assert.equal(await pending,null);assert.equal(state.requested.length,0);
 state.finishUrl('https://fixture.invalid/late');await Promise.resolve();assert.equal(state.decoded,0);
});
test('image-source cleanup failure does not lose an already-created bitmap',async()=>{
 const {state,load,bitmap}=harness({sourceReleaseFailure:true});assert.equal(await load(),bitmap);assert.equal(state.released,1);assert.equal(state.destroyed,1);
});
