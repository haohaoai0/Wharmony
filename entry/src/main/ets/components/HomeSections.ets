import { APP_ACCENT_KEY, accentColor, accentTint } from '../theme/AccentColors';
import { ConversationAvatar } from './ConversationAvatar';
import { SettingsRow } from './SettingsRow';
import { surfaceLight } from '../theme/WharmonyChrome';
import { INTERFACE_HABIT_KEY } from '../services/InterfaceStyleStore';

@Component
export struct UpdatesPage {
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @Prop topInset: number = 0;
  @Prop bottomInset: number = 0;
  @Prop query: string = '';
  scroller: Scroller = new Scroller();
  onCompose: () => void = (): void => {};
  onChannels: () => void = (): void => {};
  onUnavailable: (label: Resource) => void = (): void => {};
  @State expanded: boolean = true;

  build() {
    Scroll(this.scroller) {
      Column({ space: $r('app.float.section_gap') }) {
        Text($r('app.string.status_section')).fontSize($r('app.float.heading_size')).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).width('100%')
        Button({ type: ButtonType.Normal, stateEffect: true }) {
          Row({ space: $r('app.float.chat_row_gap') }) {
            Stack({ alignContent: Alignment.BottomEnd }) {
              ConversationAvatar({})
              SymbolGlyph($r('sys.symbol.plus_circle_fill')).fontSize($r('app.float.chrome_status_plus'))
                .fontColor([accentColor(this.accentTheme)]).backgroundColor($r('app.color.page_background'))
                .borderRadius($r('app.float.chrome_status_plus'))
            }
            Column({ space: $r('app.float.chat_small_gap') }) {
              Text($r('app.string.add_status')).fontSize($r('app.float.chat_title_size')).fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
              Text($r('app.string.status_lifetime')).fontSize($r('app.float.body_size')).fontColor($r('app.color.text_secondary'))
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          }.width('100%').padding({ top: $r('app.float.chat_item_gap'), bottom: $r('app.float.chat_item_gap') })
        }.id('wharmony_add_status').width('100%').padding(0).backgroundColor(Color.Transparent)
          .borderRadius($r('app.float.chat_bubble_radius')).onClick((): void => { this.onCompose(); })
        Column({ space: $r('app.float.content_gap') }) {
          Text($r('app.string.channels_section')).fontSize($r('app.float.heading_size')).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary')).width('100%')
          Text($r('app.string.channels_description')).fontSize($r('app.float.body_size'))
            .fontColor($r('app.color.text_secondary')).width('100%')
          Row() {
            Text($r('app.string.find_channels')).fontSize($r('app.float.body_size')).fontColor($r('app.color.text_secondary')).layoutWeight(1)
            Button({ type: ButtonType.Circle }) {
              SymbolGlyph(this.expanded ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
                .fontSize($r('app.float.body_size')).fontColor([$r('app.color.text_secondary')])
            }.width($r('app.float.chrome_control_size')).height($r('app.float.chrome_control_size'))
              .backgroundColor($r('app.color.input_background'))
              .accessibilityText($r('app.string.toggle_channels'))
              .onClick((): void => { this.expanded = !this.expanded; })
          }.width('100%').margin({ top: $r('app.float.chat_item_gap') })
          if (this.expanded) {
            Text($r('app.string.channel_unavailable'))
              .fontSize($r('app.float.body_size')).fontColor($r('app.color.text_secondary'))
              .width('100%').padding({ top: $r('app.float.card_gap'), bottom: $r('app.float.card_gap') })
          }
          Button($r('app.string.explore_channels')).id('wharmony_explore_channels')
            .width('100%').height($r('app.float.chat_action_height')).fontColor(accentColor(this.accentTheme))
            .backgroundColor($r('app.color.input_background'))
            .onClick((): void => { this.onChannels(); })
          Button($r('app.string.create_channel')).width('100%').height($r('app.float.chat_action_height'))
            .fontColor(accentColor(this.accentTheme)).backgroundColor(Color.Transparent)
            .onClick((): void => { this.onUnavailable($r('app.string.channel_unavailable')); })
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.width('100%').alignItems(HorizontalAlign.Start)
        .padding({ left: $r('app.float.chrome_page_margin'), right: $r('app.float.chrome_page_margin'),
          top: this.topInset, bottom: this.bottomInset })
    }.id('wharmony_updates_page').width('100%').height('100%').scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true }).clipContent(ContentClipMode.SAFE_AREA).clip(false)
  }
}

@Component
export struct CommunityPage {
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @Prop topInset: number = 0;
  @Prop bottomInset: number = 0;
  scroller: Scroller = new Scroller();
  onCreate: () => void = (): void => {};
  onLearn: () => void = (): void => {};

  build() {
    Scroll(this.scroller) {
      Column({ space: $r('app.float.section_gap') }) {
        Image($r('app.media.community_illustration')).width($r('app.float.chrome_hero_size'))
          .height($r('app.float.chrome_hero_size')).objectFit(ImageFit.Contain).accessibilityLevel('no')
        Text($r('app.string.community_hero_title')).fontSize($r('app.float.heading_size')).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).textAlign(TextAlign.Center)
        Text($r('app.string.community_hero_description')).fontSize($r('app.float.body_size'))
          .fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
        Button($r('app.string.community_example')).fontColor(accentColor(this.accentTheme))
          .backgroundColor(Color.Transparent).onClick((): void => { this.onLearn(); })
        Button($r('app.string.create_community')).id('wharmony_create_community')
          .width('100%').height($r('app.float.chat_action_height'))
          .fontColor($r('app.color.text_on_accent')).backgroundColor(accentColor(this.accentTheme))
          .enabled(false).accessibilityDescription($r('app.string.community_unavailable'))
        Text($r('app.string.community_unavailable')).fontSize($r('app.float.caption_size')).fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
      }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
        .padding({ left: $r('app.float.page_gutter'), right: $r('app.float.page_gutter'),
          top: this.topInset, bottom: this.bottomInset })
        .margin({ top: $r('app.float.chat_empty_padding') })
    }.id('wharmony_community_page').width('100%').height('100%').scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true }).clipContent(ContentClipMode.SAFE_AREA).clip(false)
  }
}

@Component
export struct CallsPage {
  @StorageProp(INTERFACE_HABIT_KEY) interfaceHabit: string = 'android';
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @Prop topInset: number = 0;
  @Prop bottomInset: number = 0;
  scroller: Scroller = new Scroller();
  onInvite: () => void = (): void => {};
  onPick: () => void = (): void => {};

  build() {
    Scroll(this.scroller) {
      Column({ space: $r('app.float.section_gap') }) {
        if (this.interfaceHabit !== 'ios') {
        Text($r('app.string.call_favorites')).fontSize($r('app.float.heading_size')).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).width('100%')
        SettingsRow({ label: $r('app.string.call_add_favorite'), symbol: $r('sys.symbol.heart'), accent: true,
          controlId: 'wharmony_call_favorite', onAction: (): void => { this.onPick(); } })
        Text($r('app.string.recent_calls')).fontSize($r('app.float.heading_size')).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).width('100%')
        }
        Column({ space: $r('app.float.card_gap') }) {
          Image($r('app.media.call_illustration')).width($r('app.float.chrome_hero_size'))
            .height($r('app.float.chrome_hero_size')).objectFit(ImageFit.Contain).accessibilityLevel('no')
          Text($r('app.string.calls_hero_title')).fontSize($r('app.float.heading_size')).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary')).textAlign(TextAlign.Center)
          Text($r('app.string.calls_hero_description')).fontSize($r('app.float.body_size'))
            .fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
          Text($r('app.string.calls_unavailable')).fontSize($r('app.float.caption_size')).fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
          Button($r('app.string.invite_friends')).id('wharmony_invite_friends').width('100%')
            .height($r('app.float.chat_action_height')).fontColor($r('app.color.text_on_accent'))
            .backgroundColor(accentColor(this.accentTheme)).onClick((): void => { this.onInvite(); })
        }.width('100%').margin({ top: $r('app.float.section_gap') })
      }.width('100%').constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
        .padding({ left: $r('app.float.chrome_page_margin'), right: $r('app.float.chrome_page_margin'),
          top: this.topInset, bottom: this.bottomInset })
    }.id('wharmony_calls_page').width('100%').height('100%').scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true }).clipContent(ContentClipMode.SAFE_AREA).clip(false)
  }
}
