import { Conversation, ConversationPage } from '../models/ChatModels';

// Disposable read snapshots only. The Rust store supplies every row and revision.
export interface ConversationPageReader {
  conversations(query: string, filter: string, cursor: string): Promise<ConversationPage>;
}

export interface ConversationSnapshot extends ConversationPage {
  pages: number;
}

function appendUnique(rows: Conversation[], added: Conversation[], ids: Set<string>): boolean {
  for (let index = 0; index < added.length; index++) {
    const row = added[index];
    if (ids.has(row.id)) { return false; }
    ids.add(row.id);
    rows.push(row);
  }
  return true;
}

async function readAttempt(reader: ConversationPageReader, query: string, filter: string,
  requestedPages: number): Promise<ConversationSnapshot | null> {
  const rows: Conversation[] = [];
  const ids = new Set<string>();
  let cursor = '';
  let revision = '';
  let pages = 0;
  for (let index = 0; index < Math.max(1, requestedPages); index++) {
    const page = await reader.conversations(query, filter, cursor);
    if (index === 0) { revision = page.revision; }
    if (page.revision !== revision || !appendUnique(rows, page.items, ids)) { return null; }
    pages++;
    cursor = page.nextCursor;
    if (cursor.length === 0) { break; }
  }
  const snapshot: ConversationSnapshot = { items: rows, nextCursor: cursor, revision: revision, pages: pages };
  return snapshot;
}

export async function readConversationSnapshot(reader: ConversationPageReader, query: string, filter: string,
  requestedPages: number): Promise<ConversationSnapshot> {
  // One immediate restart absorbs a normal incoming-message reorder. Continued churn
  // keeps the last committed UI snapshot and follows the existing retry/poll path.
  for (let attempt = 0; attempt < 2; attempt++) {
    const snapshot = await readAttempt(reader, query, filter, requestedPages);
    if (snapshot !== null) { return snapshot; }
  }
  throw new Error('CONVERSATION_SNAPSHOT_CHANGED');
}

export async function extendConversationSnapshot(reader: ConversationPageReader, query: string, filter: string,
  previous: ConversationSnapshot): Promise<ConversationSnapshot> {
  if (previous.nextCursor.length === 0) { return previous; }
  const page = await reader.conversations(query, filter, previous.nextCursor);
  const rows: Conversation[] = [];
  const ids = new Set<string>();
  if (page.revision === previous.revision && appendUnique(rows, previous.items, ids) &&
    appendUnique(rows, page.items, ids)) {
    const snapshot: ConversationSnapshot = { items: rows, nextCursor: page.nextCursor,
      revision: page.revision, pages: previous.pages + 1 };
    return snapshot;
  }
  // The old cursor belongs to a different ordering. Re-read the visible range
  // from the beginning instead of concatenating pages from different revisions.
  return readConversationSnapshot(reader, query, filter, previous.pages + 1);
}
