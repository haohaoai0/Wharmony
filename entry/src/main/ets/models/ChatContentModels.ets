export class ChatContent {
  kind: string = '';
  name: string = '';
  caption: string = '';
  mime: string = '';
  size: number = 0;
  seconds: number = 0;
  latitude: number = 0;
  longitude: number = 0;
  options: string[] = [];
  multiple: boolean = true;
  start: number = 0;
  end: number = 0;
  description: string = '';
  location: string = '';
  phone: string = '';
  ptt: boolean = false;
}

export function readChatContent(value: string | undefined): ChatContent {
  if (value === undefined || value.length === 0) { return new ChatContent(); }
  try {
    const source = JSON.parse(value) as ChatContent;
    const content = new ChatContent();
    if (source === null || typeof source !== 'object') { return content; }
    content.kind = typeof source.kind === 'string' ? source.kind : '';
    content.name = typeof source.name === 'string' ? source.name : '';
    content.caption = typeof source.caption === 'string' ? source.caption : '';
    content.mime = typeof source.mime === 'string' ? source.mime : '';
    content.phone = typeof source.phone === 'string' ? source.phone : '';
    content.description = typeof source.description === 'string' ? source.description : '';
    content.location = typeof source.location === 'string' ? source.location : '';
    content.size = Number.isFinite(source.size) ? source.size : 0;
    content.seconds = Number.isFinite(source.seconds) ? source.seconds : 0;
    content.latitude = Number.isFinite(source.latitude) ? source.latitude : 0;
    content.longitude = Number.isFinite(source.longitude) ? source.longitude : 0;
    content.start = Number.isFinite(source.start) ? source.start : 0;
    content.end = Number.isFinite(source.end) ? source.end : 0;
    content.multiple = source.multiple === true; content.ptt = source.ptt === true;
    if (Array.isArray(source.options)) { content.options = source.options.filter((item: string): boolean => typeof item === 'string'); }
    return content;
  } catch (error) { return new ChatContent(); }
}

export function contentSummary(kind: string, value: string | undefined): string {
  const content = readChatContent(value);
  if (kind === 'poll') { return content.name + '\n' + content.options.join('\n'); }
  if (kind === 'event') { return content.name + (content.start > 0 ? '\n' + new Date(content.start).toLocaleString() : '') +
    (content.location.length > 0 ? '\n' + content.location : ''); }
  if (kind === 'contact') { return content.name + (content.phone.length > 0 ? '\n+' + content.phone : ''); }
  if (kind === 'location') { return content.name + '\n' + content.latitude.toFixed(6) + ', ' + content.longitude.toFixed(6); }
  return content.caption.length > 0 ? content.caption : content.name;
}
