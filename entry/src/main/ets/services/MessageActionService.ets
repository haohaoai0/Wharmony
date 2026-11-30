import { replyText, forwardMessage, actOnMessage, refreshMessageRows, listStarredMessages } from 'wa_native';
import { ChatMessage, MessagePage } from '../models/ChatModels';

export interface MessageActionResult {
  operation: string;
  chatId: string;
  action: string;
  status: string;
  envelopeId: string;
}
export interface MessageReply { messageId: string; sender: string; body: string; kind: string; }
export interface MessageReaction { sender: string; emoji: string; }

export function readMessageReply(value: string | undefined): MessageReply | null {
  if (value === undefined || value.length === 0) { return null; }
  try {
    const reply = JSON.parse(value) as MessageReply;
    if (reply === null || typeof reply.messageId !== 'string' || typeof reply.sender !== 'string' ||
      typeof reply.body !== 'string' || typeof reply.kind !== 'string') { return null; }
    return reply;
  } catch (error) { return null; }
}
export function readMessageReactions(value: string | undefined): MessageReaction[] {
  if (value === undefined || value.length === 0) { return []; }
  try {
    const rows = JSON.parse(value) as MessageReaction[];
    if (!Array.isArray(rows)) { return []; }
    return rows.filter((row: MessageReaction): boolean => row !== null && typeof row.sender === 'string' && typeof row.emoji === 'string' && row.emoji.length > 0);
  } catch (error) { return []; }
}
export function messageReactionLabel(value: string | undefined): string {
  const counts = new Map<string, number>();
  readMessageReactions(value).forEach((row: MessageReaction): void => { counts.set(row.emoji, (counts.get(row.emoji) ?? 0) + 1); });
  const labels: string[] = [];
  counts.forEach((count: number, emoji: string): void => { labels.push(emoji + (count > 1 ? ' ' + count.toString() : '')); });
  return labels.join('  ');
}
export function messageActionLabel(action: string | undefined): Resource {
  if (action === 'edit') { return $r('app.string.message_action_edit'); }
  if (action === 'revoke') { return $r('app.string.message_action_revoke'); }
  return $r('app.string.message_action_react');
}
export function messageActionStatus(status: string | undefined): Resource {
  if (status === 'submitting') { return $r('app.string.message_action_preparing'); }
  if (status === 'acknowledged') { return $r('app.string.message_action_acknowledged'); }
  if (status === 'observed') { return $r('app.string.message_action_observed'); }
  if (status === 'superseded') { return $r('app.string.message_action_superseded'); }
  if (status === 'failed') { return $r('app.string.message_action_failed'); }
  if (status === 'rejected') { return $r('app.string.message_action_rejected'); }
  if (status === 'unknown') { return $r('app.string.message_action_unknown'); }
  return $r('app.string.message_action_submitted');
}
export function messageActionFailure(error: Error): Resource {
  if (error.message.indexOf('MESSAGE_ACTION_PENDING') >= 0 || error.message.indexOf('SETTINGS_OPERATION_PENDING') >= 0) { return $r('app.string.message_action_pending'); }
  if (error.message.indexOf('ADVANCED_CHAT_PRIVACY_ENABLED') >= 0) { return $r('app.string.message_action_restricted'); }
  if (error.message.indexOf('MESSAGE_ACTION_UNAVAILABLE') >= 0) { return $r('app.string.message_action_unavailable'); }
  return $r('app.string.message_action_request_failed');
}
export function canActOnMessage(message: ChatMessage): boolean {
  if (['disappearing', 'view_once', 'unsupported', 'revoked'].indexOf(message.kind) >= 0) { return false; }
  return message.fromMe === 0 || ['acknowledged', 'delivered', 'read', 'synced'].indexOf(message.status) >= 0;
}
export function newMessageOperation(): string {
  return 'm-' + Date.now().toString() + '-' + Math.floor(Math.random() * 1000000000).toString();
}
export class MessageActionService {
  async reply(message: ChatMessage, body: string, operation: string): Promise<ChatMessage> {
    return JSON.parse(await replyText(message.chatId, message.rowId.toString(), body, operation)) as ChatMessage;
  }
  async forward(message: ChatMessage, destination: string, operation: string): Promise<ChatMessage> {
    return JSON.parse(await forwardMessage(message.chatId, message.rowId.toString(), destination, operation)) as ChatMessage;
  }
  async act(message: ChatMessage, action: string, value: string, operation: string): Promise<MessageActionResult> {
    return JSON.parse(await actOnMessage(message.chatId, message.rowId.toString(), action, value, operation)) as MessageActionResult;
  }
  async refresh(address: string, ids: number[]): Promise<ChatMessage[]> {
    return JSON.parse(await refreshMessageRows(address, JSON.stringify(ids))) as ChatMessage[];
  }
  async starred(query: string, cursor: string = ''): Promise<MessagePage> {
    return JSON.parse(await listStarredMessages(query, cursor, 50)) as MessagePage;
  }
}
export const messageActionService: MessageActionService = new MessageActionService();
