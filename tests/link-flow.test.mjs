// Execute the real Index auth methods without ArkUI rendering or an account.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import vm from 'node:vm';
const require = createRequire(import.meta.url);
const ts = require('D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const file = new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url);
const full = readFileSync(file, 'utf8').replace(/\r\n/g, '\n');
const source = full.slice(0, full.indexOf('  @Builder\n  private guideDestination')).replace('struct Index {', 'export class Index {') + '\n}\n';
const compiled = ts.transpileModule(source, { compilerOptions: { module: ts.ModuleKind.CommonJS,
  target: ts.ScriptTarget.ES2022, experimentalDecorators: true }, reportDiagnostics: true });
assert(!compiled.diagnostics?.some(row => row.category === ts.DiagnosticCategory.Error));
const snapshot = fields => ({ generation: 1, initialized: true, linked: false, connected: false,
  phase: 'idle', errorCode: '', qrCode: '', pairingCode: '', ...fields });
function harness() {
  const state = { calls: [], phoneRequests: [], pairHook: null, cancelHook: null, accountHook: null,
    accountCalls: [], cacheClears: [], alerts: [], onboarded: false, step: 'account', callbacks: [] };
  const engine = {
    isForeground: () => true, observeForeground: callback => { state.callbacks.push(callback); return 1; },
    removeForegroundObserver: () => {}, pairingAvailable: () => true,
    initialize: async () => { state.calls.push('initialize'); return snapshot(); },
    getSnapshot: async () => { state.calls.push('snapshot'); return snapshot(); },
    cancelPairing: async () => { state.calls.push('cancel'); if (state.cancelHook) await state.cancelHook(); return snapshot(); },
    beginPairing: async phone => {
      state.calls.push('pair'); state.phoneRequests.push(phone);
      if (state.pairHook) return state.pairHook(phone);
      throw Error('PAIRING_DISABLED_IN_TEST');
    },
    connect: async () => { state.calls.push('connect'); throw Error('CONNECT_DISABLED_IN_TEST'); },
    changeAccount: async (action, id) => {
      state.accountCalls.push([action, id]);
      return state.accountHook ? state.accountHook(action, id) : { snapshot: snapshot({generation: 0}), remoteConfirmed: true, localCleanup: true };
    }
  };
  const style = { snapshot: () => ({ onboarded: state.onboarded, onboardingStep: state.step }),
    advance: step => { state.step = step; } };
  class Paths { size() { return 0; } pop() {} }
  const exports = {};
  vm.runInNewContext(compiled.outputText, {
    exports, require: name => {
      if (name.endsWith('/WaEngineService')) return { waEngineService: engine };
      if (name.endsWith('/CallService')) return { callService: { hangup: async () => {}, setLinked: () => {} } };
      if (name.endsWith('/AccountHeaderStore')) return { accountHeaderStore: { clear: () => { state.cacheClears.push('header'); } } };
      if (name.endsWith('/ChatAvatarStore')) return { chatAvatarStore: { clear: () => { state.cacheClears.push('avatars'); } } };
      if (name.endsWith('/InlineMediaService')) return { mediaPlayback: { stopAll: () => { state.cacheClears.push('media'); } } };
      if (name.endsWith('/NotificationSettingsService')) return { notificationSettingsService: { setLinked: () => {}, resetAccount: async () => { state.cacheClears.push('notifications'); } } };
      if (name.endsWith('/InterfaceStyleStore')) return { ONBOARDING_DONE_KEY: 'onboarded', interfaceStyleStore: style,
        onboardingPreviousStep: () => 'notifications' };
      throw Error('Unexpected runtime dependency: ' + name);
    }, Entry: value => value, Component: value => value, State: () => {},
    StorageProp: () => () => {}, NavPathStack: Paths, $r: id => ({ id }),
    setInterval: () => 1, clearInterval: () => {}
  });
  const index = new exports.Index();
  index.getUIContext = () => ({ getHostContext: () => ({ filesDir: '/review-only' }), showAlertDialog: options => { state.alerts.push(options); } });
  index.pageAlive = true; index.pageVisible = true;
  return { index, state };
}
test('opening the guide does not initialize, reconnect or pair an account', async () => {
  const { index, state } = harness();
  index.aboutToAppear(); await Promise.resolve();
  assert.equal(index.initializing, false); assert.deepEqual(state.calls, []);
});
test('the explicit link action prepares local state without beginning pairing', async () => {
  const { index, state } = harness();
  index.beginLinkFlow(); await new Promise(resolve => setImmediate(resolve));
  assert.equal(index.linkFlowActive, true); assert.equal(index.initialized, true);
  assert.deepEqual(state.calls, ['initialize']);
});
test('leaving the link page clears private inputs and fences the pending mode switch', async () => {
  const { index, state } = harness();
  index.initialized = true; index.snapshotReady = true; index.linkFlowActive = true; index.phoneMode = true;
  let resume; const cancellation = new Promise(resolve => { resume = resolve; }); state.cancelHook = () => cancellation;
  const pending = index.showQrMode();
  await Promise.resolve();
  index.onBackPress();
  assert.equal(index.linkFlowActive, false); assert.equal(index.phoneNumber, '');
  assert.equal(index.allowSecrets, false); assert.equal(index.qrCode, ''); assert.equal(index.pairingCode, '');
  resume(); await pending;
  assert.equal(index.phoneMode, true, 'late cancellation must not change the hidden page mode');
  assert(!state.calls.includes('pair') && !state.calls.includes('connect'));
});
test('switching back to QR cancels and completes before selecting the mode', async () => {
  const { index, state } = harness();
  index.initialized = true; index.snapshotReady = true; index.phoneMode = true;
  let resume; state.cancelHook = () => new Promise(resolve => { resume = resolve; });
  const pending = index.showQrMode(); await Promise.resolve();
  assert.equal(index.phoneMode, true); assert.equal(index.cancelBusy, true);
  resume(); await pending;
  assert.equal(index.phoneMode, false); assert.equal(index.cancelBusy, false);
  assert.deepEqual(state.calls, ['cancel']);
});
test('invalid phone input is handled locally and changing it clears only that validation error', async () => {
  const { index, state } = harness();
  index.initialized = true; index.snapshotReady = true; index.phoneMode = true;
  await index.startPairing(true);
  assert.equal(index.errorCode, 'INVALID_PHONE_NUMBER'); assert.deepEqual(state.calls, []);
  index.phoneChanged('1'); assert.equal(index.errorCode, '');
  index.errorCode = 'CONNECTION_FAILED'; index.phoneChanged('12'); assert.equal(index.errorCode, 'CONNECTION_FAILED');
});
test('a server retry deadline disables another pairing attempt without contacting native', async () => {
  const { index, state } = harness();
  index.initialized = true; index.snapshotReady = true;
  index.retryDeadline = Date.now() + 30000;
  await index.startPairing(false);
  assert(index.retrySeconds > 0); assert.deepEqual(state.calls, []);
});
test('a failed phone request keeps the input and retry actually requests another code', async () => {
  const { index, state } = harness();
  index.initialized = true; index.snapshotReady = true; index.phoneMode = true;
  index.phoneNumber = '15551234567';
  state.pairHook = () => snapshot({ phase: 'requesting_code' });
  await index.startPairing(true);
  index.applySnapshot(snapshot({ phase: 'error', errorCode: 'PAIRING_FAILED:403' }));
  assert.equal(index.phoneNumber, '15551234567', 'a recoverable request failure must keep the editable input');
  await index.retry();
  assert.deepEqual(state.calls, ['pair', 'pair'], 'retry must not become an endless cancel-only loop');
  assert.deepEqual(state.phoneRequests, ['15551234567', '15551234567']);
});
test('a phone request never shows the concurrent QR rotation', async () => {
  const { index, state } = harness();
  index.initialized = true; index.snapshotReady = true; index.phoneMode = true;
  index.phoneNumber = '15551234567';
  state.pairHook = () => snapshot({ phase: 'requesting_code' });
  await index.startPairing(true);
  index.applySnapshot(snapshot({ phase: 'awaiting_qr', qrCode: 'offline-test-only' }));
  assert.equal(index.qrCode, '');
  assert.equal(index.phase, 'requesting_code');
  index.applySnapshot(snapshot({ phase: 'awaiting_code', pairingCode: 'OFFLINE1' }));
  assert.equal(index.pairingCode, 'OFFLINE1');
});
test('phone request timeout is surfaced without exposing the native message', async () => {
  const { index, state } = harness();
  index.initialized = true; index.snapshotReady = true; index.phoneMode = true;
  index.phoneNumber = '15551234567';
  state.pairHook = () => { throw Error('PAIRING_CODE_REQUEST_TIMEOUT'); };
  await index.startPairing(true);
  assert.equal(index.errorCode, 'PAIRING_CODE_REQUEST_TIMEOUT');
  assert.equal(index.phoneNumber, '15551234567');
  assert.equal(index.allowSecrets, false);
  assert.equal(index.errorText().id, 'app.string.error_pairing_code_request_timeout');
});
test('a known phone-link rejection gives the user its actionable reason', () => {
  const { index } = harness();
  index.phoneMode = true;
  for (const [status, resource] of [['400', 'error_pairing_bad_request'], ['403', 'error_pairing_forbidden'],
    ['429', 'error_pairing_rate_limit'], ['452', 'error_pairing_feature_unavailable']]) {
    index.setErrorCode('PAIRING_FAILED:' + status);
    assert.equal(index.errorText().id, 'app.string.' + resource);
  }
});
test('adding an account clears old presentation state and accepts its reset native generation', async () => {
  const {index, state} = harness();
  index.initialized = true; index.linked = true; index.nativeGeneration = 200; index.onboarded = true;
  index.phoneNumber = '15551234567'; index.pairingCode = 'OFFLINE1';
  await index.manageAccount('add', '');
  assert.deepEqual(state.accountCalls, [['add', '']]);
  assert.deepEqual(state.cacheClears, ['header', 'avatars', 'media', 'notifications']);
  assert.equal(index.phoneNumber, ''); assert.equal(index.pairingCode, '');
  assert.equal(index.nativeGeneration, 0); assert.equal(index.linkFlowActive, true);
  assert.equal(index.accountChanging, false); assert.equal(index.initialized, true);
});
test('local logout cannot be presented as confirmed remote unlinking', async () => {
  const {index, state} = harness(); index.onboarded = true; index.initialized = true;
  state.accountHook = () => ({snapshot: snapshot({generation: 0}), remoteConfirmed: false, localCleanup: true});
  await index.manageAccount('logout', 'legacy');
  assert.equal(index.linked, false); assert.equal(index.linkFlowActive, false);
  assert.equal(state.alerts[0].message.id, 'app.string.local_accounts_remote_unconfirmed');
});
test('a failed account switch recovers through initialization and never leaves the page stuck busy', async () => {
  const {index, state} = harness(); index.onboarded = true; index.initialized = true;
  state.accountHook = () => { throw Error('ACCOUNT_CLOSING'); };
  await index.manageAccount('switch', 'saved');
  assert.equal(index.accountChanging, false); assert.equal(index.initialized, true);
  assert.deepEqual(state.calls, ['initialize']);
  assert.equal(state.alerts[0].message.id, 'app.string.local_accounts_change_failed');
});
const screenFile = new URL('../entry/src/main/ets/components/LinkAccountScreen.ets', import.meta.url);
const screenFull = readFileSync(screenFile, 'utf8').replace(/\r\n/g, '\n');
const screenSource = screenFull.slice(0, screenFull.indexOf('  @Builder\n'))
  .replace('export struct LinkAccountScreen', 'export class LinkAccountScreen') + '\n}\n';
const screenCompiled = ts.transpileModule(screenSource, { compilerOptions: { module: ts.ModuleKind.CommonJS,
  target: ts.ScriptTarget.ES2022, experimentalDecorators: true }, reportDiagnostics: true });
assert(!screenCompiled.diagnostics?.some(row => row.category === ts.DiagnosticCategory.Error));
function screenHarness() {
  const exports = {};
  vm.runInNewContext(screenCompiled.outputText, { exports,
    Component: value => value, Prop: () => {}, StorageProp: () => () => {},
    Scroller: class {}, $r: id => ({ id }) });
  return new exports.LinkAccountScreen();
}
test('the linking screen waits for the phone code and cannot restart while it is pending', () => {
  const screen = screenHarness();
  screen.initialized = true; screen.available = true; screen.snapshotReady = true;
  screen.phoneMode = true; screen.phase = 'requesting_code';
  assert.equal(screen.pending(), true);
  assert.equal(screen.showPhone(), false);
  assert.equal(screen.primaryEnabled(), false);
  assert.equal(screen.primaryLabel().id, 'app.string.status_requesting_pairing_code');
  screen.qrCode = 'offline-test-only'; screen.phase = 'awaiting_qr';
  assert.equal(screen.showQr(), false);
});
test('the displayed error reference contains only a bounded name and numeric status', () => {
  const screen = screenHarness();
  screen.errorCode = 'PAIRING_FAILED'; screen.serverReason = '400';
  assert.equal(screen.errorReference(), 'PAIRING_FAILED:400');
  screen.serverReason = 'private-native-source';
  assert.equal(screen.errorReference(), 'PAIRING_FAILED');
  screen.errorCode = 'private-native-source';
  assert.equal(screen.errorReference(), '');
});
