import { HomeItem, emptyHomeItem } from '../models/HomeFeedModels';
import { ConversationAvatar } from './ConversationAvatar';

@Component
export struct ChannelListRow {
  @Prop item: HomeItem = emptyHomeItem();
  onAction: () => void = (): void => {};

  build() {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Row({ space: $r('app.float.chat_row_gap') }) {
        ConversationAvatar({ title: this.item.title, photoUrl: this.item.photoUrl,
          avatarSize: $r('app.float.chat_avatar_size') })
        Column({ space: $r('app.float.chat_small_gap') }) {
          Text(this.item.title).fontSize($r('app.float.chat_title_size')).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.item.body.length > 0) {
            Text(this.item.body).fontSize($r('app.float.body_size')).fontColor($r('app.color.text_secondary'))
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          if (this.item.count !== null && this.item.count > 0) {
            Text($r('app.string.home_channel_subscriber_count', this.item.count))
              .fontSize($r('app.float.caption_size')).fontColor($r('app.color.text_secondary'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize($r('app.float.caption_size'))
          .fontColor([$r('app.color.text_secondary')])
      }.width('100%').padding({ top: $r('app.float.chat_item_gap'), bottom: $r('app.float.chat_item_gap') })
        .constraintSize({ minHeight: $r('app.float.chrome_settings_row_height') })
    }.id('wharmony_channel_row_' + this.item.id).width('100%').padding(0)
      .backgroundColor(Color.Transparent).onClick((): void => { this.onAction(); })
  }
}
