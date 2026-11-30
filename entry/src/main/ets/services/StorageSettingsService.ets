import { common } from '@kit.AbilityKit';
import { fileIo, ListFileOptions } from '@kit.CoreFileKit';

// SDK @ohos.file.fs: lstat/listFile/unlinkSync are available since API 9;
// ListFileOptions.listNum is typed since API 11. No permission outside this
// application's sandbox is requested. Neither metadata results nor errors
// expose file names, paths, account identifiers, or file contents.
export enum StorageResultStatus { Complete = 0, Partial = 1, Failed = 2, Busy = 3 }

export class StorageDirectoryUsage {
  status: StorageResultStatus = StorageResultStatus.Failed;
  bytes: number = 0;
  files: number = 0;
  directories: number = 0;
  skippedLinks: number = 0;
  skippedSpecial: number = 0;
  skippedUnsafe: number = 0;
  failures: number = 0;
  limited: boolean = false;
}

export class StorageUsageSnapshot {
  status: StorageResultStatus = StorageResultStatus.Failed;
  files: StorageDirectoryUsage = new StorageDirectoryUsage();
  cache: StorageDirectoryUsage = new StorageDirectoryUsage();
  sampledAt: number = 0;
}

export class StorageClearResult {
  status: StorageResultStatus = StorageResultStatus.Failed;
  deletedFiles: number = 0;
  // Logical sizes observed immediately before unlink, not disk blocks reclaimed.
  deletedFileBytes: number = 0;
  protectedEntries: number = 0;
  changedEntries: number = 0;
  failures: number = 0;
  limited: boolean = false;
  usage: StorageUsageSnapshot = new StorageUsageSnapshot();
}

interface StorageRoots { files: string; cache: string; }
interface DirectoryIdentity { path: string; inode: string; }
interface DirectoryTask { path: string; depth: number; guards: DirectoryIdentity[]; }
interface CacheCandidate {
  path: string;
  inode: string;
  bytes: number;
  modified: number;
  changed: number;
  guards: DirectoryIdentity[];
}

class ScanBudget {
  entries: number = 0;
  deadline: number = Date.now() + 5000;
}

class DirectoryScan {
  usage: StorageDirectoryUsage = new StorageDirectoryUsage();
  candidates: CacheCandidate[] = [];
  protectedEntries: number = 0;
}

const MAX_ENTRIES: number = 2048;
const MAX_CHILDREN: number = 256;
const MAX_DEPTH: number = 12;
const MAX_ROOT_PARTS: number = 32;
const MAX_BYTES: number = 9007199254740991;

function safeRoot(path: string): boolean {
  if (typeof path !== 'string' || path.length <= 1 || path.length > 1024 || !path.startsWith('/') ||
    path.indexOf('\\') >= 0 || /[\u0000-\u001f]/.test(path)) { return false; }
  const parts: string[] = path.substring(1).split('/');
  if (parts.length > MAX_ROOT_PARTS) { return false; }
  for (let index: number = 0; index < parts.length; index++) {
    if (parts[index].length === 0 || parts[index] === '.' || parts[index] === '..') { return false; }
  }
  return true;
}

function inside(root: string, path: string): boolean { return path.startsWith(root + '/'); }

function rootsFor(context: common.Context): StorageRoots {
  const files: string = context.filesDir;
  const cache: string = context.cacheDir;
  if (!safeRoot(files) || !safeRoot(cache) || files === cache || inside(files, cache) || inside(cache, files)) {
    throw new Error('STORAGE_ROOT_BOUNDARY');
  }
  return { files: files, cache: cache };
}

function safeName(name: string): boolean {
  return typeof name === 'string' && name.length > 0 && name.length <= 255 && name !== '.' && name !== '..' &&
    name.indexOf('/') < 0 && name.indexOf('\\') < 0 && !/[\u0000-\u001f]/.test(name);
}

function protectedCachePath(root: string, path: string): boolean {
  if (!inside(root, path)) { return true; }
  const parts: string[] = path.substring(root.length + 1).toLowerCase().split('/');
  for (let index: number = 0; index < parts.length; index++) {
    const name: string = parts[index];
    if (name === 'wharmony' || name === 'protocol.db' || name.startsWith('protocol.db-') ||
      name === 'app.db' || name.startsWith('app.db-') || name.startsWith('chat-wallpaper-')) { return true; }
  }
  return false;
}

function regularSize(stat: fileIo.Stat): boolean {
  return Number.isFinite(stat.size) && stat.size >= 0 && stat.size <= MAX_BYTES && Math.floor(stat.size) === stat.size;
}

function scanStatus(usage: StorageDirectoryUsage): StorageResultStatus {
  return usage.failures > 0 || usage.limited || usage.skippedLinks > 0 || usage.skippedSpecial > 0 || usage.skippedUnsafe > 0 ?
    StorageResultStatus.Partial : StorageResultStatus.Complete;
}

function combinedStatus(files: StorageResultStatus, cache: StorageResultStatus): StorageResultStatus {
  if (files === StorageResultStatus.Failed && cache === StorageResultStatus.Failed) { return StorageResultStatus.Failed; }
  return files === StorageResultStatus.Complete && cache === StorageResultStatus.Complete ?
    StorageResultStatus.Complete : StorageResultStatus.Partial;
}

export class StorageSettingsService {
  private operating: boolean = false;

  async inspect(context: common.Context): Promise<StorageUsageSnapshot> {
    if (this.operating) {
      const busy: StorageUsageSnapshot = new StorageUsageSnapshot();
      busy.status = StorageResultStatus.Busy;
      return busy;
    }
    this.operating = true;
    try { return await this.snapshot(rootsFor(context)); }
    catch (error) { return new StorageUsageSnapshot(); }
    finally { this.operating = false; }
  }

  // Caller obtains explicit user confirmation before invoking this operation.
  // Only regular files below the current cacheDir can reach unlinkSync.
  // No rmdir API is used: HarmonyOS rmdir recursively removes unknown children.
  async clearCache(context: common.Context): Promise<StorageClearResult> {
    const result: StorageClearResult = new StorageClearResult();
    if (this.operating) { result.status = StorageResultStatus.Busy; return result; }
    this.operating = true;
    let roots: StorageRoots | null = null;
    try {
      roots = rootsFor(context);
      // Also validate the read-only root before trusting the disjoint roots.
      await this.rootGuards(roots.files);
      const scan: DirectoryScan = await this.scan(roots.cache, true);
      result.protectedEntries = scan.protectedEntries;
      result.limited = scan.usage.limited;
      result.failures = scan.usage.failures;
      if (scan.usage.status !== StorageResultStatus.Failed) {
        const deadline: number = Date.now() + 5000;
        for (let index: number = 0; index < scan.candidates.length; index++) {
          if (Date.now() >= deadline) { result.limited = true; break; }
          const candidate: CacheCandidate = scan.candidates[index];
          if (!inside(roots.cache, candidate.path) || protectedCachePath(roots.cache, candidate.path)) {
            result.changedEntries++;
            continue;
          }
          try {
            // Recheck all ancestor identities and the final file synchronously,
            // so this ArkTS task cannot yield between its checks and unlink.
            // The path-based SDK has no atomic unlinkat; a concurrent native
            // writer may still race. Changed entries are conservatively kept.
            this.assertGuardsSync(candidate.guards);
            const current: fileIo.Stat = fileIo.lstatSync(candidate.path);
            if (current.isSymbolicLink() || !current.isFile() || !regularSize(current) ||
              current.ino.toString() !== candidate.inode || current.size !== candidate.bytes ||
              current.mtime !== candidate.modified || current.ctime !== candidate.changed) {
              result.changedEntries++;
              continue;
            }
            fileIo.unlinkSync(candidate.path);
            result.deletedFiles++;
            result.deletedFileBytes += current.size;
          } catch (error) { result.failures++; }
          if ((index + 1) % 8 === 0) {
            await new Promise<void>((resolve): void => { setTimeout((): void => { resolve(); }, 0); });
          }
        }
      }
      result.usage = await this.snapshot(roots);
      if (scan.usage.status === StorageResultStatus.Failed || (result.failures > 0 && result.deletedFiles === 0)) {
        result.status = StorageResultStatus.Failed;
      } else if (scan.usage.status !== StorageResultStatus.Complete || result.failures > 0 || result.changedEntries > 0 ||
        result.protectedEntries > 0 || result.limited || result.usage.status !== StorageResultStatus.Complete || result.usage.cache.files > 0) {
        result.status = StorageResultStatus.Partial;
      } else { result.status = StorageResultStatus.Complete; }
      return result;
    } catch (error) {
      result.failures++;
      if (roots !== null) { result.usage = await this.snapshot(roots); }
      return result;
    } finally { this.operating = false; }
  }

  private async snapshot(roots: StorageRoots): Promise<StorageUsageSnapshot> {
    const result: StorageUsageSnapshot = new StorageUsageSnapshot();
    // Per-area budgets keep a huge files tree from hiding the cache result.
    result.files = (await this.scan(roots.files, false)).usage;
    result.cache = (await this.scan(roots.cache, false)).usage;
    result.sampledAt = Date.now();
    result.status = combinedStatus(result.files.status, result.cache.status);
    return result;
  }

  private async rootGuards(root: string): Promise<DirectoryIdentity[]> {
    const parts: string[] = root.substring(1).split('/');
    const guards: DirectoryIdentity[] = [];
    let path: string = '';
    for (let index: number = 0; index < parts.length; index++) {
      path += '/' + parts[index];
      const stat: fileIo.Stat = await fileIo.lstat(path);
      if (stat.isSymbolicLink() || !stat.isDirectory()) { throw new Error('STORAGE_ROOT_UNSAFE'); }
      guards.push({ path: path, inode: stat.ino.toString() });
    }
    return guards;
  }

  private async assertGuards(guards: DirectoryIdentity[]): Promise<void> {
    for (let index: number = 0; index < guards.length; index++) {
      const guard: DirectoryIdentity = guards[index];
      const stat: fileIo.Stat = await fileIo.lstat(guard.path);
      if (stat.isSymbolicLink() || !stat.isDirectory() || stat.ino.toString() !== guard.inode) {
        throw new Error('STORAGE_DIRECTORY_CHANGED');
      }
    }
  }

  private assertGuardsSync(guards: DirectoryIdentity[]): void {
    for (let index: number = 0; index < guards.length; index++) {
      const guard: DirectoryIdentity = guards[index];
      const stat: fileIo.Stat = fileIo.lstatSync(guard.path);
      if (stat.isSymbolicLink() || !stat.isDirectory() || stat.ino.toString() !== guard.inode) {
        throw new Error('STORAGE_DIRECTORY_CHANGED');
      }
    }
  }

  private async scan(root: string, collect: boolean): Promise<DirectoryScan> {
    const result: DirectoryScan = new DirectoryScan();
    const usage: StorageDirectoryUsage = result.usage;
    let guards: DirectoryIdentity[] = [];
    try { guards = await this.rootGuards(root); }
    catch (error) { usage.failures++; return result; }
    const pending: DirectoryTask[] = [{ path: root, depth: 0, guards: guards }];
    const visited: Set<string> = new Set<string>();
    const budget: ScanBudget = new ScanBudget();
    while (pending.length > 0) {
      if (budget.entries >= MAX_ENTRIES || Date.now() >= budget.deadline) { usage.limited = true; break; }
      const task: DirectoryTask | undefined = pending.pop();
      if (task === undefined) { break; }
      try {
        await this.assertGuards(task.guards);
        const limit: number = Math.min(MAX_CHILDREN + 1, MAX_ENTRIES - budget.entries + 1);
        const options: ListFileOptions = { recursion: false, listNum: limit };
        const names: string[] = await fileIo.listFile(task.path, options);
        // At the sentinel bound we cannot prove the native list was exhaustive.
        if (names.length >= limit) { usage.limited = true; }
        const count: number = Math.min(names.length, MAX_CHILDREN, MAX_ENTRIES - budget.entries);
        for (let index: number = 0; index < count; index++) {
          if (Date.now() >= budget.deadline) { usage.limited = true; break; }
          budget.entries++;
          const name: string = names[index];
          if (!safeName(name)) { usage.skippedUnsafe++; continue; }
          const path: string = task.path + '/' + name;
          if (!inside(root, path) || visited.has(path)) { usage.skippedUnsafe++; continue; }
          visited.add(path);
          try {
            await this.assertGuards(task.guards);
            const stat: fileIo.Stat = await fileIo.lstat(path);
            if (stat.isSymbolicLink()) { usage.skippedLinks++; continue; }
            if (stat.isDirectory()) {
              usage.directories++;
              if (task.depth >= MAX_DEPTH) { usage.limited = true; continue; }
              const childGuards: DirectoryIdentity[] = task.guards.slice();
              childGuards.push({ path: path, inode: stat.ino.toString() });
              pending.push({ path: path, depth: task.depth + 1, guards: childGuards });
            } else if (stat.isFile() && regularSize(stat) && usage.bytes + stat.size <= MAX_BYTES) {
              usage.files++;
              usage.bytes += stat.size;
              if (collect) {
                if (protectedCachePath(root, path)) { result.protectedEntries++; }
                else {
                  result.candidates.push({ path: path, inode: stat.ino.toString(), bytes: stat.size,
                    modified: stat.mtime, changed: stat.ctime, guards: task.guards });
                }
              }
            } else { usage.skippedSpecial++; }
          } catch (error) { usage.failures++; }
        }
        if (count < names.length) { usage.limited = true; }
      } catch (error) { usage.failures++; }
    }
    usage.status = scanStatus(usage);
    return result;
  }
}

export const storageSettingsService: StorageSettingsService = new StorageSettingsService();
