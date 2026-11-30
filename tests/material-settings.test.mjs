// Execute the actual ETS service; Kit doubles cover cache/disk failure boundaries.
// Native switch/rendering behavior is checked separately on the isolated review target.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import vm from 'node:vm';

const require = createRequire(import.meta.url);
const ts = require(process.env.WHARMONY_TYPESCRIPT_PATH || 'D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const source = readFileSync(new URL('../entry/src/main/ets/services/MaterialSettingsStore.ets', import.meta.url), 'utf8');
const compiled = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 }, reportDiagnostics: true
});
assert(!compiled.diagnostics?.some(item => item.category === ts.DiagnosticCategory.Error));

function harness(initial = {}) {
  const state = { cache: new Map(Object.entries(initial)), disk: new Map(Object.entries(initial)),
    app: new Map(), failFlush: false, puts: [] };
  const prefs = {
    getSync: (key, fallback) => state.cache.has(key) ? state.cache.get(key) : fallback,
    putSync: (key, value) => { state.cache.set(key, value); state.puts.push(key); },
    flushSync: () => { if (state.failFlush) throw Error('fixture failure'); state.disk = new Map(state.cache); }
  };
  const exports = {};
  vm.runInNewContext(compiled.outputText, {
    exports, require: () => ({ preferences: { getPreferencesSync: () => prefs } }),
    AppStorage: { setOrCreate: (key, value) => state.app.set(key, value), get: key => state.app.get(key) }
  });
  const store = new exports.MaterialSettingsStore();
  store.initialize({});
  return { state, store, saved: () => JSON.parse(state.disk.get('settings')).value,
    revision: () => state.app.get(exports.MATERIAL_REVISION_KEY) };
}

test('legacy material settings migrate as a complete record after a successful save', () => {
  const h = harness({ title_immersive: false, tabs_level: 1, controls_level: 3, overlays_enabled: false,
    overlays_level: 4, fab_tint: false, gradient_mask: false });
  assert.equal(h.state.puts.length, 0);
  const changed = h.store.snapshot(); changed.tabsLevel = 2;
  assert.equal(h.store.save({}, changed), true);
  assert.equal(h.saved().tabsLevel, 2); assert.equal(h.saved().titleImmersive, false);
  assert.equal(h.saved().overlaysLevel, 4); assert.equal(h.saved().gradientMask, false);
  assert.equal(h.saved().profileStatusEnabled, true); assert.equal(h.saved().profileStatusLevel, 2);
  assert.deepEqual(h.state.puts, ['settings']);
});

test('a rejected material save cannot leak into reinitialization or a later save', () => {
  const h = harness(); const before = h.revision();
  const changed = h.store.snapshot(); changed.titleImmersive = false; changed.overlaysLevel = 4;
  changed.profileStatusEnabled = false; changed.profileStatusLevel = 4;
  h.state.failFlush = true;
  assert.equal(h.store.save({}, changed), false); assert.equal(h.revision(), before);
  h.store.initialize({});
  assert.equal(h.store.snapshot().titleImmersive, true); assert.equal(h.store.snapshot().overlaysLevel, 2);
  assert.equal(h.store.snapshot().profileStatusEnabled, true); assert.equal(h.store.snapshot().profileStatusLevel, 2);
  h.state.failFlush = false;
  const unrelated = h.store.snapshot(); unrelated.fabTint = false;
  assert.equal(h.store.save({}, unrelated), true);
  assert.equal(h.saved().titleImmersive, true); assert.equal(h.saved().overlaysLevel, 2);
  assert.equal(h.saved().profileStatusEnabled, true); assert.equal(h.saved().profileStatusLevel, 2);
  assert.equal(h.saved().fabTint, false);
});

test('published settings and snapshots are isolated from caller mutations', () => {
  const h = harness(); const selected = h.store.snapshot(); selected.controlsLevel = 4;
  assert(h.store.save({}, selected)); selected.controlsLevel = 0;
  assert.equal(h.store.snapshot().controlsLevel, 4);
  const snapshot = h.store.snapshot(); snapshot.controlsLevel = 1;
  assert.equal(h.store.snapshot().controlsLevel, 4); assert.equal(h.saved().controlsLevel, 4);
});

test('invalid persisted types and material levels use bounded settings', () => {
  const h = harness({ settings: JSON.stringify({ version: 1, value: { titleImmersive: 'yes', tabsLevel: 9,
    controlsLevel: 5, overlaysEnabled: 1, overlaysLevel: -1, profileStatusEnabled: 1, profileStatusLevel: -1,
    fabTint: null, gradientMask: 'false' } }) });
  const value = h.store.snapshot();
  assert.equal(value.titleImmersive, true); assert.equal(value.tabsLevel, 10);
  assert.equal(value.controlsLevel, 2); assert.equal(value.overlaysLevel, 2);
  assert.equal(value.overlaysEnabled, true); assert.equal(value.fabTint, true); assert.equal(value.gradientMask, true);
  assert.equal(value.profileStatusEnabled, true); assert.equal(value.profileStatusLevel, 2);
});

test('malformed and unsupported records restore defaults without rewriting storage', () => {
  for (const settings of ['{broken', 'null', '{"version":2,"value":{}}', '{"version":1,"value":null}']) {
    const h = harness({ settings });
    assert.equal(h.store.snapshot().tabsLevel, 10); assert.equal(h.store.snapshot().controlsLevel, 1);
    assert.equal(h.state.puts.length, 0); assert.equal(h.state.disk.get('settings'), settings);
  }
});
