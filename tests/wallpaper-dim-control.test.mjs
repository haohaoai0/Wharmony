import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
const require = createRequire(import.meta.url);
const ts = require('D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const original = readFileSync(new URL('../entry/src/main/ets/components/WallpaperDimControl.ets', import.meta.url), 'utf8');
const source = original.slice(0, original.indexOf('\n  build()')).replace('export struct WallpaperDimControl', 'export class WallpaperDimControl') + '\n}';
const compiled = ts.transpileModule(source, {compilerOptions: {module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, experimentalDecorators: true}});
const tick = () => new Promise(resolve => setImmediate(resolve));
const gate = () => {let resolve, reject; const promise = new Promise((a,b) => {resolve=a;reject=b;}); return {promise,resolve,reject};};
const mode = {Begin:0,Moving:1,End:2,Click:3};
function harness() {
  const state = {saved:0.2, local:0.7, requests:[], previews:new Map(), owner:0, deferred:gate()};
  const store = {
    wallpaperForApplication:() => ({dim:state.saved}), wallpaperForChat:() => ({dim:state.local}),
    beginDimPreview:(chat,global,value) => {const owner=++state.owner;state.previews.set(owner,{chat,global,value});return owner;},
    updateDimPreview:(owner,value) => {state.previews.get(owner).value=value;},
    endDimPreview:owner => state.previews.delete(owner),
    saveWallpaperDim:async (value,chat,global) => {state.requests.push({value,chat,global});await state.deferred.promise;if(global)state.saved=value;else state.local=value;}
  };
  const exports={};
  vm.runInNewContext(compiled.outputText, {exports, require:name => name.endsWith('ChatAppearanceStore') ? {
    chatAppearanceStore:store, wallpaperDim:value=>value||0
  } : {}, Component:value=>value, Prop:()=>{}, Watch:()=>()=>{}, StorageProp:()=>()=>{}, State:()=>{}, SliderChangeMode:mode});
  const control=new exports.WallpaperDimControl();control.aboutToAppear();
  return {control,state};
}

test('dragging updates the live dim without disk writes and releases exactly one committed value', async () => {
  const {control,state}=harness();
  control.change(20,mode.Begin);control.change(50,mode.Moving);control.change(65,mode.Moving);
  assert.equal(state.requests.length,0);assert.equal(state.previews.get(control.previewOwner).value,0.65);
  control.change(65,mode.End);control.change(90,mode.Click);
  assert.deepEqual(state.requests,[{value:0.65,chat:'',global:true}]);assert.equal(control.saving,true);
  state.deferred.resolve();await tick();assert.equal(state.previews.size,0);assert.equal(control.percent,65);assert.equal(control.saving,false);
});

test('a rejected save restores the committed thumb and removes the transient dim', async () => {
  const {control,state}=harness();control.change(80,mode.Click);
  state.deferred.reject(Error('disk full'));await tick();
  assert.equal(control.failed,true);assert.equal(control.percent,20);assert.equal(state.previews.size,0);assert.equal(state.saved,0.2);
});

test('leaving mid-drag cancels the live dim without persisting it', () => {
  const {control,state}=harness();control.change(90,mode.Moving);control.aboutToDisappear();
  assert.equal(state.requests.length,0);assert.equal(state.previews.size,0);
  control.change(100,mode.End);assert.equal(state.requests.length,0);
});

test('a submitted chat-only save keeps its original scope if the user switches the target while it is pending', async () => {
  const {control,state}=harness();control.chatId='chat-a';control.applyGlobally=false;control.scopeChanged();
  assert.equal(control.percent,70);control.change(45,mode.Click);
  control.applyGlobally=true;control.scopeChanged();assert.equal(control.percent,20);
  state.deferred.resolve();await tick();
  assert.deepEqual(state.requests,[{value:0.45,chat:'chat-a',global:false}]);assert.equal(control.percent,20);assert.equal(state.saved,0.2);
});

test('a completed save after unmount cannot change an unmounted control', async () => {
  const {control,state}=harness();control.change(60,mode.Click);control.aboutToDisappear();
  assert.equal(state.previews.size,0);state.deferred.resolve();await tick();
  assert.equal(state.saved,0.6);assert.equal(control.percent,60);assert.equal(control.saving,true);
});
