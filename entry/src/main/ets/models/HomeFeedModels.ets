export interface HomeItem {
  id: string;
  parent: string;
  kind: string;
  title: string;
  body: string;
  content: string;
  messageId: string;
  timestamp: number;
  expiresAt: number;
  fromMe: boolean;
  seen: boolean;
  state: string;
  role: string;
  count: number | null;
  duration: number | null;
  photoUrl: string;
  operation: string;
  color: number;
  reactions?: string;
  pollVotes: string;
  pollSelection: string;
  pollSelectionKnown: boolean;
}
export interface HomeFeed {
  items: HomeItem[];
  nextCursor: string;
  revision: string;
  cached: boolean;
  errorCode: string;
}
export interface HomeActionOptions {
  parent: string;
  description: string;
  recipients: string[];
  messageId: string;
  serverId: string;
  color: number;
  audienceToken: string;
  pollOptions: string[];
  pollMultiple: boolean;
}
export interface HomeActionResult {
  state: string;
  resourceId: string;
  errorCode: string;
}
export interface HomeEditorRoute { action: string; target: string; }
export function emptyHomeItem(): HomeItem {
  return { id: '', parent: '', kind: '', title: '', body: '', content: '', messageId: '', timestamp: 0,
    expiresAt: 0, fromMe: false, seen: false, state: '', role: '', count: null, duration: null,
    photoUrl: '', operation: '', color: 0, pollVotes: '[]', pollSelection: '[]', pollSelectionKnown: false };
}
export function emptyHomeOptions(): HomeActionOptions {
  return { parent: '', description: '', recipients: [], messageId: '', serverId: '', color: 0, audienceToken: '', pollOptions: [], pollMultiple: false };
}
