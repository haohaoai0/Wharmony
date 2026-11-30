// Execute the actual ETS service against metadata-only native API doubles.
// These fixtures never read, create, or delete application/device files.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const require = createRequire(import.meta.url);
const ts = require(process.env.WHARMONY_TYPESCRIPT_PATH || 'D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const file = fileURLToPath(new URL('../entry/src/main/ets/services/StorageSettingsService.ets', import.meta.url));
const compiled = ts.transpileModule(readFileSync(file, 'utf8'), {
  fileName: file, compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 }, reportDiagnostics: true
});
assert(!compiled.diagnostics?.some(item => item.category === ts.DiagnosticCategory.Error));
const deferred = () => { let resolve; const promise = new Promise(done => { resolve = done; }); return { promise, resolve }; };

function harness(clock = Date) {
  let inode = 1n;
  const state = { nodes: new Map(), listed: [], removed: [], checked: [], unexpected: [],
    failStat: new Set(), failList: new Set(), failUnlink: new Set(), names: new Map(),
    syncHook: null, listGate: null, afterUnlink: null };
  const add = (path, kind = 'file', size = 0, target = '') => {
    const node = { kind, size, target, ino: inode++, mtime: 1, ctime: 1 };
    state.nodes.set(path, node); return node;
  };
  for (const path of ['/sandbox', '/sandbox/files', '/sandbox/cache', '/outside']) add(path, 'dir');
  const context = { filesDir: '/sandbox/files', cacheDir: '/sandbox/cache' };
  const lookup = (path, followLast = false) => {
    const parts = path.slice(1).split('/'); let cursor = '';
    for (let index = 0; index < parts.length; index++) {
      cursor += '/' + parts[index];
      const node = state.nodes.get(cursor);
      if (!node) throw Error('fixture unavailable');
      if (node.kind === 'link' && (followLast || index + 1 < parts.length)) {
        return lookup(node.target + (index + 1 < parts.length ? '/' + parts.slice(index + 1).join('/') : ''), followLast);
      }
      if (index + 1 < parts.length && node.kind !== 'dir') throw Error('fixture not a directory');
      if (index + 1 === parts.length) return { node, resolved: cursor };
    }
    throw Error('fixture invalid path');
  };
  const stat = (path, sync) => {
    state.checked.push({ path, sync });
    if (sync && state.syncHook) state.syncHook(path);
    if (state.failStat.has(path)) throw Error('fixture permission denied / secret path must not escape');
    const { node } = lookup(path);
    return { ino: node.ino, size: node.size, mtime: node.mtime, ctime: node.ctime,
      isFile: () => node.kind === 'file', isDirectory: () => node.kind === 'dir', isSymbolicLink: () => node.kind === 'link' };
  };
  const api = {
    lstat: async path => stat(path, false), lstatSync: path => stat(path, true),
    listFile: async (path, options) => {
      state.listed.push({ path, options });
      assert.equal(options.recursion, false); assert(options.listNum > 0 && options.listNum <= 257);
      if (state.listGate && state.listGate.path === path) await state.listGate.gate.promise;
      if (state.failList.has(path)) throw Error('fixture unreadable directory');
      assert.equal(lookup(path).node.kind, 'dir');
      const names = state.names.get(path) || [...state.nodes.keys()]
        .filter(entry => entry.startsWith(path + '/') && !entry.slice(path.length + 1).includes('/'))
        .map(entry => entry.slice(path.length + 1));
      return names.slice(0, options.listNum);
    },
    unlinkSync: path => {
      if (state.failUnlink.has(path)) throw Error('fixture read only');
      const { node, resolved } = lookup(path);
      assert.equal(node.kind, 'file');
      assert(path.startsWith('/sandbox/cache/'));
      assert(resolved.startsWith('/sandbox/cache/'));
      state.removed.push(path); state.nodes.delete(resolved);
      if (state.afterUnlink) state.afterUnlink(path);
    }
  };
  const exports = {};
  vm.runInNewContext(compiled.outputText, { exports, setTimeout, Date: clock, require: name => {
    if (name === '@kit.CoreFileKit') return { fileIo: new Proxy(api, { get: (target, key) => {
      if (!(key in target)) { state.unexpected.push(key); throw Error('Unexpected file content/recursive API'); }
      return target[key];
    } }) };
    throw Error('Unexpected runtime dependency: ' + name);
  } }, { filename: file });
  return { state, add, context, service: exports.storageSettingsService, Status: exports.StorageResultStatus };
}

test('metadata totals include protected application data without opening content or mutating it', async () => {
  const h = harness();
  h.add('/sandbox/files/wharmony', 'dir'); h.add('/sandbox/files/wharmony/protocol.db', 'file', 110);
  h.add('/sandbox/files/wharmony/app.db', 'file', 220); h.add('/sandbox/files/chat-wallpaper-current.jpg', 'file', 330);
  h.add('/sandbox/cache/preview.tmp', 'file', 20); h.add('/sandbox/cache/nested', 'dir'); h.add('/sandbox/cache/nested/a', 'file', 7);
  const result = await h.service.inspect(h.context);
  assert.equal(result.status, h.Status.Complete); assert.equal(result.files.bytes, 660); assert.equal(result.files.files, 3);
  assert.equal(result.cache.bytes, 27); assert.equal(result.cache.files, 2); assert.equal(result.cache.directories, 1);
  assert.equal(h.state.removed.length, 0); assert.equal(h.state.unexpected.length, 0);
  assert(!JSON.stringify(result).includes('/sandbox'));
});

test('clearing unlinks eligible cache files only and re-reads actual remaining usage', async () => {
  const h = harness();
  h.add('/sandbox/files/wharmony', 'dir'); h.add('/sandbox/files/wharmony/protocol.db', 'file', 99);
  h.add('/sandbox/files/chat-wallpaper-current.jpg', 'file', 100);
  h.add('/sandbox/cache/a', 'file', 10); h.add('/sandbox/cache/nested', 'dir'); h.add('/sandbox/cache/nested/b', 'file', 20);
  const result = await h.service.clearCache(h.context);
  assert.equal(result.status, h.Status.Complete); assert.equal(result.deletedFiles, 2); assert.equal(result.deletedFileBytes, 30);
  assert.equal(result.usage.cache.bytes, 0); assert.equal(result.usage.files.bytes, 199);
  assert(h.state.nodes.has('/sandbox/cache/nested')); assert(h.state.nodes.has('/sandbox/cache'));
  assert(h.state.nodes.has('/sandbox/files/wharmony/protocol.db')); assert(h.state.nodes.has('/sandbox/files/chat-wallpaper-current.jpg'));
  assert.equal(h.state.unexpected.length, 0);
});

test('database, engine tree and wallpaper names are protected even if accidentally present in cache', async () => {
  const h = harness();
  const protectedPaths = ['protocol.db', 'protocol.db-wal', 'app.db', 'app.db-shm', 'chat-wallpaper-current.jpg'];
  for (const name of protectedPaths) h.add('/sandbox/cache/' + name, 'file', 9);
  h.add('/sandbox/cache/wharmony', 'dir'); h.add('/sandbox/cache/wharmony/opaque', 'file', 11);
  h.add('/sandbox/cache/safe.tmp', 'file', 3);
  const result = await h.service.clearCache(h.context);
  assert.equal(result.status, h.Status.Partial); assert.equal(result.deletedFiles, 1); assert.equal(result.protectedEntries, 6);
  assert.equal(result.usage.cache.bytes, 56);
  assert.deepEqual(h.state.removed, ['/sandbox/cache/safe.tmp']);
});

test('file and directory symlinks are skipped, including outside targets', async () => {
  const h = harness(); h.add('/outside/private', 'file', 800);
  h.add('/sandbox/cache/file-link', 'link', 0, '/outside/private'); h.add('/sandbox/cache/dir-link', 'link', 0, '/outside');
  h.add('/sandbox/cache/normal', 'file', 5);
  const usage = await h.service.inspect(h.context);
  assert.equal(usage.cache.status, h.Status.Partial); assert.equal(usage.cache.bytes, 5); assert.equal(usage.cache.skippedLinks, 2);
  const clear = await h.service.clearCache(h.context);
  assert.equal(clear.status, h.Status.Partial); assert.equal(clear.deletedFiles, 1);
  assert(!h.state.listed.some(entry => entry.path.includes('link') || entry.path.startsWith('/outside')));
  assert(h.state.nodes.has('/outside/private')); assert(h.state.nodes.has('/sandbox/cache/file-link'));
});

test('symlink roots and symlink ancestors fail closed without deleting target files', async () => {
  for (const path of ['/sandbox', '/sandbox/cache']) {
    const h = harness(); h.add('/outside/a', 'file', 40); h.add(path, 'link', 0, '/outside');
    const result = await h.service.clearCache(h.context);
    assert.equal(result.status, h.Status.Failed); assert.equal(result.deletedFiles, 0); assert.equal(h.state.removed.length, 0);
    assert(!h.state.listed.some(item => item.path.startsWith('/outside')));
  }
});

test('overlapping, noncanonical and root cache paths are rejected before I/O', async () => {
  for (const cache of ['/', '/sandbox/files', '/sandbox/files/cache', '/sandbox', '/sandbox/cache/../files', '/sandbox//cache', 'file:///sandbox/cache', '/sandbox/cache/']) {
    const h = harness(); const context = { ...h.context, cacheDir: cache };
    const result = await h.service.clearCache(context);
    assert.equal(result.status, h.Status.Failed); assert.equal(h.state.checked.length, 0); assert.equal(h.state.removed.length, 0);
  }
});

test('hostile list entries and duplicate names never escape or count twice', async () => {
  const h = harness(); h.add('/sandbox/cache/a', 'file', 6);
  h.state.names.set('/sandbox/cache', ['../files/protocol.db', '/outside/a', 'sub/a', 'sub\\a', '.', '..', 'a', 'a']);
  const result = await h.service.clearCache(h.context);
  assert.equal(result.status, h.Status.Partial); assert.equal(result.deletedFiles, 1);
  assert.deepEqual(h.state.removed, ['/sandbox/cache/a']);
  assert(!h.state.checked.some(item => item.path.includes('..') || item.path.startsWith('/outside')));
});

test('directory changed to symlink after scan is rejected again before deletion', async () => {
  const h = harness(); h.add('/sandbox/cache/sub', 'dir'); h.add('/sandbox/cache/sub/a', 'file', 4);
  h.add('/outside/a', 'file', 500); let changed = false;
  h.state.syncHook = path => { if (path === '/sandbox/cache/sub' && !changed) { changed = true; h.add(path, 'link', 0, '/outside'); } };
  const result = await h.service.clearCache(h.context);
  assert.equal(result.status, h.Status.Failed); assert.equal(result.deletedFiles, 0); assert.equal(h.state.removed.length, 0);
  assert(h.state.nodes.has('/outside/a'));
});

test('a new inode, changed size, or replacement symlink is retained instead of deleting a stale candidate', async () => {
  for (const replacement of ['inode', 'size', 'link']) {
    const h = harness(); h.add('/sandbox/cache/a', 'file', 4); let changed = false;
    h.state.syncHook = path => {
      if (path !== '/sandbox/cache/a' || changed) return; changed = true;
      if (replacement === 'inode') h.add(path, 'file', 4);
      if (replacement === 'size') h.state.nodes.get(path).size = 9;
      if (replacement === 'link') h.add(path, 'link', 0, '/outside');
    };
    const result = await h.service.clearCache(h.context);
    assert.equal(result.status, h.Status.Partial); assert.equal(result.changedEntries, 1); assert.equal(result.deletedFiles, 0);
    assert(h.state.nodes.has('/sandbox/cache/a'));
  }
});

test('unlink failures are counted and the readback is not a fabricated zero', async () => {
  const h = harness(); h.add('/sandbox/cache/a', 'file', 10); h.add('/sandbox/cache/b', 'file', 20);
  h.state.failUnlink.add('/sandbox/cache/b');
  const result = await h.service.clearCache(h.context);
  assert.equal(result.status, h.Status.Partial); assert.equal(result.deletedFiles, 1); assert.equal(result.failures, 1);
  assert.equal(result.usage.cache.bytes, 20); assert.equal(result.usage.cache.files, 1);
});

test('all unlink failures return failed while preserving measured nonzero cache', async () => {
  const h = harness(); h.add('/sandbox/cache/a', 'file', 10); h.state.failUnlink.add('/sandbox/cache/a');
  const result = await h.service.clearCache(h.context);
  assert.equal(result.status, h.Status.Failed); assert.equal(result.deletedFiles, 0); assert.equal(result.failures, 1);
  assert.equal(result.usage.cache.bytes, 10);
});

test('unreadable subdirectories and disappearing files return partial metadata, not success or raw paths', async () => {
  const h = harness(); h.add('/sandbox/cache/a', 'file', 10); h.add('/sandbox/cache/sub', 'dir'); h.add('/sandbox/cache/sub/private', 'file', 99);
  h.add('/sandbox/cache/gone', 'file', 50); h.state.failStat.add('/sandbox/cache/gone'); h.state.failList.add('/sandbox/cache/sub');
  const result = await h.service.inspect(h.context);
  assert.equal(result.status, h.Status.Partial); assert.equal(result.cache.bytes, 10); assert.equal(result.cache.failures, 2);
  assert(!JSON.stringify(result).includes('private')); assert(!JSON.stringify(result).includes('/sandbox'));
});

test('entry and per-directory bounds report partial instead of treating a truncated list as complete', async () => {
  const h = harness();
  for (let d = 0; d < 10; d++) { h.add(`/sandbox/cache/d${d}`, 'dir'); for (let f = 0; f < 220; f++) h.add(`/sandbox/cache/d${d}/f${f}`, 'file', 1); }
  const result = await h.service.inspect(h.context);
  assert.equal(result.cache.status, h.Status.Partial); assert.equal(result.cache.limited, true); assert(result.cache.files < 2200);
  assert(result.cache.files + result.cache.directories <= 2048);
  const broad = harness(); for (let f = 0; f < 257; f++) broad.add(`/sandbox/cache/f${f}`, 'file', 1);
  const truncated = await broad.service.inspect(broad.context);
  assert.equal(truncated.cache.status, broad.Status.Partial); assert.equal(truncated.cache.files, 256);
});

test('depth and invalid metadata are bounded and are never reported as complete byte totals', async () => {
  const h = harness(); let path = '/sandbox/cache';
  for (let index = 0; index < 18; index++) { path += '/d'; h.add(path, 'dir'); }
  h.add(path + '/deep', 'file', 10); h.add('/sandbox/cache/nan', 'file', NaN); h.add('/sandbox/cache/negative', 'file', -2);
  const result = await h.service.inspect(h.context);
  assert.equal(result.cache.status, h.Status.Partial); assert.equal(result.cache.limited, true); assert.equal(result.cache.bytes, 0);
  assert.equal(result.cache.skippedSpecial, 2); assert(result.cache.directories <= 13);
});

test('byte-count overflow and elapsed scan deadlines are explicitly partial', async () => {
  const h = harness(); h.add('/sandbox/cache/large', 'file', Number.MAX_SAFE_INTEGER); h.add('/sandbox/cache/extra', 'file', 1);
  const overflow = await h.service.inspect(h.context);
  assert.equal(overflow.cache.status, h.Status.Partial); assert.equal(overflow.cache.bytes, Number.MAX_SAFE_INTEGER);
  assert.equal(overflow.cache.skippedSpecial, 1);
  let now = 0; const timed = harness({ now: () => { now += 6000; return now; } });
  timed.add('/sandbox/cache/a', 'file', 10);
  const deadline = await timed.service.inspect(timed.context);
  assert.equal(deadline.cache.status, timed.Status.Partial); assert.equal(deadline.cache.limited, true);
  assert.equal(deadline.cache.bytes, 0); assert.equal(timed.state.listed.length, 0);
});

test('new cache files created during cleanup remain reflected in actual post-operation usage', async () => {
  const h = harness(); h.add('/sandbox/cache/a', 'file', 10);
  h.state.afterUnlink = () => h.add('/sandbox/cache/new', 'file', 17);
  const result = await h.service.clearCache(h.context);
  assert.equal(result.status, h.Status.Partial); assert.equal(result.deletedFiles, 1);
  assert.equal(result.usage.cache.bytes, 17); assert.equal(result.usage.cache.files, 1);
});

test('concurrent clear/inspect calls return an explicit busy result and do not start a second mutation', async () => {
  const h = harness(); h.add('/sandbox/cache/a', 'file', 10); const gate = deferred();
  h.state.listGate = { path: '/sandbox/cache', gate };
  const first = h.service.clearCache(h.context);
  const second = await h.service.clearCache(h.context); const inspect = await h.service.inspect(h.context);
  assert.equal(second.status, h.Status.Busy); assert.equal(inspect.status, h.Status.Busy); assert.equal(h.state.removed.length, 0);
  gate.resolve(); const result = await first; assert.equal(result.deletedFiles, 1);
  assert.equal((await h.service.inspect(h.context)).status, h.Status.Complete);
});
