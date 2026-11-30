import { ChatWallpaperSettings, chatAppearanceStore, chatPalette } from '../services/ChatAppearanceStore';
import { ChatWallpaperLayer, ChatWallpaperPattern } from './ChatWallpaperLayer';

@Component
export struct ChatWallpaper {
  @StorageProp('chatAppearanceRevision') appearanceRevision: number = 0;
  @StorageProp('chatWallpaperDimPreviewRevision') dimPreviewRevision: number = 0;
  @Prop chatId: string = '';
  @Prop palette: string = '';
  @Prop sample: boolean = false;
  @Prop application: boolean = false;
  @Prop syncImages: boolean = false;
  @Prop dimOverride: number = -1;

  private wallpaperSettings(): ChatWallpaperSettings {
    const revision = this.appearanceRevision;
    if (revision < 0) { return { wallpaper: 'classic', source: 'doodle', photo: '', official: '' }; }
    return this.application ? chatAppearanceStore.wallpaperForApplication() : chatAppearanceStore.wallpaperForChat(this.chatId);
  }

  private dim(): number {
    const revision = this.appearanceRevision + this.dimPreviewRevision;
    if (revision < 0 || this.sample) { return 0; }
    return this.dimOverride >= 0 ? Math.min(1, this.dimOverride) : chatAppearanceStore.effectiveWallpaperDim(this.chatId, this.application);
  }

  build() {
    Stack() {
      if (!this.sample && this.wallpaperSettings().source === 'official' && this.wallpaperSettings().official.length > 0) {
        ChatWallpaperLayer({ wallpaperId: this.wallpaperSettings().official, syncImages: this.syncImages })
      } else if (!this.sample && this.wallpaperSettings().source === 'photo' && this.wallpaperSettings().photo.length > 0) {
        Image(this.wallpaperSettings().photo).width('100%').height('100%').objectFit(ImageFit.Cover).syncLoad(this.syncImages)
      } else if (this.sample || this.wallpaperSettings().source === 'doodle') {
        ChatWallpaperPattern({ syncImages: this.syncImages })
      }
      Column().id('wharmony_wallpaper_dim').width('100%').height('100%')
        .backgroundColor($r('app.color.wallpaper_dim_overlay')).opacity(this.dim())
    }.width('100%').height('100%')
      .backgroundColor(chatPalette(this.palette.length > 0 ? this.palette : this.wallpaperSettings().wallpaper).background)
      .hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
  }
}
