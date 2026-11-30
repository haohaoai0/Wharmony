import { http } from '@kit.NetworkKit';
import { image } from '@kit.ImageKit';
import { chatAvatarStore } from './ChatAvatarStore';

// Notification icons must be PixelMaps; a remote Image URL is not a system icon.
// Each caller owns and releases the returned bitmap after publish completes.
export async function notificationAvatar(chatId: string): Promise<image.PixelMap | null> {
  let timer: number = -1;
  let url: string = '';
  try {
    const deadline = new Promise<string>((resolve): void => {
      timer = setTimeout((): void => { resolve(''); }, 1500);
    });
    url = await Promise.race<string>([chatAvatarStore.load(chatId), deadline]);
  } catch (error) { return null; }
  finally { clearTimeout(timer); }
  if (!url.startsWith('https://')) { return null; }
  const request = http.createHttp();
  let source: image.ImageSource | null = null;
  try {
    const response = await request.request(url, {
      expectDataType: http.HttpDataType.ARRAY_BUFFER, connectTimeout: 1500, readTimeout: 1500,
      maxLimit: 512 * 1024, usingCache: false
    });
    if (response.responseCode !== 200 || !(response.result instanceof ArrayBuffer) ||
      response.result.byteLength === 0 || response.result.byteLength > 512 * 1024) { return null; }
    source = image.createImageSource(response.result);
    return await source.createPixelMap({ desiredSize: { width: 128, height: 128 } });
  } catch (error) { return null; }
  finally {
    request.destroy();
    if (source !== null) { try { await source.release(); } catch (error) { /* Keep the owned bitmap usable. */ } }
  }
}
