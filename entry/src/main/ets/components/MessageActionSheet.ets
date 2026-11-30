import { ChatMessage, Conversation, displayName, messagePlaceholder } from '../models/ChatModels';
import { chatService } from '../services/ChatService';
import { messageActionService, messageActionLabel, messageActionStatus, messageActionFailure, newMessageOperation, readMessageReactions, MessageActionResult, MessageReaction } from '../services/MessageActionService';
import { APP_ACCENT_KEY, accentColor, accentTint } from '../theme/AccentColors';
import { SettingsFootnote } from './SettingsPrimitives';

@Component
export struct MessageActionSheet {
  @Prop @Watch('messageUpdated') message: ChatMessage;
  @Prop action: string = 'react';
  @Prop connected: boolean = false;
  onClose: () => void = (): void => {};
  onChanged: () => void = (): void => {};
  @StorageProp(APP_ACCENT_KEY) accent: string = 'green';
  @State value: string = '';
  @State query: string = '';
  @State conversations: Conversation[] = [];
  @State more: boolean = false;
  @State busy: boolean = false;
  @State error: boolean = false;
  @State errorText: Resource = $r('app.string.message_action_request_failed');
  @State result: string = '';
  private alive: boolean = false;
  private request: number = 0;
  private cursor: string = '';
  private revision: string = '';
  private operation: string = '';
  private timer: number = -1;
  private submitted: boolean = false;
  private emojis: string[] = ['👍', '❤️', '😂', '😮', '😢', '🙏'];

  aboutToAppear(): void {
    this.alive = true; this.operation = newMessageOperation(); this.submitted = false; this.result = ''; this.error = false;
    if (this.action === 'edit') { this.value = this.message.body; }
    if (this.action === 'forward') { this.load(); }
  }
  aboutToDisappear(): void { this.alive = false; this.request++; clearTimeout(this.timer); this.value = ''; }
  private settled(status: string): boolean { return ['acknowledged', 'observed', 'superseded', 'failed', 'rejected'].indexOf(status) >= 0; }
  private acceptResult(status: string): void {
    if (!this.settled(this.result) || this.settled(status)) { this.result = status; }
  }
  private messageUpdated(): void {
    if (!this.alive || !this.submitted || this.message.action !== this.action) { return; }
    const status = this.message.actionStatus ?? '';
    if (this.settled(status) || status === 'unknown') { this.acceptResult(status); }
  }
  private async load(append: boolean = false): Promise<void> {
    if (!this.alive || this.busy) { return; }
    const request = ++this.request; const query = this.query; this.busy = true; this.error = false;
    try {
      let page = await chatService.conversations(query, 'all', append ? this.cursor : '');
      if (!this.alive || request !== this.request || query !== this.query) { return; }
      if (append && page.revision !== this.revision) { page = await chatService.conversations(query, 'all', ''); append = false; }
      if (!this.alive || request !== this.request || query !== this.query) { return; }
      this.conversations = append ? this.conversations.concat(page.items) : page.items;
      this.cursor = page.nextCursor; this.revision = page.revision; this.more = page.nextCursor.length > 0;
    } catch (error) { if (this.alive && request === this.request) { this.error = true; } }
    finally { if (this.alive && request === this.request) { this.busy = false; } }
  }
  private search(value: string): void {
    this.query = value; this.request++; this.busy = false; this.conversations = []; this.more = false;
    clearTimeout(this.timer); this.timer = setTimeout((): void => { this.load(); }, 250);
  }
  private mine(emoji: string): boolean {
    return readMessageReactions(this.message.reactions).some((row: MessageReaction): boolean => row.sender === '@self' && row.emoji === emoji);
  }
  private async submit(value: string): Promise<void> {
    if (!this.alive || this.busy || this.result !== '' || (this.action !== 'forward' && !this.connected)) { return; }
    const request = ++this.request; this.busy = true; this.error = false; this.submitted = true;
    try {
      if (this.action === 'forward') {
        await messageActionService.forward(this.message, value, this.operation);
        this.onChanged(); if (this.alive && request === this.request) { this.onClose(); } return;
      }
      const answer: MessageActionResult = await messageActionService.act(this.message, this.action, value, this.operation);
      this.onChanged();
      if (this.alive && request === this.request) { this.acceptResult(answer.status); }
    } catch (error) {
      // The operation ID is retained. Closing and opening the sheet cannot blindly repeat
      // an unknown mutation: the Rust ledger rejects another pending action on this target.
      if (this.alive && request === this.request) { this.error = true; this.errorText = messageActionFailure(error as Error); }
      this.onChanged();
    } finally { if (this.alive && request === this.request) { this.busy = false; } }
  }
  private title(): Resource { return this.action === 'forward' ? $r('app.string.message_action_forward') : messageActionLabel(this.action); }

  build() {
    Column({ space: $r('app.float.chat_item_gap') }) {
      Row() {
        Text(this.title()).fontSize($r('app.float.heading_size')).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Button($r('app.string.message_action_close')).id('wharmony_message_action_close').fontColor(accentColor(this.accent)).backgroundColor(Color.Transparent)
          .onClick((): void => { this.onClose(); })
      }.width('100%')
      Text(this.message.kind === 'text' ? this.message.body : messagePlaceholder(this.message.kind))
        .fontSize($r('app.float.body_size')).fontColor($r('app.color.text_secondary')).maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
      if (!this.connected) { SettingsFootnote({ text: this.action === 'forward' ? $r('app.string.message_action_forward_offline') : $r('app.string.message_action_requires_connection'), error: this.action !== 'forward' }) }
      if (this.error) { SettingsFootnote({ text: this.errorText, error: true, controlId: 'wharmony_message_action_error' }) }
      if (this.result !== '') { SettingsFootnote({ text: messageActionStatus(this.result), error: this.result === 'failed' || this.result === 'unknown' || this.result === 'rejected', controlId: 'wharmony_message_action_result' }) }
      if (this.busy) { LoadingProgress().width($r('app.float.chat_send_size')).height($r('app.float.chat_send_size')) }
      if (this.action === 'edit') {
        TextArea({ text: this.value, placeholder: $r('app.string.message_input_placeholder') }).id('wharmony_message_edit_text')
          .fontSize($r('app.float.chat_message_size')).fontColor($r('app.color.text_primary')).maxLength(4000).minLines(3).maxLines(8)
          .backgroundColor($r('app.color.settings_surface')).enabled(!this.busy && this.result === '')
          .onChange((value: string): void => { this.value = value; })
        Button($r('app.string.message_action_save')).id('wharmony_message_edit_save').enabled(this.connected && !this.busy && this.result === '' && this.value.trim().length > 0 && this.value !== this.message.body)
          .backgroundColor(accentColor(this.accent)).fontColor($r('app.color.text_on_accent')).onClick((): void => { this.submit(this.value); })
        SettingsFootnote({ text: $r('app.string.message_action_edit_hint') })
      } else if (this.action === 'react') {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center }) {
          ForEach(this.emojis, (emoji: string) => {
            Button(emoji).id('wharmony_message_reaction_' + this.emojis.indexOf(emoji).toString())
              .fontSize($r('app.float.heading_size')).backgroundColor(this.mine(emoji) ? accentTint(this.accent) : Color.Transparent)
              .enabled(this.connected && !this.busy && this.result === '').onClick((): void => { this.submit(this.mine(emoji) ? '' : emoji); })
          }, (emoji: string): string => emoji)
        }.width('100%')
        Button($r('app.string.message_action_remove_reaction')).enabled(this.connected && !this.busy && this.result === '' && readMessageReactions(this.message.reactions).some((row: MessageReaction): boolean => row.sender === '@self'))
          .backgroundColor(Color.Transparent).fontColor(accentColor(this.accent)).onClick((): void => { this.submit(''); })
        SettingsFootnote({ text: $r('app.string.message_action_ack_hint') })
      } else if (this.action === 'revoke') {
        SettingsFootnote({ text: $r('app.string.message_action_revoke_hint') })
        Button($r('app.string.message_action_revoke')).id('wharmony_message_revoke_confirm').fontColor($r('app.color.text_on_accent')).backgroundColor($r('app.color.text_error'))
          .enabled(this.connected && !this.busy && this.result === '').onClick((): void => { this.submit(''); })
      } else if (this.action === 'forward') {
        Search({ value: this.query, placeholder: $r('app.string.search_chats') }).id('wharmony_message_forward_search').maxLength(256)
          .fontColor($r('app.color.text_primary')).enabled(!this.busy).onChange((value: string): void => { this.search(value); })
        List() {
          ForEach(this.conversations, (chat: Conversation) => {
            ListItem() {
              Button(displayName(chat)).id('wharmony_message_forward_' + chat.id).width('100%').fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.settings_surface')).enabled(!this.busy)
                .onClick((): void => { this.submit(chat.id); })
            }
          }, (chat: Conversation): string => chat.id)
          if (this.more) { ListItem() { Button($r('app.string.chat_lists_load_more')).enabled(!this.busy).onClick((): void => { this.load(true); }) } }
          if (!this.busy && this.conversations.length === 0) { ListItem() { SettingsFootnote({ text: $r('app.string.conversation_browser_empty') }) } }
        }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
        SettingsFootnote({ text: $r('app.string.message_action_forward_hint') })
      }
      Blank().layoutWeight(this.action === 'forward' ? 0 : 1)
    }.id('wharmony_message_action_sheet').width('100%').height('100%').padding($r('app.float.chat_page_padding')).backgroundColor(Color.Transparent)
  }
}
