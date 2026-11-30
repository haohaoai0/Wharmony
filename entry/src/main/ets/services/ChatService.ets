import {
  chatRevision, listChats, listMessages, openChat, saveDraft,
  markChatRead, sendText, retryMessage, normalizeAddress, getChatPhoto
} from 'wa_native';
import { ChatMessage, ChatPhoto, Conversation, ConversationPage, MessagePage } from '../models/ChatModels';
import { ConversationPageReader } from './ConversationSnapshotReader';

// The bridge returns versioned, named read models. Never log serialized payloads or native errors.
export class ChatService implements ConversationPageReader {
  async revision(): Promise<string> { return chatRevision(); }
  async conversations(query: string, filter: string, cursor: string = ''): Promise<ConversationPage> {
    return JSON.parse(await listChats(query, filter, cursor, 50)) as ConversationPage;
  }
  async messages(chat: string, cursor: string = '', limit: number = 50): Promise<MessagePage> {
    return JSON.parse(await listMessages(chat, cursor, limit)) as MessagePage;
  }
  async open(phone: string): Promise<Conversation> {
    const compact = phone.replace(/[\s()+-]/g, '');
    if (!/^[1-9][0-9]{5,14}$/.test(compact)) { throw new Error('INVALID_PHONE_NUMBER'); }
    return JSON.parse(await openChat(normalizeAddress(`${compact}@s.whatsapp.net`))) as Conversation;
  }
  async draft(chat: string, text: string): Promise<void> { await saveDraft(chat, text); }
  async openAddress(address: string): Promise<Conversation> {
    return JSON.parse(await openChat(normalizeAddress(address))) as Conversation;
  }
  async readLocally(chat: string): Promise<void> { await markChatRead(chat); }
  async send(chat: string, text: string, operation: string): Promise<ChatMessage> {
    return JSON.parse(await sendText(chat, text, operation)) as ChatMessage;
  }
  async retry(chat: string, id: string): Promise<void> { await retryMessage(chat, id); }
  async photo(chat: string): Promise<ChatPhoto> {
    return JSON.parse(await getChatPhoto(chat)) as ChatPhoto;
  }
}

export const chatService: ChatService = new ChatService();
