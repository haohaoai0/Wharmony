import { APP_ACCENT_KEY, accentColor, accentTint } from '../theme/AccentColors';
import { SettingsRow } from './SettingsRow';

@Component
export struct StatusComposer {
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @Link draft: string;
  onClose: () => void = (): void => {};
  onPublish: () => void = (): void => {};
  onUnavailable: (label: Resource) => void = (): void => {};

  build() {
    Scroll() {
      Column({ space: $r('app.float.section_gap') }) {
        Row({ space: $r('app.float.chat_item_gap') }) {
          Button($r('app.string.cancel_action')).id('wharmony_cancel_status').fontColor($r('app.color.text_secondary')).backgroundColor(Color.Transparent)
            .onClick((): void => { this.onClose(); })
          Text($r('app.string.compose_status')).fontSize($r('app.float.heading_size')).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary')).layoutWeight(1).textAlign(TextAlign.Center)
          Button($r('app.string.publish_status')).id('wharmony_publish_status').fontColor(accentColor(this.accentTheme))
            .backgroundColor(Color.Transparent).enabled(this.draft.trim().length > 0)
            .onClick((): void => { this.onPublish(); })
        }.width('100%')
        TextArea({ text: this.draft, placeholder: $r('app.string.status_placeholder') })
          .id('wharmony_status_input').width('100%').height($r('app.float.chrome_status_editor_height'))
          .fontSize($r('app.float.heading_size')).fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.input_background')).borderRadius($r('app.float.card_radius')).maxLength(700)
          .onChange((value: string): void => { this.draft = value; })
        Text($r('app.string.status_lifetime')).fontSize($r('app.float.caption_size')).fontColor($r('app.color.text_secondary'))
          .width('100%')
        SettingsRow({ label: $r('app.string.status_photo'), symbol: $r('sys.symbol.ohos_photo'), accent: true,
          onAction: (): void => { this.onUnavailable($r('app.string.status_media_unavailable')); } })
        SettingsRow({ label: $r('app.string.status_privacy'), symbol: $r('sys.symbol.lock'),
          onAction: (): void => { this.onUnavailable($r('app.string.status_privacy_unavailable')); } })
      }.width('100%').padding($r('app.float.chrome_sheet_padding'))
    }.id('wharmony_status_sheet').width('100%').scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true }).clipContent(ContentClipMode.SAFE_AREA).clip(false)
  }
}

@Component
export struct ChannelIntroSheet {
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  onContinue: () => void = (): void => {};
  onLink: (url: string) => void = (): void => {};

  @Builder
  private benefit(symbol: Resource, title: Resource, description: Resource) {
    Row({ space: $r('app.float.chrome_sheet_padding') }) {
      SymbolGlyph(symbol).fontSize($r('app.float.chrome_benefit_icon')).fontColor([accentColor(this.accentTheme)])
        .width($r('app.float.chrome_row_icon_width'))
      Column({ space: $r('app.float.chat_small_gap') }) {
        Text(title).fontSize($r('app.float.chat_title_size')).fontColor($r('app.color.text_primary'))
        Text(description).fontSize($r('app.float.body_size')).fontColor($r('app.color.text_secondary'))
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.width('100%').alignItems(VerticalAlign.Top)
  }

  build() {
    Scroll() {
      Column({ space: $r('app.float.section_gap') }) {
        Image($r('app.media.channel_illustration')).width($r('app.float.chrome_hero_size'))
          .height($r('app.float.chrome_channel_hero_height')).objectFit(ImageFit.Contain).accessibilityLevel('no')
        Text($r('app.string.channel_intro_title')).fontSize($r('app.float.brand_size')).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).textAlign(TextAlign.Center)
        this.benefit($r('sys.symbol.notepad'), $r('app.string.channel_benefit_updates'), $r('app.string.channel_benefit_updates_description'))
        this.benefit($r('sys.symbol.worldclock'), $r('app.string.channel_benefit_discover'), $r('app.string.channel_benefit_discover_description'))
        this.benefit($r('sys.symbol.lock'), $r('app.string.channel_benefit_privacy'), $r('app.string.channel_benefit_privacy_description'))
        Text($r('app.string.channel_legal_intro')).fontSize($r('app.float.caption_size'))
          .fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center }) {
          Button($r('app.string.terms_of_service')).fontColor(accentColor(this.accentTheme)).backgroundColor(Color.Transparent)
            .onClick((): void => { this.onLink('https://www.whatsapp.com/legal/channels-terms-of-service'); })
          Button($r('app.string.privacy_policy')).fontColor(accentColor(this.accentTheme)).backgroundColor(Color.Transparent)
            .onClick((): void => { this.onLink('https://www.whatsapp.com/legal/channels-privacy-policy'); })
        }.width('100%')
        Button($r('app.string.agree_continue')).id('wharmony_channel_continue').width('100%')
          .height($r('app.float.button_height')).fontColor($r('app.color.text_on_accent'))
          .backgroundColor(accentColor(this.accentTheme)).onClick((): void => { this.onContinue(); })
      }.width('100%').padding($r('app.float.chrome_sheet_padding'))
        .constraintSize({ maxWidth: $r('app.float.chat_form_max_width') })
    }.id('wharmony_channel_intro').width('100%').height('100%').scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true }).clipContent(ContentClipMode.SAFE_AREA).clip(false)
  }
}
