// Exercise the actual ETS service source with DevEco's installed compiler.
// Kit doubles model storage/picker failures; these are offline tests, not device acceptance.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import vm from 'node:vm';

const require = createRequire(import.meta.url);
const ts = require(process.env.WHARMONY_TYPESCRIPT_PATH || 'D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const services = fileURLToPath(new URL('../entry/src/main/ets/services/', import.meta.url));
const deferred = () => { let resolve; const promise = new Promise(r => { resolve = r; }); return { promise, resolve }; };
const tick = () => new Promise(resolve => setImmediate(resolve));
const config = fields => ({ version: 1, bubble: 'classic', wallpaper: 'classic', source: 'doodle', photo: '', ...fields });
const photo = name => 'file:///sandbox/' + name;

function harness(initial = {}, fileEntries = []) {
  const state = {
    cache: new Map(Object.entries(initial)), disk: new Map(Object.entries(initial)), app: new Map(),
    files: new Map(fileEntries), removed: [], opened: [], closed: [], releases: 0,
    failFlush: 0, flushGate: null, readyGate: null, preferencesCalls: 0,
    pickerGate: null, pickerUris: ['media://chosen'], copyHook: null, fds: new Map(), nextFd: 10
  };
  const prefs = {
    getSync: (key, fallback) => state.cache.has(key) ? state.cache.get(key) : fallback,
    putSync: (key, value) => { state.cache.set(key, value); },
    flushSync: () => {
      if (state.failFlush > 0) { state.failFlush--; throw Error('fixture disk failure'); }
      state.disk = new Map(state.cache);
    },
    get: async (key, fallback) => state.cache.has(key) ? state.cache.get(key) : fallback,
    put: async (key, value) => { state.cache.set(key, value); },
    flush: async () => {
      if (state.flushGate) await state.flushGate.promise;
      if (state.failFlush > 0) { state.failFlush--; throw Error('fixture disk failure'); }
      state.disk = new Map(state.cache);
    }
  };
  const fileIo = {
    OpenMode: { READ_ONLY: 0 },
    access: async value => state.files.has(value),
    listFile: async directory => [...state.files.keys()].filter(value => path.posix.dirname(value) === directory).map(value => path.posix.basename(value)),
    unlink: async value => { state.removed.push(value); state.files.delete(value); },
    open: async value => { const fd = state.nextFd++; state.fds.set(fd, value); state.opened.push(fd); return { fd }; },
    stat: async value => state.files.get(typeof value === 'number' ? state.fds.get(value) : value) || { size: 64, mtime: Date.now() / 1000 },
    copyFile: async (fd, destination) => {
      state.files.set(destination, { size: 64, mtime: Date.now() / 1000 });
      if (state.copyHook) await state.copyHook(destination);
    },
    close: async value => { state.closed.push(value.fd); }
  };
  const kit = {
    '@kit.ArkData': { preferences: { getPreferencesSync: () => prefs, getPreferences: async () => {
      state.preferencesCalls++;
      if (state.readyGate) await state.readyGate.promise;
      return prefs;
    } } },
    '@kit.ArkUI': { ThemeControl: { setDefaultTheme: () => {} } },
    '@kit.BasicServicesKit': { deviceInfo: { apiAvailable: () => false } },
    '@kit.PerformanceAnalysisKit': { hilog: { warn: () => {} } },
    '@kit.CoreFileKit': { fileIo },
    '@kit.MediaLibraryKit': { photoAccessHelper: {
      PhotoViewMIMETypes: { IMAGE_TYPE: 'image' },
      PhotoViewPicker: class {
        async select(options) {
          assert.equal(options.MIMEType, 'image'); assert.equal(options.maxSelectNumber, 1);
          if (state.pickerGate) await state.pickerGate.promise;
          return { photoUris: state.pickerUris };
        }
      }
    } },
    '@kit.ImageKit': { image: { createImageSource: () => ({
      getImageInfo: async () => ({ size: { width: 720, height: 1280 } }),
      release: async () => { state.releases++; }
    }) } }
  };
  const modules = new Map();
  const load = name => {
    if (modules.has(name)) return modules.get(name);
    const file = path.join(services, name + '.ets');
    const result = ts.transpileModule(readFileSync(file, 'utf8'), {
      fileName: file, compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 }, reportDiagnostics: true
    });
    assert(!result.diagnostics?.some(item => item.category === ts.DiagnosticCategory.Error), 'Service did not transpile');
    const exports = {};
    const sandbox = {
      exports, require: dependency => dependency.startsWith('.') ? load(path.join(path.dirname(name), dependency)) : kit[dependency] || {},
      AppStorage: { setOrCreate: (key, value) => state.app.set(key, value), get: key => state.app.get(key) },
      $r: name => ({ name })
    };
    vm.runInNewContext(result.outputText, sandbox, { filename: file });
    modules.set(name, exports);
    return exports;
  };
  const store = load('ChatAppearanceStore').chatAppearanceStore;
  return { state, store, load, context: { filesDir: '/sandbox' },
    importPhoto: current => load('WallpaperImportService').importChatWallpaper({ filesDir: '/sandbox' }, current),
    saved: () => JSON.parse(state.disk.get('settings')) };
}

test('legacy settings migrate as one complete record and keep the selected photo', async () => {
  const h = harness({ bubble: 'blue', wallpaper: 'rose', source: 'photo', photo: photo('chat-wallpaper-100.jpg') },
    [['/sandbox/chat-wallpaper-100.jpg', { size: 100, mtime: 0 }]]);
  await h.store.restore(h.context);
  await h.store.savePalette('mint', 'bubble');
  assert.deepEqual(h.saved(), config({ bubble: 'mint', wallpaper: 'rose', source: 'photo', photo: photo('chat-wallpaper-100.jpg') }));
  assert.equal(h.state.app.get('chatWallpaperSource'), 'photo');
  assert.deepEqual(h.state.removed, []);
});

test('concurrent bubble and background edits apply to the latest committed state', async () => {
  const h = harness(); await h.store.restore(h.context);
  await Promise.all([h.store.savePalette('blue', 'bubble'), h.store.savePalette('rose', 'wallpaper'), h.store.saveWallpaper('solid')]);
  assert.deepEqual(h.saved(), config({ bubble: 'blue', wallpaper: 'rose', source: 'solid' }));
});

test('a chat-only wallpaper override is restored and reset returns to the global wallpaper', async () => {
  const uri = photo('chat-wallpaper-201.jpg');
  const initial = { settings: JSON.stringify(config({ source: 'official', official: 'wharmony_fern' })) };
  const files = [['/sandbox/chat-wallpaper-201.jpg', { size: 64, mtime: Date.now() / 1000 }]];
  const h = harness(initial, files); await h.store.restore(h.context);
  await h.store.savePalette('rose', 'wallpaper', 'chat-1', false);
  assert.equal(h.store.wallpaperForChat('chat-1').wallpaper, 'rose');
  assert.equal(h.store.wallpaperForChat('chat-2').wallpaper, 'classic');
  await h.store.saveWallpaper('photo', uri, 'chat-1', false);
  assert.deepEqual(JSON.parse(JSON.stringify(h.store.wallpaperForChat('chat-1'))), { wallpaper: 'rose', source: 'photo', photo: uri, official: '' });
  assert.deepEqual(JSON.parse(JSON.stringify(h.store.wallpaperForChat('chat-2'))), {
    wallpaper: 'classic', source: 'official', photo: '', official: 'wharmony_fern'
  });

  const restarted = harness(Object.fromEntries(h.state.disk), files); await restarted.store.restore(restarted.context);
  assert.equal(restarted.store.wallpaperForChat('chat-1').photo, uri);
  await restarted.store.reset('chat-1', false);
  assert.deepEqual(JSON.parse(JSON.stringify(restarted.store.wallpaperForChat('chat-1'))), {
    wallpaper: 'classic', source: 'official', photo: '', official: 'wharmony_fern'
  });
  assert.deepEqual(restarted.saved(), config({ source: 'official', official: 'wharmony_fern' }));
  assert.deepEqual(restarted.state.removed, ['/sandbox/chat-wallpaper-201.jpg']);
});

test('the global wallpaper option updates the application default for every chat', async () => {
  const h = harness(); await h.store.restore(h.context);
  await h.store.saveOfficialWallpaper('wharmony_horizon', 'chat-1', true);
  assert.deepEqual(JSON.parse(JSON.stringify(h.store.wallpaperForChat('chat-1'))), {
    wallpaper: 'classic', source: 'official', photo: '', official: 'wharmony_horizon'
  });
  assert.deepEqual(JSON.parse(JSON.stringify(h.store.wallpaperForChat('chat-2'))),
    JSON.parse(JSON.stringify(h.store.wallpaperForChat('chat-1'))));
  assert.deepEqual(h.saved(), config({ source: 'official', official: 'wharmony_horizon' }));
  assert.deepEqual(JSON.parse(JSON.stringify(h.store.wallpaperForApplication())),
    JSON.parse(JSON.stringify(h.store.wallpaperForChat(''))));
});

test('application rendering reads the global default while a scoped chat keeps its own background', async () => {
  const h = harness(); await h.store.restore(h.context);
  await h.store.saveOfficialWallpaper('wharmony_horizon');
  await h.store.saveOfficialWallpaper('wharmony_fern', 'chat-1', false);
  assert.equal(h.store.wallpaperForApplication().official, 'wharmony_horizon');
  assert.equal(h.store.wallpaperForChat('chat-1').official, 'wharmony_fern');
  const restored = harness(Object.fromEntries(h.state.disk)); await restored.store.restore(restored.context);
  assert.equal(restored.store.wallpaperForApplication().official, 'wharmony_horizon');
  assert.equal(restored.store.wallpaperForChat('chat-1').official, 'wharmony_fern');
});

test('a new global choice replaces a legacy application override only after the save commits', async () => {
  const h = harness({settings: JSON.stringify(config({application: {wallpaper: 'classic', source: 'official', photo: '', official: 'wharmony_fern'}}))});
  await h.store.restore(h.context); h.state.failFlush = 1;
  await assert.rejects(h.store.saveOfficialWallpaper('wharmony_horizon'), /SAVE_FAILED/);
  assert.equal(h.store.wallpaperForApplication().official, 'wharmony_fern');
  await h.store.saveOfficialWallpaper('wharmony_horizon');
  assert.equal(h.store.wallpaperForApplication().official, 'wharmony_horizon');
  assert.equal(h.saved().application, undefined);
});

test('wallpaper dimming preserves the selected file and source, and survives a cold restore', async () => {
  const uri = photo('chat-wallpaper-500.jpg');
  const files = [['/sandbox/chat-wallpaper-500.jpg', {size: 64, mtime: Date.now() / 1000}]];
  const h = harness({settings: JSON.stringify(config({source: 'photo', photo: uri}))}, files);
  await h.store.restore(h.context); assert.equal(h.store.effectiveWallpaperDim('', true), 0);
  await Promise.all([h.store.saveWallpaperDim(0.45), h.store.savePalette('blue', 'bubble')]);
  assert.equal(h.saved().dim, 0.45); assert.equal(h.saved().photo, uri); assert.equal(h.saved().source, 'photo');
  assert.equal(h.saved().bubble, 'blue'); assert.deepEqual(h.state.removed, []);
  const restored = harness(Object.fromEntries(h.state.disk), files); await restored.store.restore(restored.context);
  assert.equal(restored.store.effectiveWallpaperDim('', true), 0.45);
  assert.equal(restored.store.effectiveWallpaperDim('another-chat'), 0.45);
});

test('a chat-only dim creates a copy of its actual wallpaper and an explicit zero overrides the global dim', async () => {
  const h = harness(); await h.store.restore(h.context);
  await h.store.saveOfficialWallpaper('wharmony_fern'); await h.store.saveWallpaperDim(0.4);
  await h.store.saveWallpaperDim(0, 'chat-1', false);
  assert.equal(h.store.wallpaperForChat('chat-1').official, 'wharmony_fern');
  assert.equal(h.store.effectiveWallpaperDim('chat-1'), 0);
  await h.store.saveWallpaperDim(0.6);
  assert.equal(h.store.effectiveWallpaperDim('chat-1'), 0); assert.equal(h.store.effectiveWallpaperDim('chat-2'), 0.6);
  const restored = harness(Object.fromEntries(h.state.disk)); await restored.store.restore(restored.context);
  assert.equal(restored.store.effectiveWallpaperDim('chat-1'), 0);
  await restored.store.reset('chat-1', false); assert.equal(restored.store.effectiveWallpaperDim('chat-1'), 0.6);
  await restored.store.reset(); assert.equal(restored.store.effectiveWallpaperDim('', true), 0);
});

test('live dimming is transient, respects chat overrides and cannot be cleared by a superseded control', async () => {
  const h = harness(); await h.store.restore(h.context);
  await h.store.saveWallpaperDim(0.2); await h.store.saveWallpaperDim(0.8, 'chat-1', false);
  const before = JSON.stringify(h.saved());
  const oldOwner = h.store.beginDimPreview('', true, 0.4);
  assert.equal(h.store.effectiveWallpaperDim('', true), 0.4); assert.equal(h.store.effectiveWallpaperDim('chat-1'), 0.8);
  const owner = h.store.beginDimPreview('chat-1', false, 0.6);
  h.store.updateDimPreview(oldOwner, 1); h.store.endDimPreview(oldOwner);
  assert.equal(h.store.effectiveWallpaperDim('chat-1'), 0.6); assert.equal(h.store.effectiveWallpaperDim('', true), 0.2);
  assert.equal(JSON.stringify(h.saved()), before);
  h.store.endDimPreview(owner); assert.equal(h.store.effectiveWallpaperDim('chat-1'), 0.8);
});

test('dimming failures do not leak into an unrelated save or remove a legacy application background', async () => {
  const h = harness({settings: JSON.stringify(config({application: {
    wallpaper: 'classic', source: 'official', photo: '', official: 'wharmony_fern'
  }}))}); await h.store.restore(h.context);
  h.state.failFlush = 1; await assert.rejects(h.store.saveWallpaperDim(0.7), /SAVE_FAILED/);
  assert.equal(h.store.effectiveWallpaperDim('', true), 0);
  await h.store.savePalette('mint', 'bubble'); assert.equal(h.saved().dim, undefined);
  await h.store.saveWallpaperDim(0.35);
  assert.equal(h.store.wallpaperForApplication().official, 'wharmony_fern');
  assert.equal(h.store.effectiveWallpaperDim('', true), 0.35);
});

test('invalid dimming is bounded on restore, rejected on write and never changes the cached wallpaper identity', async () => {
  const h = harness({settings: JSON.stringify(config({dim: 8}))}); await h.store.restore(h.context);
  assert.equal(h.store.effectiveWallpaperDim('', true), 1);
  for (const dim of [-0.1, 1.1, NaN, Infinity]) await assert.rejects(h.store.saveWallpaperDim(dim), /INVALID_WALLPAPER_DIM/);
  const style = h.load('ChatAppearanceStore').wallpaperTextureStyle;
  const before = style(h.store.wallpaperForApplication());
  await h.store.saveWallpaperDim(0.2); assert.equal(style(h.store.wallpaperForApplication()), before);
  await h.store.saveOfficialWallpaper('wharmony_fern'); assert.notEqual(style(h.store.wallpaperForApplication()), before);
  const corrupt = harness({settings: JSON.stringify(config({dim: 'dark'}))}); await corrupt.store.restore(corrupt.context);
  assert.equal(corrupt.store.effectiveWallpaperDim('', true), 0);
});

test('appearance is not published until flush succeeds', async () => {
  const h = harness(); await h.store.restore(h.context);
  h.state.flushGate = deferred();
  const saving = h.store.savePalette('blue', 'both'); await tick();
  assert.equal(h.state.app.get('chatBubbleTheme'), 'classic');
  h.state.flushGate.resolve(); await saving;
  assert.equal(h.state.app.get('chatBubbleTheme'), 'blue');
});

test('failed flush cannot leak a rejected palette into the next unrelated save', async () => {
  const h = harness(); await h.store.restore(h.context); h.state.failFlush = 1;
  await assert.rejects(h.store.savePalette('blue', 'both'), /APPEARANCE_SAVE_FAILED/);
  assert.equal(h.state.app.get('chatBubbleTheme'), 'classic');
  await h.store.saveWallpaper('solid');
  assert.deepEqual(h.saved(), config({ source: 'solid' }));
});

test('reset is one commit and retires an old managed photo only after success', async () => {
  const uri = photo('chat-wallpaper-100.jpg');
  const h = harness({ settings: JSON.stringify(config({ bubble: 'blue', source: 'photo', photo: uri })) },
    [['/sandbox/chat-wallpaper-100.jpg', { size: 100, mtime: 0 }]]);
  await h.store.restore(h.context); h.state.failFlush = 1;
  await assert.rejects(h.store.reset(), /APPEARANCE_SAVE_FAILED/);
  assert.deepEqual(h.state.removed, []);
  assert.equal(h.state.app.get('chatWallpaperPhoto'), uri);
  await h.store.reset();
  assert.deepEqual(h.saved(), config());
  assert.deepEqual(h.state.removed, ['/sandbox/chat-wallpaper-100.jpg']);
});

test('unmanaged photo paths are neither accepted nor deleted', async () => {
  const h = harness({ source: 'photo', photo: 'file:///other/private.jpg' });
  await h.store.restore(h.context);
  assert.equal(h.state.app.get('chatAppearanceRecovery'), 'PHOTO_MISSING');
  assert.equal(h.state.app.get('chatWallpaperSource'), 'doodle');
  await assert.rejects(h.store.saveWallpaper('photo', 'file:///other/private.jpg'), /INVALID_WALLPAPER/);
  await h.store.reset();
  assert.deepEqual(h.state.removed, []);
});

test('missing images and malformed settings have visible recovery state', async () => {
  const missing = harness({ settings: JSON.stringify(config({ source: 'photo', photo: photo('chat-wallpaper-100.jpg') })) });
  await missing.store.restore(missing.context);
  assert.equal(missing.state.app.get('chatAppearanceRecovery'), 'PHOTO_MISSING');
  const corrupt = harness({ settings: '{invalid' }); await corrupt.store.restore(corrupt.context);
  assert.equal(corrupt.state.app.get('chatAppearanceRecovery'), 'SETTINGS_INVALID');
  await corrupt.store.savePalette('blue', 'both');
  assert.equal(corrupt.state.app.get('chatAppearanceRecovery'), '');
});

test('orphan cleanup keeps the active image, recent copies and unrelated files', async () => {
  const h = harness({ settings: JSON.stringify(config({ source: 'photo', photo: photo('chat-wallpaper-100.jpg') })) }, [
    ['/sandbox/chat-wallpaper-100.jpg', { size: 64, mtime: 0 }],
    ['/sandbox/chat-wallpaper-101.jpg', { size: 64, mtime: 0 }],
    ['/sandbox/chat-wallpaper-102-ab.jpg', { size: 64, mtime: Date.now() / 1000 }],
    ['/sandbox/protocol.db', { size: 64, mtime: 0 }],
    ['/other/chat-wallpaper-103.jpg', { size: 64, mtime: 0 }]
  ]);
  await h.store.restore(h.context);
  assert.deepEqual(h.state.removed, ['/sandbox/chat-wallpaper-101.jpg']);
});

test('writes wait for the shared restoration operation', async () => {
  const h = harness(); h.state.readyGate = deferred();
  const a = h.store.restore(h.context); const b = h.store.restore(h.context);
  const write = h.store.savePalette('blue', 'both'); await tick();
  assert.equal(h.state.preferencesCalls, 1); assert(!h.state.disk.has('settings'));
  h.state.readyGate.resolve(); await Promise.all([a, b, write]);
  assert.equal(h.saved().bubble, 'blue');
});

test('cancelling the photo picker performs no storage mutation', async () => {
  const h = harness(); await h.store.restore(h.context); h.state.pickerUris = [];
  assert.equal(await h.importPhoto(() => true), false);
  assert.deepEqual(h.state.opened, []); assert(!h.state.disk.has('settings'));
});

test('a stale picker result cannot import into a page already left', async () => {
  const h = harness(); await h.store.restore(h.context); h.state.pickerGate = deferred();
  let current = true; const importing = h.importPhoto(() => current); await tick();
  current = false; h.state.pickerGate.resolve();
  assert.equal(await importing, false); assert.deepEqual(h.state.opened, []);
});

test('a copied image is discarded if a newer selection supersedes the import', async () => {
  const h = harness(); await h.store.restore(h.context);
  let current = true; h.state.copyHook = () => { current = false; };
  assert.equal(await h.importPhoto(() => current), false);
  assert.equal(h.state.removed.length, 1); assert(!h.state.disk.has('settings'));
  assert.equal(h.state.releases, 1); assert.deepEqual(h.state.opened, h.state.closed);
});

test('photo persistence failure cleans the candidate and retains the current wallpaper', async () => {
  const oldPath = '/sandbox/chat-wallpaper-100.jpg';
  const h = harness({ settings: JSON.stringify(config({ source: 'photo', photo: 'file://' + oldPath })) }, [[oldPath, { size: 64, mtime: 0 }]]);
  await h.store.restore(h.context); h.state.failFlush = 1;
  await assert.rejects(h.importPhoto(() => true), /APPEARANCE_SAVE_FAILED/);
  assert(h.state.files.has(oldPath)); assert(!h.state.removed.includes(oldPath));
  assert.equal(h.state.removed.length, 1); assert.equal(h.state.releases, 1);
});

test('a successful import persists its private copy and closes source handles', async () => {
  const h = harness(); await h.store.restore(h.context);
  assert.equal(await h.importPhoto(() => true), true);
  assert.equal(h.saved().source, 'photo');
  assert.match(h.saved().photo, /^file:\/\/\/sandbox\/chat-wallpaper-[0-9]+-[0-9a-z]+\.jpg$/);
  assert(h.state.files.has(h.saved().photo.substring(7)));
  assert.deepEqual(h.state.opened, h.state.closed); assert.equal(h.state.releases, 1);
});

test('oversized images are rejected before decoding and the selected file is closed', async () => {
  const h = harness({}, [['media://chosen', { size: 33 * 1024 * 1024, mtime: 0 }]]);
  await h.store.restore(h.context);
  await assert.rejects(h.importPhoto(() => true), /INVALID_WALLPAPER/);
  assert.equal(h.state.releases, 0); assert.deepEqual(h.state.opened, h.state.closed);
  assert(!h.state.disk.has('settings')); assert.deepEqual(h.state.removed, []);
});

test('a partial file copy failure cleans its candidate without publishing a photo', async () => {
  const h = harness(); await h.store.restore(h.context);
  h.state.copyHook = () => { throw Error('fixture copy failure'); };
  await assert.rejects(h.importPhoto(() => true), /fixture copy failure/);
  assert.equal(h.state.removed.length, 1); assert.equal(h.state.releases, 1);
  assert.deepEqual(h.state.opened, h.state.closed);
  assert.equal(h.state.app.get('chatWallpaperSource'), 'doodle'); assert(!h.state.disk.has('settings'));
});

test('a rejected app accent is rolled back before another ability initializes', () => {
  const h = harness({ accent: 'rose' });
  const module = h.load('AppThemeStore');
  const theme = new module.AppThemeStore(); theme.initialize(h.context);
  h.state.failFlush = 1;
  assert.equal(theme.save(h.context, 'blue'), false);
  assert.equal(h.state.app.get('wharmony.accent_theme'), 'rose');
  const recreated = new module.AppThemeStore(); recreated.initialize(h.context);
  assert.equal(h.state.app.get('wharmony.accent_theme'), 'rose');
  assert.equal(recreated.save(h.context, 'mint'), true);
  assert.equal(h.state.disk.get('accent'), 'mint');
});

test('unknown app accent IDs resolve to the built-in default', () => {
  const h = harness({ accent: 'invalid' });
  const theme = new (h.load('AppThemeStore').AppThemeStore)(); theme.initialize(h.context);
  assert.equal(h.state.app.get('wharmony.accent_theme'), 'green');
  assert.equal(theme.save(h.context, 'invalid'), true);
  assert.equal(h.state.disk.get('accent'), 'green');
});

test('official wallpaper restores alongside independent bubble and background palettes', async () => {
  const h = harness({ settings: JSON.stringify(config({ bubble: 'blue', wallpaper: 'rose',
    source: 'official', official: 'wharmony_fern' })) });
  await h.store.restore(h.context);
  assert.equal(h.state.app.get('chatBubbleTheme'), 'blue');
  assert.equal(h.state.app.get('chatWallpaperTheme'), 'rose');
  assert.equal(h.state.app.get('chatWallpaperOfficial'), 'wharmony_fern');
  assert.equal(h.state.app.get('chatWallpaperSource'), 'official');
});

test('official selection and simultaneous bubble edits share one serialized record', async () => {
  const h = harness(); await h.store.restore(h.context);
  await Promise.all([h.store.saveOfficialWallpaper('wharmony_horizon'), h.store.savePalette('mint', 'bubble')]);
  assert.deepEqual(h.saved(), config({ bubble: 'mint', source: 'official', official: 'wharmony_horizon' }));
  const restarted = harness(Object.fromEntries(h.state.disk));
  await restarted.store.restore(restarted.context);
  assert.equal(restarted.state.app.get('chatWallpaperOfficial'), 'wharmony_horizon');
});

test('failed official selection retains a managed photo and cannot leak into later saves', async () => {
  const uri = photo('chat-wallpaper-100.jpg');
  const h = harness({ settings: JSON.stringify(config({ source: 'photo', photo: uri })) },
    [['/sandbox/chat-wallpaper-100.jpg', { size: 64, mtime: 0 }]]);
  await h.store.restore(h.context); h.state.failFlush = 1;
  await assert.rejects(h.store.saveOfficialWallpaper('wharmony_fern'), /APPEARANCE_SAVE_FAILED/);
  assert.deepEqual(h.state.removed, []);
  assert.equal(h.state.app.get('chatWallpaperPhoto'), uri);
  await h.store.savePalette('blue', 'bubble');
  assert.deepEqual(h.saved(), config({ bubble: 'blue', source: 'photo', photo: uri }));
  await h.store.saveOfficialWallpaper('wharmony_fern');
  assert.deepEqual(h.state.removed, ['/sandbox/chat-wallpaper-100.jpg']);
});

test('invalid official IDs are rejected without changing the selected source', async () => {
  const h = harness(); await h.store.restore(h.context);
  await assert.rejects(h.store.saveOfficialWallpaper('../../invalid'), /INVALID_OFFICIAL_WALLPAPER/);
  assert.equal(h.state.app.get('chatWallpaperSource'), 'doodle');
  assert(!h.state.disk.has('settings'));
});

test('switching to a local source and resetting clear only the official selection', async () => {
  const h = harness(); await h.store.restore(h.context);
  await h.store.saveOfficialWallpaper('default');
  await h.store.saveWallpaper('solid');
  assert.deepEqual(h.saved(), config({ source: 'solid' }));
  assert.equal(h.state.app.get('chatWallpaperOfficial'), '');
  await h.store.saveOfficialWallpaper('wharmony_fern');
  await h.store.reset();
  assert.deepEqual(h.saved(), config());
  assert.equal(h.state.app.get('chatWallpaperOfficial'), '');
});

test('an unavailable built-in wallpaper has visible recovery and never accepts a file path', async () => {
  const h = harness({ settings: JSON.stringify(config({ source: 'official', official: 'file:///other/private.jpg' })) });
  await h.store.restore(h.context);
  assert.equal(h.state.app.get('chatAppearanceRecovery'), 'OFFICIAL_WALLPAPER_MISSING');
  assert.equal(h.state.app.get('chatWallpaperSource'), 'doodle');
  assert.deepEqual(h.state.removed, []);
});

test('built-in registry includes the original pattern, a plain background and four native gradients', () => {
  const h = harness();
  const rows = h.load('../models/ChatWallpapers').BUILTIN_CHAT_WALLPAPERS;
  assert.equal(rows.length, 6);
  assert.equal(new Set(rows.map(row => row.id)).size, 6);
  assert.equal(rows[0].kind, 'default');
  assert.equal(rows[1].kind, 'none');
  const gradients = rows.filter(row => row.kind === 'gradient');
  assert.equal(gradients.length, 4);
  for (const row of gradients) {
    assert.equal(row.colors.length, 3); assert.equal(row.colors[0][1], 0); assert.equal(row.colors[2][1], 1);
  }
});

test('a retired wallpaper falls back without changing its palette or dim amount', async () => {
  const configWithLegacyWallpaper = config({
    wallpaper: 'rose', source: 'official', official: 'retired-wallpaper', dim: 0.35
  });
  const h = harness({ settings: JSON.stringify(configWithLegacyWallpaper) });
  await h.store.restore(h.context);
  assert.equal(h.state.app.get('chatAppearanceRecovery'), 'OFFICIAL_WALLPAPER_MISSING');
  const actual = h.store.wallpaperForChat('');
  assert.equal(actual.wallpaper, 'rose');
  assert.equal(actual.source, 'doodle');
  assert.equal(actual.official, '');
  assert.equal(actual.dim, 0.35);
});
