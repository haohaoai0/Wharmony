import {
  getConversationDetails, queryMessages, setMessageStarred, setConversationMuted,
  setConversationFavorite, renameConversation, clearConversation
} from 'wa_native';
import { Conversation, MessagePage } from '../models/ChatModels';
import { ConversationDetails } from '../models/ConversationToolsModels';

export class ConversationToolsService {
  async details(address: string): Promise<ConversationDetails> {
    return JSON.parse(await getConversationDetails(address)) as ConversationDetails;
  }
  async messages(address: string, query: string, category: string, cursor: string = ''): Promise<MessagePage> {
    return JSON.parse(await queryMessages(address, query, category, cursor, 50)) as MessagePage;
  }
  async star(address: string, rowId: number, starred: boolean): Promise<void> {
    await setMessageStarred(address, rowId.toString(), starred);
  }
  async mute(address: string, until: number): Promise<void> { await setConversationMuted(address, until); }
  async favorite(address: string, value: boolean): Promise<void> { await setConversationFavorite(address, value); }
  async rename(address: string, name: string): Promise<Conversation> {
    return JSON.parse(await renameConversation(address, name)) as Conversation;
  }
  async clear(address: string, keepStarred: boolean): Promise<void> { await clearConversation(address, keepStarred); }
}

export const conversationToolsService: ConversationToolsService = new ConversationToolsService();
