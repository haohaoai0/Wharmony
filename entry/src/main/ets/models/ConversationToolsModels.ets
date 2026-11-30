import { Conversation, EMPTY_CONVERSATION } from './ChatModels';

// Disposable read models; the authoritative messages and settings stay in Rust.
export interface ConversationDetails {
  chat: Conversation;
  phone: string;
  messages: number;
  media: number;
  links: number;
  documents: number;
  starred: number;
  bytes: number;
  mutedUntil: number;
  favorite: boolean;
}

export const EMPTY_CONVERSATION_DETAILS: ConversationDetails = {
  chat: EMPTY_CONVERSATION, phone: '', messages: 0, media: 0, links: 0,
  documents: 0, starred: 0, bytes: 0, mutedUntil: 0, favorite: false
};

export interface ConversationContentPreview {
  name?: string;
  caption?: string;
  mime?: string;
  size?: number;
  seconds?: number;
  description?: string;
}

export function readableBytes(bytes: number): string {
  if (bytes < 1024) { return `${Math.max(0, bytes)} B`; }
  if (bytes < 1024 * 1024) { return `${(bytes / 1024).toFixed(1)} KB`; }
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

// Only explicit HTTP(S) links become actions. Never pass arbitrary message text
// to a Want, script URL, file URI or custom application scheme.
export function conversationLinks(body: string): string[] {
  const matches: string[] = body.match(/https?:\/\/[^\s<>"'\u0000-\u001f]+/gi) ?? [];
  const result: string[] = [];
  for (let index: number = 0; index < matches.length; index++) {
    const candidate: string = matches[index].replace(/[\)\]\},.;!?，。！？；：]+$/g, '');
    if (/^https?:\/\/[^\s\/?#@:]+(?::[0-9]+)?(?:[\/?#]|$)/i.test(candidate) && result.indexOf(candidate) < 0) {
      result.push(candidate);
    }
  }
  return result;
}
