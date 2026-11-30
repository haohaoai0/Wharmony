// Native material rendering outside the page title needs a navigation title host.
// The visible surface and its hit region keep their original size; the outer
// title reserves room for the light/shadow that native NavBar otherwise clips.
import { chromeSystemBarStyle } from '../theme/WharmonyChrome';

@Component
export struct MaterialSurfaceHost {
  @StorageProp('wharmony.dark_appearance') darkAppearance: boolean = false;
  @Prop surfaceWidth: number = 56;
  @Prop surfaceHeight: number = 56;
  @BuilderParam surfaceContent: () => void = this.emptyContent;
  private overflowMargin: number = 24;

  @Builder
  private emptyContent() {}
  @Builder
  private materialTitle() {
    Stack() {
      Stack() { this.surfaceContent() }
        .width(this.surfaceWidth).height(this.surfaceHeight).clip(false)
    }.width('100%').height(this.surfaceHeight + this.overflowMargin * 2)
      .clip(false).hitTestBehavior(HitTestMode.Transparent)
  }
  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Navigation() {
        Column().width('100%').height('100%').hitTestBehavior(HitTestMode.None)
      }
      .title({ builder: (): void => { this.materialTitle(); }, height: this.surfaceHeight + this.overflowMargin * 2 },
        { barStyle: BarStyle.STACK, backgroundColor: Color.Transparent, backgroundBlurStyle: BlurStyle.NONE })
      .titleMode(NavigationTitleMode.Full).mode(NavigationMode.Stack).hideBackButton(true).hideToolBar(true)
      .systemBarStyle(chromeSystemBarStyle(this.darkAppearance))
      .width(this.surfaceWidth + this.overflowMargin * 2).height(this.surfaceHeight + this.overflowMargin * 2)
      .position({ x: -this.overflowMargin, y: -this.overflowMargin })
      .responseRegion({ x: this.overflowMargin, y: this.overflowMargin, width: this.surfaceWidth, height: this.surfaceHeight })
      .backgroundColor(Color.Transparent).clip(false).hitTestBehavior(HitTestMode.Transparent)
    }.width(this.surfaceWidth).height(this.surfaceHeight).borderRadius(Math.min(this.surfaceWidth, this.surfaceHeight) / 2)
      .clip(false).hitTestBehavior(HitTestMode.Transparent)
  }
}
