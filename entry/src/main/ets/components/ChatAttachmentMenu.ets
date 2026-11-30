@Component
export struct ChatAttachmentMenu {
  @Prop busy: boolean = false;
  onSelect: (kind: string) => void = (): void => {};

  @Builder private item(kind: string, label: Resource, icon: Resource, color: Resource) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: $r('app.float.chat_attachment_label_gap') }) {
        Stack({ alignContent: Alignment.Center }) {
          SymbolGlyph(icon).fontSize($r('app.float.chat_attachment_icon')).fontColor([color])
        }.width($r('app.float.chat_attachment_circle')).height($r('app.float.chat_attachment_circle'))
          .borderRadius($r('app.float.chat_attachment_circle')).backgroundColor($r('app.color.chat_attachment_circle'))
        Text(label).fontSize($r('app.float.chat_attachment_label_size')).fontColor($r('app.color.text_primary'))
          .maxLines(2).textAlign(TextAlign.Center)
      }.width('100%')
    }.id('wharmony_attachment_' + kind).layoutWeight(1).padding(0).backgroundColor(Color.Transparent)
      .enabled(!this.busy).accessibilityText(label).onClick((): void => { this.onSelect(kind); })
  }

  build() {
    Column({ space: $r('app.float.chat_attachment_row_gap') }) {
      Row() {
        this.item('photo', $r('app.string.chat_attach_photo'), $r('sys.symbol.ohos_photo'), $r('app.color.chat_attachment_photo'))
        this.item('camera', $r('app.string.chat_attach_camera'), $r('sys.symbol.camera'), $r('app.color.text_primary'))
        this.item('location', $r('app.string.chat_attach_location'), $r('sys.symbol.local'), $r('app.color.chat_attachment_location'))
        this.item('contact', $r('app.string.chat_attach_contact'), $r('sys.symbol.person'), $r('app.color.text_primary'))
      }.width('100%').alignItems(VerticalAlign.Top)
      Row() {
        this.item('document', $r('app.string.chat_attach_document'), $r('sys.symbol.doc'), $r('app.color.chat_attachment_document'))
        this.item('poll', $r('app.string.chat_attach_poll'), $r('sys.symbol.list_bullet'), $r('app.color.chat_attachment_poll'))
        this.item('event', $r('app.string.chat_attach_event'), $r('sys.symbol.calendar'), $r('app.color.chat_attachment_event'))
        Blank().layoutWeight(1)
      }.width('100%').alignItems(VerticalAlign.Top)
    }.width('100%').padding({ top: $r('app.float.chat_attachment_menu_padding'),
      bottom: $r('app.float.chat_attachment_menu_padding'), left: $r('app.float.chat_page_padding'), right: $r('app.float.chat_page_padding') })
  }
}
