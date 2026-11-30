// Exercise actual ETS pagination logic; rows are offline fixtures, never installed into an app/store.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const require = createRequire(import.meta.url);
const ts = require(process.env.WHARMONY_TYPESCRIPT_PATH || 'D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const file = fileURLToPath(new URL('../entry/src/main/ets/services/ConversationSnapshotReader.ets', import.meta.url));
const result = ts.transpileModule(readFileSync(file, 'utf8'), {
  fileName: file, compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 }, reportDiagnostics: true
});
assert(!result.diagnostics?.some(item => item.category === ts.DiagnosticCategory.Error), 'Reader did not transpile');
const exports = {};
vm.runInNewContext(result.outputText, { exports, require: name => { throw Error('Unexpected runtime dependency: ' + name); } }, { filename: file });
const { readConversationSnapshot: read, extendConversationSnapshot: extend } = exports;
const row = id => ({ id, title: id, kind: 'direct', activity: 1, unread: 0, draft: '', preview: '', previewKind: '' });
const page = (ids, revision, nextCursor = '') => ({ items: ids.map(row), revision, nextCursor });
const ids = snapshot => Array.from(snapshot.items, item => item.id);
const source = replies => {
  const requests = [];
  return { requests, async conversations(query, filter, cursor) {
    requests.push({ query, filter, cursor });
    assert(replies.length > 0, 'Unexpected extra page request');
    const value = replies.shift();
    if (value instanceof Error) throw value;
    return value;
  } };
};

test('stable pages keep Rust ordering and use the returned cursor with the same query/filter', async () => {
  const s = source([page(['a', 'b'], '4', 'cursor-b'), page(['c'], '4', 'cursor-c')]);
  const snapshot = await read(s, 'search fixture', 'group', 2);
  assert.deepEqual(ids(snapshot), ['a', 'b', 'c']);
  assert.equal(snapshot.revision, '4'); assert.equal(snapshot.nextCursor, 'cursor-c'); assert.equal(snapshot.pages, 2);
  assert.deepEqual(s.requests, [{ query: 'search fixture', filter: 'group', cursor: '' },
    { query: 'search fixture', filter: 'group', cursor: 'cursor-b' }]);
});

test('a reorder between pages restarts the complete requested range before publication', async () => {
  const s = source([page(['a', 'b'], '4', 'old-b'), page(['d'], '5'),
    page(['c', 'a'], '5', 'new-a'), page(['b', 'd'], '5')]);
  const snapshot = await read(s, '', 'all', 2);
  assert.deepEqual(ids(snapshot), ['c', 'a', 'b', 'd']);
  assert.equal(snapshot.revision, '5');
  assert.deepEqual(s.requests.map(item => item.cursor), ['', 'old-b', '', 'new-a']);
});

test('continued incoming changes reject without mutating the last committed snapshot', async () => {
  const previous = { ...page(['a', 'b'], '1', 'old'), pages: 1 };
  const frozen = JSON.stringify(previous);
  const s = source([page(['b', 'c'], '2'), page(['c', 'a'], '2', 'two'), page(['d'], '3'),
    page(['d', 'c'], '3', 'three'), page(['a'], '4')]);
  await assert.rejects(extend(s, '', 'all', previous), /CONVERSATION_SNAPSHOT_CHANGED/);
  assert.equal(s.requests.length, 5); assert.equal(JSON.stringify(previous), frozen);
});

test('appending a page from a newer revision rereads existing pages so a moved row is not lost', async () => {
  const previous = { ...page(['a', 'b'], '9', 'old-b'), pages: 1 };
  const s = source([page(['d'], '10'), page(['c', 'a'], '10', 'new-a'), page(['b', 'd'], '10')]);
  const snapshot = await extend(s, '', 'all', previous);
  assert.deepEqual(ids(snapshot), ['c', 'a', 'b', 'd']);
  assert.equal(snapshot.pages, 2); assert.equal(snapshot.revision, '10');
  assert.deepEqual(ids(previous), ['a', 'b']);
});

test('a stable append preserves old rows while duplicate keys force a fresh bounded read', async () => {
  const previous = { ...page(['a', 'b'], '3', 'cursor'), pages: 1 };
  const stable = await extend(source([page(['c'], '3')]), '', 'all', previous);
  assert.deepEqual(ids(stable), ['a', 'b', 'c']);
  const s = source([page(['b', 'c'], '3'), page(['a', 'b'], '3', 'fresh'), page(['c'], '3')]);
  assert.deepEqual(ids(await extend(s, '', 'all', previous)), ['a', 'b', 'c']);
  assert.equal(s.requests.length, 3);
});

test('duplicates in both complete attempts are rejected instead of reaching LazyForEach', async () => {
  const s = source([page(['a', 'a'], '1'), page(['a', 'a'], '1')]);
  await assert.rejects(read(s, '', 'all', 1), /CONVERSATION_SNAPSHOT_CHANGED/);
  assert.equal(s.requests.length, 2);
});

test('empty/exhausted results stop fetching and reader errors stay visible to the caller', async () => {
  const s = source([page([], '7')]);
  const snapshot = await read(s, 'no matches', 'unread', 4);
  assert.deepEqual(ids(snapshot), []); assert.equal(snapshot.pages, 1); assert.equal(s.requests.length, 1);
  assert.equal(await extend(s, 'no matches', 'unread', snapshot), snapshot);
  const failure = new Error('fixture storage unavailable');
  await assert.rejects(read(source([failure]), '', 'all', 1), error => error === failure);
});

test('group member search paginates account contacts while regular contacts use the chat list', async () => {
  const contactsFile = fileURLToPath(new URL('../entry/src/main/ets/components/ContactsPage.ets', import.meta.url));
  const contactsCode = readFileSync(contactsFile, 'utf8');
  const contactsLogic = contactsCode.slice(0, contactsCode.indexOf('  @Builder'))
    .replace('export struct ContactsPage', 'export class ContactsPage') + '\n}\n';
  const compiled = ts.transpileModule(contactsLogic, {
    fileName: contactsFile,
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, experimentalDecorators: true },
    reportDiagnostics: true
  });
  assert(!compiled.diagnostics?.some(item => item.category === ts.DiagnosticCategory.Error), 'Contacts page did not transpile');
  const reader = source([
    page(['first'], '9', 'contact-cursor'),
    page(['synced-without-a-chat'], '9'),
    page([], '9')
  ]);
  const contactsExports = {};
  let runSearch;
  vm.runInNewContext(compiled.outputText, {
    exports: contactsExports,
    require: name => {
      if (name.endsWith('ChatService')) return { chatService: reader };
      if (name.endsWith('ConversationSnapshotReader')) return exports;
      if (name.endsWith('WharmonyChrome')) return { ChromeMetrics: class { load() {} } };
      if (name.endsWith('SystemMaterial')) return { ControlMaterialCache: class {} };
      if (name.endsWith('AccentColors')) return { APP_ACCENT_KEY: 'accent' };
      if (name.endsWith('MaterialSettingsStore')) return { MATERIAL_REVISION_KEY: 'revision' };
      throw Error('Unexpected runtime dependency: ' + name);
    },
    Component: value => value,
    Prop: () => () => {},
    State: () => {},
    StorageProp: () => () => {},
    Scroller: class {},
    $r: id => id,
    setTimeout: callback => { runSearch = callback; return 1; },
    clearTimeout: () => {}
  }, { filename: contactsFile });

  const groupPicker = new contactsExports.ContactsPage();
  groupPicker.alive = true;
  groupPicker.selectMembers = true;
  groupPicker.search('contact name');
  runSearch();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(groupPicker.hasMore, true);
  await groupPicker.load(true);
  assert.deepEqual(Array.from(groupPicker.contacts, contact => contact.id), ['first', 'synced-without-a-chat']);
  assert.equal(groupPicker.hasMore, false);

  const recentPicker = new contactsExports.ContactsPage();
  recentPicker.alive = true;
  await recentPicker.load(false);
  assert.deepEqual(reader.requests, [
    { query: 'contact name', filter: 'contacts', cursor: '' },
    { query: 'contact name', filter: 'contacts', cursor: 'contact-cursor' },
    { query: '', filter: 'all', cursor: '' }
  ]);
});
