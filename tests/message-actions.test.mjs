import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import vm from 'node:vm';
const require = createRequire(import.meta.url);
const ts = require('D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
function evaluate(bridge = {}) {
  const path = new URL('../entry/src/main/ets/services/MessageActionService.ets', import.meta.url);
  const result = ts.transpileModule(readFileSync(path, 'utf8'), {compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
  assert(!result.diagnostics?.some(row => row.category === ts.DiagnosticCategory.Error));
  const exports = {};
  vm.runInNewContext(result.outputText, {exports,require:name=>{assert.equal(name,'wa_native');return bridge;},$r:id=>id});
  return exports;
}
test('message actions preserve Rust row scope, stable operation and actual failure or unknown outcome', async () => {
  const calls=[];
  const bridge = {
    replyText:async(...args)=>{calls.push(['reply',...args]);return JSON.stringify({rowId:77,status:'queued'});},
    forwardMessage:async(...args)=>{calls.push(['forward',...args]);return JSON.stringify({rowId:78,status:'queued'});},
    actOnMessage:async(...args)=>{calls.push(['act',...args]);if(args[2]==='revoke')throw Error('ACCOUNT_NOT_CONNECTED');return JSON.stringify({operation:args[4],status:'unknown'});},
    refreshMessageRows:async(...args)=>{calls.push(['refresh',...args]);return JSON.stringify([{rowId:7,kind:'revoked'}]);},
    listStarredMessages:async(...args)=>{calls.push(['starred',...args]);return JSON.stringify({items:[],nextCursor:'',revision:'2'});}
  };
  const service=evaluate(bridge).messageActionService;
  const message={chatId:'100@g.us',rowId:42,sender:'@self'};
  assert.equal((await service.reply(message,'answer','stable-reply')).status,'queued');
  await service.forward(message,'200@lid','stable-forward');
  assert.equal((await service.act(message,'edit','replacement','stable-edit')).status,'unknown');
  await assert.rejects(service.act(message,'revoke','','stable-revoke'),/ACCOUNT_NOT_CONNECTED/);
  assert.equal((await service.refresh('100@g.us',[7,8])).length,1);
  await service.starred('%literal_','123:1');
  assert.deepEqual(calls,[['reply','100@g.us','42','answer','stable-reply'],['forward','100@g.us','42','200@lid','stable-forward'],
    ['act','100@g.us','42','edit','replacement','stable-edit'],['act','100@g.us','42','revoke','','stable-revoke'],['refresh','100@g.us','[7,8]'],['starred','%literal_','123:1',50]]);
});
test('revoked, protected or unconfirmed outgoing messages cannot advertise mutation actions', () => {
  const helpers=evaluate();
  for(const kind of ['view_once','disappearing','revoked','unsupported'])assert.equal(helpers.canActOnMessage({kind,fromMe:0,status:'received'}),false);
  for(const status of ['queued','submitting','submitted','unknown','failed'])assert.equal(helpers.canActOnMessage({kind:'text',fromMe:1,status}),false);
  for(const status of ['acknowledged','delivered','read','synced'])assert.equal(helpers.canActOnMessage({kind:'text',fromMe:1,status}),true);
  assert.equal(helpers.canActOnMessage({kind:'text',fromMe:0,status:'received'}),true);
});
test('reply and reaction display tolerates malformed data without inventing authors', () => {
  const helpers=evaluate();
  for(const value of ['', 'null','[]','{"sender":7}','{"messageId":"x","sender":"p","body":1,"kind":"text"}'])assert.equal(helpers.readMessageReply(value),null);
  assert.equal(helpers.readMessageReply('{"messageId":"x","sender":"p","body":"quoted","kind":"text"}').body,'quoted');
  assert.equal(helpers.messageReactionLabel('[null,{"sender":"a","emoji":"👍"},{"sender":"b","emoji":"👍"},{"sender":"a","emoji":""},{"sender":1,"emoji":"x"}]'),'👍 2');
  assert.equal(helpers.messageReactionLabel('{}'),'');
});

function sheetHarness(native) {
  const file=new URL('../entry/src/main/ets/components/MessageActionSheet.ets',import.meta.url);
  let source=readFileSync(file,'utf8').replace(/\r\n/g,'\n');
  source=source.slice(0,source.indexOf('  build() {')).replace('export struct MessageActionSheet','export class MessageActionSheet')+'\n}\n';
  const result=ts.transpileModule(source,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true},reportDiagnostics:true});
  assert(!result.diagnostics?.some(row=>row.category===ts.DiagnosticCategory.Error));
  const exports={}; const real=evaluate();
  vm.runInNewContext(result.outputText,{exports,require:name=>{
    if(name.endsWith('/MessageActionService'))return {...real,messageActionService:native};
    if(name.endsWith('/ChatService'))return {chatService:{conversations:async()=>({items:[],nextCursor:'',revision:'1'})}};
    if(name.endsWith('/AccentColors'))return {APP_ACCENT_KEY:'accent'};
    throw Error('Unexpected sheet dependency '+name);
  },Component:value=>value,Prop:()=>{},State:()=>{},Watch:()=>()=>{},StorageProp:()=>()=>{},$r:id=>id,setTimeout,clearTimeout});
  const sheet=new exports.MessageActionSheet();
  sheet.message={rowId:7,chatId:'100@lid',kind:'text',body:'original'};sheet.connected=true;sheet.action='edit';sheet.aboutToAppear();
  return sheet;
}
test('message action sheet keeps unknown outcomes visible, cannot double-submit, and ignores late UI completion', async () => {
  let finish;let calls=0;let changed=0;
  const native={act:async()=>{calls++;return new Promise(resolve=>{finish=resolve;});}};
  const sheet=sheetHarness(native);sheet.onChanged=()=>changed++;
  const first=sheet.submit('updated');await Promise.resolve();
  await sheet.submit('updated');assert.equal(calls,1);
  finish({status:'unknown'});await first;assert.equal(sheet.result,'unknown');assert.equal(changed,1);
  await sheet.submit('updated');assert.equal(calls,1);
  const late=sheetHarness(native);const pending=late.submit('updated');await Promise.resolve();late.aboutToDisappear();finish({status:'acknowledged'});await pending;
  assert.equal(late.result,'');await late.submit('updated');assert.equal(calls,2);
});
test('a forward can queue while offline and only a successful durable queue result dismisses its chooser', async () => {
  const calls=[];let closed=0;
  const sheet=sheetHarness({forward:async(...args)=>{calls.push(args);return {status:'queued'};}});
  sheet.action='forward';sheet.connected=false;sheet.onClose=()=>closed++;
  await sheet.submit('200@lid');assert.equal(calls.length,1);assert.equal(calls[0][0].rowId,7);assert.equal(calls[0][1],'200@lid');assert.equal(closed,1);
  const failure=sheetHarness({forward:async()=>{throw Error('ADVANCED_CHAT_PRIVACY_ENABLED');}});
  failure.action='forward';failure.onClose=()=>closed++;await failure.submit('200@lid');assert.equal(failure.error,true);assert.equal(closed,1);assert.equal(failure.result,'');
});

test('a live server acknowledgement updates the open action sheet and cannot regress to submitted', async () => {
  let finish;
  const sheet=sheetHarness({act:async()=>new Promise(resolve=>{finish=resolve;})});
  sheet.message={...sheet.message,action:'edit',actionStatus:'acknowledged'};sheet.messageUpdated();assert.equal(sheet.result,'','old actions cannot disable a new composer');
  const pending=sheet.submit('updated');await Promise.resolve();
  sheet.message={...sheet.message,action:'edit',actionStatus:'acknowledged'};sheet.messageUpdated();assert.equal(sheet.result,'acknowledged');
  finish({status:'submitted'});await pending;assert.equal(sheet.result,'acknowledged');
  sheet.aboutToDisappear();sheet.message={...sheet.message,actionStatus:'observed'};sheet.messageUpdated();assert.equal(sheet.result,'acknowledged');
});
