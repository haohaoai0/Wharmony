import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import {fileURLToPath} from 'node:url';
import vm from 'node:vm';

const require = createRequire(import.meta.url);
const ts = require(process.env.WHARMONY_TYPESCRIPT_PATH || 'D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const path = fileURLToPath(new URL('../entry/src/main/ets/services/ChatContentService.ets', import.meta.url));
const compiled = ts.transpileModule(readFileSync(path, 'utf8'), {fileName: path,
  compilerOptions: {module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022}, reportDiagnostics: true});
assert(!compiled.diagnostics?.some(row => row.category === ts.DiagnosticCategory.Error));

function harness() {
  const state = {input: new Uint8Array([10, 20, 30, 40, 50, 60, 70]), offset: 0, size: 7,
    chunk: 2, zeroRead: false, zeroWrite: false, failSync: false, closes: 0, syncs: 0,
    opens: [], written: [], paths: ['file://picked/media'], permissions: [0], locations: 0,
    nativeBytes: new Uint8Array([1, 2, 3]).buffer, nativeError: false, nativeCalls: [], cameraUnavailable: false,
    pickedPhoto: 'file://media/Photo/41/opaque', metadata: {mimeType: 'video/mp4', hasVideo: 'yes', duration: '2500'},
    extractorCreates: 0, extractorReleases: 0, extractorActive: false, imageCreates: 0,
    permissionRequests: 0, permissionHook: async () => {}, prepareHook: async () => {},
    recorderCreates: 0, recorderPrepares: 0, recorderStarts: 0, recorderReleases: 0, removed: []};
  const io = {OpenMode: {READ_ONLY: 1, CREATE: 2, READ_WRITE: 4, TRUNC: 8},
    open: async (uri, mode) => {state.opens.push([uri, mode]); return {fd: 9};},
    close: async () => {state.closes++;}, stat: async () => ({size: state.size}),
    read: async (_fd, buffer) => {
      assert.equal(state.extractorActive, false, 'metadata descriptor must be released before byte reads');
      if (state.zeroRead) return 0;
      const count = Math.min(buffer.byteLength, state.chunk, state.input.length - state.offset);
      new Uint8Array(buffer).set(state.input.slice(state.offset, state.offset + count));
      state.offset += count; return count;
    },
    write: async (_fd, buffer) => {
      if (state.zeroWrite) return 0;
      const count = Math.min(buffer.byteLength, state.chunk);
      state.written.push(...new Uint8Array(buffer).slice(0, count)); return count;
    },
    fsync: async () => {if (state.failSync) throw new Error('fixture flush error'); state.syncs++;},
    unlink: async path => {state.removed.push(path);}
  };
  const modules = {
    wa_native: {sendContent: async (...args) => {state.nativeCalls.push(args); if (state.nativeError) throw new Error('ACCOUNT_OFFLINE'); return '{"messageId":"real"}';},
      getMessageMedia: async () => state.nativeBytes},
    '@kit.AbilityKit': {abilityAccessCtrl: {createAtManager: () => ({requestPermissionsFromUser: async () => {
      state.permissionRequests++; await state.permissionHook(); return {authResults: state.permissions};
    }})}},
    '@kit.MediaLibraryKit': {photoAccessHelper: {PhotoViewMIMETypes: {IMAGE_VIDEO_TYPE: '*/*'},
      PhotoViewPicker: class {async select() {return {photoUris: [state.pickedPhoto]};}}}},
    '@kit.CoreFileKit': {fileIo: io, picker: {DocumentViewPicker: class {async save() {return state.paths;} async select() {return state.paths;}}}, fileUri: {}},
    '@kit.CameraKit': {camera: {CameraPosition: {CAMERA_POSITION_BACK: 1}}, cameraPicker: {
      PickerMediaType: {PHOTO: 'photo', VIDEO: 'video'}, pick: async () => {if (state.cameraUnavailable) throw Error('native picker unavailable'); return {resultCode: 0, resultUri: state.pickedPhoto, mediaType: 'video'};}}},
    '@kit.ImageKit': {image: {PropertyKey: {ORIENTATION: 'orientation'},
      createImageSource: () => {state.imageCreates++; return {getImageInfo: async () => ({size: {width: 10, height: 20}}),
        getImageProperty: async () => '1', createPixelMap: async () => ({release: async () => {}}), release: async () => {}};},
      createImagePacker: () => ({packing: async () => new Uint8Array([255, 216, 255, 217]).buffer, release: async () => {}})}},
    '@kit.MediaKit': {media: {
      AudioSourceType: {AUDIO_SOURCE_TYPE_MIC: 1}, CodecMimeType: {AUDIO_AMR_WB: 'audio/amr-wb'}, ContainerFormatType: {CFT_AMR: 'amr'},
      createAVMetadataExtractor: async () => {state.extractorCreates++; state.extractorActive = true;
        return {fdSrc: undefined, fetchMetadata: async () => state.metadata,
          release: async () => {state.extractorActive = false; state.extractorReleases++;}};},
      createAVRecorder: async () => {state.recorderCreates++; return {on: () => {},
        prepare: async () => {state.recorderPrepares++; await state.prepareHook();},
        start: async () => {state.recorderStarts++;}, release: async () => {state.recorderReleases++;}};}
    }},
    '@kit.LocationKit': {geoLocationManager: {LocationRequestPriority: {FIRST_FIX: 1}, LocationRequestScenario: {UNSET: 0},
      getCurrentLocation: async () => {state.locations++; return {latitude: 1, longitude: 2};}}},
    '../models/ChatContentModels': {ChatContent: class {}}, './ProfilePhotoService': {photoOrientation: () => 1}
  };
  const exports = {};
  vm.runInNewContext(compiled.outputText, {exports, require: name => {assert(Object.hasOwn(modules, name), name); return modules[name];}}, {filename: path});
  return {state, api: exports};
}

test('chat media reads tolerate short reads and close the chosen URI after completion', async () => {
  const {state, api} = harness();
  assert.deepEqual(Array.from(new Uint8Array(await api.readChatFile('file://picked/media'))), Array.from(state.input));
  assert.equal(state.closes, 1);
  for (const badSize of [0, api.CHAT_MEDIA_LIMIT + 1]) {
    const other = harness(); other.state.size = badSize;
    await assert.rejects(other.api.readChatFile('file://picked/media'), /CHAT_MEDIA_SIZE/);
    assert.equal(other.state.offset, 0); assert.equal(other.state.closes, 1);
  }
  const eof = harness(); eof.state.zeroRead = true;
  await assert.rejects(eof.api.readChatFile('file://picked/media'), /CHAT_MEDIA_READ_FAILED/);
  assert.equal(eof.state.closes, 1);
});

test('media saving only writes a user chosen URI and handles short writes, cancellation and flush failure', async () => {
  const {state, api} = harness();
  assert.equal(await api.saveChatMedia({}, '../../secret/name.txt', state.input.buffer), true);
  assert.deepEqual(state.written, Array.from(state.input)); assert.equal(state.syncs, 1); assert.equal(state.closes, 1);
  const cancelled = harness(); cancelled.state.paths = [];
  assert.equal(await cancelled.api.saveChatMedia({}, 'name.txt', cancelled.state.input.buffer), false);
  assert.deepEqual(cancelled.state.opens, []);
  for (const failure of ['zeroWrite', 'failSync']) {
    const other = harness(); other.state[failure] = true;
    await assert.rejects(other.api.saveChatMedia({}, 'name.txt', other.state.input.buffer));
    assert.equal(other.state.closes, 1); assert.equal(other.state.syncs, 0);
  }
});

test('permission rejection cannot fetch or return a location and invalid downloads are rejected', async () => {
  const {state, api} = harness(); state.permissions = [-1];
  await assert.rejects(api.currentChatLocation({}), /CHAT_PERMISSION_DENIED/); assert.equal(state.locations, 0);
  state.nativeBytes = new ArrayBuffer(0);
  await assert.rejects(api.downloadChatMedia('chat@lid', '42'), /CHAT_MEDIA_SIZE/);
  state.nativeBytes = new ArrayBuffer(api.CHAT_MEDIA_LIMIT + 1);
  await assert.rejects(api.downloadChatMedia('chat@lid', '42'), /CHAT_MEDIA_SIZE/);
});

test('sending preserves operation scope and propagates an actual native failure', async () => {
  const {state, api} = harness(); state.nativeError = true;
  await assert.rejects(api.sendChatContent('chat@lid', {kind: 'document', name: 'Test.txt'}, state.input.buffer, 'operation-1001'), /ACCOUNT_OFFLINE/);
  assert.equal(state.nativeCalls.length, 1); assert.equal(state.nativeCalls[0][0], 'chat@lid');
  assert.equal(state.nativeCalls[0][3], 'operation-1001'); assert.equal(state.nativeCalls[0][2], state.input.buffer);
  assert.equal(api.safeChatFileName('../../a\\b\u0000<>.txt', 'Document'), 'b___.txt');
});

test('extensionless picker video uses actual metadata and a misleading video URI still normalizes an image', async () => {
  const video = harness();
  const result = await video.api.chooseChatAttachment({}, 'photo');
  assert.equal(result.content.kind, 'video'); assert.equal(result.content.mime, 'video/mp4'); assert.equal(result.content.seconds, 3);
  assert.deepEqual(Array.from(new Uint8Array(result.data)), Array.from(video.state.input));
  assert.equal(video.state.extractorCreates, 1); assert.equal(video.state.extractorReleases, 1); assert.equal(video.state.imageCreates, 0);
  const photo = harness(); photo.state.pickedPhoto = 'file://media/video/misleading.mp4'; photo.state.metadata = {mimeType: 'image/jpeg', hasVideo: 'no'};
  const normalized = await photo.api.chooseChatAttachment({}, 'photo');
  assert.equal(normalized.content.kind, 'image'); assert.equal(normalized.content.mime, 'image/jpeg');
  assert.equal(photo.state.imageCreates, 1); assert.deepEqual(Array.from(new Uint8Array(normalized.data)), [255, 216, 255, 217]);
});

test('oversize picker and camera video are rejected before extraction and malformed filename escapes remain literal', async () => {
  for (const kind of ['photo', 'camera']) {
    const other = harness(); other.state.size = other.api.CHAT_MEDIA_LIMIT + 1;
    await assert.rejects(other.api.chooseChatAttachment({}, kind), /CHAT_MEDIA_SIZE/);
    assert.equal(other.state.extractorCreates, 0); assert.equal(other.state.offset, 0); assert.equal(other.state.closes, 1);
  }
  const document = harness(); document.state.paths = ['file://docs/%invalid%name.txt'];
  const selected = await document.api.chooseChatAttachment({}, 'document');
  assert.equal(selected.content.name, '%invalid%name.txt'); assert.equal(selected.content.mime, 'text/plain');
});

test('a missing native camera is an explicit unavailable result with no fake capture', async () => {
  const h = harness(); h.state.cameraUnavailable = true;
  await assert.rejects(h.api.chooseChatAttachment({}, 'camera'), /CHAT_CAMERA_UNAVAILABLE/);
  assert.equal(h.state.imageCreates, 0); assert.equal(h.state.extractorCreates, 0); assert.deepEqual(h.state.opens, []);
});

test('leaving during microphone permission or recorder prepare cannot start the microphone', async () => {
  const before = harness(); const beforeRecorder = new before.api.ChatVoiceRecorder();
  await assert.rejects(beforeRecorder.start({cacheDir: '/cache'}, () => false), /CHAT_RECORDING_CANCELLED/);
  assert.equal(before.state.permissionRequests, 0); assert.equal(before.state.recorderCreates, 0);
  const permission = harness(); let current = true;
  permission.state.permissionHook = async () => {current = false;};
  await assert.rejects(new permission.api.ChatVoiceRecorder().start({cacheDir: '/cache'}, () => current), /CHAT_RECORDING_CANCELLED/);
  assert.equal(permission.state.recorderCreates, 0); assert.equal(permission.state.opens.length, 0);
  const prepare = harness(); let active = true;
  prepare.state.prepareHook = async () => {active = false;};
  await assert.rejects(new prepare.api.ChatVoiceRecorder().start({cacheDir: '/cache'}, () => active), /CHAT_RECORDING_CANCELLED/);
  assert.equal(prepare.state.recorderPrepares, 1); assert.equal(prepare.state.recorderStarts, 0);
  assert.equal(prepare.state.recorderReleases, 1); assert.equal(prepare.state.closes, 1); assert.equal(prepare.state.removed.length, 1);
});

test('explicit disposal while permission is pending prevents a later recorder start', async () => {
  const {state, api} = harness(); const recorder = new api.ChatVoiceRecorder();
  state.permissionHook = async () => {await recorder.dispose();};
  await assert.rejects(recorder.start({cacheDir: '/cache'}), /CHAT_RECORDING_CANCELLED/);
  assert.equal(state.recorderCreates, 0); assert.equal(state.opens.length, 0);
});

test('leaving after coarse-location permission does not initiate a location fix', async () => {
  const {state, api} = harness(); let active = true;
  state.permissionHook = async () => {active = false;};
  await assert.rejects(api.currentChatLocation({}, () => active), /CHAT_LOCATION_CANCELLED/);
  assert.equal(state.locations, 0);
});
