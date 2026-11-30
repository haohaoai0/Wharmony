import { common } from '@kit.AbilityKit';
import { waEngineService } from '../../../main/ets/services/WaEngineService';

@Entry
@Component
struct AccountValidation {
  @State passed: number = 0;
  @State state: string = 'running';
  @State stage: string = 'initialize';
  private check(value: boolean): void {
    if (!value) { throw new Error('VALIDATION_FAILED'); }
    this.passed++;
  }
  aboutToAppear(): void { this.validate(); }
  private async validate(): Promise<void> {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const root = context.filesDir + '/account-validation-' + Date.now().toString();
      const initial = await waEngineService.initialize(root);
      this.check(initial.initialized && !initial.linked && !initial.connected);
      this.stage = 'catalog';
      const catalog = await waEngineService.accounts();
      this.check(catalog.accounts.length === 1 && catalog.activeId === 'legacy');
      this.stage = 'add';
      const added = await waEngineService.changeAccount('add', '');
      this.check(added.snapshot.initialized && !added.snapshot.linked);
      this.check((await waEngineService.accounts()).accounts.length === 1);
      this.stage = 'switch';
      const selected = await waEngineService.changeAccount('switch', catalog.activeId);
      this.check(selected.snapshot.initialized && !selected.snapshot.linked);
      this.stage = 'logout';
      const loggedOut = await waEngineService.changeAccount('logout', '');
      this.check(loggedOut.localCleanup && !loggedOut.remoteConfirmed && !loggedOut.snapshot.linked);
      const after = await waEngineService.accounts();
      this.check(after.accounts.length === 1 && after.activeId !== catalog.activeId && !after.cleanupPending);
      this.stage = 'reopen';
      await waEngineService.shutdown();
      this.check((await waEngineService.initialize(root)).initialized);
      this.check((await waEngineService.accounts()).activeId === after.activeId);
      this.stage = 'shutdown';
      await waEngineService.shutdown();
      this.state = 'pass';
    } catch (error) {
      this.state = 'failed';
      try { await waEngineService.shutdown(); } catch (shutdownError) {}
    }
  }
  build() {
    Column({ space: $r('app.float.settings_group_gap') }) {
      Text($r('app.string.local_accounts_title')).fontSize($r('app.float.settings_hero_title_size'))
      Text($r('app.string.account_validation_state', this.state, this.passed, this.stage)).id('wharmony_account_validation_result')
        .fontSize($r('app.float.body_size')).fontColor($r('app.color.text_primary'))
    }.width('100%').height('100%').justifyContent(FlexAlign.Center).backgroundColor($r('app.color.page_background'))
  }
}
