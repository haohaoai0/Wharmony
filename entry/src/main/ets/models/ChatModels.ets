// Read models from the Rust store. These are disposable presentation snapshots.
export interface Conversation {
  id: string;
  title: string;
  kind: string;
  activity: number;
  unread: number;
  draft: string;
  preview: string;
  previewKind: string;
  aliases?: string;
}

export interface ChatMessage {
  rowId: number;
  chatId: string;
  messageId: string;
  sender: string;
  senderName: string;
  fromMe: number;
  timestamp: number;
  body: string;
  kind: string;
  status: string;
  operationId: string;
  content?: string;
  starred?: number;
  reply?: string;
  reactions?: string;
  edited?: number;
  action?: string;
  actionStatus?: string;
}

export interface ConversationPage {
  items: Conversation[];
  nextCursor: string;
  revision: string;
}

export interface MessagePage {
  items: ChatMessage[];
  nextCursor: string;
  revision: string;
}

export interface ChatPhoto {
  state: string;
  id: string;
  url: string;
}

export const EMPTY_CONVERSATION: Conversation = {
  id: '', title: '', kind: 'direct', activity: 0, unread: 0, draft: '', preview: '', previewKind: ''
};

export function displayName(chat: Conversation): string {
  if (chat.title.length > 0 && chat.title !== chat.id) {
    return chat.title;
  }
  return chat.id.replace('@s.whatsapp.net', '').replace('@lid', '').replace('@g.us', '');
}

export function messagePlaceholder(kind: string): Resource {
  if (kind === 'revoked') { return $r('app.string.message_revoked'); }
  if (kind === 'image') { return $r('app.string.message_image'); }
  if (kind === 'video') { return $r('app.string.message_video'); }
  if (kind === 'audio') { return $r('app.string.message_audio'); }
  if (kind === 'document') { return $r('app.string.message_document'); }
  if (kind === 'sticker') { return $r('app.string.message_sticker'); }
  if (kind === 'contact') { return $r('app.string.message_contact'); }
  if (kind === 'location') { return $r('app.string.message_location'); }
  if (kind === 'poll') { return $r('app.string.chat_attach_poll'); }
  if (kind === 'event') { return $r('app.string.chat_attach_event'); }
  if (kind === 'disappearing') { return $r('app.string.message_disappearing'); }
  if (kind === 'view_once') { return $r('app.string.message_view_once'); }
  return $r('app.string.message_unsupported');
}

export function statusLabel(status: string): Resource {
  if (status === 'queued') { return $r('app.string.status_queued'); }
  if (status === 'submitting') { return $r('app.string.status_submitting'); }
  if (status === 'submitted') { return $r('app.string.status_submitted'); }
  if (status === 'acknowledged') { return $r('app.string.status_acknowledged'); }
  if (status === 'delivered') { return $r('app.string.status_delivered'); }
  if (status === 'read') { return $r('app.string.status_read'); }
  if (status === 'synced') { return $r('app.string.status_synced'); }
  if (status === 'failed') { return $r('app.string.status_failed'); }
  return $r('app.string.status_unknown');
}

export function shortTime(timestamp: number): string {
  if (timestamp <= 0) { return ''; }
  const date = new Date(timestamp);
  return `${date.getHours().toString().padStart(2, '0')}:${date.getMinutes().toString().padStart(2, '0')}`;
}

export function calendarDate(timestamp: number): string {
  const date = new Date(timestamp);
  return `${date.getFullYear()}/${date.getMonth() + 1}/${date.getDate()}`;
}
