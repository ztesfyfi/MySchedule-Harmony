import { UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { ScheduleStore } from '../service/ScheduleStore';
import { ReminderScheduler } from '../service/ReminderScheduler';

export default class EntryAbility extends UIAbility {
  private hasEnteredForeground: boolean = false;

  onForeground(): void {
    if (this.hasEnteredForeground) {
      this.refreshReminderWindow();
    }
    this.hasEnteredForeground = true;
  }

  private async refreshReminderWindow(): Promise<void> {
    try {
      const schedule = await ScheduleStore.load(this.context);
      await ReminderScheduler.reschedule(this.context, schedule);
    } catch (_) {
      // A foreground refresh is best-effort; persisted schedule and reminders remain intact.
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index');
  }
}