import { APP_ACCENT_KEY, accentColor, accentTint } from '../theme/AccentColors';
import { ChatMessage, calendarDate, shortTime, statusLabel, messagePlaceholder } from '../models/ChatModels';
import { chatPalette } from '../services/ChatAppearanceStore';
import { INTERFACE_HABIT_KEY } from '../services/InterfaceStyleStore';
import { contentSummary, readChatContent } from '../models/ChatContentModels';
import { pasteboard } from '@kit.BasicServicesKit';
import { canActOnMessage, readMessageReply, messageReactionLabel, messageActionLabel, messageActionStatus } from '../services/MessageActionService';
import { ChatInlineMedia } from './ChatInlineMedia';

@Component
export struct MessageBubble {
  @StorageProp(INTERFACE_HABIT_KEY) interfaceHabit: string = 'android';
  @StorageProp(APP_ACCENT_KEY) accentTheme: string = 'green';
  @StorageProp('chatBubbleTheme') bubbleTheme: string = 'classic';
  @Prop message: ChatMessage;
  @Prop group: boolean = false;
  @Prop showDay: boolean = false;
  @Prop connected: boolean = false;
  @Prop active: boolean = true;
  onRetry: (message: ChatMessage) => void = (): void => {};
  onOpenMedia: (message: ChatMessage) => void = (): void => {};
  onOpenContent: (message: ChatMessage) => void = (): void => {};
  onMediaReady: () => void = (): void => {};
  onStar: (message: ChatMessage) => void = (): void => {};
  onReply: (message: ChatMessage) => void = (): void => {};
  onAction: (message: ChatMessage, action: string) => void = (): void => {};

  private media(): boolean { return ['image', 'video', 'audio', 'document', 'sticker'].indexOf(this.message.kind) >= 0; }
  private open(): void { if (this.message.kind === 'revoked') { return; } if (this.media()) { this.onOpenMedia(this.message); } else { this.onOpenContent(this.message); } }
  private async copy(): Promise<void> {
    const body = this.message.kind === 'text' ? this.message.body : contentSummary(this.message.kind, this.message.content);
    if (body.length > 0) { await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, body)); }
  }
  @Builder private actions() {
    Menu() {
      MenuItem({ content: $r('app.string.message_action_reply') }).id('wharmony_message_reply').enabled(canActOnMessage(this.message))
        .onClick((): void => { this.onReply(this.message); })
      MenuItem({ content: $r('app.string.message_action_react') }).id('wharmony_message_react').enabled(this.connected && canActOnMessage(this.message))
        .onClick((): void => { this.onAction(this.message, 'react'); })
      MenuItem({ content: $r('app.string.message_action_forward') }).id('wharmony_message_forward')
        .enabled(canActOnMessage(this.message) && ['poll', 'event'].indexOf(this.message.kind) < 0)
        .onClick((): void => { this.onAction(this.message, 'forward'); })
      if (this.message.fromMe === 1) {
        if (this.message.kind === 'text') {
          MenuItem({ content: $r('app.string.message_action_edit') }).id('wharmony_message_edit').enabled(this.connected && canActOnMessage(this.message))
            .onClick((): void => { this.onAction(this.message, 'edit'); })
        }
        MenuItem({ content: $r('app.string.message_action_revoke') }).id('wharmony_message_revoke').enabled(this.connected && canActOnMessage(this.message))
          .onClick((): void => { this.onAction(this.message, 'revoke'); })
      }
      MenuItem({ content: $r('app.string.chat_message_copy') }).onClick((): void => { this.copy(); })
      MenuItem({ content: this.message.starred === 1 ? $r('app.string.chat_message_unstar') : $r('app.string.chat_message_star') })
        .id('wharmony_message_star').enabled(this.connected && canActOnMessage(this.message))
        .onClick((): void => { this.onStar(this.message); })
      if (this.media()) { MenuItem({ content: $r('app.string.chat_media_open') }).onClick((): void => { this.onOpenMedia(this.message); }) }
    }
  }

  @Builder
  private receipt() {
    Row() {
    if (this.message.status === 'queued' || this.message.status === 'submitting' || this.message.status === 'submitted') {
      SymbolGlyph($r('sys.symbol.clock')).fontSize($r('app.float.chat_meta_size'))
        .fontColor([$r('app.color.text_secondary')]).accessibilityText(statusLabel(this.message.status))
    } else if (this.message.status === 'unknown' || this.message.status === 'failed') {
      SymbolGlyph(this.message.status === 'failed' ? $r('sys.symbol.exclamationmark_circle') : $r('sys.symbol.questionmark_circle'))
        .fontSize($r('app.float.chat_meta_size')).fontColor([$r('app.color.text_error')])
        .accessibilityText(statusLabel(this.message.status))
    } else {
      Stack({ alignContent: Alignment.Start }) {
        SymbolGlyph($r('sys.symbol.checkmark')).fontSize($r('app.float.chat_meta_size'))
          .fontColor([this.message.status === 'read' ? $r('app.color.chat_receipt_read') : $r('app.color.text_secondary')])
        if (this.message.status === 'delivered' || this.message.status === 'read') {
          SymbolGlyph($r('sys.symbol.checkmark')).fontSize($r('app.float.chat_meta_size'))
            .fontColor([this.message.status === 'read' ? $r('app.color.chat_receipt_read') : $r('app.color.text_secondary')])
            .offset({ x: $r('app.float.chat_small_gap') })
        }
      }.width($r('app.float.chat_icon_size')).accessibilityText(statusLabel(this.message.status))
    }
    }.id('wharmony_message_receipt_' + this.message.rowId.toString() + '_' + this.message.status)
      .accessibilityGroup(true).accessibilityText(statusLabel(this.message.status))
  }

  build() {
    Column({ space: $r('app.float.chat_small_gap') }) {
      if (this.showDay) {
        Text(calendarDate(this.message.timestamp))
          .fontSize($r('app.float.chat_meta_size'))
          .fontColor($r('app.color.text_secondary'))
          .padding($r('app.float.chat_small_gap'))
          .backgroundColor($r('app.color.chat_day_background'))
          .borderRadius($r('app.float.chat_bubble_radius'))
          .margin({ top: $r('app.float.chat_item_gap'), bottom: $r('app.float.chat_item_gap') })
      }
      Row() {
        if (this.message.fromMe === 1) { Blank().layoutWeight(1) }
        Column({ space: $r('app.float.chat_small_gap') }) {
          if (this.group && this.message.fromMe === 0) {
            Text(this.message.senderName.length > 0 ? this.message.senderName : this.message.sender.split('@')[0])
              .fontSize($r('app.float.chat_meta_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor(accentColor(this.accentTheme))
          }
          if (readMessageReply(this.message.reply) !== null) {
            Column({ space: $r('app.float.chat_small_gap') }) {
              Text($r('app.string.message_action_reply')).fontSize($r('app.float.chat_meta_size')).fontWeight(FontWeight.Medium).fontColor(accentColor(this.accentTheme))
              Text(readMessageReply(this.message.reply)?.body || messagePlaceholder(readMessageReply(this.message.reply)?.kind ?? ''))
                .fontSize($r('app.float.body_size')).fontColor($r('app.color.text_secondary')).maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
            }.width('100%').alignItems(HorizontalAlign.Start).padding($r('app.float.chat_small_gap')).backgroundColor(accentTint(this.accentTheme)).borderRadius($r('app.float.chat_bubble_tail_radius'))
          }
          if (this.message.kind === 'text') {
            Text(this.message.body)
              .fontSize($r('app.float.chat_message_size'))
              .fontColor($r('app.color.text_primary'))
              .wordBreak(WordBreak.BREAK_WORD)
          } else if (['image', 'sticker', 'video', 'audio'].includes(this.message.kind)) {
            ChatInlineMedia({ message: this.message, active: this.active,
              onReady: (): void => { this.onMediaReady(); },
              onOpen: (message: ChatMessage): void => { this.onOpenMedia(message); } })
          } else {
            Column({ space: $r('app.float.chat_small_gap') }) {
              Row({ space: $r('app.float.chat_item_gap') }) {
                SymbolGlyph(this.message.kind === 'audio' ? $r('sys.symbol.play_fill') : this.message.kind === 'image' || this.message.kind === 'sticker' ? $r('sys.symbol.ohos_photo') : this.message.kind === 'video' ? $r('sys.symbol.video') : this.message.kind === 'location' ? $r('sys.symbol.local') : this.message.kind === 'contact' ? $r('sys.symbol.person') : this.message.kind === 'event' ? $r('sys.symbol.calendar') : $r('sys.symbol.doc'))
                  .fontSize($r('app.float.chat_attachment_icon')).fontColor([accentColor(this.accentTheme)])
                Text(messagePlaceholder(this.message.kind)).fontSize($r('app.float.chat_message_size')).fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_primary'))
              }
              if (contentSummary(this.message.kind, this.message.content).length > 0) {
                Text(contentSummary(this.message.kind, this.message.content)).fontSize($r('app.float.chat_message_size'))
                  .fontColor($r('app.color.text_primary')).maxLines(this.message.kind === 'poll' ? 14 : 5).textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              if (this.media()) { Text($r('app.string.chat_media_open')).fontSize($r('app.float.chat_meta_size')).fontColor(accentColor(this.accentTheme)) }
            }.alignItems(HorizontalAlign.Start).onClick((): void => { this.open(); })
          }
          Row({ space: $r('app.float.chat_small_gap') }) {
            if (this.message.edited === 1) { Text($r('app.string.message_edited')).fontSize($r('app.float.chat_meta_size')).fontColor($r('app.color.text_secondary')) }
            if (this.message.starred === 1) { SymbolGlyph($r('sys.symbol.star_fill')).fontSize($r('app.float.chat_meta_size')).fontColor([$r('app.color.text_secondary')]) }
            Text(shortTime(this.message.timestamp))
              .fontSize($r('app.float.chat_meta_size'))
              .fontColor($r('app.color.text_secondary'))
            if (this.message.fromMe === 1) {
              this.receipt()
            }
          }
          .alignSelf(ItemAlign.End)
          .justifyContent(FlexAlign.End)
          if (this.message.kind !== 'revoked' && messageReactionLabel(this.message.reactions).length > 0) {
            Button(messageReactionLabel(this.message.reactions)).fontSize($r('app.float.body_size')).fontColor($r('app.color.text_primary'))
              .backgroundColor(accentTint(this.accentTheme)).onClick((): void => { this.onAction(this.message, 'react'); })
          }
          if ((this.message.action ?? '').length > 0) {
            Row({ space: $r('app.float.chat_small_gap') }) {
              Text(messageActionLabel(this.message.action)).fontSize($r('app.float.chat_meta_size')).fontColor($r('app.color.text_secondary'))
              Text(messageActionStatus(this.message.actionStatus)).fontSize($r('app.float.chat_meta_size'))
                .fontColor(this.message.actionStatus === 'failed' || this.message.actionStatus === 'unknown' || this.message.actionStatus === 'rejected' ? $r('app.color.text_error') : $r('app.color.text_secondary'))
            }
          }
          if (this.message.kind !== 'disappearing' && this.message.kind !== 'view_once' && this.message.operationId.length > 0 &&
            (this.message.status === 'failed' || this.message.status === 'unknown')) {
            Button($r('app.string.retry_same_message'))
              .fontSize($r('app.float.chat_meta_size'))
              .fontColor($r('app.color.text_error'))
              .backgroundColor(Color.Transparent)
              .onClick((): void => { this.onRetry(this.message); })
          }
        }
        .alignItems(HorizontalAlign.Start)
        .padding($r('app.float.chat_bubble_padding'))
        .constraintSize({ maxWidth: '84%' })
        .backgroundColor(this.message.fromMe === 1 ? chatPalette(this.bubbleTheme).bubble : $r('app.color.surface'))
        .bindContextMenu(this.actions(), ResponseType.LongPress)
        .borderRadius({ topLeft: this.interfaceHabit === 'ios' ? $r('app.float.ios_bubble_radius') : this.message.fromMe === 0 ? $r('app.float.chat_bubble_tail_radius') : $r('app.float.chat_bubble_radius'),
          topRight: this.interfaceHabit === 'ios' ? $r('app.float.ios_bubble_radius') : this.message.fromMe === 1 ? $r('app.float.chat_bubble_tail_radius') : $r('app.float.chat_bubble_radius'),
          bottomLeft: this.interfaceHabit === 'ios' ? this.message.fromMe === 0 ? $r('app.float.ios_bubble_tail_radius') : $r('app.float.ios_bubble_radius') : $r('app.float.chat_bubble_radius'),
          bottomRight: this.interfaceHabit === 'ios' ? this.message.fromMe === 1 ? $r('app.float.ios_bubble_tail_radius') : $r('app.float.ios_bubble_radius') : $r('app.float.chat_bubble_radius') })
        if (this.message.fromMe === 0) { Blank().layoutWeight(1) }
      }
      .width('100%')
    }
    .width('100%')
    .id(`wharmony_message_row_${this.message.rowId}`)
  }
}
