import { getChatLists, getChatListMembers, saveChatList, deleteChatList, getChatStatistics, exportConversation } from 'wa_native';
import { common } from '@kit.AbilityKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';

export interface ChatList { id: string; name: string; count: number; }
export interface ChatStatistics { conversations: number; messages: number; textBytes: number; pending: number; }
export class ChatSettingsService {
  async lists(): Promise<ChatList[]> { return JSON.parse(await getChatLists()) as ChatList[]; }
  async members(id: string): Promise<string[]> { return JSON.parse(await getChatListMembers(id)) as string[]; }
  async save(id: string, name: string, members: string[]): Promise<string> { return saveChatList(id, name, JSON.stringify(members)); }
  async remove(id: string): Promise<void> { await deleteChatList(id); }
  async statistics(): Promise<ChatStatistics> { return JSON.parse(await getChatStatistics()) as ChatStatistics; }
  async export(context: common.Context, address: string, current: () => boolean): Promise<boolean> {
    // A single SQLite read transaction supplies the visible message snapshot.
    // Neither the protocol database nor unsent drafts/keys are exported.
    const json = await exportConversation(address);
    if (!current()) { return false; }
    const options: picker.DocumentSaveOptions = { newFileNames: ['Wharmony-chat-' + Date.now().toString() + '.json'], fileSuffixChoices: ['JSON|.json'] };
    const destinations = await new picker.DocumentViewPicker(context).save(options);
    if (!current() || destinations.length === 0) { return false; }
    let output: fileIo.File | null = null;
    try {
      output = await fileIo.open(destinations[0], fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      const bytes = new util.TextEncoder().encodeInto(json);
      let offset = 0;
      while (offset < bytes.byteLength) {
        const piece = bytes.slice(offset, Math.min(offset + 65536, bytes.byteLength));
        const count = await fileIo.write(output.fd, piece.buffer);
        if (count <= 0 || count > piece.byteLength) { throw new Error('CHAT_EXPORT_WRITE_FAILED'); }
        offset += count;
      }
      await fileIo.fsync(output.fd);
      await fileIo.close(output); output = null;
      return true;
    } finally { if (output !== null) { try { await fileIo.close(output); } catch (error) {} } }
  }
}
export const chatSettingsService: ChatSettingsService = new ChatSettingsService();
