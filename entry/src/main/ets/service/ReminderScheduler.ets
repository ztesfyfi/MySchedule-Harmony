import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { notificationManager } from '@kit.NotificationKit';
import { reminderAgentManager } from '@kit.BackgroundTasksKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { ScheduleConfig, ScheduleDate, Shift } from '../model/ScheduleModel';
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

  static async reschedule(
    context: common.UIAbilityContext,
    schedule: ScheduleConfig
  ): Promise<string> {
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
    const p = await preferences.getPreferences(context, { name: STATE_STORE });
    const oldSignature = await p.get(SIGNATURE_KEY, '');
    const oldIds = await ReminderScheduler.readPublishedIds(context);
    const activeBefore = await ReminderScheduler.readValidReminderCount();
    const expectedSignature = plans.slice(0, MAX_ACTIVE_REMINDERS).map((plan: ReminderPlan) =>
      plan.key + '@' + plan.triggerAt.getTime().toString()).join(';');
    if (oldSignature === expectedSignature && oldIds.length === Math.min(plans.length,
      MAX_ACTIVE_REMINDERS) && activeBefore === oldIds.length) {
      return '已有 ' + oldIds.length.toString() + ' 条后台提醒处于安排状态';
    }

    const cancelFailures = await ReminderScheduler.cancelPublished(context);
    if (cancelFailures > 0) {
      return '有 ' + cancelFailures.toString() +
        ' 条旧提醒未能取消，已暂停重新排程以避免重复提醒；请稍后刷新重试';
    }

    // Count reminders still owned by this application (for example, reminders
    // left behind after a process interruption before their IDs were persisted).
    // Keep the conservative API 25-and-earlier limit until the minimum SDK is known.
    const remainingCapacity = Math.max(0,
      MAX_ACTIVE_REMINDERS - await ReminderScheduler.readValidReminderCount());
    const selected = plans.slice(0, remainingCapacity);
    const signature = selected.map((plan: ReminderPlan) =>
      plan.key + '@' + plan.triggerAt.getTime().toString()).join(';');
    await p.put(SIGNATURE_KEY, signature);
    await p.put(IDS_KEY, '[]');
    await p.flush();
    let published = 0;
    const ids: number[] = [];
    if (selected.length === 0) {
      return '系统已有其他有效提醒占用当前容量；本次未新增排班提醒，请清理旧提醒后刷新';
    }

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
        return '已安排 ' + published.toString() + ' 条提醒，其余发布失败：' + message +
          '。请确认系统通知授权及后台代理提醒能力已开放。';
      }
    }
    const remaining = plans.length - published;
    if (remaining > 0) {
      return '已安排 ' + published.toString() + ' 条提醒；当前兼容策略每轮最多安排 30 条，另有 '+
        remaining.toString() + ' 条将在下次打开应用或修改排班时补入';
    }
    return '已成功安排 ' + published.toString() + ' 条后台提醒';
  }

  private static async readValidReminderCount(): Promise<number> {
    const reminders = await reminderAgentManager.getValidReminders();
    return Array.isArray(reminders) ? reminders.length : 0;
  }

  private static async readPublishedIds(context: common.UIAbilityContext): Promise<number[]> {
    const p = await preferences.getPreferences(context, { name: STATE_STORE });
    const raw = await p.get(IDS_KEY, '[]');
    if (typeof raw !== 'string') {
      throw new Error('后台提醒 ID 记录类型异常；已暂停重排以避免重复提醒');
    }
    let parsed: Object;
    try {
      parsed = JSON.parse(raw) as Object;
    } catch (_) {
      throw new Error('后台提醒 ID 记录损坏；已暂停重排以避免重复提醒');
    }
    if (!Array.isArray(parsed) || parsed.some((id: Object) =>
      typeof id !== 'number' || !Number.isInteger(id) || id <= 0) ||
      new Set(parsed as number[]).size !== parsed.length) {
      throw new Error('后台提醒 ID 列表无效；已暂停重排以避免重复提醒');
    }
    return parsed as number[];
  }

  private static async clearSignature(context: common.UIAbilityContext): Promise<void> {
    const p = await preferences.getPreferences(context, { name: STATE_STORE });
    await p.put(SIGNATURE_KEY, '');
    await p.flush();
  }

  static async cancelPublished(context: common.UIAbilityContext): Promise<number> {
    const p = await preferences.getPreferences(context, { name: STATE_STORE });
    // Never erase a damaged ID ledger: doing so could orphan system reminders
    // and allow a later refill to publish duplicates.
    const ids = await ReminderScheduler.readPublishedIds(context);
    const failedIds: number[] = [];
    for (const id of ids) {
      try {
        await reminderAgentManager.cancelReminder(id);
      } catch (error) {
        const businessError = error as BusinessError;
        if (businessError.code === 1700003) {
          // The reminder has already expired or was removed by the system.
          // It no longer consumes capacity and must not block the refill cycle.
          continue;
        }
        // Keep genuinely failed IDs so a later refresh can retry instead of
        // publishing duplicates over reminders that may still be active.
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
