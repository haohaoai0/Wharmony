import { ChatWallpaperKind, chatWallpaper } from '../models/ChatWallpapers';

@Component
export struct ChatWallpaperPattern {
  @StorageProp('wharmony.dark_appearance') darkAppearance: boolean = false;
  @Prop syncImages: boolean = false;
  @State patternAlpha: number = 0.08;

  aboutToAppear(): void {
    try {
      const manager = this.getUIContext().getHostContext()?.resourceManager;
      if (manager !== undefined) { this.patternAlpha = manager.getNumber($r('app.float.chat_wallpaper_alpha').id); }
    } catch (error) { this.patternAlpha = 0.08; }
  }

  private maskFilter(): ColorFilter {
    const tint = this.darkAppearance ? 255 : 0;
    // Convert the original grayscale pattern's luminance to opacity.
    return new ColorFilter([0, 0, 0, 0, tint, 0, 0, 0, 0, tint,
      0, 0, 0, 0, tint, this.patternAlpha, 0, 0, 0, 0]);
  }

  build() {
    Image($r('app.media.wharmony_wallpaper_pattern'))
      .width('100%').height('100%').objectFit(ImageFit.Cover)
      .colorFilter(this.maskFilter()).syncLoad(this.syncImages)
  }
}

@Component
export struct ChatWallpaperLayer {
  @Prop wallpaperId: string = 'default';
  @Prop syncImages: boolean = false;

  build() {
    Stack() {
      if (chatWallpaper(this.wallpaperId).kind === ChatWallpaperKind.Gradient) {
        Column().width('100%').height('100%')
          .linearGradient({ direction: GradientDirection.Bottom, colors: chatWallpaper(this.wallpaperId).colors })
      } else if (chatWallpaper(this.wallpaperId).kind === ChatWallpaperKind.Default) {
        ChatWallpaperPattern({ syncImages: this.syncImages })
      }
    }
    .id(`wharmony_wallpaper_layer_${this.wallpaperId}`)
    .width('100%').height('100%')
    .backgroundColor($r('app.color.wallpaper_surface'))
    .hitTestBehavior(HitTestMode.None)
    .accessibilityLevel('no')
  }
}
