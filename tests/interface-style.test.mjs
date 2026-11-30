// Run the actual ETS transaction code. No account, native engine or device is used.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const require = createRequire(import.meta.url);
const ts = require(process.env.WHARMONY_TYPESCRIPT_PATH || 'D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const file = fileURLToPath(new URL('../entry/src/main/ets/services/InterfaceStyleStore.ets', import.meta.url));
const compiled = ts.transpileModule(readFileSync(file, 'utf8'), {
  fileName: file, compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 }, reportDiagnostics: true
});
assert(!compiled.diagnostics?.some(item => item.category === ts.DiagnosticCategory.Error));
const record = fields => ({ version: 1, habit: 'android', onboardingStep: 'welcome', onboarded: false, ...fields });

function harness(initial) {
  const state = { cache: initial, disk: initial, app: new Map(), publications: [], opens: [], writes: [],
    failFlush: 0, failPut: 0, failRead: false, failOpen: false, flushHook: null, diskWrites: [] };
  const preference = {
    getSync: (key, fallback) => { assert.equal(key, 'presentation'); if (state.failRead) throw Error('fixture read failure'); return state.cache ?? fallback; },
    putSync: (key, value) => { assert.equal(key, 'presentation'); if (state.failPut-- > 0) throw Error('fixture put failure'); state.cache = value; state.writes.push(value); },
    deleteSync: key => { assert.equal(key, 'presentation'); state.cache = undefined; },
    flushSync: () => {
      if (state.flushHook) state.flushHook();
      if (state.failFlush-- > 0) throw Error('fixture flush failure');
      state.disk = state.cache; state.diskWrites.push(state.disk);
    }
  };
  const exports = {};
  vm.runInNewContext(compiled.outputText, { exports, require: name => {
    if (name === '@kit.ArkData') return { preferences: { getPreferencesSync: (_context, options) => {
      state.opens.push(options.name); if (state.failOpen) throw Error('fixture open failure'); return preference;
    } } };
    throw Error('Unexpected dependency: ' + name);
  }, AppStorage: { setOrCreate: (key, value) => { state.app.set(key, value); state.publications.push({ key, value, disk: state.disk }); } } }, { filename: file });
  return { state, store: exports.interfaceStyleStore, exports, context: {},
    ready: () => exports.interfaceStyleStore.initialize({}), saved: () => state.disk === undefined ? undefined : JSON.parse(state.disk) };
}

function reachStyle(h) { h.store.advance('notifications'); h.store.advance('account'); h.store.advance('style'); }

test('missing record starts one guide in Android mode without writing or touching other preference namespaces', () => {
  const h = harness(); h.ready();
  assert.deepEqual(JSON.parse(JSON.stringify(h.store.snapshot())), record());
  assert.equal(h.state.disk, undefined); assert.deepEqual(h.state.opens, ['wharmony_presentation']);
  assert.equal(h.state.app.get(h.exports.ONBOARDING_DONE_KEY), false);
  assert.equal(h.state.app.get(h.exports.INTERFACE_HABIT_KEY), 'android');
  assert.equal(h.state.writes.length, 0);
});

test('valid progress restores and repeated initialization never resets it', () => {
  const initial = JSON.stringify(record({ habit: 'ios', onboardingStep: 'account' }));
  const h = harness(initial); h.ready(); h.ready();
  assert.equal(h.store.snapshot().habit, 'ios'); assert.equal(h.store.snapshot().onboardingStep, 'account');
  assert.equal(h.state.opens.length, 1); assert.equal(h.state.disk, initial);
});

test('snapshots cannot mutate authoritative progress, habit or completion', () => {
  const h = harness(); h.ready(); const copy = h.store.snapshot(); copy.habit = 'ios'; copy.onboarded = true; copy.onboardingStep = 'style';
  assert.equal(h.store.snapshot().habit, 'android'); assert.equal(h.store.snapshot().onboarded, false);
  assert.equal(h.store.snapshot().onboardingStep, 'welcome');
});

test('phase validation prevents direct completion, unknown steps and skipping the welcome/permission stages', () => {
  const h = harness();
  assert.throws(() => h.store.advance('notifications'), /NOT_READY/); h.ready();
  assert.throws(() => h.store.complete('android'), /STYLE_REQUIRED/);
  for (const step of ['style', 'profile', 'done', '../account', '']) assert.throws(() => h.store.advance(step), /INVALID_ONBOARDING/);
  h.store.advance('notifications'); h.store.advance('account'); h.store.advance('profile'); h.store.advance('style');
  assert.equal(h.store.snapshot().onboarded, false);
  assert.throws(() => h.store.complete('other'), /INVALID_INTERFACE_HABIT/);
  assert.equal(h.store.snapshot().onboarded, false);
});

test('skip linking and back navigation preserve unfinished progress without fabricating an account', () => {
  const h = harness(); h.ready(); reachStyle(h);
  assert.equal(h.saved().onboarded, false);
  const previous = h.exports.onboardingPreviousStep;
  assert.equal(previous('style', false), 'account'); assert.equal(previous('style', true), 'profile');
  assert.equal(previous('profile', false), 'account'); assert.equal(previous('account', false), 'notifications');
  assert.equal(previous('notifications', false), 'welcome'); assert.equal(previous('welcome', false), 'welcome');
  h.store.advance(previous('style', false)); h.store.advance('notifications'); h.store.advance('welcome');
  assert.equal(h.saved().onboardingStep, 'welcome'); assert.equal(h.saved().onboarded, false);
});

test('complete persists style and done in one record, publishing done only after a successful durable flush', () => {
  const h = harness(); h.ready(); reachStyle(h); h.state.writes = []; h.state.diskWrites = []; h.state.publications = [];
  h.state.flushHook = () => {
    assert.equal(h.state.app.get(h.exports.ONBOARDING_DONE_KEY), false);
    assert.equal(h.store.snapshot().habit, 'android'); assert.equal(h.store.snapshot().onboarded, false);
  };
  h.store.complete('ios'); h.state.flushHook = null;
  assert.equal(h.state.writes.length, 1); assert.equal(h.state.diskWrites.length, 1);
  assert.deepEqual(h.saved(), record({ habit: 'ios', onboardingStep: 'style', onboarded: true }));
  const done = h.state.publications.find(item => item.key === h.exports.ONBOARDING_DONE_KEY && item.value === true);
  assert(done); assert.equal(JSON.parse(done.disk).habit, 'ios'); assert.equal(JSON.parse(done.disk).onboarded, true);
  assert.equal(h.state.publications.at(-1).key, h.exports.ONBOARDING_DONE_KEY);
  const reloaded = harness(h.state.disk); reloaded.ready(); assert.equal(reloaded.store.snapshot().onboarded, true);
});

test('an explicit Android choice is also a complete atomic record and cannot later be reset by advance', () => {
  const h = harness(); h.ready(); reachStyle(h); h.store.complete('android');
  assert.equal(h.saved().habit, 'android'); assert.equal(h.saved().onboarded, true);
  assert.throws(() => h.store.advance('account'), /ALREADY_COMPLETE/);
  assert.throws(() => h.store.complete('ios'), /ALREADY_COMPLETE/);
  assert.equal(h.saved().onboarded, true);
});

test('habit changes preserve independent onboarding progress and do not complete it', () => {
  const h = harness(); h.ready(); h.store.selectHabit('ios');
  assert.equal(h.saved().habit, 'ios'); assert.equal(h.saved().onboardingStep, 'welcome'); assert.equal(h.saved().onboarded, false);
  reachStyle(h); h.store.complete('ios'); h.store.selectHabit('android');
  assert.equal(h.saved().onboarded, true); assert.equal(h.saved().onboardingStep, 'style'); assert.equal(h.saved().habit, 'android');
  assert.throws(() => h.store.selectHabit('windows'), /INVALID_INTERFACE_HABIT/);
});

test('flush failure rolls back cache, disk and visible habit/completion before allowing another save', () => {
  const h = harness(); h.ready(); reachStyle(h); const before = h.state.disk; h.state.failFlush = 1;
  assert.throws(() => h.store.complete('ios'), /INTERFACE_STYLE_SAVE_FAILED/);
  assert.equal(h.state.cache, before); assert.equal(h.state.disk, before);
  assert.equal(h.store.snapshot().habit, 'android'); assert.equal(h.store.snapshot().onboarded, false);
  assert.equal(h.state.app.get(h.exports.INTERFACE_HABIT_KEY), 'android'); assert.equal(h.state.app.get(h.exports.ONBOARDING_DONE_KEY), false);
  h.store.complete('android'); assert.equal(h.saved().onboarded, true);
});

test('first write failure restores absence rather than introducing a default record', () => {
  const h = harness(); h.ready(); h.state.failFlush = 1;
  assert.throws(() => h.store.advance('notifications'), /INTERFACE_STYLE_SAVE_FAILED/);
  assert.equal(h.state.cache, undefined); assert.equal(h.state.disk, undefined);
  assert.equal(h.store.snapshot().onboardingStep, 'welcome');
});

test('put failure cannot publish an attempted choice or leak into a later progress save', () => {
  const h = harness(); h.ready(); h.state.failPut = 1;
  assert.throws(() => h.store.selectHabit('ios'), /INTERFACE_STYLE_SAVE_FAILED/);
  h.store.advance('notifications'); assert.equal(h.saved().habit, 'android'); assert.equal(h.saved().onboarded, false);
});

test('rollback failure locks further writes and explicitly publishes a recovery requirement', () => {
  const h = harness(); h.ready(); reachStyle(h); const before = h.state.disk; h.state.failFlush = 2;
  assert.throws(() => h.store.complete('ios'), /INTERFACE_STYLE_RECOVERY_REQUIRED/);
  assert.equal(h.state.app.get(h.exports.INTERFACE_STYLE_RECOVERY_KEY), true);
  assert.equal(h.state.app.get(h.exports.ONBOARDING_DONE_KEY), false); assert.equal(h.state.disk, before);
  assert.throws(() => h.store.selectHabit('ios'), /RECOVERY_REQUIRED/);
  assert.throws(() => h.store.advance('account'), /RECOVERY_REQUIRED/);
});

test('malformed, future or inconsistent records are preserved, never accepted as completed or silently overwritten', () => {
  for (const raw of ['broken', 'null', '[]', JSON.stringify(record({ version: 2 })), JSON.stringify(record({ habit: 'other' })),
    JSON.stringify(record({ onboarded: 'true' })), JSON.stringify(record({ onboardingStep: 'done' })), JSON.stringify(record({ onboarded: true }))]) {
    const h = harness(raw); h.ready(); assert.equal(h.store.snapshot().onboarded, false);
    assert.equal(h.state.disk, raw); assert.equal(h.state.writes.length, 0);
    assert.equal(h.state.app.get(h.exports.INTERFACE_STYLE_RECOVERY_KEY), true);
    assert.throws(() => h.store.advance('notifications'), /RECOVERY_REQUIRED/);
  }
});

test('unreadable presentation preferences leave onboarding incomplete and never initialize another service', () => {
  const h = harness(); h.state.failRead = true; h.ready();
  assert.equal(h.state.app.get(h.exports.ONBOARDING_DONE_KEY), false);
  assert.equal(h.state.app.get(h.exports.INTERFACE_STYLE_RECOVERY_KEY), true);
  assert.equal(h.state.writes.length, 0); assert.deepEqual(h.state.opens, ['wharmony_presentation']);
});
