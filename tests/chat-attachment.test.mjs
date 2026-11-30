import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
const require = createRequire(import.meta.url);
const ts = require('D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const original = readFileSync(new URL('../entry/src/main/ets/components/ChatAttachmentSheet.ets', import.meta.url), 'utf8');
const source = original.slice(0, original.indexOf('  @Builder')).replace('export struct ChatAttachmentSheet', 'export class ChatAttachmentSheet') + '\n}\n';
const compiled = ts.transpileModule(source, {compilerOptions: {module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, experimentalDecorators: true}, reportDiagnostics: true});
assert(!compiled.diagnostics?.some(row => row.category === ts.DiagnosticCategory.Error));

function harness() {
  class Content {}
  class Empty {}
  class Paths {
    rows = [];
    size() {return this.rows.length;}
    clear() {this.rows = [];}
    pushPath(info) {this.rows.push(info);}
    replacePath(info) {this.rows[this.rows.length - 1] = info;}
    pop() {this.rows.pop();}
  }
  const state = {picked: null, calls: [], close: 0, sent: 0, fail: false, reads: 0, picker: null, busy: []};
  const modules = {
    '@kit.ArkWeb': {webview: {WebviewController: Empty}},
    '../models/ChatContentModels': {ChatContent: Content},
    '../models/ChatModels': {EMPTY_CONVERSATION: {id: ''}},
    '../theme/AccentColors': {}, '../services/ChatService': {chatService: {}},
    '../services/ConversationSnapshotReader': {readConversationSnapshot: async () => {
      state.reads++; return {items: [{id: '123456789@s.whatsapp.net', kind: 'individual'}], nextCursor: ''};
    }},
    '../services/ChatContentService': {
      chooseChatAttachment: async (_context, kind) => {state.calls.push(['pick', kind]); return state.picker ? await state.picker : state.picked;},
      sendChatContent: async (...args) => {state.calls.push(['send', ...args]); if (state.fail) throw Error('SEND_FAILED'); return {rowId: 1, status: 'queued'};}
    }
  };
  const exports = {};
  vm.runInNewContext(compiled.outputText, {exports, require: name => {
    assert(Object.hasOwn(modules, name), 'Unexpected runtime dependency ' + name); return modules[name];
  }, Component: value => value, Prop: () => {}, State: () => {}, Watch: () => () => {}, StorageProp: () => () => {}, NavPathStack: Paths, $r: id => id});
  const sheet = new exports.ChatAttachmentSheet(); sheet.chat = {id: '123456789@s.whatsapp.net'};
  sheet.getUIContext = () => ({getHostContext: () => ({}), getFocusController: () => ({clearFocus() {}})});
  sheet.onClose = () => {state.close++;}; sheet.onSent = () => {state.sent++;};
  sheet.onBusyChanged = value => state.busy.push(value); sheet.aboutToAppear();
  return {sheet, state};
}

test('contact entry reads the real snapshot on first entry and returns within the same content component', async () => {
  const {sheet, state} = harness(); sheet.changeMode('contact'); await new Promise(resolve => setImmediate(resolve));
  assert.equal(state.reads, 1); assert.equal(sheet.contacts.length, 1); assert.equal(sheet.mode, 'contact');
  sheet.backToMenu(); assert.equal(sheet.mode, 'menu'); assert.equal(state.close, 0);
});

test('document selection, caption and retry retain the same content and durable operation', async () => {
  const {sheet, state} = harness();
  state.picked = {uri: 'file://chosen', data: new Uint8Array([1, 2, 3]).buffer, content: {kind: 'document', name: 'check.txt', mime: 'text/plain'}};
  sheet.changeMode('document'); await new Promise(resolve => setImmediate(resolve));
  assert.equal(sheet.mode, 'preview'); assert.equal(sheet.allowed(), true); sheet.caption = 'caption';
  state.fail = true; await sheet.send(); assert.equal(state.close, 0); assert.equal(state.sent, 0); assert.notEqual(sheet.error, '');
  state.fail = false; await sheet.send();
  const sends = state.calls.filter(row => row[0] === 'send');
  assert.equal(sends.length, 2); assert.equal(sends[0][4], sends[1][4]);
  assert.equal(sends[1][1], sheet.chat.id); assert.equal(sends[1][2].kind, 'document');
  assert.equal(sends[1][2].caption, 'caption'); assert.equal(sends[1][3].byteLength, 3);
  assert.equal(state.sent, 1); assert.equal(state.close, 1);
});

test('cancelled and late system picker results cannot send or populate a dismissed panel', async () => {
  const {sheet, state} = harness(); sheet.changeMode('photo'); await new Promise(resolve => setImmediate(resolve));
  assert.equal(sheet.mode, 'menu'); assert.equal(state.close, 0); assert.equal(state.sent, 0);
  let finish; state.picker = new Promise(resolve => {finish = resolve;}); sheet.changeMode('camera');
  sheet.aboutToDisappear(); finish({uri: 'file://late', data: new ArrayBuffer(3), content: {kind: 'image', name: 'late.jpg'}});
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(sheet.attachment, null); assert.equal(state.calls.filter(row => row[0] === 'send').length, 0);
  assert.deepEqual(state.busy, [false]);
});

test('poll and event validate actual required fields before passing content to Rust', async () => {
  const {sheet, state} = harness(); sheet.changeMode('poll'); sheet.title = 'question'; sheet.choices = ['same', 'same'];
  assert.equal(sheet.allowed(), false); sheet.choices = ['one', 'two']; assert.equal(sheet.allowed(), true);
  await sheet.send(); let content = state.calls.find(row => row[0] === 'send')[2];
  assert.equal(content.kind, 'poll'); assert.deepEqual(Array.from(content.options), ['one', 'two']);
  sheet.changeMode('event'); assert.equal(sheet.allowed(), false); sheet.title = 'event'; sheet.start = '2000-01-01 00:00';
  assert.equal(sheet.allowed(), false); sheet.start = '2099-01-01 00:00'; assert.equal(sheet.allowed(), true);
  assert.equal(sheet.caption, ''); assert.equal(sheet.latitude, '');
});

test('native return without a result resets the header and never retains a sendable stale attachment', () => {
  const {sheet} = harness(); sheet.changeMode('poll'); sheet.title = 'private draft';
  sheet.paths.pop(); sheet.menuShown(true);
  assert.equal(sheet.mode, 'menu'); assert.equal(sheet.attachment, null); assert.equal(sheet.allowed(), false);
  sheet.changeMode('event'); sheet.menuShown(true);
  assert.equal(sheet.mode, 'event', 'a delayed root callback cannot overwrite the new destination');
});

test('a hidden sheet cannot submit its prepared content while the native picker owns the screen', () => {
  const {sheet} = harness(); sheet.changeMode('poll'); sheet.title = 'question'; sheet.choices = ['one', 'two'];
  assert.equal(sheet.allowed(), true); sheet.ownerActive = false; assert.equal(sheet.allowed(), false);
  sheet.ownerActive = true; assert.equal(sheet.allowed(), true);
});
