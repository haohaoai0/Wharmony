import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
const require = createRequire(import.meta.url);
const ts = require('D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const compile = file => ts.transpileModule(readFileSync(new URL(file, import.meta.url), 'utf8'), {
  compilerOptions: {module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022}}).outputText;
const accountSnapshot = () => ({initialized: true, linked: false, connected: false, generation: 0,
  phase: 'setup_pending', errorCode: '', qrCode: '', pairingCode: ''});
function deferred() { let resolve; const promise = new Promise(done => {resolve = done;}); return {promise, resolve}; }
function serviceHarness() {
  const state = {snapshot: null, change: null, calls: [], logs: []};
  const exports = {};
  const native = {
    getSnapshot: () => state.snapshot?.promise ?? Promise.resolve(accountSnapshot()),
    addAccount: async () => {state.calls.push('add'); return state.change?.promise ?? accountSnapshot();},
    switchAccount: async id => {state.calls.push('switch:' + id); return state.change?.promise ?? accountSnapshot();},
    logoutAccount: async () => {state.calls.push('logout'); return {snapshot: accountSnapshot(), remoteConfirmed: false, localCleanup: true};},
    listAccounts: async () => JSON.stringify({activeId: 'new', accounts: [], cleanupPending: false}),
    cancelPairing: async () => accountSnapshot()
  };
  vm.runInNewContext(compile('../entry/src/main/ets/services/WaEngineService.ets'), {exports, require: name => {
    if (name === 'wa_native') return native;
    if (name === '@kit.BasicServicesKit') return {deviceInfo: {}};
    if (name === '@kit.PerformanceAnalysisKit') return {hilog: {info: (...values) => state.logs.push(values)}};
    throw Error(name);
  }});
  return {state, service: new exports.WaEngineService()};
}
test('old snapshots cannot cross an asynchronous account switch', async () => {
  const {state, service} = serviceHarness();
  state.snapshot = deferred();
  const old = service.getSnapshot();
  const observed = assert.rejects(old, /ACCOUNT_SESSION_CHANGED/);
  await service.changeAccount('switch', 'new');
  state.snapshot.resolve({...accountSnapshot(), linked: true, generation: 100});
  await observed;
  assert.deepEqual(state.calls, ['switch:new']);
  assert.equal(service.initialized, true);
});
test('account changes are serialized and reject background or unsupported actions', async () => {
  const {state, service} = serviceHarness(); state.change = deferred();
  const pending = service.changeAccount('add', '');
  await new Promise(resolve => setImmediate(resolve));
  await assert.rejects(service.changeAccount('switch', 'other'), /ACCOUNT_CLOSING/);
  state.change.resolve(accountSnapshot()); await pending;
  await assert.rejects(service.changeAccount('invalid', ''), /INVALID_ACCOUNT_ACTION/);
  service.foreground = false;
  await assert.rejects(service.changeAccount('logout', ''), /APP_BACKGROUND/);
  assert.deepEqual(state.calls, ['add']);
});
test('a local logout preserves the actual remote confirmation result', async () => {
  const {service} = serviceHarness();
  const result = await service.changeAccount('logout', '');
  assert.equal(result.remoteConfirmed, false); assert.equal(result.localCleanup, true);
});
test('late header requests cannot restore a previous account after clearing the store', async () => {
  const exports = {}, first = deferred(); let loads = 0;
  vm.runInNewContext(compile('../entry/src/main/ets/services/AccountHeaderStore.ets'), {exports, require: name => {
    if (name.endsWith('AccountSettingsService')) return {accountSettingsService: {
      profileMutationVersion: () => 0, profile: () => ++loads === 1 ? first.promise : Promise.resolve({name: 'new account'}),
      photo: async () => ({state: 'not_set', id: '', url: ''})}};
    throw Error(name);
  }});
  const store = exports.accountHeaderStore;
  const old = store.load(), observed = assert.rejects(old, /ACCOUNT_SESSION_CHANGED/);
  store.clear(); const current = await store.load();
  first.resolve({name: 'old account'}); await observed;
  assert.equal(current.profile.name, 'new account'); assert.equal((await store.load()).profile.name, 'new account');
});
