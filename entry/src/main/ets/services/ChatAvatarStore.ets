import { ChatPhoto } from '../models/ChatModels';
import { chatService } from './ChatService';

class AvatarCacheEntry {
  url: string;
  expiresAt: number;

  constructor(url: string, expiresAt: number) {
    this.url = url;
    this.expiresAt = expiresAt;
  }
}

class ChatAvatarStore {
  private cache: Map<string, AvatarCacheEntry> = new Map<string, AvatarCacheEntry>();
  private pending: Map<string, Promise<string>> = new Map<string, Promise<string>>();
  private epoch: number = 0;

  async load(chatId: string): Promise<string> {
    const cached = this.cache.get(chatId);
    if (cached !== undefined && cached.expiresAt > Date.now()) { return cached.url; }
    const active = this.pending.get(chatId);
    if (active !== undefined) { return active; }
    const task: Promise<string> = this.read(chatId);
    this.pending.set(chatId, task);
    try {
      return await task;
    } finally {
      if (this.pending.get(chatId) === task) { this.pending.delete(chatId); }
    }
  }

  clear(): void {
    this.epoch++;
    this.cache.clear();
    this.pending.clear();
  }

  invalidate(chatId: string): void { this.cache.delete(chatId); }

  private async read(chatId: string): Promise<string> {
    const epoch = this.epoch;
    try {
      const photo: ChatPhoto = await chatService.photo(chatId);
      if (epoch !== this.epoch) { return ''; }
      const url = photo.state === 'found' ? photo.url : '';
      this.cache.set(chatId, new AvatarCacheEntry(url, Date.now() + (url.length > 0 ? 10 * 60 * 1000 : 30 * 1000)));
      return url;
    } catch (error) {
      if (epoch === this.epoch) { this.cache.set(chatId, new AvatarCacheEntry('', Date.now() + 5000)); }
      return '';
    }
  }
}

export const chatAvatarStore: ChatAvatarStore = new ChatAvatarStore();
