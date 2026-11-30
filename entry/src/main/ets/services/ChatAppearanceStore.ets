import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { fileIo } from '@kit.CoreFileKit';
import { ChatWallpaper, BUILTIN_CHAT_WALLPAPERS } from '../models/ChatWallpapers';

export interface ChatPalette {
  id: string;
  label: Resource;
  bubble: ResourceColor;
  background: ResourceColor;
  highlight: ResourceColor;
}

export interface ChatWallpaperSettings {
  wallpaper: string;
  source: string;
  photo: string;
  official: string;
  dim?: number;
}

export function wallpaperDim(value: number | undefined): number {
  return typeof value === 'number' && Number.isFinite(value) ? Math.max(0, Math.min(1, value)) : 0;
}

// Dimming is composited separately from the reusable wallpaper pixels.
export function wallpaperTextureStyle(settings: ChatWallpaperSettings): string {
  return JSON.stringify([settings.wallpaper, settings.source, settings.photo, settings.official]);
}

// Local colour presets. These are not downloaded WhatsApp theme packages.
export const CHAT_PALETTES: ChatPalette[] = [
  { id: 'classic', label: $r('app.string.theme_classic'), bubble: $r('app.color.chat_outgoing'), background: $r('app.color.chat_background'), highlight: $r('app.color.brand_tint') },
  { id: 'blue', label: $r('app.string.theme_blue'), bubble: $r('app.color.theme_blue_bubble'), background: $r('app.color.theme_blue_background'), highlight: $r('app.color.theme_blue_highlight') },
  { id: 'ocean', label: $r('app.string.theme_ocean'), bubble: $r('app.color.theme_ocean_bubble'), background: $r('app.color.theme_ocean_background'), highlight: $r('app.color.theme_ocean_highlight') },
  { id: 'graphite', label: $r('app.string.theme_graphite'), bubble: $r('app.color.theme_graphite_bubble'), background: $r('app.color.theme_graphite_background'), highlight: $r('app.color.theme_graphite_highlight') },
  { id: 'lilac', label: $r('app.string.theme_lilac'), bubble: $r('app.color.theme_lilac_bubble'), background: $r('app.color.theme_lilac_background'), highlight: $r('app.color.theme_lilac_highlight') },
  { id: 'rose', label: $r('app.string.theme_rose'), bubble: $r('app.color.theme_rose_bubble'), background: $r('app.color.theme_rose_background'), highlight: $r('app.color.theme_rose_highlight') },
  { id: 'peach', label: $r('app.string.theme_peach'), bubble: $r('app.color.theme_peach_bubble'), background: $r('app.color.theme_peach_background'), highlight: $r('app.color.theme_peach_highlight') },
  { id: 'mint', label: $r('app.string.theme_mint'), bubble: $r('app.color.theme_mint_bubble'), background: $r('app.color.theme_mint_background'), highlight: $r('app.color.theme_mint_highlight') }
];

export function chatPalette(id: string): ChatPalette {
  return CHAT_PALETTES.find((palette: ChatPalette): boolean => palette.id === id) ?? CHAT_PALETTES[0];
}

interface ChatWallpaperRecord {
  chatId: string;
  wallpaper: string;
  source: string;
  photo: string;
  official?: string;
  dim?: number;
}

interface ChatAppearanceSettings {
  version: number;
  bubble: string;
  wallpaper: string;
  source: string;
  photo: string;
  official?: string;
  dim?: number;
  application?: ChatWallpaperSettings;
  chats?: ChatWallpaperRecord[];
}

function defaultSettings(): ChatAppearanceSettings {
  return { version: 1, bubble: 'classic', wallpaper: 'classic', source: 'doodle', photo: '' };
}

function defaultChatWallpaper(chatId: string): ChatWallpaperRecord {
  return { chatId: chatId, wallpaper: 'classic', source: 'doodle', photo: '' };
}

function copyChatWallpaper(settings: ChatWallpaperRecord): ChatWallpaperRecord {
  return { chatId: settings.chatId, wallpaper: settings.wallpaper, source: settings.source,
    photo: settings.photo, official: settings.official, dim: settings.dim === undefined ? undefined : wallpaperDim(settings.dim) };
}

function copyChatWallpapers(settings: ChatWallpaperRecord[]): ChatWallpaperRecord[] {
  const result: ChatWallpaperRecord[] = [];
  for (const item of settings) { result.push(copyChatWallpaper(item)); }
  return result;
}

function copyWallpaperSettings(settings: ChatWallpaperSettings): ChatWallpaperSettings {
  return { wallpaper: settings.wallpaper, source: settings.source, photo: settings.photo, official: settings.official ?? '',
    dim: settings.dim === undefined ? undefined : wallpaperDim(settings.dim) };
}

function copySettings(settings: ChatAppearanceSettings): ChatAppearanceSettings {
  const result: ChatAppearanceSettings = { version: 1, bubble: settings.bubble, wallpaper: settings.wallpaper,
    source: settings.source, photo: settings.photo, official: settings.official,
    dim: settings.dim === undefined ? undefined : wallpaperDim(settings.dim) };
  if (settings.application !== undefined) { result.application = copyWallpaperSettings(settings.application); }
  if (settings.chats !== undefined) { result.chats = copyChatWallpapers(settings.chats); }
  return result;
}

export class ChatAppearanceStore {
  private store: preferences.Preferences | null = null;
  private writes: Promise<void> = Promise.resolve();
  private restoring: Promise<void> | null = null;
  private current: ChatAppearanceSettings = defaultSettings();
  private chatWallpapers: ChatWallpaperRecord[] = [];
  private filesDir: string = '';
  private revision: number = 0;
  private dimPreviewGeneration: number = 0;
  private dimPreviewOwner: number = 0;
  private dimPreviewChat: string = '';
  private dimPreviewGlobal: boolean = false;
  private dimPreviewValue: number = 0;

  private publishDimPreview(): void {
    AppStorage.setOrCreate('chatWallpaperDimPreviewRevision',
      (AppStorage.get<number>('chatWallpaperDimPreviewRevision') ?? 0) + 1);
  }
  beginDimPreview(chatId: string, global: boolean, value: number): number {
    this.dimPreviewOwner = ++this.dimPreviewGeneration;
    this.dimPreviewChat = chatId; this.dimPreviewGlobal = global || chatId.length === 0;
    this.dimPreviewValue = wallpaperDim(value); this.publishDimPreview();
    return this.dimPreviewOwner;
  }
  updateDimPreview(owner: number, value: number): void {
    if (owner !== this.dimPreviewOwner || owner === 0) { return; }
    this.dimPreviewValue = wallpaperDim(value); this.publishDimPreview();
  }
  endDimPreview(owner: number): void {
    if (owner !== this.dimPreviewOwner || owner === 0) { return; }
    this.dimPreviewOwner = 0; this.dimPreviewChat = ''; this.publishDimPreview();
  }
  effectiveWallpaperDim(chatId: string = '', application: boolean = false): number {
    const scoped = this.chatWallpapers.find((row: ChatWallpaperRecord): boolean => row.chatId === chatId);
    if (this.dimPreviewOwner !== 0) {
      if (this.dimPreviewGlobal && (application || scoped?.dim === undefined)) { return this.dimPreviewValue; }
      if (!this.dimPreviewGlobal && !application && this.dimPreviewChat === chatId) { return this.dimPreviewValue; }
    }
    return wallpaperDim(application ? this.wallpaperForApplication().dim : this.wallpaperForChat(chatId).dim);
  }

  async restore(context: common.Context): Promise<void> {
    if (this.restoring !== null) { return this.restoring; }
    this.filesDir = context.filesDir;
    const task = this.load(context);
    this.restoring = task;
    try { await task; }
    catch (error) { this.restoring = null; throw new Error('APPEARANCE_LOAD_FAILED'); }
  }

  private managedPhoto(uri: string): boolean {
    const prefix = `file://${this.filesDir}/chat-wallpaper-`;
    return this.filesDir.length > 0 && uri.startsWith(prefix) &&
      /^[0-9]+(-[0-9a-z]+)?\.jpg$/.test(uri.substring(prefix.length));
  }

  private publish(settings: ChatAppearanceSettings): void {
    AppStorage.setOrCreate('chatBubbleTheme', settings.bubble);
    AppStorage.setOrCreate('chatWallpaperTheme', settings.wallpaper);
    AppStorage.setOrCreate('chatWallpaperSource', settings.source);
    AppStorage.setOrCreate('chatWallpaperPhoto', settings.photo);
    AppStorage.setOrCreate('chatWallpaperOfficial', settings.official ?? '');
    AppStorage.setOrCreate('chatApplicationWallpaperEnabled', settings.application !== undefined);
    this.revision++;
    AppStorage.setOrCreate('chatAppearanceRevision', this.revision);
  }

  private validOfficial(id: string): boolean {
    return BUILTIN_CHAT_WALLPAPERS.some((row: ChatWallpaper): boolean => row.id === id);
  }

  private normalizeRecord(record: ChatWallpaperRecord): boolean {
    if (typeof record.chatId !== 'string' || record.chatId.length === 0 || typeof record.wallpaper !== 'string' ||
      typeof record.source !== 'string' || typeof record.photo !== 'string') { return false; }
    record.wallpaper = chatPalette(record.wallpaper).id;
    if (record.source === 'official') {
      if (typeof record.official !== 'string' || !this.validOfficial(record.official)) {
        record.source = 'doodle';
        record.official = undefined;
        record.photo = '';
        return false;
      }
      record.photo = '';
    } else if (record.source === 'photo') {
      record.official = undefined;
      if (!this.managedPhoto(record.photo)) {
        record.source = 'doodle';
        record.photo = '';
        return false;
      }
    } else {
      record.source = record.source === 'solid' ? 'solid' : 'doodle';
      record.photo = '';
      record.official = undefined;
    }
    return true;
  }

  private normalizeApplication(record: ChatWallpaperSettings): boolean {
    if (typeof record.wallpaper !== 'string' || typeof record.source !== 'string' ||
      typeof record.photo !== 'string') { return false; }
    record.wallpaper = chatPalette(record.wallpaper).id;
    if (record.source === 'official') {
      if (typeof record.official !== 'string' || !this.validOfficial(record.official)) {
        record.source = 'doodle';
        record.official = '';
        record.photo = '';
        return false;
      }
      record.photo = '';
    } else if (record.source === 'photo') {
      record.official = '';
      if (!this.managedPhoto(record.photo)) {
        record.source = 'doodle';
        record.photo = '';
        return false;
      }
    } else {
      record.source = record.source === 'solid' ? 'solid' : 'doodle';
      record.photo = '';
      record.official = '';
    }
    return true;
  }

  private async load(context: common.Context): Promise<void> {
    try {
      const store = await preferences.getPreferences(context, { name: 'wharmony_appearance' });
      let next = defaultSettings();
      let loadedChats: ChatWallpaperRecord[] = [];
      const saved = String(await store.get('settings', ''));
      let warning = '';
      if (saved.length > 0) {
        try {
          const parsed = JSON.parse(saved) as ChatAppearanceSettings;
          if (parsed.version !== 1 || typeof parsed.bubble !== 'string' || typeof parsed.wallpaper !== 'string' ||
            typeof parsed.source !== 'string' || typeof parsed.photo !== 'string') {
            throw new Error('INVALID_APPEARANCE');
          }
          next = copySettings(parsed);
          if (next.application !== undefined) {
            if (!this.normalizeApplication(next.application)) {
              warning = 'SETTINGS_INVALID';
              next.application = undefined;
            } else if (next.application.source === 'photo' && !await fileIo.access(next.application.photo.substring(7))) {
              next.application.source = 'doodle';
              next.application.photo = '';
              next.application.official = '';
              warning = 'PHOTO_MISSING';
            }
          }
          if (parsed.chats !== undefined) {
            if (!Array.isArray(parsed.chats)) { throw new Error('INVALID_APPEARANCE'); }
            for (const item of parsed.chats) {
              const record = copyChatWallpaper(item);
              if (!this.normalizeRecord(record)) { warning = 'SETTINGS_INVALID'; continue; }
              if (loadedChats.some((row: ChatWallpaperRecord): boolean => row.chatId === record.chatId)) {
                warning = 'SETTINGS_INVALID';
                continue;
              }
              if (record.source === 'photo' && !await fileIo.access(record.photo.substring(7))) {
                record.source = 'doodle';
                record.photo = '';
                warning = 'PHOTO_MISSING';
              }
              loadedChats.push(record);
            }
          }
        } catch (error) { warning = 'SETTINGS_INVALID'; }
      } else {
        // Read the original four keys once; the first explicit save migrates the complete record.
        next.bubble = String(await store.get('bubble', 'classic'));
        next.wallpaper = String(await store.get('wallpaper', 'classic'));
        next.source = String(await store.get('source', 'doodle'));
        next.photo = String(await store.get('photo', ''));
      }
      next.bubble = chatPalette(next.bubble).id;
      next.wallpaper = chatPalette(next.wallpaper).id;
      if (next.source === 'official') {
        if (typeof next.official !== 'string' || !this.validOfficial(next.official)) {
          warning = 'OFFICIAL_WALLPAPER_MISSING';
          next.source = 'doodle';
          next.official = undefined;
        }
        next.photo = '';
      } else if (next.source === 'photo') {
        next.official = undefined;
        if (!this.managedPhoto(next.photo) || !await fileIo.access(next.photo.substring(7))) {
          warning = 'PHOTO_MISSING';
          next.source = 'doodle';
          next.photo = '';
        }
      } else {
        next.source = next.source === 'solid' ? 'solid' : 'doodle';
        next.photo = '';
        next.official = undefined;
      }
      this.current = next;
      this.chatWallpapers = loadedChats;
      this.store = store;
      this.publish(next);
      AppStorage.setOrCreate('chatAppearanceRecovery', warning);
      // Retain unrecognized/recovery files. Only stale, app-created, unreferenced
      // images are eligible; recent files may belong to an import still copying.
      if (warning.length === 0) { await this.cleanOrphans(); }
    } catch (error) {
      this.store = null;
      throw new Error('APPEARANCE_LOAD_FAILED');
    }
  }

  private async removePhoto(uri: string): Promise<void> {
    if (!this.managedPhoto(uri)) { return; }
    try { await fileIo.unlink(uri.substring(7)); }
    catch (error) { /* A missing old image does not invalidate the committed appearance. */ }
  }

  private photoReferenced(uri: string, settings: ChatAppearanceSettings, chats: ChatWallpaperRecord[]): boolean {
    if (settings.photo === uri) { return true; }
    if (settings.application !== undefined && settings.application.photo === uri) { return true; }
    return chats.some((row: ChatWallpaperRecord): boolean => row.photo === uri);
  }

  private async cleanOrphans(): Promise<void> {
    try {
      const files = await fileIo.listFile(this.filesDir);
      const cutoff = Date.now() / 1000 - 300;
      for (const name of files) {
        const uri = `file://${this.filesDir}/${name}`;
        if (!this.managedPhoto(uri) || this.photoReferenced(uri, this.current, this.chatWallpapers)) { continue; }
        try {
          const stat = await fileIo.stat(uri.substring(7));
          if (stat.mtime < cutoff) { await this.removePhoto(uri); }
        } catch (error) { /* Cleanup can be retried on a later process start. */ }
      }
    } catch (error) { /* Appearance remains usable when directory enumeration fails. */ }
  }

  private snapshot(settings: ChatAppearanceSettings, chats: ChatWallpaperRecord[]): ChatAppearanceSettings {
    const result = copySettings(settings);
    if (chats.length > 0) { result.chats = copyChatWallpapers(chats); }
    else { result.chats = undefined; }
    return result;
  }

  private async removeReplacedPhotos(previous: ChatAppearanceSettings, next: ChatAppearanceSettings,
    previousChats: ChatWallpaperRecord[], nextChats: ChatWallpaperRecord[]): Promise<void> {
    const oldPhotos: string[] = [];
    if (previous.photo.length > 0) { oldPhotos.push(previous.photo); }
    if (previous.application !== undefined && previous.application.photo.length > 0 &&
      !oldPhotos.some((photo: string): boolean => photo === previous.application?.photo)) {
      oldPhotos.push(previous.application.photo);
    }
    for (const row of previousChats) {
      if (row.photo.length > 0 && !oldPhotos.some((photo: string): boolean => photo === row.photo)) { oldPhotos.push(row.photo); }
    }
    for (const photo of oldPhotos) {
      if (!this.photoReferenced(photo, next, nextChats)) { await this.removePhoto(photo); }
    }
  }

  private replaceChatSettings(items: ChatWallpaperRecord[], chatId: string,
    change: (settings: ChatWallpaperRecord) => void): void {
    let index = -1;
    for (let i = 0; i < items.length; i++) {
      if (items[i].chatId === chatId) { index = i; break; }
    }
    const next = index >= 0 ? copyChatWallpaper(items[index]) : defaultChatWallpaper(chatId);
    change(next);
    if (index >= 0) { items[index] = next; } else { items.push(next); }
  }

  private removeChatSettings(items: ChatWallpaperRecord[], chatId: string): void {
    for (let i = 0; i < items.length; i++) {
      if (items[i].chatId === chatId) { items.splice(i, 1); return; }
    }
  }

  private update(change: (settings: ChatAppearanceSettings) => void,
    chatChange: (settings: ChatWallpaperRecord[]) => void): Promise<void> {
    const task = this.writes.catch((): void => {}).then(async (): Promise<void> => {
      if (this.restoring !== null) { await this.restoring; }
      const store = this.store;
      if (store === null) { throw new Error('APPEARANCE_NOT_READY'); }
      const previous = this.current;
      const previousChats = copyChatWallpapers(this.chatWallpapers);
      const next = copySettings(previous);
      const nextChats = copyChatWallpapers(previousChats);
      change(next);
      chatChange(nextChats);
      if (next.source === 'photo' && (!this.managedPhoto(next.photo) || !await fileIo.access(next.photo.substring(7)))) {
        throw new Error('INVALID_WALLPAPER');
      }
      if (next.application !== undefined && next.application.source === 'photo' &&
        (!this.managedPhoto(next.application.photo) || !await fileIo.access(next.application.photo.substring(7)))) {
        throw new Error('INVALID_WALLPAPER');
      }
      for (const row of nextChats) {
        if (row.source === 'photo' && (!this.managedPhoto(row.photo) || !await fileIo.access(row.photo.substring(7)))) {
          throw new Error('INVALID_WALLPAPER');
        }
      }
      try {
        await store.put('settings', JSON.stringify(this.snapshot(next, nextChats)));
        await store.flush();
      } catch (error) {
        // Preferences.put changes its memory cache before flush. Restore it so a later
        // unrelated save cannot accidentally persist an earlier rejected modification.
        try { await store.put('settings', JSON.stringify(this.snapshot(previous, previousChats))); } catch (rollbackError) {}
        throw new Error('APPEARANCE_SAVE_FAILED');
      }
      this.current = next;
      this.chatWallpapers = nextChats;
      this.publish(next);
      AppStorage.setOrCreate('chatAppearanceRecovery', '');
      await this.removeReplacedPhotos(previous, next, previousChats, nextChats);
    });
    this.writes = task;
    return task;
  }

  wallpaperForChat(chatId: string): ChatWallpaperSettings {
    if (chatId.length > 0) {
      const scoped = this.chatWallpapers.find((row: ChatWallpaperRecord): boolean => row.chatId === chatId);
      if (scoped !== undefined) {
        return { wallpaper: scoped.wallpaper, source: scoped.source, photo: scoped.photo, official: scoped.official ?? '',
          dim: scoped.dim ?? this.current.dim };
      }
    }
    return { wallpaper: this.current.wallpaper, source: this.current.source, photo: this.current.photo,
      official: this.current.official ?? '', dim: this.current.dim };
  }

  applicationWallpaper(): ChatWallpaperSettings | null {
    if (this.current.application === undefined) { return null; }
    const result = copyWallpaperSettings(this.current.application);
    if (result.dim === undefined) { result.dim = this.current.dim; }
    return result;
  }
  wallpaperForApplication(): ChatWallpaperSettings {
    return this.applicationWallpaper() ?? this.wallpaperForChat('');
  }

  applicationWallpaperEnabled(): boolean {
    return this.current.application !== undefined;
  }

  clearApplicationWallpaper(): Promise<void> {
    return this.update((settings: ChatAppearanceSettings): void => {
      settings.application = undefined;
    }, (_items: ChatWallpaperRecord[]): void => {});
  }

  saveWallpaperDim(value: number, chatId: string = '', applyGlobally: boolean = true): Promise<void> {
    if (!Number.isFinite(value) || value < 0 || value > 1) { return Promise.reject(new Error('INVALID_WALLPAPER_DIM')); }
    const dim = Math.round(value * 100) / 100;
    const global = applyGlobally || chatId.length === 0;
    return this.update((settings: ChatAppearanceSettings): void => {
      if (global) {
        settings.dim = dim;
        if (settings.application !== undefined) { settings.application.dim = dim; }
      }
    }, (items: ChatWallpaperRecord[]): void => {
      if (global) { return; }
      const index = items.findIndex((item: ChatWallpaperRecord): boolean => item.chatId === chatId);
      if (index >= 0) { items[index].dim = dim; }
      else {
        const current = this.wallpaperForChat(chatId);
        items.push({ chatId: chatId, wallpaper: current.wallpaper, source: current.source,
          photo: current.photo, official: current.official, dim: dim });
      }
    });
  }

  savePaletteForChat(id: string, scope: string, chatId: string, applyToApplication: boolean): Promise<void> {
    if (chatId.length === 0) { return this.savePalette(id, scope, chatId, true); }
    if (scope !== 'both' && scope !== 'bubble' && scope !== 'wallpaper') {
      return Promise.reject(new Error('INVALID_APPEARANCE_SCOPE'));
    }
    const paletteId = chatPalette(id).id;
    return this.update((settings: ChatAppearanceSettings): void => {
      if (scope === 'both' || scope === 'bubble') { settings.bubble = paletteId; }
      if (scope === 'both' || scope === 'wallpaper') {
        if (applyToApplication) {
          const current: ChatWallpaperSettings = settings.application === undefined ?
            { wallpaper: settings.wallpaper, source: settings.source, photo: settings.photo, official: settings.official ?? '', dim: settings.dim } :
            copyWallpaperSettings(settings.application);
          current.wallpaper = paletteId;
          settings.application = current;
        } else {
          settings.application = undefined;
        }
      }
    }, (items: ChatWallpaperRecord[]): void => {
      if (scope === 'both' || scope === 'wallpaper') {
        this.replaceChatSettings(items, chatId, (settings: ChatWallpaperRecord): void => { settings.wallpaper = paletteId; });
      }
    });
  }

  resetForChat(chatId: string, _applyToApplication: boolean): Promise<void> {
    if (chatId.length === 0) { return this.reset(chatId, true); }
    return this.update((settings: ChatAppearanceSettings): void => {
      settings.application = undefined;
    }, (items: ChatWallpaperRecord[]): void => { this.removeChatSettings(items, chatId); });
  }

  async saveWallpaperForChat(source: string, photo: string, chatId: string, applyToApplication: boolean): Promise<void> {
    if (chatId.length === 0) { return this.saveWallpaper(source, photo, chatId, true); }
    if (source !== 'doodle' && source !== 'solid' && source !== 'photo') { throw new Error('INVALID_WALLPAPER'); }
    if (source === 'photo' && photo.length === 0) { throw new Error('INVALID_WALLPAPER'); }
    return this.update((settings: ChatAppearanceSettings): void => {
      if (applyToApplication) {
        const current: ChatWallpaperSettings = settings.application === undefined ?
          { wallpaper: settings.wallpaper, source: settings.source, photo: settings.photo, official: settings.official ?? '', dim: settings.dim } :
          copyWallpaperSettings(settings.application);
        current.source = source;
        current.photo = source === 'photo' ? photo : '';
        current.official = '';
        settings.application = current;
      } else {
        settings.application = undefined;
      }
    }, (items: ChatWallpaperRecord[]): void => {
      this.replaceChatSettings(items, chatId, (settings: ChatWallpaperRecord): void => {
        settings.source = source;
        settings.photo = source === 'photo' ? photo : '';
        settings.official = undefined;
      });
    });
  }

  saveOfficialWallpaperForChat(id: string, chatId: string, applyToApplication: boolean): Promise<void> {
    if (chatId.length === 0) { return this.saveOfficialWallpaper(id, chatId, true); }
    if (!this.validOfficial(id)) { return Promise.reject(new Error('INVALID_OFFICIAL_WALLPAPER')); }
    return this.update((settings: ChatAppearanceSettings): void => {
      if (applyToApplication) {
        const current: ChatWallpaperSettings = settings.application === undefined ?
          { wallpaper: settings.wallpaper, source: settings.source, photo: settings.photo, official: settings.official ?? '', dim: settings.dim } :
          copyWallpaperSettings(settings.application);
        current.source = 'official';
        current.official = id;
        current.photo = '';
        settings.application = current;
      } else {
        settings.application = undefined;
      }
    }, (items: ChatWallpaperRecord[]): void => {
      this.replaceChatSettings(items, chatId, (settings: ChatWallpaperRecord): void => {
        settings.source = 'official';
        settings.official = id;
        settings.photo = '';
      });
    });
  }

  savePalette(id: string, scope: string, chatId: string = '', applyGlobally: boolean = true): Promise<void> {
    if (scope !== 'both' && scope !== 'bubble' && scope !== 'wallpaper') {
      return Promise.reject(new Error('INVALID_APPEARANCE_SCOPE'));
    }
    const global = applyGlobally || chatId.length === 0;
    return this.update((settings: ChatAppearanceSettings): void => {
      if (scope === 'both' || scope === 'bubble') { settings.bubble = chatPalette(id).id; }
      if (global && (scope === 'both' || scope === 'wallpaper')) { settings.wallpaper = chatPalette(id).id; settings.application = undefined; }
    }, (items: ChatWallpaperRecord[]): void => {
      if (!global && (scope === 'both' || scope === 'wallpaper')) {
        this.replaceChatSettings(items, chatId, (settings: ChatWallpaperRecord): void => { settings.wallpaper = chatPalette(id).id; });
      }
    });
  }

  reset(chatId: string = '', applyGlobally: boolean = true): Promise<void> {
    const global = applyGlobally || chatId.length === 0;
    return this.update((settings: ChatAppearanceSettings): void => {
      if (global) {
        settings.bubble = 'classic'; settings.wallpaper = 'classic'; settings.source = 'doodle'; settings.photo = '';
        settings.official = undefined;
        settings.application = undefined;
        settings.dim = undefined;
      }
    }, (items: ChatWallpaperRecord[]): void => {
      if (!global) { this.removeChatSettings(items, chatId); }
    });
  }

  async saveWallpaper(source: string, photo: string = '', chatId: string = '', applyGlobally: boolean = true): Promise<void> {
    if (source !== 'doodle' && source !== 'solid' && source !== 'photo') { throw new Error('INVALID_WALLPAPER'); }
    if (source === 'photo' && photo.length === 0) { throw new Error('INVALID_WALLPAPER'); }
    const global = applyGlobally || chatId.length === 0;
    return this.update((settings: ChatAppearanceSettings): void => {
      if (global) {
        settings.source = source;
        settings.photo = source === 'photo' ? photo : '';
        settings.official = undefined;
        settings.application = undefined;
      }
    }, (items: ChatWallpaperRecord[]): void => {
      if (!global) {
        this.replaceChatSettings(items, chatId, (settings: ChatWallpaperRecord): void => {
          settings.source = source;
          settings.photo = source === 'photo' ? photo : '';
          settings.official = undefined;
        });
      }
    });
  }

  saveOfficialWallpaper(id: string, chatId: string = '', applyGlobally: boolean = true): Promise<void> {
    if (!this.validOfficial(id)) { return Promise.reject(new Error('INVALID_OFFICIAL_WALLPAPER')); }
    const global = applyGlobally || chatId.length === 0;
    return this.update((settings: ChatAppearanceSettings): void => {
      if (global) {
        settings.source = 'official';
        settings.official = id;
        settings.photo = '';
        settings.application = undefined;
      }
    }, (items: ChatWallpaperRecord[]): void => {
      if (!global) {
        this.replaceChatSettings(items, chatId, (settings: ChatWallpaperRecord): void => {
          settings.source = 'official';
          settings.official = id;
          settings.photo = '';
        });
      }
    });
  }
}

export const chatAppearanceStore: ChatAppearanceStore = new ChatAppearanceStore();
