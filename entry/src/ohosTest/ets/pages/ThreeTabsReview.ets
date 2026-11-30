import { common } from '@kit.AbilityKit';
import { audio } from '@kit.AudioKit';
import { HdsNavigation } from '@kit.UIDesignKit';
import { getEngineInfo, getCallSnapshot, getHomeFeed, searchChannels, prepareCall, pushCallAudio, openCallVideo, closeCallVideo, readCameraVideo, requestCameraKeyframe } from 'wa_native';
import { waEngineService } from '../../../main/ets/services/WaEngineService';
import { UpdatesPage, CommunityPage, CallsPage } from '../../../main/ets/components/LiveHomeSections';
import { HomeEditorPage } from '../../../main/ets/components/HomeEditorPage';
import { ChannelFindPage } from '../../../main/ets/components/ChannelFindPage';
import { HomeManagePage } from '../../../main/ets/components/HomeManagePage';
import { SettingsDestination } from '../../../main/ets/components/SettingsDestination';
import { SettingsRow } from '../../../main/ets/components/SettingsRow';
import { CallSnapshot } from '../../../main/ets/models/CallModels';
import { HomeFeed } from '../../../main/ets/models/HomeFeedModels';
import { ChromeMetrics } from '../../../main/ets/theme/WharmonyChrome';
import { requireChatPermission } from '../../../main/ets/services/ChatContentService';
import { SelfValidationResult, ThreeTabsSelfValidation } from './ThreeTabsSelfValidation';
import { ThreeTabsStatusValidation } from './ThreeTabsStatusValidation';

interface VideoSurface { handle: string; surface: string; }
// Test target only. No pairing/connect/send/follow/create/call is attempted.
@Entry
@Component
struct ThreeTabsReview {
  private paths: NavPathStack = new NavPathStack();
  private display: XComponentController = new XComponentController();
  @State state: string = 'ready';
  @State stage: string = 'idle';
  @State passed: number = 0;
  @State probeState: string = 'ready';
  @State probeStage: string = 'idle';
  @State probeLinked: boolean = false;
  @State probeConnected: boolean = false;
  @State updates: number = 0;
  @State channels: number = 0;
  @State communities: number = 0;
  @State calls: number = 0;
  @State audioState: string = 'ready';
  @State audioStage: string = 'idle';
  @State audioInputBytes: number = 0;
  @State audioOutputBytes: number = 0;
  @State selfState: string = 'ready';
  @State selfStage: string = 'idle';
  @State selfResult: string = '';
  @State selfRun: number = 0;
  @State statusState: string = 'ready';
  @State statusStage: string = 'idle';
  @State statusResult: string = '';
  @State statusRun: number = 0;
  @State visible: boolean = false;
  @StorageProp('avoidAreaRectHeight') topInset: number = 0;
  @StorageProp('navigationRectHeight') bottomInset: number = 0;
  private scroller: Scroller = new Scroller();
  private pageScroller: Scroller = new Scroller();
  private metrics: ChromeMetrics = new ChromeMetrics();
  aboutToAppear(): void { this.metrics.load(this.getUIContext()); }
  private check(value: boolean): void { if (!value) { throw new Error('VALIDATION_FAILED'); } this.passed++; }
  private fixedCode(error: Error): string {
    const codec = error.message.match(/CALL_VIDEO_SETUP_FAILED:[0-9]{1,2}:-?[0-9]{1,10}/);
    if (codec !== null && codec.length > 0) { return codec[0]; }
    const known: string[] = ['ABI_MISMATCH', 'ENGINE_CLOSED', 'ENVIRONMENT_CLOSED', 'ACCOUNT_IN_USE', 'ACCOUNT_CLOSING',
      'ENGINE_ALREADY_INITIALIZED', 'INVALID_DATA_DIRECTORY', 'STORE_DIRECTORY_FAILED', 'STORE_OPEN_FAILED', 'STORE_READ_FAILED',
      'ACCOUNT_SESSION_CHANGED', 'DEVICE_PROFILE_UNAVAILABLE', 'CALL_VIDEO_SETUP_FAILED', 'CALL_VIDEO_UNSUPPORTED', 'CALL_VIDEO_CODEC_FAILED', 'VALIDATION_FAILED'];
    for (const code of known) { if (error.message.includes(code)) { return code; } }
    if (/^[A-Z][A-Z0-9_]{1,79}$/.test(error.message)) { return error.message; }
    if (error instanceof TypeError) { return 'JS_TYPE_ERROR'; }
    return 'UNCLASSIFIED_NATIVE_FAILURE';
  }
  private async validate(): Promise<void> {
    if (this.state === 'running' || this.probeState === 'running' || this.audioState === 'running' || this.selfState === 'running' || this.statusState === 'running') { return; }
    this.state = 'running'; this.passed = 0; let codec = '';
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      this.stage = 'engine-info'; this.check(getEngineInfo().bridgeAbiVersion === 7);
      this.stage = 'initialize';
      const snapshot = await waEngineService.initialize(context.filesDir + '/three-tabs-validation-' + Date.now().toString());
      this.check(snapshot.initialized && !snapshot.linked && !snapshot.connected);
      this.stage = 'idle-call';
      const call = JSON.parse(await getCallSnapshot()) as CallSnapshot;
      this.check(call.phase === 'idle' && call.token.length === 0 && call.callId.length === 0);
      this.stage = 'unlinked-feed';
      this.check(await getHomeFeed('updates', '', '', true).then((): boolean => false, (): boolean => true));
      this.check(await getHomeFeed('communities', '', '', true).then((): boolean => false, (): boolean => true));
      this.check(await getHomeFeed('calls', '', '', true).then((): boolean => false, (): boolean => true));
      this.check(await searchChannels('Wharmony', '').then((): boolean => false, (): boolean => true));
      this.stage = 'call-guard';
      this.check(await prepareCall('15551234567@s.whatsapp.net', false, false).then((): boolean => false, (): boolean => true));
      this.check(await pushCallAudio('nonexistent-session', new ArrayBuffer(1920)).then((): boolean => false, (): boolean => true));
      this.stage = 'codec-surfaces';
      const opened = JSON.parse(await openCallVideo(this.display.getXComponentSurfaceId(), 640, 480, 30)) as VideoSurface;
      codec = opened.handle; this.check(codec.length > 0 && opened.surface.length > 0);
      await requestCameraKeyframe(codec); this.passed++;
      // No camera is feeding this test surface. Empty bytes prove no fabricated
      // video is supplied; this check is not an encode/decode or call acceptance.
      this.check((await readCameraVideo(codec)).byteLength === 0);
      await closeCallVideo(codec);
      this.check(await readCameraVideo(codec).then((): boolean => false, (): boolean => true)); codec = '';
      this.stage = 'shutdown'; await waEngineService.shutdown(); this.state = 'pass';
    } catch (error) {
      this.stage += ':' + this.fixedCode(error as Error);
      this.state = 'failed';
      if (codec.length > 0) { try { await closeCallVideo(codec); } catch (cleanup) {} }
      try { await waEngineService.shutdown(); } catch (cleanup) {}
    }
  }
  private async probe(): Promise<void> {
    if (this.state === 'running' || this.probeState === 'running' || this.audioState === 'running' || this.selfState === 'running' || this.statusState === 'running') { return; }
    this.probeState = 'running'; this.probeStage = 'initialize'; this.probeConnected = false; this.probeLinked = false;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      // A resource ModuleContext resolves filesDir to application-level files,
      // not the UIAbility's module-private files. This test-only feature targets
      // the entry UIAbility's verified module-private sandbox path explicitly.
      const featureSuffix = '/haps/entry_test/files';
      if (!context.filesDir.endsWith(featureSuffix)) { throw new Error('UNEXPECTED_TEST_MODULE_DIRECTORY'); }
      const entryFiles = context.filesDir.slice(0, context.filesDir.length - featureSuffix.length) + '/haps/entry/files';
      // A prior isolated validation must not leave its store selected in the
      // process-wide native service. Explicitly reopen the entry module store.
      await waEngineService.shutdown();
      // shutdown deliberately clears foreground state. This explicit probe is
      // invoked from the visible review page, so restore its foreground owner.
      waEngineService.enterForeground();
      let snapshot = await waEngineService.initialize(entryFiles + '/wharmony');
      if (!snapshot.dataDir.includes('/haps/entry/files/wharmony')) { throw new Error('PRODUCTION_STORE_SCOPE_MISMATCH'); }
      this.probeLinked = snapshot.linked;
      if (!snapshot.linked) { this.probeState = 'blocked'; this.probeStage = 'account-unlinked'; return; }
      this.probeStage = 'connect'; snapshot = await waEngineService.connect();
      for (let attempt = 0; attempt < 120 && !snapshot.connected; attempt++) {
        await new Promise<void>((resolve): void => { setTimeout(resolve, 250); });
        snapshot = await waEngineService.getSnapshot();
        if (!snapshot.linked) { break; }
      }
      this.probeLinked = snapshot.linked; this.probeConnected = snapshot.connected;
      if (!snapshot.connected) { this.probeState = 'blocked'; this.probeStage = 'account-offline'; return; }
      this.probeStage = 'updates'; const updates = JSON.parse(await getHomeFeed('updates', '', '', false)) as HomeFeed;
      if (updates.errorCode.length > 0) { throw new Error(updates.errorCode); } this.updates = updates.items.length;
      this.probeStage = 'channels'; const channels = JSON.parse(await getHomeFeed('channels', '', '', true)) as HomeFeed;
      if (channels.errorCode.length > 0) { throw new Error(channels.errorCode); } this.channels = channels.items.length;
      this.probeStage = 'communities'; const communities = JSON.parse(await getHomeFeed('communities', '', '', true)) as HomeFeed;
      if (communities.errorCode.length > 0) { throw new Error(communities.errorCode); } this.communities = communities.items.length;
      this.probeStage = 'calls'; const calls = JSON.parse(await getHomeFeed('calls', '', '', false)) as HomeFeed;
      if (calls.errorCode.length > 0) { throw new Error(calls.errorCode); } this.calls = calls.items.length;
      this.probeState = 'pass'; this.probeStage = 'readonly-feeds';
    } catch (error) { this.probeState = 'failed'; this.probeStage += ':' + this.fixedCode(error as Error); }
    finally { try { await waEngineService.shutdown(); } catch (cleanup) {} }
  }
  private async audioProbe(): Promise<void> {
    if (this.audioState === 'running' || this.state === 'running' || this.probeState === 'running' || this.selfState === 'running' || this.statusState === 'running') { return; }
    this.audioState = 'running'; this.audioStage = 'permission'; this.audioInputBytes = 0; this.audioOutputBytes = 0;
    let capturer: audio.AudioCapturer | null = null;
    let renderer: audio.AudioRenderer | null = null;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await requireChatPermission(context, 'ohos.permission.MICROPHONE');
      const stream: audio.AudioStreamInfo = { samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
        channels: audio.AudioChannel.CHANNEL_1, sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW };
      this.audioStage = 'renderer';
      renderer = await audio.createAudioRenderer({ streamInfo: stream,
        rendererInfo: { usage: audio.StreamUsage.STREAM_USAGE_VOICE_COMMUNICATION, rendererFlags: 0 } });
      renderer.on('writeData', (buffer: ArrayBuffer): audio.AudioDataCallbackResult => {
        // Local silence exercises the system output callback. No received audio
        // or successful duplex call is inferred, and no recording is retained.
        new Uint8Array(buffer).fill(0); this.audioOutputBytes += buffer.byteLength;
        return audio.AudioDataCallbackResult.VALID;
      });
      this.audioStage = 'capturer';
      capturer = await audio.createAudioCapturer({ streamInfo: stream,
        capturerInfo: { source: audio.SourceType.SOURCE_TYPE_VOICE_COMMUNICATION, capturerFlags: 0 } });
      capturer.on('readData', (buffer: ArrayBuffer): void => { this.audioInputBytes += buffer.byteLength; });
      await renderer.start(); await capturer.start(); this.audioStage = 'callbacks';
      await new Promise<void>((resolve): void => { setTimeout(resolve, 2000); });
      if (this.audioInputBytes === 0 || this.audioOutputBytes === 0) { throw new Error('AUDIO_CALLBACKS_EMPTY'); }
      this.audioStage = 'cleanup';
    } catch (error) { this.audioState = 'failed'; this.audioStage += ':' + this.fixedCode(error as Error); }
    finally {
      let released = true;
      if (capturer !== null) { try { await capturer.stop(); } catch (cleanup) {} try { capturer.off('readData'); await capturer.release(); } catch (cleanup) { released = false; } }
      if (renderer !== null) { try { await renderer.stop(); } catch (cleanup) {} try { renderer.off('writeData'); await renderer.release(); } catch (cleanup) { released = false; } }
      if (!released) { this.audioState = 'failed'; this.audioStage = 'AUDIO_RELEASE_FAILED'; }
      else if (this.audioState === 'running') { this.audioState = 'pass'; this.audioStage = 'released'; }
    }
  }
  private async selfProbe(communityOnly: boolean = false): Promise<void> {
    if (this.audioState === 'running' || this.state === 'running' || this.probeState === 'running' || this.selfState === 'running' || this.statusState === 'running') { return; }
    this.selfState = 'running'; this.selfStage = 'account'; this.selfResult = ''; this.selfRun = Date.now();
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const suffix = '/haps/entry_test/files';
      if (!context.filesDir.endsWith(suffix)) { throw new Error('UNEXPECTED_TEST_MODULE_DIRECTORY'); }
      await waEngineService.shutdown(); waEngineService.enterForeground();
      const files = context.filesDir.slice(0, context.filesDir.length - suffix.length) + '/haps/entry/files/wharmony';
      let snapshot = await waEngineService.initialize(files);
      if (!snapshot.dataDir.includes('/haps/entry/files/wharmony') || !snapshot.linked) { throw new Error('PRODUCTION_ACCOUNT_REQUIRED'); }
      snapshot = await waEngineService.connect();
      for (let n = 0; n < 120 && !snapshot.connected; n++) {
        await new Promise<void>((resolve): void => { setTimeout(resolve, 250); }); snapshot = await waEngineService.getSnapshot();
      }
      if (!snapshot.connected) { throw new Error('ACCOUNT_OFFLINE'); }
      const validator = new ThreeTabsSelfValidation((stage: string): void => { this.selfStage = stage; });
      const result: SelfValidationResult = await validator.runValidation(communityOnly);
      this.selfResult = 'channel=' + result.channel + '; community=' + result.community + '; directory=' + result.directory +
        '; messages=' + result.channelMessages.toString() + '; postAttempts=' + result.postAttempts.toString() + '; directoryRows=' + result.directoryRows.toString() +
        '; cleanupFailures=' + result.cleanupFailures.toString() + '; steps=' + result.steps.join(',');
      this.selfState = result.community === 'pass' && (communityOnly || (result.channel === 'pass' && result.directory === 'pass')) && result.cleanupFailures === 0 ? 'pass' : 'failed';
    } catch (error) { this.selfState = 'failed'; this.selfStage += ':' + this.fixedCode(error as Error); }
    finally { try { await waEngineService.shutdown(); } catch (cleanup) { this.selfState = 'failed'; this.selfStage = 'ACCOUNT_SHUTDOWN_FAILED'; } }
  }
  private async statusProbe(): Promise<void> {
    if (this.audioState === 'running' || this.state === 'running' || this.probeState === 'running' || this.selfState === 'running' || this.statusState === 'running') { return; }
    this.statusState = 'running'; this.statusStage = 'account'; this.statusResult = ''; this.statusRun = Date.now();
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const suffix = '/haps/entry_test/files';
      if (!context.filesDir.endsWith(suffix)) { throw new Error('UNEXPECTED_TEST_MODULE_DIRECTORY'); }
      await waEngineService.shutdown(); waEngineService.enterForeground();
      const files = context.filesDir.slice(0, context.filesDir.length - suffix.length) + '/haps/entry/files/wharmony';
      let snapshot = await waEngineService.initialize(files);
      if (!snapshot.dataDir.includes('/haps/entry/files/wharmony') || !snapshot.linked) { throw new Error('PRODUCTION_ACCOUNT_REQUIRED'); }
      snapshot = await waEngineService.connect();
      for (let n = 0; n < 120 && !snapshot.connected; n++) {
        await new Promise<void>((resolve): void => { setTimeout(resolve, 250); }); snapshot = await waEngineService.getSnapshot();
      }
      if (!snapshot.connected) { throw new Error('ACCOUNT_OFFLINE'); }
      this.statusStage = 'self-status';
      const result = await new ThreeTabsStatusValidation().runValidation(context);
      this.statusResult = 'outcome=' + result.state + '; postAttempts=' + result.postAttempts.toString() + '; acknowledgedPosts=' + result.acknowledgedPosts.toString() +
        '; imageRoundTrip=' + result.imageRoundTrip.toString() + '; cleanupFailures=' + result.cleanupFailures.toString() + '; steps=' + result.steps.join(',');
      this.statusState = result.state === 'pass' ? 'pass' : result.state.startsWith('blocked:') ? 'blocked' : 'failed'; this.statusStage = 'finished';
    } catch (error) { this.statusState = 'failed'; this.statusStage += ':' + this.fixedCode(error as Error); }
    finally { try { await waEngineService.shutdown(); } catch (cleanup) { this.statusState = 'failed'; this.statusStage = 'ACCOUNT_SHUTDOWN_FAILED'; } }
  }
  @Builder private destination(name: string) {
    if (name === 'status_post' || name === 'community_create' || name === 'channel_create' || name === 'channel_post') {
      HomeEditorPage({ action: name, preview: true })
    } else if (name === 'find') {
      ChannelFindPage({ preview: true })
    } else if (name === 'manage') {
      HomeManagePage({ preview: true })
    } else {
      SettingsDestination({ title: name === 'updates' ? $r('app.string.updates_title') : name === 'communities' ? $r('app.string.communities_title') : $r('app.string.calls_title'), scroller: this.pageScroller,
        onVisible: (): void => { this.visible = true; }, onInvisible: (): void => { this.visible = false; } }) {
        if (name === 'updates') { UpdatesPage({ preview: true, active: this.visible, scroller: this.pageScroller, topInset: this.topInset + this.metrics.titleHeight + this.metrics.formGap, bottomInset: this.bottomInset }) }
        else if (name === 'communities') { CommunityPage({ preview: true, active: this.visible, scroller: this.pageScroller, topInset: this.topInset + this.metrics.titleHeight + this.metrics.formGap, bottomInset: this.bottomInset }) }
        else { CallsPage({ preview: true, active: this.visible, scroller: this.pageScroller, topInset: this.topInset + this.metrics.titleHeight + this.metrics.formGap, bottomInset: this.bottomInset }) }
      }
    }
  }
  build() {
    HdsNavigation(this.paths) {
      Scroll(this.scroller) {
        Column() {
          SettingsRow({ label: $r('app.string.updates_title'), controlId: 'review_updates', onAction: (): void => { this.paths.pushPathByName('updates', ''); } })
          SettingsRow({ label: $r('app.string.communities_title'), controlId: 'review_communities', onAction: (): void => { this.paths.pushPathByName('communities', ''); } })
          SettingsRow({ label: $r('app.string.calls_title'), controlId: 'review_calls', onAction: (): void => { this.paths.pushPathByName('calls', ''); } })
          SettingsRow({ label: $r('app.string.compose_status'), controlId: 'review_status_post', onAction: (): void => { this.paths.pushPathByName('status_post', ''); } })
          SettingsRow({ label: $r('app.string.create_community'), controlId: 'review_community_create', onAction: (): void => { this.paths.pushPathByName('community_create', ''); } })
          SettingsRow({ label: $r('app.string.create_channel'), controlId: 'review_channel_create', onAction: (): void => { this.paths.pushPathByName('channel_create', ''); } })
          SettingsRow({ label: $r('app.string.explore_channels'), controlId: 'review_find', onAction: (): void => { this.paths.pushPathByName('find', ''); } })
          SettingsRow({ label: $r('app.string.home_manage_community'), controlId: 'review_manage', onAction: (): void => { this.paths.pushPathByName('manage', ''); } })
          Button($r('app.string.home_continue')).id('review_native').enabled(this.state !== 'running' && this.probeState !== 'running').onClick((): void => { this.validate(); })
          Text($r('app.string.account_validation_state', this.state, this.passed, this.stage)).id('wharmony_three_tabs_validation_result')
          Button($r('app.string.three_tabs_probe_action')).id('review_probe').enabled(this.state !== 'running' && this.probeState !== 'running').onClick((): void => { this.probe(); })
          Text($r('app.string.three_tabs_probe_state', this.probeState, this.probeStage, this.probeLinked.toString(), this.probeConnected.toString(), this.updates, this.channels, this.communities, this.calls))
            .id('wharmony_three_tabs_probe_result')
          Button($r('app.string.three_tabs_audio_action')).id('review_audio').enabled(this.audioState !== 'running').onClick((): void => { this.audioProbe(); })
          Text($r('app.string.three_tabs_audio_state', this.audioState, this.audioStage, this.audioInputBytes, this.audioOutputBytes)).id('wharmony_three_tabs_audio_result')
          Button($r('app.string.three_tabs_self_action')).id('review_self').enabled(this.selfState !== 'running').onClick((): void => { this.selfProbe(); })
          Button($r('app.string.three_tabs_community_action')).id('review_community').enabled(this.selfState !== 'running').onClick((): void => { this.selfProbe(true); })
          Text($r('app.string.three_tabs_self_state', this.selfState, this.selfStage, 'run=' + this.selfRun.toString() + '; ' + this.selfResult)).id('wharmony_three_tabs_self_result')
          Button($r('app.string.three_tabs_status_action')).id('review_status').enabled(this.statusState !== 'running').onClick((): void => { this.statusProbe(); })
          Text($r('app.string.three_tabs_status_state', this.statusState, this.statusStage, 'run=' + this.statusRun.toString() + '; ' + this.statusResult)).id('wharmony_three_tabs_status_result')
          XComponent({ id: 'validation-display', type: XComponentType.SURFACE, controller: this.display }).width('100%').height($r('app.float.call_preview_height'))
        }.width('100%')
      }.width('100%').height('100%')
    }.navDestination(this.destination).hideTitleBar(true).mode(NavigationMode.Stack)
  }
}
