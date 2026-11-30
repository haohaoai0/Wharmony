import { common } from '@kit.AbilityKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { chatAppearanceStore } from './ChatAppearanceStore';

// Import only the explicitly selected image. A late picker/copy result must not
// replace a newer selection or a page the user has already left.
export async function importChatWallpaper(context: common.Context, current: () => boolean,
  chatId: string = '', applyGlobally: boolean = true): Promise<boolean> {
  let picked: fileIo.File | null = null;
  let source: image.ImageSource | null = null;
  let destination: string = '';
  let committed: boolean = false;
  try {
    const picker = new photoAccessHelper.PhotoViewPicker();
    const options: photoAccessHelper.PhotoSelectOptions = {
      MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE, maxSelectNumber: 1
    };
    const result = await picker.select(options);
    if (!current() || result.photoUris.length === 0) { return false; }
    picked = await fileIo.open(result.photoUris[0], fileIo.OpenMode.READ_ONLY);
    const stat = await fileIo.stat(picked.fd);
    if (stat.size > 32 * 1024 * 1024 || stat.size <= 0) { throw new Error('INVALID_WALLPAPER'); }
    source = image.createImageSource(picked.fd);
    const info = await source.getImageInfo();
    if (info.size.width <= 0 || info.size.height <= 0) { throw new Error('INVALID_WALLPAPER'); }
    if (!current()) { return false; }
    destination = `${context.filesDir}/chat-wallpaper-${Date.now()}-${Math.floor(Math.random() * 1000000000).toString(36)}.jpg`;
    await fileIo.copyFile(picked.fd, destination);
    if (!current()) { return false; }
    await chatAppearanceStore.saveWallpaper('photo', `file://${destination}`, chatId, applyGlobally);
    committed = true;
    return true;
  } finally {
    if (source !== null) { try { await source.release(); } catch (releaseError) {} }
    if (picked !== null) { try { await fileIo.close(picked); } catch (closeError) {} }
    if (!committed && destination.length > 0) {
      try { await fileIo.unlink(destination); } catch (cleanupError) {}
    }
  }
}
