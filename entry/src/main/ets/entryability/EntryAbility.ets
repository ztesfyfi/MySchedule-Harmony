import { UIAbility, common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { ScheduleStore } from '../service/ScheduleStore';
import { ReminderScheduler } from '../service/ReminderScheduler';

export default class EntryAbility extends UIAbility {
  private hasEnteredForeground: boolean = false;

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index');
  }

  onForeground(): void {
    // The first foreground is handled by the page's initialization sequence.
    // Refill only on later returns, so opening the app does not race two schedulers.
    if (!this.hasEnteredForeground) {
      this.hasEnteredForeground = true;
      return;
    }
    this.refillReminders();
  }

  private async refillReminders(): Promise<void> {
    // Backup restore owns the schedule/reminder snapshot while active.
    if (ReminderScheduler.isBackupRestoreInProgress()) return;
    try {
      const schedule = await ScheduleStore.load(this.context);
      // Recheck after the asynchronous read: restore may have started while
      // the schedule was loading. Its own final reschedule handles the refill.
      if (ReminderScheduler.isBackupRestoreInProgress()) return;
      await ReminderScheduler.reschedule(this.context, schedule);
    } catch (_) {
      // Keep the stored schedule and reminder ledger intact. The next foreground
      // or an explicit reminder/schedule change can retry the refill.
    }
  }
}
