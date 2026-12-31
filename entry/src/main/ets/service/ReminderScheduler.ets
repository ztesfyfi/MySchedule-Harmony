import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { notificationManager } from '@kit.NotificationKit';
import { reminderAgentManager } from '@kit.BackgroundTasksKit';
import { DayOverride, ScheduleConfig, ScheduleDate, Shift } from '../model/ScheduleModel';
import { ReminderSettings, ShiftReminderConfig } from '../model/ReminderModel';
import { ReminderStore } from './ReminderStore';

const STATE_STORE = 'shift_reminder_state';
const IDS_KEY = 'published_reminder_ids';
const SIGNATURE_KEY = 'published_plan_signature';
const HORIZON_DAYS = 30;
const MAX_ACTIVE_REMINDERS = 30;

interface ReminderPlan {
  key: string;
  triggerAt: Date;
  title: string;
  content: string;
}

export class ReminderScheduler {
  // Serialize all reminder mutations so foreground refill, settings edits and
  // schedule changes cannot cancel or overwrite one another's published IDs.
  private static syncQueue: Promise<void> = Promise.resolve();
  private static backupRestoreInProgress: boolean = false;

  static isBackupRestoreInProgress(): boolean {
    return ReminderScheduler.backupRestoreInProgress;
  }

  // Close the foreground-refill gate synchronously, then wait for any
  // scheduler mutation already queued before the restore began.
  static async beginBackupRestore(): Promise<void> {
    ReminderScheduler.backupRestoreInProgress = true;
    await ReminderScheduler.syncQueue;
  }

  static endBackupRestore(): void {
    ReminderScheduler.backupRestoreInProgress = false;
  }

  static async notificationEnabled(): Promise<boolean> {
    try {
      return await notificationManager.isNotificationEnabled();
    } catch (_) {
      return false;
    }
  }

  static async requestNotificationPermission(context: common.UIAbilityContext): Promise<void> {
    await notificationManager.requestEnableNotification(context);
  }

  static reschedule(
    context: common.UIAbilityContext,
    schedule: ScheduleConfig,
    allowDuringBackupRestore: boolean = false
  ): Promise<string> {
    // Only the restore transaction itself may schedule while it owns the
    // backup barrier. Other callers must not publish a mixed old/new snapshot.
    if (ReminderScheduler.backupRestoreInProgress && !allowDuringBackupRestore) {
      return Promise.resolve('备份恢复中，已暂缓系统提醒同步');
    }
    // Snapshot mutable UI state before waiting in the queue. A later edit must
    // not change the schedule that this invocation was asked to publish.
    const snapshot = new ScheduleConfig();
    snapshot.schemaVersion = schedule.schemaVersion;
    snapshot.anchorDate = schedule.anchorDate;
    snapshot.cycleDaysLimit = schedule.cycleDaysLimit;
    snapshot.cycleShiftIds = [...schedule.cycleShiftIds];
    snapshot.shifts = schedule.shifts.map((shift: Shift) =>
      new Shift(shift.id, shift.name, shift.startTime, shift.endTime, shift.color));
    snapshot.overrides = schedule.overrides.map((item: DayOverride) =>
      new DayOverride(item.dateKey, item.shiftId));

    const run = ReminderScheduler.syncQueue.then(() =>
      ReminderScheduler.performReschedule(context, snapshot));
    ReminderScheduler.syncQueue = run.then(() => undefined, () => undefined);
    return run;
  }

  private static async performReschedule(
    context: common.UIAbilityContext,
    schedule: ScheduleConfig
  ): Promise<string> {
    // Validate the published-reminder ledger before mutating reminder settings.
    // If it is damaged, fail closed without pruning otherwise recoverable settings.
    const trackedIds = await ReminderScheduler.readPublishedIds(context);
    const validIds = schedule.shifts.map((shift: Shift) => shift.id);
    await ReminderStore.retainShiftIds(context, validIds);
    const settings = await ReminderStore.load(context);
    const enabledConfigs = Object.keys(settings.byShift).some((id: string) => {
      const config = settings.byShift[id];
      return (config.startEnabled && config.startMinutesBefore.length > 0) ||
        (config.endEnabled && config.endMinutesBefore.length > 0);
    });
    if (!enabledConfigs) {
      const cancelFailures = await ReminderScheduler.cancelPublished(context);
      if (cancelFailures > 0) return '提醒已关闭，但仍有 ' + cancelFailures.toString() +
        ' 条旧提醒未能取消；请稍后刷新重试';
      await ReminderScheduler.clearSignature(context);
      return '提醒设置已保存，当前没有启用的提醒时间';
    }
    if (!(await ReminderScheduler.notificationEnabled())) {
      const cancelFailures = await ReminderScheduler.cancelPublished(context);
      if (cancelFailures > 0) return '通知权限未开启，且有 ' + cancelFailures.toString() +
        ' 条旧提醒未能取消；请稍后刷新重试';
      await ReminderScheduler.clearSignature(context);
      return '提醒设置已保存，但通知权限未开启';
    }

    const plans = ReminderScheduler.buildPlans(schedule, settings);
    if (plans.length === 0) {
      const cancelFailures = await ReminderScheduler.cancelPublished(context);
      if (cancelFailures > 0) return '当前无待触发提醒，但有 ' + cancelFailures.toString() +
        ' 条旧提醒未能取消；请稍后刷新重试';
      await ReminderScheduler.clearSignature(context);
      return '提醒设置已保存，未来 30 天没有待触发提醒';
    }
    const selected = plans.slice(0, MAX_ACTIVE_REMINDERS);
    const signature = selected.map((plan: ReminderPlan) =>
      plan.key + '@' + plan.triggerAt.getTime().toString()).join(';');
    const p = await preferences.getPreferences(context, { name: STATE_STORE });
    const oldSignature = await p.get(SIGNATURE_KEY, '');
    const oldIds = trackedIds;
    if (oldSignature === signature && oldIds.length === selected.length) {
      return '已有 ' + oldIds.length.toString() + ' 条后台提醒处于安排状态';
    }

    const cancelFailures = await ReminderScheduler.cancelPublished(context);
    if (cancelFailures > 0) {
      return '有 ' + cancelFailures.toString() +
        ' 条旧提醒未能取消，已暂停重新排程以避免重复提醒；请稍后刷新重试';
    }
    await p.put(SIGNATURE_KEY, signature);
    await p.put(IDS_KEY, '[]');
    await p.flush();
    let published = 0;
    const ids: number[] = [];

    try {
      await reminderAgentManager.addNotificationSlot({
        notificationType: notificationManager.SlotType.SOCIAL_COMMUNICATION
      });
    } catch (_) {
      // The slot may already exist. The agent reminder can still use its default slot.
    }

    for (let index = 0; index < selected.length; index++) {
      const plan = selected[index];
      const request: reminderAgentManager.ReminderRequestCalendar = {
        reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_CALENDAR,
        dateTime: {
          year: plan.triggerAt.getFullYear(),
          month: plan.triggerAt.getMonth() + 1,
          day: plan.triggerAt.getDate(),
          hour: plan.triggerAt.getHours(),
          minute: plan.triggerAt.getMinutes(),
          second: 0
        },
        title: plan.title,
        content: plan.content,
        expiredContent: '该排班提醒已过期',
        snoozeTimes: 0,
        ringDuration: 0,
        notificationId: index + 1,
        slotType: notificationManager.SlotType.SOCIAL_COMMUNICATION
      };
      try {
        const id = await reminderAgentManager.publishReminder(request);
        ids.push(id);
        published++;
        await p.put(IDS_KEY, JSON.stringify(ids));
        await p.flush();
      } catch (error) {
        const message = String(error);
        const rollbackFailedIds: number[] = [];
        for (const publishedId of ids) {
          try {
            await reminderAgentManager.cancelReminder(publishedId);
          } catch (_) {
            rollbackFailedIds.push(publishedId);
          }
        }
        // Keep only reminders that could not be cancelled. Never clear the ledger
        // when cancellation or persistence is uncertain.
        try {
          await p.put(IDS_KEY, JSON.stringify(rollbackFailedIds));
          await p.put(SIGNATURE_KEY, '');
          await p.flush();
        } catch (ledgerError) {
          return '提醒发布失败，已尝试撤销本轮已发布提醒；但提醒记录写入也失败。系统中可能仍有提醒未撤销，请稍后刷新并检查系统提醒。发布错误：' +
            message + '；记录错误：' + String(ledgerError);
        }
        if (rollbackFailedIds.length > 0) {
          return '提醒发布失败，已撤销部分提醒，但仍有 ' + rollbackFailedIds.length.toString() +
            ' 条未能撤销；已保留其 ID 供下次重试。发布错误：' + message;
        }
        return '提醒发布失败，已撤销本轮已发布的提醒，可稍后重试：' + message +
          '。请确认系统通知授权及后台代理提醒能力已开放。';
      }
    }
    const remaining = plans.length - published;
    if (remaining > 0) {
      return '已安排 ' + published.toString() + ' 条提醒；系统最多保留 30 条，另有 ' +
        remaining.toString() + ' 条将在下次打开应用或修改排班时补入';
    }
    return '已成功安排 ' + published.toString() + ' 条后台提醒';
  }

  private static async readPublishedIds(context: common.UIAbilityContext): Promise<number[]> {
    const p = await preferences.getPreferences(context, { name: STATE_STORE });
    const raw = await p.get(IDS_KEY, '[]');
    if (typeof raw !== 'string' || raw.length === 0) {
      throw new Error('后台提醒 ID 记录类型异常，已停止重排以保护旧提醒');
    }
    let parsed: Object;
    try {
      parsed = JSON.parse(raw) as Object;
    } catch (_) {
      throw new Error('后台提醒 ID 记录损坏，已停止重排以保护旧提醒');
    }
    if (!Array.isArray(parsed)) {
      throw new Error('后台提醒 ID 记录结构异常，已停止重排以保护旧提醒');
    }
    const ids: number[] = [];
    const seen = new Set<number>();
    (parsed as Object[]).forEach((value: Object) => {
      if (typeof value !== 'number' || !Number.isInteger(value) || value <= 0 ||
        seen.has(value as number)) {
        throw new Error('后台提醒 ID 列表包含非法或重复 ID，已停止重排以保护旧提醒');
      }
      ids.push(value as number);
      seen.add(value as number);
    });
    return ids;
  }

  private static async clearSignature(context: common.UIAbilityContext): Promise<void> {
    const p = await preferences.getPreferences(context, { name: STATE_STORE });
    await p.put(SIGNATURE_KEY, '');
    await p.flush();
  }

  private static async cancelPublished(context: common.UIAbilityContext): Promise<number> {
    const p = await preferences.getPreferences(context, { name: STATE_STORE });
    // Parse strictly before attempting cancellation. A damaged ledger must never
    // be interpreted as an empty list or overwritten, otherwise live reminders
    // become untracked and may be duplicated by the next refill.
    const ids = await ReminderScheduler.readPublishedIds(context);
    const failedIds: number[] = [];
    for (const id of ids) {
      try {
        await reminderAgentManager.cancelReminder(id);
      } catch (_) {
        // Keep failed IDs so a later refresh can retry instead of losing track.
        failedIds.push(id);
      }
    }
    await p.put(IDS_KEY, JSON.stringify(failedIds));
    await p.flush();
    return failedIds.length;
  }

  private static buildPlans(
    schedule: ScheduleConfig,
    settings: ReminderSettings
  ): ReminderPlan[] {
    const now = new Date();
    const plans: ReminderPlan[] = [];
    for (let offset = 0; offset <= HORIZON_DAYS; offset++) {
      const date = new Date(now.getFullYear(), now.getMonth(), now.getDate() + offset);
      const shift = ScheduleDate.shiftFor(date, schedule);
      if (shift.id === 'none') continue;
      const config = settings.forShift(shift.id);
      const start = ReminderScheduler.parseTime(shift.startTime);
      const end = ReminderScheduler.parseTime(shift.endTime);
      if (start === null || end === null || start.hour === end.hour && start.minute === end.minute) continue;
      if (config.startEnabled) {
        config.startMinutesBefore.forEach((minutes: number) => {
          const eventAt = new Date(date.getFullYear(), date.getMonth(), date.getDate(),
            start.hour, start.minute, 0, 0);
          const triggerAt = new Date(eventAt.getTime() - minutes * 60000);
          if (triggerAt.getTime() > now.getTime()) {
            plans.push({
              key: ScheduleDate.key(date) + '|' + shift.id + '|start|' + minutes.toString(),
              triggerAt,
              title: shift.name + ' · 上班提醒',
              content: minutes === 0 ? '现在到达上班时间' : '距离上班还有 ' + minutes.toString() + ' 分钟'
            });
          }
        });
      }
      if (config.endEnabled) {
        config.endMinutesBefore.forEach((minutes: number) => {
          const startMinutes = start.hour * 60 + start.minute;
          const endMinutes = end.hour * 60 + end.minute;
          const eventAt = endMinutes <= startMinutes
            ? new Date(date.getFullYear(), date.getMonth(), date.getDate() + 1,
              end.hour, end.minute, 0, 0)
            : new Date(date.getFullYear(), date.getMonth(), date.getDate(),
              end.hour, end.minute, 0, 0);
          const triggerAt = new Date(eventAt.getTime() - minutes * 60000);
          if (triggerAt.getTime() > now.getTime()) {
            plans.push({
              key: ScheduleDate.key(date) + '|' + shift.id + '|end|' + minutes.toString(),
              triggerAt,
              title: shift.name + ' · 下班提醒',
              content: minutes === 0 ? '现在到达下班时间' : '距离下班还有 ' + minutes.toString() + ' 分钟'
            });
          }
        });
      }
    }
    plans.sort((a: ReminderPlan, b: ReminderPlan) =>
      a.triggerAt.getTime() - b.triggerAt.getTime());
    return plans;
  }

  private static parseTime(value: string): { hour: number; minute: number } | null {
    const match = /^(0[0-9]|1[0-9]|2[0-3]):([0-5][0-9])$/.exec(value);
    if (match === null) return null;
    return { hour: Number(match[1]), minute: Number(match[2]) };
  }
}
