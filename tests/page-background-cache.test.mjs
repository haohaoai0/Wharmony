import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';

const require = createRequire(import.meta.url);
const ts = require('D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const source = readFileSync(new URL('../entry/src/main/ets/services/PageBackgroundTextureCache.ets', import.meta.url), 'utf8');
const compiled = ts.transpileModule(source, {compilerOptions: {module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022}});
function cache() {
  const exports = {};
  vm.runInNewContext(compiled.outputText, {exports, require: name => {assert.equal(name, '@kit.ImageKit'); return {};}});
  return new exports.PageBackgroundTextureCache();
}
function pixels(bytes = 8_000_000) {
  return {releases: 0, getPixelBytesNumber() {return bytes;}, async release() {this.releases++;}};
}
function gate() {
  let resolve, reject;
  const promise = new Promise((a, b) => {resolve = a; reject = b;});
  return {promise, resolve, reject};
}

test('overlapping destinations share composition, and a new destination gets ready pixels synchronously', async () => {
  const c = cache(), deferred = gate(), image = pixels(); let compositions = 0;
  const first = c.acquire('light|phone', 'light', () => {compositions++; return deferred.promise;});
  const second = c.acquire('light|phone', 'light', () => {throw Error('must share in-flight composition');});
  assert.equal(first, second); assert.equal(c.reuse('light'), undefined);
  deferred.resolve(image); assert.equal(await first.ready, image);
  const incoming = c.reuse('light'); assert.equal(incoming.pixels, image); assert.equal(compositions, 1);
  c.release(first); c.clear(); assert.equal(image.releases, 0);
  c.release(second); assert.equal(image.releases, 0);
  c.release(incoming); assert.equal(image.releases, 1);
});

test('theme changes retire old textures only after the last outgoing page releases them', async () => {
  const c = cache(), old = pixels(), next = pixels();
  const outgoing = c.acquire('phone', 'light', async () => old); await outgoing.ready;
  const stillVisible = c.reuse('light');
  const incoming = c.acquire('phone', 'dark', async () => next); await incoming.ready;
  c.release(outgoing); assert.equal(old.releases, 0); assert.equal(next.releases, 0);
  c.release(stillVisible); assert.equal(old.releases, 1);
  c.clear(); assert.equal(next.releases, 0);
  c.release(incoming); assert.equal(next.releases, 1);
});

test('a late composition from a cancelled old theme disposes its pixels and cannot replace the current texture', async () => {
  const c = cache(), deferred = gate(), obsolete = pixels(), current = pixels();
  const cancelled = c.acquire('phone', 'light', () => deferred.promise);
  c.release(cancelled);
  const incoming = c.acquire('phone', 'dark', async () => current); await incoming.ready;
  deferred.resolve(obsolete); assert.equal(await cancelled.ready, undefined); assert.equal(obsolete.releases, 1);
  const ready = c.reuse('dark'); assert.equal(ready, incoming); assert.equal(current.releases, 0);
  c.release(ready); c.release(incoming); c.clear(); assert.equal(current.releases, 1);
});

test('a failed old composition does not delete a same-key replacement, and a failure can be retried', async () => {
  const c = cache(), deferred = gate(), current = pixels();
  const failed = c.acquire('phone', 'light', () => deferred.promise);
  c.clear(); c.release(failed);
  const replacement = c.acquire('phone', 'light', async () => current); await replacement.ready;
  deferred.reject(Error('snapshot cancelled')); assert.equal(await failed.ready, undefined);
  const ready = c.reuse('light'); assert.equal(ready, replacement);
  const broken = c.acquire('tablet', 'light', async () => {throw Error('image unavailable');});
  assert.equal(await broken.ready, undefined); c.release(broken);
  const retried = c.acquire('tablet', 'light', async () => pixels()); assert(await retried.ready);
  c.release(ready); c.release(replacement); c.release(retried); c.clear(); assert.equal(current.releases, 1);
});

test('idle textures obey count and byte limits while visible transition textures remain valid', async () => {
  const c = cache(), visible = pixels(40_000_000);
  const page = c.acquire('visible', 'light', async () => visible); await page.ready;
  const images = [];
  for (let i = 0; i < 6; i++) {
    const image = pixels(); images.push(image);
    const entry = c.acquire('idle' + i, 'light', async () => image); await entry.ready; c.release(entry);
  }
  assert.equal(visible.releases, 0); assert(images.every(image => image.releases === 1));
  c.release(page); assert.equal(visible.releases, 1);
  const small = [];
  for (let i = 0; i < 6; i++) {
    const image = pixels(1_000_000); small.push(image);
    const entry = c.acquire('small' + i, 'light', async () => image); await entry.ready; c.release(entry);
  }
  assert.deepEqual(small.map(image => image.releases), [1, 1, 0, 0, 0, 0]);
  c.clear(); assert(small.every(image => image.releases === 1));
});
