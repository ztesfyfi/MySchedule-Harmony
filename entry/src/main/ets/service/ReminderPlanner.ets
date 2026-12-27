import { ScheduleConfig, ScheduleDate, Shift, ShiftReminderConfig } from '../model/ScheduleModel';

export class PlannedShiftReminder {
  key: string = '';
  title: string = '';
  content: string = '';
  triggerAt: Date = new Date();
  shiftDate: string = '';
  shiftId: string = '';
  kind: string = '';
  minutesBefore: number = 0;
}

export class ReminderPlanner {
  static readonly MAX_AGENT_REMINDERS: number = 30;

  private static parseTime(value: string): number {
    if (!/^([01]?[0-9]|2[0-3]):[0-5][0-9]$/.test(value)) return -1;
    const parts = value.split(':');
    return Number(parts[0]) * 60 + Number(parts[1]);
  }

  private static atMinutes(date: Date, minutes: number): Date {
    return new Date(date.getFullYear(), date.getMonth(), date.getDate(), 0, minutes, 0, 0);
  }

  private static reminderConfig(config: ScheduleConfig, shiftId: string): ShiftReminderConfig {
    return config.reminders[shiftId] ?? new ShiftReminderConfig();
  }

  /**
   * Builds the next finite set of one-shot reminders from the real schedule.
   * The 30-item cap is the documented limit for ordinary apps on API 25 and
   * below. The caller must reconcile this list with system reminder IDs.
   */
  static upcoming(config: ScheduleConfig, now: Date, maxCount: number = ReminderPlanner.MAX_AGENT_REMINDERS): PlannedShiftReminder[] {
    const result: PlannedShiftReminder[] = [];
    if (!ScheduleDate.isValidKey(config.anchorDate) ||
      !Number.isFinite(config.cycleDaysLimit) || config.cycleDaysLimit < 1 ||
      config.cycleShiftIds.length === 0) return result;

    const anchor = new Date(config.anchorDate + 'T00:00:00');
    const limit = Math.min(ScheduleDate.MAX_CYCLE_DAYS, Math.floor(config.cycleDaysLimit));
    const seen = new Set<string>();

    const add = (shift: Shift, shiftDate: Date, kind: string, lead: number, target: Date): void => {
      const triggerAt = new Date(target.getTime() - lead * 60000);
      if (triggerAt.getTime() <= now.getTime()) return;
      const dateKey = ScheduleDate.key(shiftDate);
      const key = dateKey + '|' + shift.id + '|' + kind + '|' + lead.toString() + '|' + triggerAt.getTime().toString() + '|' + shift.name;
      if (seen.has(key)) return;
      seen.add(key);
      const item = new PlannedShiftReminder();
      item.key = key;
      item.title = shift.name + (kind === 'start' ? ' · 上班提醒' : ' · 下班提醒');
      item.content = lead === 0 ? '班次时间已到' : (kind === 'start' ? '距离上班还有 ' : '距离下班还有 ') + lead.toString() + ' 分钟';
      item.triggerAt = triggerAt;
      item.shiftDate = dateKey;
      item.shiftId = shift.id;
      item.kind = kind;
      item.minutesBefore = lead;
      result.push(item);
    };

    for (let offset = 0; offset < limit; offset++) {
      const day = new Date(anchor.getFullYear(), anchor.getMonth(), anchor.getDate() + offset);
      const shift = ScheduleDate.shiftFor(day, config);
      if (shift.id === 'none') continue;
      const startMinute = ReminderPlanner.parseTime(shift.startTime);
      const endMinute = ReminderPlanner.parseTime(shift.endTime);
      if (startMinute < 0 || endMinute < 0 || startMinute === endMinute) continue;

      const reminder = ReminderPlanner.reminderConfig(config, shift.id);
      const startTarget = ReminderPlanner.atMinutes(day, startMinute);
      const endDay = endMinute <= startMinute
        ? new Date(day.getFullYear(), day.getMonth(), day.getDate() + 1)
        : day;
      const endTarget = ReminderPlanner.atMinutes(endDay, endMinute);

      if (reminder.startEnabled) {
        const values = Array.from(new Set<number>(reminder.startMinutesBefore))
          .filter((v: number) => Number.isInteger(v) && v >= 0 && v <= 1440);
        values.forEach((lead: number) => add(shift, day, 'start', lead, startTarget));
      }
      if (reminder.endEnabled) {
        const values = Array.from(new Set<number>(reminder.endMinutesBefore))
          .filter((v: number) => Number.isInteger(v) && v >= 0 && v <= 1440);
        values.forEach((lead: number) => add(shift, day, 'end', lead, endTarget));
      }
    }

    result.sort((a: PlannedShiftReminder, b: PlannedShiftReminder) =>
      a.triggerAt.getTime() - b.triggerAt.getTime());
    const safeCount = Math.max(0, Math.min(ReminderPlanner.MAX_AGENT_REMINDERS,
      Number.isFinite(maxCount) ? Math.floor(maxCount) : ReminderPlanner.MAX_AGENT_REMINDERS));
    return result.slice(0, safeCount);
  }
}
