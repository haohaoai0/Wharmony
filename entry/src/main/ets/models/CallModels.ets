export interface CallSnapshot {
  token: string;
  callId: string;
  peer: string;
  title: string;
  phase: string;
  incoming: boolean;
  video: boolean;
  muted: boolean;
  relayReady: boolean;
  errorCode: string;
  startedAt: number;
  microphoneSamples: number;
  speakerSamples: number;
  keyframeRequests: number;
}
export function emptyCallSnapshot(): CallSnapshot {
  return { token: '', callId: '', peer: '', title: '', phase: 'idle', incoming: false, video: false, muted: false,
    relayReady: false, errorCode: '', startedAt: 0, microphoneSamples: 0, speakerSamples: 0, keyframeRequests: 0 };
}
