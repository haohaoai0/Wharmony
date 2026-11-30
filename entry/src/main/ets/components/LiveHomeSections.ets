import { HomeItem } from '../models/HomeFeedModels';
import { HomeFeedPanel } from './HomeFeedPanel';

@Component
export struct UpdatesPage {
  @Prop preview: boolean = false;
  @Prop linked: boolean = false;
  @Prop active: boolean = true;
  @Prop topInset: number = 0;
  @Prop bottomInset: number = 0;
  @Prop query: string = '';
  scroller: Scroller = new Scroller();
  onCompose: () => void = (): void => {};
  onCreateChannel: () => void = (): void => {};
  onChannels: () => void = (): void => {};
  onOpen: (item: HomeItem) => void = (): void => {};
  build() {
    HomeFeedPanel({ section: 'updates', preview: this.preview, linked: this.linked, active: this.active,
      topInset: this.topInset, bottomInset: this.bottomInset, query: this.query, scroller: this.scroller,
      createLabel: $r('app.string.add_status'), showDiscover: true, onCreate: this.onCompose,
      onCreateChannel: this.onCreateChannel, onDiscover: this.onChannels, onOpen: this.onOpen })
  }
}
@Component
export struct CommunityPage {
  @Prop preview: boolean = false;
  @Prop linked: boolean = false;
  @Prop active: boolean = true;
  @Prop topInset: number = 0;
  @Prop bottomInset: number = 0;
  scroller: Scroller = new Scroller();
  onCreate: () => void = (): void => {};
  onOpen: (item: HomeItem) => void = (): void => {};
  build() {
    HomeFeedPanel({ section: 'communities', preview: this.preview, linked: this.linked, active: this.active,
      topInset: this.topInset, bottomInset: this.bottomInset, scroller: this.scroller,
      createLabel: $r('app.string.create_community'), onCreate: this.onCreate, onOpen: this.onOpen })
  }
}
@Component
export struct CallsPage {
  @Prop preview: boolean = false;
  @Prop linked: boolean = false;
  @Prop active: boolean = true;
  @Prop topInset: number = 0;
  @Prop bottomInset: number = 0;
  scroller: Scroller = new Scroller();
  onPick: () => void = (): void => {};
  onOpen: (item: HomeItem) => void = (): void => {};
  build() {
    HomeFeedPanel({ section: 'calls', preview: this.preview, linked: this.linked, active: this.active,
      topInset: this.topInset, bottomInset: this.bottomInset, scroller: this.scroller,
      createLabel: $r('app.string.new_call'), onCreate: this.onPick, onOpen: this.onOpen })
  }
}
