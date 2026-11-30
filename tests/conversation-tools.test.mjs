import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import {fileURLToPath} from 'node:url';
import vm from 'node:vm';

const require = createRequire(import.meta.url);
const ts = require(process.env.WHARMONY_TYPESCRIPT_PATH || 'D:/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
function evaluate(relative, modules) {
  const path = fileURLToPath(new URL(relative, import.meta.url));
  const result = ts.transpileModule(readFileSync(path, 'utf8'), {fileName: path,
    compilerOptions: {module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022}, reportDiagnostics: true});
  assert(!result.diagnostics?.some(row => row.category === ts.DiagnosticCategory.Error));
  const exports = {};
  vm.runInNewContext(result.outputText, {exports, require: name => {
    assert(Object.hasOwn(modules, name), 'unexpected module ' + name);
    return modules[name];
  }}, {filename: path});
  return exports;
}

test('only explicit safe HTTP(S) targets become clickable conversation links', () => {
  const helpers = evaluate('../entry/src/main/ets/models/ConversationToolsModels.ets', {'./ChatModels': {EMPTY_CONVERSATION: {}}});
  const urls = helpers.conversationLinks('One https://example.com/path?x=1&v=2. Again https://example.com/path?x=1&v=2. 中文 https://例子.中国/图片。');
  assert.deepEqual(Array.from(urls), ['https://example.com/path?x=1&v=2', 'https://例子.中国/图片']);
  for (const value of ['javascript:alert(1)', 'file:///private/message', 'data:text/html,test', 'https://user:password@example.com', 'https://@example.com', 'https://']) {
    assert.deepEqual(Array.from(helpers.conversationLinks(value)), []);
  }
  assert.deepEqual(Array.from(helpers.conversationLinks('HTTP://Example.com/a')), ['HTTP://Example.com/a']);
});

test('conversation tools preserve the exact chat scope and propagate native failures', async () => {
  const calls = [];
  const bridge = new Proxy({}, {get: (_target, name) => async (...args) => {
    calls.push([name, ...args]);
    if (name === 'clearConversation') throw new Error('CHAT_HAS_PENDING_MESSAGES');
    if (name === 'getConversationDetails') return JSON.stringify({phone: '', messages: 7});
    if (name === 'queryMessages') return JSON.stringify({items: [], nextCursor: '', revision: '12'});
    if (name === 'renameConversation') return JSON.stringify({id: args[0], title: args[1]});
  }});
  const service = evaluate('../entry/src/main/ets/services/ConversationToolsService.ets', {wa_native: bridge}).conversationToolsService;
  assert.equal((await service.details('111@lid')).messages, 7);
  assert.equal((await service.messages('111@lid', '%literal_', 'links', '100:2')).revision, '12');
  await service.star('111@lid', 1001, true);
  await service.mute('111@lid', 123456);
  await service.favorite('111@lid', true);
  assert.equal((await service.rename('222@s.whatsapp.net', 'New contact')).title, 'New contact');
  await assert.rejects(service.clear('111@lid', true), /CHAT_HAS_PENDING_MESSAGES/);
  assert.deepEqual(calls, [
    ['getConversationDetails', '111@lid'],
    ['queryMessages', '111@lid', '%literal_', 'links', '100:2', 50],
    ['setMessageStarred', '111@lid', '1001', true],
    ['setConversationMuted', '111@lid', 123456],
    ['setConversationFavorite', '111@lid', true],
    ['renameConversation', '222@s.whatsapp.net', 'New contact'],
    ['clearConversation', '111@lid', true]
  ]);
});
