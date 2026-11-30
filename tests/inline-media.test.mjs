import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
const require = createRequire(import.meta.url);
const ts = require('D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const source = readFileSync(new URL('../entry/src/main/ets/services/InlineMediaService.ets', import.meta.url), 'utf8');
const compiled = ts.transpileModule(source, {compilerOptions: {module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022}, reportDiagnostics: true});
assert(!compiled.diagnostics?.some(row => row.category === ts.DiagnosticCategory.Error));

function harness() {
  const state = {downloads: [], writes: [], removed: [], closed: [], players: [], sourceReleases: 0, pixelReleases: 0,
    generatorReleases: 0, imageSize: {width: 2000, height: 1000}, orientations: [], current: true,
    cancelOnWrite: false, failPoster: false, openGate: null, playerGate: null, prepareGate: null, downloadGate: null};
  let nextFd = 0;
  const pixel = {getImageInfo: async () => ({size: {width: 800, height: 400}}), release: async () => {state.pixelReleases++;},
    flip: async (...args) => state.orientations.push(['flip', ...args]), rotate: async value => state.orientations.push(['rotate', value])};
  class Player {
    state = 'idle'; duration = 3000; callbacks = new Map(); plays = 0; pauses = 0; releases = 0; seeks = [];
    on(event, callback) {this.callbacks.set(event, callback);}
    emit(stateName) {this.state = stateName; this.callbacks.get('stateChange')?.(stateName);}
    set fdSrc(value) {this.fd = value; queueMicrotask(() => this.emit('initialized'));}
    async prepare() {if (state.prepareGate) await state.prepareGate; this.emit('prepared');}
    async play() {this.plays++; this.emit('playing');}
    async pause() {this.pauses++; this.emit('paused');}
    seek(...args) {this.seeks.push(args);}
    async release() {this.releases++; if (this.releaseGate) await this.releaseGate; this.emit('released');}
  }
  const modules = {
    '@kit.CoreFileKit': {fileIo: {OpenMode: {READ_ONLY: 1}, open: async () => {if (state.openGate) await state.openGate; return {fd: ++nextFd};},
      close: async file => state.closed.push(file.fd), stat: async () => ({size: 3}), unlink: async path => state.removed.push(path)}, fileUri: {getUriFromPath: path => 'file://' + path}},
    '@kit.ImageKit': {image: {PropertyKey: {ORIENTATION: 'orientation'}, createImageSource: () => ({
      getImageInfo: async () => ({size: state.imageSize}), createPixelMap: async options => {state.decodeOptions = options; return pixel;},
      getImageProperty: async () => '6', release: async () => {state.sourceReleases++;}
    })}},
    '@kit.MediaKit': {media: {AVImageQueryOptions: {AV_IMAGE_QUERY_NEXT_SYNC: 0}, SeekMode: {SEEK_CLOSEST: 2},
      createAVImageGenerator: async () => ({fetchFrameByTime: async () => {if (state.failPoster) throw Error('unsupported poster'); return pixel;}, release: async () => {state.generatorReleases++;}}),
      createAVPlayer: async () => {if (state.playerGate) await state.playerGate; const player = new Player(); state.players.push(player); return player;}}},
    '@kit.AudioKit': {audio: {StreamUsage: {STREAM_USAGE_VOICE_MESSAGE: 5}}},
    '../models/ChatContentModels': {readChatContent: value => ({mime: '', ...JSON.parse(value || '{}')})},
    './ProfilePhotoService': {photoOrientation: value => Number(value)},
    './ChatContentService': {downloadChatMedia: async (...args) => {state.downloads.push(args); if (state.downloadGate) await state.downloadGate; return new Uint8Array([1, 2, 3]).buffer;},
      writeChatFile: async (path, bytes) => {state.writes.push([path, bytes.byteLength]); if (state.cancelOnWrite) state.current = false;}}
  };
  const exports = {};
  vm.runInNewContext(compiled.outputText, {exports, queueMicrotask, require: name => {assert(Object.hasOwn(modules, name), 'Unexpected runtime dependency ' + name); return modules[name];}});
  return {state, exports, message: {chatId: 'self@lid', rowId: 8, kind: 'image', content: '{}'}, context: {cacheDir: '/cache'}};
}
const settled = () => new Promise(resolve => setImmediate(resolve));

test('inline images use the Rust row scope, bound decoded pixels and apply actual EXIF orientation', async () => {
  const {state, exports, message, context} = harness();
  const asset = await exports.loadInlineMedia(context, message, () => state.current);
  assert.deepEqual(state.downloads, [['self@lid', '8']]);
  assert.equal(state.decodeOptions.desiredSize.width, 800); assert.equal(state.decodeOptions.desiredSize.height, 400);
  assert.deepEqual(state.orientations, [['rotate', 90]]); assert.equal(asset.ratio, 2);
  await asset.release(); await asset.release(); assert.equal(state.pixelReleases, 1); assert.equal(state.sourceReleases, 1);
});

test('invalid image dimensions and cancellation release decoded/native resources rather than display a fake result', async () => {
  const h = harness(); h.state.imageSize = {width: 100000, height: 100000};
  await assert.rejects(h.exports.loadInlineMedia(h.context, h.message, () => true), /LOAD_FAILED/);
  assert.equal(h.state.sourceReleases, 1); assert.equal(h.state.pixelReleases, 0);
  h.message.kind = 'audio'; h.state.cancelOnWrite = true;
  await assert.rejects(h.exports.loadInlineMedia(h.context, h.message, () => h.state.current), /LOAD_FAILED/);
  assert.equal(h.state.writes.length, 1); assert.equal(h.state.removed[0], h.state.writes[0][0]);
});

test('a missing video poster retains real playback bytes and releases the generator descriptor', async () => {
  const {state, exports, message, context} = harness(); message.kind = 'video'; state.failPoster = true;
  const asset = await exports.loadInlineMedia(context, message, () => true);
  assert.equal(asset.pixels, null); assert(asset.uri.startsWith('file:///cache/chat-inline-'));
  assert.equal(state.generatorReleases, 1); assert.deepEqual(state.closed, [1]);
  await asset.release(); assert.equal(state.removed.length, 1);
});

test('visibility cancellation prevents a queued third download from starting', async () => {
  const h = harness(); let finish; h.state.downloadGate = new Promise(resolve => {finish = resolve;});
  const first = h.exports.loadInlineMedia(h.context, h.message, () => true);
  const second = h.exports.loadInlineMedia(h.context, h.message, () => true);
  let thirdVisible = true; const third = h.exports.loadInlineMedia(h.context, h.message, () => thirdVisible);
  await settled(); assert.equal(h.state.downloads.length, 2); thirdVisible = false;
  const thirdRejected = assert.rejects(third, /LOAD_FAILED/); finish();
  const assets = await Promise.all([first, second]); await thirdRejected;
  assert.equal(h.state.downloads.length, 2); await Promise.all(assets.map(asset => asset.release()));
});

test('voice playback uses native prepared/playing/time events, pauses, seeks and releases its own fd', async () => {
  const {state, exports} = harness(); const session = new exports.InlineAudioSession(); const updates = [];
  await session.open('/cache/voice.ogg', (...args) => updates.push(args)); await settled();
  const player = state.players[0]; assert.equal(player.plays, 1); assert.equal(player.audioRendererInfo.usage, 5);
  player.callbacks.get('timeUpdate')(1250); assert.equal(updates.at(-1)[1], 1250);
  session.seek(4000); assert.deepEqual(player.seeks, [[3000, 2]]);
  await session.toggle(); assert.equal(player.state, 'paused'); await session.toggle(); assert.equal(player.state, 'playing');
  await session.dispose(); assert.equal(player.releases, 1); assert.deepEqual(state.closed, [1]);
});

test('a voice paused before preparation completes cannot start playing later', async () => {
  const {state, exports} = harness(); let prepared; state.prepareGate = new Promise(resolve => {prepared = resolve;});
  const session = new exports.InlineAudioSession(); await session.open('/cache/voice', () => {}); await settled();
  await session.pause(); prepared(); await settled(); assert.equal(state.players[0].plays, 0);
  await session.dispose();
});

test('disposal during player creation and pending previous release cannot resurrect another session', async () => {
  const {state, exports} = harness(); let created; state.playerGate = new Promise(resolve => {created = resolve;});
  const session = new exports.InlineAudioSession(); const opening = session.open('/cache/a', () => {}); await settled();
  await session.dispose(); created(); await opening;
  assert.equal(state.players[0].releases, 1); assert.deepEqual(state.closed, [1]);
  state.playerGate = null; await session.open('/cache/b', () => {}); await settled();
  let released; state.players[1].releaseGate = new Promise(resolve => {released = resolve;});
  const next = session.open('/cache/c', () => {}); await settled(); await session.dispose(); released(); await next;
  assert.equal(state.players.length, 2); assert.deepEqual(state.closed, [1, 2]);
});

test('audio and video ownership is exclusive and a late previous owner cannot release the current one', () => {
  const {exports} = harness(); const coordinator = new exports.MediaPlaybackCoordinator(); const stopped = [];
  coordinator.claim('audio', () => stopped.push('audio')); coordinator.claim('video', () => stopped.push('video'));
  assert.deepEqual(stopped, ['audio']); coordinator.release('audio'); coordinator.stopAll();
  assert.deepEqual(stopped, ['audio', 'video']); coordinator.stopAll(); assert.equal(stopped.length, 2);
  assert.equal(exports.mediaTime(NaN), '0:00'); assert.equal(exports.mediaTime(125000), '2:05');
});
