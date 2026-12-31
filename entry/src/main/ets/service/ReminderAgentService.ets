import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { preferences } from '@kit.ArkData';
import { reminderAgentManager } from '@kit.BackgroundTasksKit';
import { notificationManager } from '@kit.NotificationKit';
import { ScheduleConfig } from '../model/ScheduleModel';
import { PlannedShiftReminder, ReminderPlanner } from './ReminderPlanner';

const STATE_STORE = 'reminder_agent_state';
const ENABLED_KEY = 'enabled';
const IDS_KEY = 'published_ids';

export class ReminderSyncResult {
  success: boolean = false;
  message: string = '';
  published: number = 0;
  retained: number = 0;
  cancelled: number = 0;
}

export class ReminderAgentService {
  /**
   * Must be called from an explicit user action after the page has loaded.
   * Notification authorization is user-controlled; agent-reminder entitlement
   * is separately controlled by Huawei and cannot be granted by this prompt.
   */
  static async requestEnableAndSync(context: common.UIAbilityContext,
    config: ScheduleConfig): Promise<ReminderSyncResult> {
    const result = new ReminderSyncResult();
    try {
      await notificationManager.requestEnableNotification(context);
    } catch (error) {
      result.message = '通知授权未完成，请在系统设置中允许本应用发送通知。';
      return result;
    }
    const sync = await ReminderAgentService.sync(context, config);
    if (sync.success || sync.published > 0 || sync.retained > 0) {
      const state = await preferences.getPreferences(context, { name: STATE_STORE });
      await state.put(ENABLED_KEY, true);
      await state.flush();
    }
    return sync;
  }

  static async syncIfEnabled(context: common.UIAbilityContext,
    config: ScheduleConfig): Promise<ReminderSyncResult> {
    const state = await preferences.getPreferences(context, { name: STATE_STORE });
    const enabled = await state.get(ENABLED_KEY, false);
    if (enabled !== true) {
      const result = new ReminderSyncResult();
      result.success = true;
      result.message = '尚未启用系统后台提醒。';
      return result;
    }
    return ReminderAgentService.sync(context, config);
  }

  private static async sync(context: common.UIAbilityContext,
    config: ScheduleConfig): Promise<ReminderSyncResult> {
    const result = new ReminderSyncResult();
    const state = await preferences.getPreferences(context, { name: STATE_STORE });
    const raw = await state.get(IDS_KEY, '{}');
    let ids: Record<string, number> = {};
    try {
      if (typeof raw !== 'string' || raw.length === 0) {
        throw new Error('invalid reminder ID index storage type or empty payload');
      }
      const parsed = JSON.parse(raw) as Record<string, number>;
      if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
        throw new Error('invalid reminder ID index shape');
      }
      const usedIds = new Set<number>();
      const keys = Object.keys(parsed);
      for (const key of keys) {
        const value = parsed[key];
        if (key.length === 0 || typeof value !== 'number' ||
          !Number.isInteger(value) || value <= 0 || usedIds.has(value)) {
          throw new Error('invalid or duplicated reminder ID');
        }
        usedIds.add(value);
        ids[key] = value;
      }
    } catch (_) {
      // Fail closed: losing this index could orphan live system reminders.
      // Keep the original Preferences value untouched for manual recovery.
      result.success = false;
      result.message = '本地系统提醒索引损坏，已暂停同步以避免重复发布或遗留提醒。请先备份应用数据后再处理。';
      return result;
    }

    const planned = ReminderPlanner.upcoming(config, new Date(), ReminderPlanner.MAX_AGENT_REMINDERS);
    const desired = new Map<string, PlannedShiftReminder>();
    planned.forEach((item: PlannedShiftReminder) => desired.set(item.key, item));

    // Reconcile the persisted ledger with the system before trusting IDs.
    let validReminderCount = 0;
    try {
      const validReminders = await reminderAgentManager.getValidReminders();
      if (!Array.isArray(validReminders)) throw new Error('invalid system reminder list');
      validReminderCount = validReminders.length;
    } catch (_) {
      result.success = false;
      result.message = '无法读取系统有效提醒数量，已暂停同步以避免超过系统容量或产生重复提醒。';
      return result;
    }
    if (validReminderCount < Object.keys(ids).length) {
      for (const key of Object.keys(ids)) {
        try {
          await reminderAgentManager.cancelReminder(ids[key]);
        } catch (error) {
          const code = (error as BusinessError).code;
          if (code !== 1700003) {
            result.success = false;
            result.message = '系统提醒索引与实际数量不一致，旧提醒撤销失败；已保留索引并暂停重排。';
            return result;
          }
        }
      }
      ids = {};
      await state.put(IDS_KEY, JSON.stringify(ids));
      await state.flush();
      try {
        const validReminders = await reminderAgentManager.getValidReminders();
        if (!Array.isArray(validReminders)) throw new Error('invalid system reminder list');
        validReminderCount = validReminders.length;
      } catch (_) {
        result.success = false;
        result.message = '旧提醒已清理，但无法重新读取系统提醒数量；已暂停发布，请稍后重试。';
        return result;
      }
    }

    // Remove stale schedules first so the system quota is available for new
    // items. Existing desired reminders remain active if a later publish fails.
    const oldKeys = Object.keys(ids);
    for (const key of oldKeys) {
      if (desired.has(key)) continue;
      const reminderId = ids[key];
      try {
        await reminderAgentManager.cancelReminder(reminderId);
        delete ids[key];
        result.cancelled++;
        await state.put(IDS_KEY, JSON.stringify(ids));
        await state.flush();
      } catch (error) {
        const code = (error as BusinessError).code;
        if (code === 1700003) {
          // The system confirms this ID no longer exists; it is safe to forget.
          delete ids[key];
          result.cancelled++;
          await state.put(IDS_KEY, JSON.stringify(ids));
          await state.flush();
        } else {
          // Keep the ID so a later sync can retry cancellation instead of
          // silently orphaning a reminder that may still be active.
          result.success = false;
          result.message = '旧提醒撤销失败（' + (typeof code === 'number' ? code.toString() : '未知错误') +
            '），已保留系统 ID，稍后可重试同步。';
          return result;
        }
      }
    }

    // Stale cancellations may have freed quota; recount immediately before
    // publishing so the cap reflects the system's current state.
    try {
      const validReminders = await reminderAgentManager.getValidReminders();
      if (!Array.isArray(validReminders)) throw new Error('invalid system reminder list');
      validReminderCount = validReminders.length;
    } catch (_) {
      result.success = false;
      result.message = '旧提醒清理后无法读取系统有效提醒数量，已暂停发布，请稍后重试。';
      return result;
    }

    let availableSlots = Math.max(0, 30 - validReminderCount);
    for (const item of planned) {
      if (Number.isInteger(ids[item.key]) && ids[item.key] > 0) {
        result.retained++;
        continue;
      }
      if (availableSlots <= 0) continue;
      const nextRaw = await state.get('next_notification_id', 1);
      let notificationId = typeof nextRaw === 'number' && Number.isInteger(nextRaw) &&
        nextRaw > 0 && nextRaw <= 2147483647 ? nextRaw : 1;
      const nextNotificationId = notificationId >= 2147483647 ? 1 : notificationId + 1;
      await state.put('next_notification_id', nextNotificationId);
      await state.flush();
      const request: reminderAgentManager.ReminderRequestCalendar = {
        reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_CALENDAR,
        dateTime: {
          year: item.triggerAt.getFullYear(),
          month: item.triggerAt.getMonth() + 1,
          day: item.triggerAt.getDate(),
          hour: item.triggerAt.getHours(),
          minute: item.triggerAt.getMinutes(),
          second: 0
        },
        title: item.title,
        content: item.content,
        notificationId: notificationId,
        actionButton: [{
          title: '关闭',
          type: reminderAgentManager.ActionButtonType.ACTION_BUTTON_TYPE_CLOSE
        }],
        ringDuration: 1,
        wantAgent: {
          pkgName: 'com.ztesfyfi.myschedule',
          abilityName: 'EntryAbility'
        }
      };
      try {
        const reminderId = await reminderAgentManager.publishReminder(request);
        ids[item.key] = reminderId;
        result.published++;
        availableSlots--;
        await state.put(IDS_KEY, JSON.stringify(ids));
        await state.flush();
      } catch (error) {
        const code = (error as BusinessError).code;
        result.success = false;
        if (code === 1700002) {
          result.message = '系统拒绝发布后台提醒（1700002）：可能尚未获得华为代理提醒开放能力，或已达到系统数量上限。';
        } else if (code === 1700001) {
          result.message = '系统通知未开启（1700001），请在系统设置中允许通知。';
        } else if (code === 201) {
          result.message = '缺少代理提醒授权（201）。声明权限不等于获得华为开放能力，需先完成能力申请和签名配置。';
        } else {
          result.message = '系统后台提醒发布失败：' + (typeof code === 'number' ? code.toString() : '未知错误');
        }
        return result;
      }
    }

    result.success = true;
    const scheduledCount = result.published + result.retained;
    result.message = planned.length === 0
      ? '通知授权已请求；当前没有待发布的未来提醒，因此尚未验证华为代理提醒开放能力。'
      : scheduledCount < planned.length
        ? '已同步 ' + scheduledCount.toString() + ' 条系统提醒；系统容量暂不足，剩余 ' +
          (planned.length - scheduledCount).toString() + ' 条将在下次打开应用或排班变更时补充。'
        : '已同步最近 ' + scheduledCount.toString() + ' 条系统提醒；应用再次打开或排班变更时会补充队列。';
    return result;
  }
}
