// Native runtime doubles exercise the actual ETS preference transaction. No account or device data is used.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const require = createRequire(import.meta.url);
const ts = require(process.env.WHARMONY_TYPESCRIPT_PATH || 'D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const file = fileURLToPath(new URL('../entry/src/main/ets/services/ClientSettingsStore.ets', import.meta.url));
const compiled = ts.transpileModule(readFileSync(file, 'utf8'), {
  fileName: file, compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 }, reportDiagnostics: true
});
assert(!compiled.diagnostics?.some(item => item.category === ts.DiagnosticCategory.Error));
const record = fields => ({ version: 1, language: 'system', fontScale: 0, reduceMotion: false, enterSends: false, ...fields });

function harness(initial) {
  const state = { cache: initial, disk: initial, app: new Map(), callback: null, offCount: 0,
    language: 'zh-Hans', font: 1.2, languageCalls: [], fontCalls: [], failFlush: 0, failLanguage: 0 };
  const preferences = {
    getSync: (key, fallback) => state.cache ?? fallback,
    putSync: (key, value) => { state.cache = value; },
    flushSync: () => { if (state.failFlush-- > 0) throw Error('fixture disk unavailable'); state.disk = state.cache; }
  };
  const application = {
    onSystemConfigurationUpdated: callback => { assert.equal(state.callback, null); state.callback = callback; },
    offSystemConfigurationUpdated: callback => { assert.equal(callback, state.callback); state.callback = null; state.offCount++; },
    setLanguage: language => {
      state.languageCalls.push(language);
      if (state.failLanguage-- > 0) throw Error('fixture runtime unavailable');
      state.language = language;
    },
    setFontSizeScale: scale => { assert(scale > 0); state.fontCalls.push(scale); state.font = scale; }
  };
  const context = { config: { fontSizeScale: 1.2 }, getApplicationContext: () => application };
  const exports = {};
  vm.runInNewContext(compiled.outputText, { exports, require: name => {
    if (name === '@kit.ArkData') return { preferences: { getPreferencesSync: () => preferences } };
    if (name === '@kit.LocalizationKit') return { i18n: { System: { getSystemLanguage: () => 'zh-Hans' } } };
    throw Error('Unexpected runtime dependency: ' + name);
  }, AppStorage: { setOrCreate: (key, value) => state.app.set(key, value), get: key => state.app.get(key) } }, { filename: file });
  const store = exports.clientSettingsStore;
  return { state, store, context, ready: () => { store.initialize(context); store.applyAfterContent(); },
    saved: () => JSON.parse(state.disk) };
}

test('restoration applies language and font only after content has loaded', () => {
  const h = harness(JSON.stringify(record({ language: 'en-US', fontScale: 1.15 })));
  h.store.initialize(h.context);
  assert.deepEqual(h.state.languageCalls, []); assert.deepEqual(h.state.fontCalls, []);
  h.store.applyAfterContent();
  assert.equal(h.state.language, 'en-US'); assert.equal(h.state.font, 1.15);
});

test('system mode tracks current system language/font, including after an explicit app override', () => {
  const h = harness(); h.ready();
  h.state.callback.onFontSizeScaleUpdated(1.4); h.state.callback.onLanguageUpdated('en-US');
  assert.equal(h.state.font, 1.4); assert.equal(h.state.language, 'en-US');
  h.store.save(record({ language: 'zh-Hans', fontScale: 1.15 }));
  h.state.callback.onFontSizeScaleUpdated(1.5); h.state.callback.onLanguageUpdated('zh-Hant');
  assert.equal(h.state.font, 1.15); assert.equal(h.state.language, 'zh-Hans');
  h.store.save(record());
  assert.equal(h.state.font, 1.5); assert.equal(h.state.language, 'zh-Hant');
  assert(!h.state.fontCalls.includes(0));
});

test('flush failure restores runtime, cache and disk without publishing the rejected choice', () => {
  const h = harness(JSON.stringify(record())); h.ready(); h.state.failFlush = 1;
  const revision = h.state.app.get('wharmony.client_settings_revision');
  assert.throws(() => h.store.save(record({ language: 'en-US', fontScale: 1.3, enterSends: true })), /CLIENT_SETTINGS_SAVE_FAILED/);
  assert.equal(h.state.language, 'zh-Hans'); assert.equal(h.state.font, 1.2);
  assert.equal(h.state.app.get('wharmony.enter_sends'), false);
  assert.equal(h.state.app.get('wharmony.client_settings_revision'), revision);
  assert.deepEqual(h.saved(), record()); assert.deepEqual(JSON.parse(h.state.cache), record());
  h.store.save(record({ reduceMotion: true }));
  assert.deepEqual(h.saved(), record({ reduceMotion: true }));
});

test('failed native apply cannot be published or leak into an unrelated preference save', () => {
  const h = harness(JSON.stringify(record())); h.ready(); h.state.failLanguage = 1;
  assert.throws(() => h.store.save(record({ language: 'en-US' })), /CLIENT_SETTINGS_SAVE_FAILED/);
  assert.equal(h.state.language, 'zh-Hans');
  h.store.save(record({ enterSends: true }));
  assert.deepEqual(h.saved(), record({ enterSends: true }));
});

test('rollback failure is explicitly a recovery failure, not a saved/fully restored result', () => {
  const h = harness(JSON.stringify(record())); h.ready(); h.state.failFlush = 2;
  assert.throws(() => h.store.save(record({ language: 'en-US' })), /CLIENT_SETTINGS_RECOVERY_REQUIRED/);
  assert.equal(h.state.app.get('wharmony.enter_sends'), false);
});

test('snapshots and caller records cannot mutate authoritative preferences', () => {
  const h = harness(); h.ready();
  const next = record({ enterSends: true }); h.store.save(next); next.enterSends = false;
  const snapshot = h.store.snapshot(); snapshot.enterSends = false;
  assert.equal(h.store.snapshot().enterSends, true);
  assert.equal(h.state.app.get('wharmony.enter_sends'), true);
});

test('malformed/unsupported records and invalid edits do not become a native runtime configuration', () => {
  for (const initial of ['broken', JSON.stringify(record({ version: 2 })), JSON.stringify(record({ reduceMotion: 'true' }))]) {
    const h = harness(initial); h.ready();
    assert.equal(h.store.snapshot().language, 'system'); assert.equal(h.store.snapshot().fontScale, 0);
    assert.throws(() => h.store.save(record({ fontScale: 3 })), /INVALID_CLIENT_SETTINGS/);
    assert.throws(() => h.store.save(record({ language: '../../private' })), /INVALID_CLIENT_SETTINGS/);
    assert.equal(h.state.language, 'zh-Hans');
  }
});

test('multiple UI abilities share one system listener and release it after the last owner', () => {
  const h = harness(); h.store.initialize(h.context); h.store.initialize(h.context);
  assert(h.state.callback); h.store.release(); assert(h.state.callback); assert.equal(h.state.offCount, 0);
  h.store.release(); assert.equal(h.state.callback, null); assert.equal(h.state.offCount, 1);
  assert.throws(() => h.store.save(record({ enterSends: true })), /CLIENT_SETTINGS_NOT_READY/);
});
