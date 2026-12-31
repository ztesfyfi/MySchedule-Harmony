import { DayOverride, ScheduleConfig, ScheduleDate, Shift } from '../model/ScheduleModel';
import { ReminderSettings, ShiftReminderConfig } from '../model/ReminderModel';

export class ScheduleBackupData {
  schedule: ScheduleConfig = new ScheduleConfig();
  reminders: ReminderSettings = new ReminderSettings();
}

export class ScheduleBackupService {
  static encode(schedule: ScheduleConfig, reminders: ReminderSettings): string {
    const shifts = schedule.shifts.map((shift: Shift) => {
      const colorValue = Number.parseInt(shift.color.replace('#', ''), 16);
      const argb = shift.color.length === 9 ? colorValue : (0xFF000000 + colorValue);
      return { id: shift.id, name: shift.name, start: shift.startTime, end: shift.endTime, color: argb };
    });
    const overrides: Record<string, string> = {};
    const seenOverrideDates = new Set<string>();
    schedule.overrides.forEach((item: DayOverride) => {
      if (seenOverrideDates.has(item.dateKey)) {
        throw new Error('排班包含重复的单日调整日期，未生成备份');
      }
      seenOverrideDates.add(item.dateKey);
      overrides[item.dateKey] = item.shiftId;
    });
    const safeReminders: Record<string, ShiftReminderConfig> = {};
    Object.keys(reminders.byShift).forEach((id: string) => {
      safeReminders[id] = reminders.byShift[id].normalized();
    });
    return JSON.stringify({
      format: 'myschedule',
      version: 2,
      data: {
        shifts: shifts,
        cycle: schedule.cycleShiftIds,
        anchor: schedule.anchorDate,
        durationDays: schedule.cycleDaysLimit,
        overrides: overrides,
        reminders: safeReminders
      }
    }, null, 2);
  }

  static decode(raw: string): ScheduleBackupData {
    const envelope = JSON.parse(raw) as Record<string, Object>;
    if (envelope === null || typeof envelope !== 'object' || Array.isArray(envelope) ||
      envelope['format'] !== 'myschedule' ||
      (envelope['version'] !== 1 && envelope['version'] !== 2)) {
      throw new Error('备份格式无效或版本不受支持');
    }
    const data = envelope['data'] as Record<string, Object>;
    if (data === null || typeof data !== 'object' || Array.isArray(data) ||
      !Array.isArray(data['shifts']) || !Array.isArray(data['cycle']) ||
      typeof data['anchor'] !== 'string' || !Number.isInteger(data['durationDays'])) {
      throw new Error('备份排班数据结构异常');
    }
    const schedule = new ScheduleConfig();
    schedule.anchorDate = data['anchor'] as string;
    schedule.cycleDaysLimit = data['durationDays'] as number;
    const shifts: Shift[] = [];
    const ids = new Set<string>();
    const names = new Set<string>();
    (data['shifts'] as Object[]).forEach((entry: Object) => {
      if (entry === null || typeof entry !== 'object' || Array.isArray(entry)) {
        throw new Error('备份班次结构异常');
      }
      const item = entry as Record<string, Object>;
      if (typeof item['id'] !== 'string' || item['id'].length === 0 || ids.has(item['id'] as string) ||
        typeof item['name'] !== 'string' || (item['name'] as string).trim().length === 0 ||
        (item['name'] as string).length > 20 || (item['name'] as string).includes(',') ||
        (item['name'] as string).includes('\n') || names.has(item['name'] as string) ||
        typeof item['start'] !== 'string' || typeof item['end'] !== 'string' ||
        typeof item['color'] !== 'number' || !Number.isInteger(item['color'])) {
        throw new Error('备份班次字段无效');
      }
      const color = ((item['color'] as number) >>> 0).toString(16).padStart(8, '0').slice(-6);
      shifts.push(new Shift(item['id'] as string, item['name'] as string,
        item['start'] as string, item['end'] as string, '#' + color));
      ids.add(item['id'] as string);
      names.add(item['name'] as string);
    });
    schedule.shifts = shifts;
    schedule.cycleShiftIds = data['cycle'] as string[];
    if (data['overrides'] !== undefined && data['overrides'] !== null &&
      (typeof data['overrides'] !== 'object' || Array.isArray(data['overrides']))) {
      throw new Error('备份单日调整结构异常');
    }
    const overrides: DayOverride[] = [];
    if (data['overrides'] !== undefined && data['overrides'] !== null) {
      const rawOverrides = data['overrides'] as Record<string, Object>;
      Object.keys(rawOverrides).forEach((dateKey: string) => {
        if (typeof rawOverrides[dateKey] !== 'string') throw new Error('备份单日调整班次 ID 无效');
        overrides.push(new DayOverride(dateKey, rawOverrides[dateKey] as string));
      });
    }
    schedule.overrides = overrides;
    if (!ScheduleDate.isValidKey(schedule.anchorDate) || !Number.isInteger(schedule.cycleDaysLimit) ||
      schedule.cycleDaysLimit < 1 || schedule.cycleDaysLimit > ScheduleDate.MAX_CYCLE_DAYS ||
      schedule.shifts.length === 0 || schedule.cycleShiftIds.length === 0 ||
      schedule.cycleShiftIds.length > ScheduleDate.MAX_CYCLE_DAYS ||
      !schedule.cycleShiftIds.every((id: string) => typeof id === 'string' && ids.has(id))) {
      throw new Error('备份循环或日期范围无效');
    }
    const timePattern = /^(?:[01]\d|2[0-3]):[0-5]\d$/;
    schedule.shifts.forEach((shift: Shift) => {
      const noTime = shift.startTime.length === 0 && shift.endTime.length === 0;
      if (!noTime && (!timePattern.test(shift.startTime) || !timePattern.test(shift.endTime) ||
        shift.startTime === shift.endTime)) throw new Error('备份班次时间无效');
    });
    schedule.overrides.forEach((item: DayOverride) => {
      if (!ScheduleDate.isValidKey(item.dateKey) ||
        (item.shiftId !== ScheduleDate.UNASSIGNED_SHIFT_ID && !ids.has(item.shiftId))) {
        throw new Error('备份单日调整引用无效');
      }
      const offset = ScheduleDate.distance(new Date(schedule.anchorDate + 'T00:00:00'),
        new Date(item.dateKey + 'T00:00:00'));
      if (offset < 0 || offset >= schedule.cycleDaysLimit) throw new Error('备份单日调整超出循环范围');
    });

    const reminders = new ReminderSettings();
    const rawReminders = data['reminders'];
    if (rawReminders !== undefined && rawReminders !== null) {
      if (typeof rawReminders !== 'object' || Array.isArray(rawReminders)) {
        throw new Error('备份提醒配置结构异常');
      }
      const configs = rawReminders as Record<string, Object>;
      Object.keys(configs).forEach((id: string) => {
        if (!ids.has(id)) throw new Error('备份提醒配置引用了不存在的班次');
        const value = configs[id];
        if (value === null || typeof value !== 'object' || Array.isArray(value)) {
          throw new Error('备份班次提醒配置结构异常');
        }
        const item = value as Record<string, Object>;
        ['startEnabled', 'endEnabled', 'soundEnabled', 'vibrationEnabled'].forEach((key: string) => {
          if (item[key] !== undefined && typeof item[key] !== 'boolean') throw new Error('备份提醒开关类型无效');
        });
        const readMinutes = (key: string): number[] => {
          const values = item[key];
          if (values === undefined) return [];
          if (!Array.isArray(values)) throw new Error('备份提醒分钟列表无效');
          const result: number[] = [];
          (values as Object[]).forEach((minute: Object) => {
            if (typeof minute !== 'number' || !Number.isInteger(minute) || minute < 0 || minute > 1440) {
              throw new Error('备份提醒分钟数必须在 0–1440 之间');
            }
            result.push(minute as number);
          });
          return result;
        };
        const config = new ShiftReminderConfig();
        config.startEnabled = item['startEnabled'] === true;
        config.endEnabled = item['endEnabled'] === true;
        config.soundEnabled = item['soundEnabled'] !== false;
        config.vibrationEnabled = item['vibrationEnabled'] !== false;
        config.startMinutesBefore = readMinutes('startMinutesBefore');
        config.endMinutesBefore = readMinutes('endMinutesBefore');
        reminders.byShift[id] = config.normalized();
      });
    }
    const result = new ScheduleBackupData();
    result.schedule = schedule;
    result.reminders = reminders;
    return result;
  }
}
