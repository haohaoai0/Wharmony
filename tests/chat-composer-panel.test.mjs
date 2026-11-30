import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
const require = createRequire(import.meta.url);
const ts = require('D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const original = readFileSync(new URL('../entry/src/main/ets/components/ChatThread.ets', import.meta.url), 'utf8');
const source = original.slice(0, original.indexOf('  @Builder')).replace('export struct ChatThread', 'export class ChatThread') + '\n}\n';
const compiled = ts.transpileModule(source, {compilerOptions: {module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, experimentalDecorators: true}, reportDiagnostics: true});
assert(!compiled.diagnostics?.some(row => row.category === ts.DiagnosticCategory.Error));

function harness() {
  class Empty {}
  class Metrics { titleHeight = 56; }
  class Data { replace() {} }
  const timers = new Map();
  const calls = {focusCleared: 0, scrolled: 0};
  const modules = {
    '../models/ChatModels': {EMPTY_CONVERSATION: {id: ''}},
    '../utils/SnapshotDataSource': {SnapshotDataSource: Data},
    '../theme/SystemMaterial': {ControlMaterialCache: Empty, OverlayMaterialCache: Empty},
    '../theme/WharmonyChrome': {ChromeMetrics: Metrics},
    '../services/WaEngineService': {waEngineService: {}},
    '../services/ChatService': {}, '../services/MessageActionService': {},
    '../services/ConversationToolsService': {}, '../services/ChatAppearanceStore': {},
    '../theme/AccentColors': {}, '../services/MaterialSettingsStore': {},
    '../services/ClientSettingsStore': {}, '../services/InterfaceStyleStore': {},
    '@kit.ArkUI': {curves: {springMotion() {return {};}}}
  };
  const exports = {};
  let nextTimer = 0;
  vm.runInNewContext(compiled.outputText, {exports, require: name => {
    assert(Object.hasOwn(modules, name), 'Unexpected runtime dependency ' + name); return modules[name];
  }, Component: value => value, Prop: () => {}, State: () => {}, Link: () => {}, Watch: () => () => {}, StorageProp: () => () => {},
  Scroller: Empty, NavPathStack: Empty, $r: id => id,
  setTimeout: callback => {const id = ++nextTimer; timers.set(id, callback); return id;},
  clearTimeout: id => timers.delete(id)});
  const thread = new exports.ChatThread();
  thread.getUIContext = () => ({getFocusController: () => ({clearFocus: () => {calls.focusCleared++;}}),
    animateTo: (_options, callback) => callback(), px2vp: value => value / 2});
  thread.scrollToLatest = () => {calls.scrolled++;};
  thread.alive = true; thread.attachmentPanelOpen = false; thread.windowHeight = 900;
  return {thread, timers, calls};
}

test('plus replaces the current IME height without reserving the keyboard twice', () => {
  const {thread, calls} = harness();
  thread.keyboardHeight = 340; thread.lastKeyboardHeight = 340;
  thread.toggleAttachmentPanel();
  assert.equal(thread.attachmentPanelOpen, true);
  assert.equal(thread.attachmentPanelHeight(), 0);
  assert.equal(thread.attachmentMenuVisible, false, 'wait for IME to close before presenting the native sheet');
  assert.equal(calls.focusCleared, 1);
  thread.keyboardHeight = 0; thread.keyboardChanged();
  assert.equal(thread.attachmentPanelHeight(), 340);
  assert.equal(thread.attachmentMenuVisible, true);
  thread.toggleAttachmentPanel(); assert.equal(thread.attachmentPanelOpen, false);
});

test('input focus holds the occupied area until native keyboard avoidance takes over', () => {
  const {thread, timers} = harness();
  thread.lastKeyboardHeight = 320; thread.toggleAttachmentPanel(); thread.editorFocused();
  assert.equal(thread.keyboardHandoff, true); assert.equal(thread.attachmentPanelOpen, true);
  assert.equal(thread.attachmentPanelHeight(), 320);
  thread.keyboardHeight = 320; thread.keyboardChanged();
  assert.equal(thread.attachmentPanelOpen, false); assert.equal(thread.keyboardHandoff, false);
  assert.equal(timers.size, 0);
});

test('a physical keyboard releases the handoff and a dismissed handoff cannot reopen the panel', () => {
  const {thread, timers} = harness();
  thread.toggleAttachmentPanel(); thread.editorFocused();
  const [id, callback] = [...timers][0]; timers.delete(id); callback();
  assert.equal(thread.attachmentPanelOpen, false);
  thread.toggleAttachmentPanel(); thread.editorFocused(); thread.closeAttachmentPanel();
  assert.equal(timers.size, 0);
  assert.equal(thread.attachmentPanelOpen, false);
});

test('short windows constrain the panel while attachment forms use the same native sheet', () => {
  const {thread} = harness();
  thread.windowHeight = 400; thread.topInset = 24; thread.lastKeyboardHeight = 340;
  thread.toggleAttachmentPanel(); assert(thread.attachmentPanelHeight() <= 248);
  thread.openAttachment('poll');
  assert.equal(thread.attachmentPanelOpen, true); assert.equal(thread.attachmentMenuVisible, true);
  assert.equal(thread.attachmentKind, 'poll');
});

test('the keyboard inside an attachment form keeps the same native sheet and its composer clearance', () => {
  const {thread} = harness(); thread.openAttachment('poll');
  thread.keyboardHeight = 300; thread.keyboardChanged();
  assert.equal(thread.attachmentPanelOpen, true); assert.equal(thread.attachmentMenuVisible, true);
  assert.equal(thread.composerLift(), 300);
  thread.attachmentMenuVisible = false; thread.attachmentMenuDisappeared();
  assert.equal(thread.attachmentPanelOpen, false); assert.equal(thread.attachmentLift, 0);
});

test('a system picker can temporarily hide the chat without disposing the sheet that must receive its result', () => {
  const {thread} = harness(); thread.persistDraft = () => Promise.resolve(); thread.refresh = () => {}; thread.seekMessage = () => {};
  thread.toggleAttachmentPanel(); thread.attachmentBusy = true; thread.active = false; thread.onActiveChanged();
  assert.equal(thread.attachmentPanelOpen, true); assert.equal(thread.attachmentMenuVisible, true);
  thread.active = true; thread.onActiveChanged(); assert.equal(thread.attachmentPanelOpen, true);
  thread.attachmentBusy = false; thread.active = false; thread.onActiveChanged(); assert.equal(thread.attachmentPanelOpen, false);
});
