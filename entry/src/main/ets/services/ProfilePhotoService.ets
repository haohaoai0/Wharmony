import { common } from '@kit.AbilityKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';

export interface OwnPhoto { state: string; id: string; url: string; }
export function photoOrientation(value: string): number {
  const normalized = value.trim().toLowerCase();
  const labels: string[] = ['top-left', 'top-right', 'bottom-right', 'bottom-left', 'left-top', 'right-top', 'right-bottom', 'left-bottom'];
  const index = labels.indexOf(normalized);
  if (index >= 0) { return index + 1; }
  if (/^[1-8]$/.test(normalized)) { return Number(normalized); }
  throw new Error('INVALID_PHOTO_ORIENTATION');
}
async function orient(pixels: image.PixelMap, value: number): Promise<void> {
  // TIFF/EXIF orientation, matching the SDK image.Orientation enum. Apply
  // mirroring before clockwise rotation, then crop the displayed center.
  if (value === 2 || value === 5 || value === 7) { await pixels.flip(true, false); }
  else if (value === 4) { await pixels.flip(false, true); }
  if (value === 3) { await pixels.rotate(180); }
  else if (value === 5 || value === 8) { await pixels.rotate(270); }
  else if (value === 6 || value === 7) { await pixels.rotate(90); }
}
export class ProfilePhotoCandidate {
  bytes: ArrayBuffer = new ArrayBuffer(0);
  preview: image.PixelMap | null = null;
  async dispose(): Promise<void> {
    this.bytes = new ArrayBuffer(0);
    const preview = this.preview; this.preview = null;
    if (preview !== null) { await preview.release(); }
  }
}
export async function chooseProfilePhoto(context: common.Context, current: () => boolean): Promise<ProfilePhotoCandidate | null> {
  let file: fileIo.File | null = null;
  let source: image.ImageSource | null = null;
  let pixels: image.PixelMap | null = null;
  let packer: image.ImagePacker | null = null;
  let previewSource: image.ImageSource | null = null;
  let candidate: ProfilePhotoCandidate | null = null;
  let transferred = false;
  try {
    const result = await new photoAccessHelper.PhotoViewPicker().select({ MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE, maxSelectNumber: 1 });
    if (!current() || result.photoUris.length === 0) { return null; }
    file = await fileIo.open(result.photoUris[0], fileIo.OpenMode.READ_ONLY);
    const stat = await fileIo.stat(file.fd);
    if (stat.size <= 0 || stat.size > 32*1024*1024) { throw new Error('INVALID_PROFILE_PHOTO'); }
    source = image.createImageSource(file.fd);
    const info = await source.getImageInfo();
    const width = info.size.width; const height = info.size.height;
    if (width <= 0 || height <= 0 || width*height > 40000000) { throw new Error('INVALID_PROFILE_PHOTO'); }
    const ratio = Math.min(1, 1024 / Math.max(width, height));
    let orientationText: string = '1';
    try { orientationText = await source.getImageProperty(image.PropertyKey.ORIENTATION); }
    catch (error) { /* Formats without EXIF use their decoded pixel orientation. */ }
    const orientation = photoOrientation(orientationText);
    pixels = await source.createPixelMap({ editable: true, desiredSize: { width: Math.max(1, Math.round(width*ratio)), height: Math.max(1, Math.round(height*ratio)) } });
    if (!current()) { return null; }
    await orient(pixels, orientation);
    const decoded = await pixels.getImageInfo();
    const side = Math.min(decoded.size.width, decoded.size.height);
    await pixels.crop({ x: Math.floor((decoded.size.width-side)/2), y: Math.floor((decoded.size.height-side)/2), size: { width: side, height: side } });
    await pixels.scale(640/side, 640/side);
    packer = image.createImagePacker();
    const bytes = await packer.packing(pixels, { format: 'image/jpeg', quality: 90 });
    if (!current()) { return null; }
    if (bytes.byteLength > 1024*1024) { throw new Error('INVALID_PROFILE_PHOTO'); }
    candidate = new ProfilePhotoCandidate(); candidate.bytes = bytes;
    previewSource = image.createImageSource(bytes);
    candidate.preview = await previewSource.createPixelMap();
    if (!current()) { return null; }
    transferred = true;
    return candidate;
  } finally {
    if (!transferred && candidate !== null) { try { await candidate.dispose(); } catch (error) {} }
    if (previewSource !== null) { try { await previewSource.release(); } catch (error) {} }
    if (pixels !== null) { try { await pixels.release(); } catch (error) {} }
    if (packer !== null) { try { await packer.release(); } catch (error) {} }
    if (source !== null) { try { await source.release(); } catch (error) {} }
    if (file !== null) { try { await fileIo.close(file); } catch (error) {} }
  }
}
