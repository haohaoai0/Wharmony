import { common } from '@kit.AbilityKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { preferences } from '@kit.ArkData';
import { image } from '@kit.ImageKit';
import { ChatWallpaper } from '../../../main/ets/components/ChatWallpaper';
import { chatAppearanceStore } from '../../../main/ets/services/ChatAppearanceStore';
import { importChatWallpaper } from '../../../main/ets/services/WallpaperImportService';

interface FixtureRecord { original: string; asset: string; }

@Entry
@Component
struct WallpaperFixture {
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  @State state: string = 'starting';
  @State busy: boolean = true;
  private alive: boolean = false;
  private record: FixtureRecord = { original: '', asset: '' };
  private store: preferences.Preferences | null = null;

  aboutToAppear(): void { this.alive = true; this.prepare(); }
  aboutToDisappear(): void { this.alive = false; }
  private context(): common.UIAbilityContext { return this.getUIContext().getHostContext() as common.UIAbilityContext; }
  private async prepare(): Promise<void> {
    try {
      await chatAppearanceStore.restore(this.context());
      this.store = await preferences.getPreferences(this.context(), { name: 'wharmony_wallpaper_fixture' });
      const saved = String(await this.store.get('record', ''));
      if (saved.length > 0) {
        this.record = JSON.parse(saved) as FixtureRecord;
        if (this.record.original !== 'solid' && this.record.original !== 'doodle') { throw new Error('INVALID_FIXTURE_RECORD'); }
        if (AppStorage.get<string>('chatWallpaperSource') === 'photo') { await this.verifyPhoto(); }
        else { this.state = this.record.asset.length > 0 ? 'asset_ready' : 'ready'; }
      } else {
        const original = AppStorage.get<string>('chatWallpaperSource') ?? 'doodle';
        // An existing personal photo must never be replaced by this harness.
        if (original !== 'solid' && original !== 'doodle') { throw new Error('PERSONAL_PHOTO_PRESENT'); }
        this.record = { original: original, asset: '' };
        await this.persist();
        this.state = 'ready';
      }
    } catch (error) { this.state = 'failed'; }
    finally { this.busy = false; }
  }
  private async persist(): Promise<void> {
    const store = this.store;
    if (store === null) { throw new Error('FIXTURE_STORE_UNAVAILABLE'); }
    await store.put('record', JSON.stringify(this.record)); await store.flush();
  }
  private async seed(): Promise<void> {
    if (this.busy || this.state !== 'ready') { return; }
    this.busy = true;
    const context = this.context();
    const path = `${context.cacheDir}/wharmony-wallpaper-fixture.png`;
    let helper: photoAccessHelper.PhotoAccessHelper | null = null;
    try {
      const bytes = await context.resourceManager.getMediaContent($r('app.media.wharmony_wallpaper_pattern').id);
      const candidate = await fileIo.open(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      try {
        const written = await fileIo.write(candidate.fd, bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
        if (written !== bytes.byteLength) { throw new Error('INCOMPLETE_FIXTURE_WRITE'); }
      } finally { await fileIo.close(candidate); }
      helper = photoAccessHelper.getPhotoAccessHelper(context);
      const config: photoAccessHelper.PhotoCreationConfig = {
        title: 'Wharmony_Wallpaper_Fixture', fileNameExtension: 'png', photoType: photoAccessHelper.PhotoType.IMAGE
      };
      const assets = await helper.showAssetsCreationDialog([fileUri.getUriFromPath(path)], [config]);
      if (assets.length === 0) { this.state = 'ready'; return; }
      this.record.asset = assets[0]; await this.persist();
      const output = await fileIo.open(assets[0], fileIo.OpenMode.READ_WRITE);
      try {
        const input = await fileIo.open(path, fileIo.OpenMode.READ_ONLY);
        try { await fileIo.copyFile(input.fd, output.fd); } finally { await fileIo.close(input); }
      } finally { await fileIo.close(output); }
      this.state = 'asset_ready';
    } catch (error) { this.state = 'failed'; }
    finally {
      if (helper !== null) { try { await helper.release(); } catch (releaseError) {} }
      try { await fileIo.unlink(path); } catch (cleanupError) {}
      this.busy = false;
    }
  }
  private async verifyPhoto(): Promise<void> {
    const uri = AppStorage.get<string>('chatWallpaperPhoto') ?? '';
    const file = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
    let source: image.ImageSource | null = null;
    let pixels: image.PixelMap | null = null;
    try {
      const expected = await this.context().resourceManager.getMediaContent($r('app.media.wharmony_wallpaper_pattern').id);
      const stat = await fileIo.stat(file.fd);
      if (stat.size !== expected.length) { throw new Error('NOT_FIXTURE'); }
      const buffer = new ArrayBuffer(expected.length);
      const size = await fileIo.read(file.fd, buffer);
      const actual = new Uint8Array(buffer);
      if (size !== expected.length) { throw new Error('NOT_FIXTURE'); }
      for (let index = 0; index < expected.length; index++) {
        if (actual[index] !== expected[index]) { throw new Error('NOT_FIXTURE'); }
      }
      source = image.createImageSource(buffer);
      pixels = await source.createPixelMap();
      const info = await pixels.getImageInfo();
      if (info.size.width !== 720 || info.size.height !== 1280) { throw new Error('FIXTURE_DECODE_FAILED'); }
      this.state = 'photo_verified';
    } finally {
      if (pixels !== null) { await pixels.release(); }
      if (source !== null) { await source.release(); }
      await fileIo.close(file);
    }
  }
  private async pick(): Promise<void> {
    if (this.busy || this.state !== 'asset_ready') { return; }
    this.busy = true;
    try {
      if (AppStorage.get<string>('chatWallpaperSource') === 'photo') { throw new Error('PERSONAL_PHOTO_PRESENT'); }
      if (await importChatWallpaper(this.context(), (): boolean => this.alive)) { await this.verifyPhoto(); }
    } catch (error) { this.state = 'failed'; }
    finally { this.busy = false; }
  }
  private async restore(): Promise<void> {
    if (this.busy || this.record.original.length === 0) { return; }
    this.busy = true;
    try {
      const previousPhoto = AppStorage.get<string>('chatWallpaperPhoto') ?? '';
      if (AppStorage.get<string>('chatWallpaperSource') === 'photo') { await this.verifyPhoto(); }
      await chatAppearanceStore.saveWallpaper(this.record.original);
      if (previousPhoto.length > 0 && await fileIo.access(previousPhoto.substring(7))) {
        throw new Error('FIXTURE_COPY_NOT_RETIRED');
      }
      const store = this.store;
      if (store !== null) { await store.put('record', ''); await store.flush(); }
      this.state = 'restored';
    } catch (error) { this.state = 'failed'; }
    finally { this.busy = false; }
  }
  private label(): Resource {
    if (this.state === 'asset_ready') { return $r('app.string.fixture_asset_ready'); }
    if (this.state === 'photo_verified') { return $r('app.string.fixture_photo_verified'); }
    if (this.state === 'restored') { return $r('app.string.fixture_restored'); }
    if (this.state === 'failed') { return $r('app.string.fixture_failed'); }
    return $r('app.string.fixture_description');
  }
  build() {
    Stack() {
      ChatWallpaper({})
      Scroll() {
        Column({ space: $r('app.float.content_gap') }) {
          Text($r('app.string.ui_preview_label')).fontSize($r('app.float.heading_size'))
          Text(this.label()).id('wharmony_fixture_state').accessibilityDescription(this.state)
            .fontSize($r('app.float.body_size'))
          Button($r('app.string.fixture_seed')).id('wharmony_fixture_seed').enabled(!this.busy && this.state === 'ready')
            .onClick((): void => { this.seed(); })
          Button($r('app.string.wallpaper_photo')).id('wharmony_fixture_pick').enabled(!this.busy && this.state === 'asset_ready')
            .onClick((): void => { this.pick(); })
          Button($r('app.string.fixture_restore')).id('wharmony_fixture_restore').enabled(!this.busy && this.record.original.length > 0)
            .onClick((): void => { this.restore(); })
        }.padding($r('app.float.page_gutter')).width('100%').backgroundColor($r('app.color.surface'))
          .borderRadius($r('app.float.card_radius'))
      }.width('100%').padding({ top: this.topInset, bottom: this.bottomInset })
    }.id('wharmony_wallpaper_fixture').width('100%').height('100%')
  }
}
