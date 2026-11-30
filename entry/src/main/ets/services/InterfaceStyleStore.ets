import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

export const INTERFACE_HABIT_KEY: string = 'wharmony.interface_habit';
export const ONBOARDING_DONE_KEY: string = 'wharmony.onboarding_done';
export const ONBOARDING_STEP_KEY: string = 'wharmony.onboarding_step';
export const INTERFACE_STYLE_RECOVERY_KEY: string = 'wharmony.presentation_recovery_required';

export interface PresentationPreferences {
  version: number;
  habit: string;
  onboardingStep: string;
  onboarded: boolean;
}

const STORE_NAME: string = 'wharmony_presentation';
const RECORD_KEY: string = 'presentation';

function defaults(): PresentationPreferences {
  return { version: 1, habit: 'android', onboardingStep: 'welcome', onboarded: false };
}

function copy(value: PresentationPreferences): PresentationPreferences {
  return { version: 1, habit: value.habit, onboardingStep: value.onboardingStep, onboarded: value.onboarded };
}

function validHabit(habit: string): boolean { return habit === 'android' || habit === 'ios'; }

function validStep(step: string): boolean {
  return step === 'welcome' || step === 'notifications' || step === 'account' || step === 'profile' || step === 'style';
}

function valid(value: PresentationPreferences): boolean {
  return value !== null && typeof value === 'object' && value.version === 1 && validHabit(value.habit) &&
    validStep(value.onboardingStep) && typeof value.onboarded === 'boolean' && (!value.onboarded || value.onboardingStep === 'style');
}

function allowedTransition(from: string, to: string): boolean {
  if (from === to) { return true; }
  if (from === 'welcome') { return to === 'notifications'; }
  if (from === 'notifications') { return to === 'welcome' || to === 'account'; }
  if (from === 'account') { return to === 'notifications' || to === 'profile' || to === 'style'; }
  if (from === 'profile') { return to === 'account' || to === 'style'; }
  if (from === 'style') { return to === 'account' || to === 'profile'; }
  return false;
}

// Index can use the same rule for its native onBackPress handler. The account
// engine, not this presentation record, remains authoritative for linked state.
export function onboardingPreviousStep(step: string, linked: boolean): string {
  if (step === 'notifications') { return 'welcome'; }
  if (step === 'account') { return 'notifications'; }
  if (step === 'profile') { return 'account'; }
  if (step === 'style') { return linked ? 'profile' : 'account'; }
  return 'welcome';
}

export class InterfaceStyleStore {
  private initialized: boolean = false;
  private store: preferences.Preferences | null = null;
  private current: PresentationPreferences = defaults();
  // Empty means the key was absent; rollback restores absence, not a new record.
  private storedRecord: string = '';
  private recoveryRequired: boolean = false;

  initialize(context: common.Context): void {
    if (this.initialized) { return; }
    this.initialized = true;
    this.current = defaults();
    try {
      this.store = preferences.getPreferencesSync(context, { name: STORE_NAME });
      const raw = this.store.getSync(RECORD_KEY, '');
      if (typeof raw !== 'string') { throw new Error('INVALID_PRESENTATION_RECORD'); }
      this.storedRecord = raw;
      if (raw.length > 0) {
        const parsed = JSON.parse(raw) as PresentationPreferences;
        if (!valid(parsed)) { throw new Error('INVALID_PRESENTATION_RECORD'); }
        this.current = copy(parsed);
      }
    } catch (error) {
      // Never overwrite an unreadable/unsupported record during startup. A fresh
      // install has no record and still reaches the normal first-run path.
      this.recoveryRequired = true;
    }
    this.publish();
  }

  snapshot(): PresentationPreferences { return copy(this.current); }

  advance(step: string): void {
    this.requireReady();
    if (!validStep(step)) { throw new Error('INVALID_ONBOARDING_STEP'); }
    if (this.current.onboarded) { throw new Error('ONBOARDING_ALREADY_COMPLETE'); }
    if (!allowedTransition(this.current.onboardingStep, step)) { throw new Error('INVALID_ONBOARDING_TRANSITION'); }
    if (step === this.current.onboardingStep) { return; }
    const next: PresentationPreferences = this.snapshot();
    next.onboardingStep = step;
    this.commit(next);
  }

  complete(habit: string): void {
    this.requireReady();
    if (!validHabit(habit)) { throw new Error('INVALID_INTERFACE_HABIT'); }
    if (this.current.onboarded) { throw new Error('ONBOARDING_ALREADY_COMPLETE'); }
    if (this.current.onboardingStep !== 'style') { throw new Error('ONBOARDING_STYLE_REQUIRED'); }
    const next: PresentationPreferences = this.snapshot();
    next.habit = habit;
    next.onboarded = true;
    // Habit and completion are one preference record and one durable flush.
    this.commit(next);
  }

  selectHabit(habit: string): void {
    this.requireReady();
    if (!validHabit(habit)) { throw new Error('INVALID_INTERFACE_HABIT'); }
    if (habit === this.current.habit) { return; }
    const next: PresentationPreferences = this.snapshot();
    next.habit = habit;
    this.commit(next);
  }

  private requireReady(): void {
    if (!this.initialized || this.store === null) { throw new Error('INTERFACE_STYLE_NOT_READY'); }
    if (this.recoveryRequired) { throw new Error('INTERFACE_STYLE_RECOVERY_REQUIRED'); }
  }

  private commit(next: PresentationPreferences): void {
    this.requireReady();
    if (!valid(next) || this.store === null) { throw new Error('INVALID_PRESENTATION_RECORD'); }
    const store: preferences.Preferences = this.store;
    const serialized: string = JSON.stringify(copy(next));
    try {
      store.putSync(RECORD_KEY, serialized);
      store.flushSync();
    } catch (error) {
      try {
        if (this.storedRecord.length === 0) { store.deleteSync(RECORD_KEY); }
        else { store.putSync(RECORD_KEY, this.storedRecord); }
        store.flushSync();
      } catch (rollback) {
        this.recoveryRequired = true;
        AppStorage.setOrCreate(INTERFACE_STYLE_RECOVERY_KEY, true);
        throw new Error('INTERFACE_STYLE_RECOVERY_REQUIRED');
      }
      throw new Error('INTERFACE_STYLE_SAVE_FAILED');
    }
    this.current = copy(next);
    this.storedRecord = serialized;
    this.publish();
  }

  private publish(): void {
    AppStorage.setOrCreate(INTERFACE_STYLE_RECOVERY_KEY, this.recoveryRequired);
    AppStorage.setOrCreate(INTERFACE_HABIT_KEY, this.current.habit);
    AppStorage.setOrCreate(ONBOARDING_STEP_KEY, this.current.onboardingStep);
    // Publish completion last, after the selected habit and step are visible.
    AppStorage.setOrCreate(ONBOARDING_DONE_KEY, this.current.onboarded);
  }
}

export const interfaceStyleStore: InterfaceStyleStore = new InterfaceStyleStore();
