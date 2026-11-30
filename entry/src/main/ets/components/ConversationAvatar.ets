import { APP_ACCENT_KEY, accentColor, accentTint } from '../theme/AccentColors';
import { chatAvatarStore } from '../services/ChatAvatarStore';
@Component
export struct ConversationAvatar {
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @Prop title: string = '';
  @Prop group: boolean = false;
  @Prop @Watch('photoChanged') photoUrl: string = '';
  @Prop @Watch('remoteSourceChanged') chatId: string = '';
  @Prop @Watch('remoteSourceChanged') connected: boolean = false;
  @Prop loadRemote: boolean = false;
  @Prop avatarSize: Length = $r('app.float.chat_avatar_size');
  @State imageFailed: boolean = false;
  @State remotePhotoUrl: string = '';
  private alive: boolean = false;
  private request: number = 0;
  private retryTimer: number = -1;

  private photoChanged(): void { this.imageFailed = false; }
  private remoteSourceChanged(): void {
    this.request++;
    clearTimeout(this.retryTimer);
    this.remotePhotoUrl = '';
    this.imageFailed = false;
    if (this.alive) { this.loadPhoto(this.request); }
  }
  private async loadPhoto(request: number): Promise<void> {
    if (!this.loadRemote || !this.connected || this.chatId.length === 0) { return; }
    const url: string = await chatAvatarStore.load(this.chatId);
    if (this.alive && request === this.request && url.length > 0) {
      this.remotePhotoUrl = url;
      this.imageFailed = false;
    } else if (this.alive && request === this.request && this.connected) {
      this.retryPhoto();
    }
  }
  private retryPhoto(): void {
    clearTimeout(this.retryTimer);
    this.retryTimer = setTimeout((): void => {
      if (this.alive) { this.loadPhoto(this.request); }
    }, 15000);
  }
  private imageError(): void {
    this.imageFailed = true;
    if (this.loadRemote && this.connected && this.chatId.length > 0) {
      chatAvatarStore.invalidate(this.chatId);
      this.retryPhoto();
    }
  }
  aboutToAppear(): void {
    this.alive = true;
    this.loadPhoto(++this.request);
  }
  aboutToDisappear(): void {
    this.alive = false;
    clearTimeout(this.retryTimer);
    this.request++;
  }
  private effectivePhoto(): string {
    return this.photoUrl.length > 0 ? this.photoUrl : this.remotePhotoUrl;
  }

  build() {
    Stack() {
      if (this.effectivePhoto().length > 0 && !this.imageFailed) {
        Image(this.effectivePhoto()).width('100%').height('100%').objectFit(ImageFit.Cover)
          .onError((): void => { this.imageError(); })
      } else if (this.group) {
        SymbolGlyph($r('sys.symbol.person_2'))
          .fontSize($r('app.float.chat_icon_size'))
          .fontColor([accentColor(this.accentTheme)])
      } else if (this.title.trim().length > 0) {
        Text(this.title.slice(0, 1).toUpperCase())
          .fontSize($r('app.float.chat_avatar_text'))
          .fontWeight(FontWeight.Medium)
          .fontColor(accentColor(this.accentTheme))
      } else {
        SymbolGlyph($r('sys.symbol.person_fill')).fontSize($r('app.float.chat_icon_size'))
          .fontColor([accentColor(this.accentTheme)])
      }
    }
    .width(this.avatarSize)
    .height(this.avatarSize)
    .backgroundColor(accentTint(this.accentTheme))
    .borderRadius(this.avatarSize)
    .clip(true)
    .accessibilityLevel('no')
  }
}
