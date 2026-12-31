import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { DayOverride, ScheduleConfig, ScheduleDate, Shift } from '../model/ScheduleModel';

const STORE = 'my_schedule_data';
const CURRENT_SCHEMA = 1;

export class ScheduleStore {
  private static isValidShiftTimePair(start: string, end: string): boolean {
    if (start.length === 0 && end.length === 0) return true;
    const pattern = /^(?:[01]\d|2[0-3]):[0-5]\d$/;
    return pattern.test(start) && pattern.test(end) && start !== end;
  }

  static async load(context: common.UIAbilityContext): Promise<ScheduleConfig> {
    const p = await preferences.getPreferences(context, { name: STORE });
    const raw = await p.get('config', '');
    if (typeof raw !== 'string' || raw.length === 0) return new ScheduleConfig();

    let obj: ScheduleConfig;
    try {
      obj = JSON.parse(raw) as ScheduleConfig;
    } catch (error) {
      throw new Error('排班数据格式损坏，已停止加载以保护原数据：' + String(error));
    }
    if (obj === null || typeof obj !== 'object' || Array.isArray(obj)) {
      throw new Error('排班数据结构异常，已停止加载以保护原数据');
    }
    if (obj.schemaVersion !== undefined && obj.schemaVersion !== CURRENT_SCHEMA) {
      throw new Error('排班数据版本不受支持，已停止加载以保护原数据');
    }
    if (typeof obj.anchorDate !== 'string' || !ScheduleDate.isValidKey(obj.anchorDate)) {
      throw new Error('排班起始日期无效，已停止加载以保护原数据');
    }
    if (!Array.isArray(obj.shifts) || obj.shifts.length === 0) {
      throw new Error('排班数据不包含有效班次，已停止加载以保护原数据');
    }
    if (!Array.isArray(obj.cycleShiftIds) || obj.cycleShiftIds.length === 0) {
      throw new Error('循环班表格式异常，已停止加载以保护原数据');
    }
    if (typeof obj.cycleDaysLimit !== 'number' || !Number.isInteger(obj.cycleDaysLimit) ||
      obj.cycleDaysLimit < 1 || obj.cycleDaysLimit > ScheduleDate.MAX_CYCLE_DAYS) {
      throw new Error('排班持续天数异常，已停止加载以保护原数据');
    }

    const seenIds = new Set<string>();
    const seenNames = new Set<string>();
    const validShifts: Shift[] = [];
    obj.shifts.forEach((shift: Shift) => {
      if (shift === null || typeof shift !== 'object' || typeof shift.id !== 'string' ||
        shift.id.length === 0 || seenIds.has(shift.id) || typeof shift.name !== 'string' ||
        shift.name.trim().length === 0 || shift.name.length > 20 || shift.name.includes(',') ||
        shift.name.includes('\n') || seenNames.has(shift.name) || typeof shift.startTime !== 'string' ||
        typeof shift.endTime !== 'string' ||
        !ScheduleStore.isValidShiftTimePair(shift.startTime, shift.endTime) ||
        typeof shift.color !== 'string' || shift.color.length === 0) {
        throw new Error('班次数据无效，已停止加载以保护原数据');
      }
      seenIds.add(shift.id);
      seenNames.add(shift.name);
      validShifts.push(shift);
    });
    const validIds = new Set<string>(validShifts.map((shift: Shift) => shift.id));
    if (obj.cycleShiftIds.some((id: string) => typeof id !== 'string' || !validIds.has(id))) {
      throw new Error('循环班表引用了不存在的班次，已停止加载以保护原数据');
    }

    if (obj.overrides === undefined || obj.overrides === null) {
      obj.overrides = [];
    }
    if (!Array.isArray(obj.overrides)) {
      throw new Error('单日调整数据格式异常，已停止加载以保护原数据');
    }
    const anchor = new Date(obj.anchorDate + 'T00:00:00');
    const seenOverrideDates = new Set<string>();
    obj.overrides = obj.overrides.filter((item: DayOverride) => {
      if (item === null || typeof item !== 'object' ||
        typeof item.dateKey !== 'string' || !ScheduleDate.isValidKey(item.dateKey) ||
        typeof item.shiftId !== 'string' ||
        (item.shiftId !== ScheduleDate.UNASSIGNED_SHIFT_ID && !validIds.has(item.shiftId))) return false;
      if (seenOverrideDates.has(item.dateKey)) {
        throw new Error('单日调整包含重复日期，已停止加载以保护原数据');
      }
      seenOverrideDates.add(item.dateKey);
      const offset = ScheduleDate.distance(anchor, new Date(item.dateKey + 'T00:00:00'));
      return offset >= 0 && offset < obj.cycleDaysLimit;
    });
    obj.shifts = validShifts;
    obj.schemaVersion = CURRENT_SCHEMA;
    return obj;
  }

  static async save(context: common.UIAbilityContext, c: ScheduleConfig): Promise<void> {
    if (c === null || typeof c !== 'object' || !ScheduleDate.isValidKey(c.anchorDate)) {
      throw new Error('排班起始日期无效');
    }
    if (!Array.isArray(c.shifts) || c.shifts.length === 0) {
      throw new Error('至少保留一个有效班次');
    }
    if (!Array.isArray(c.cycleShiftIds) || c.cycleShiftIds.length === 0 ||
      c.cycleShiftIds.some((id: string) => !c.shifts.some((shift: Shift) => shift.id === id))) {
      throw new Error('循环班表不能为空或包含无效班次');
    }
    if (!Number.isInteger(c.cycleDaysLimit) || c.cycleDaysLimit < 1 ||
      c.cycleDaysLimit > ScheduleDate.MAX_CYCLE_DAYS) {
      throw new Error('排班持续天数应在 1–3650 天之间');
    }
    const seenIds = new Set<string>();
    const seenNames = new Set<string>();
    c.shifts.forEach((shift: Shift) => {
      if (shift === null || typeof shift !== 'object' || typeof shift.id !== 'string' ||
        shift.id.length === 0 || seenIds.has(shift.id) || typeof shift.name !== 'string' ||
        shift.name.trim().length === 0 || shift.name.length > 20 || shift.name.includes(',') ||
        shift.name.includes('\n') || seenNames.has(shift.name) || typeof shift.startTime !== 'string' ||
        typeof shift.endTime !== 'string' ||
        !ScheduleStore.isValidShiftTimePair(shift.startTime, shift.endTime) ||
        typeof shift.color !== 'string' || shift.color.length === 0) {
        throw new Error('班次数据无效，未保存排班');
      }
      seenIds.add(shift.id);
      seenNames.add(shift.name);
    });
    if (!Array.isArray(c.overrides)) throw new Error('单日调整数据格式异常');
    const anchor = new Date(c.anchorDate + 'T00:00:00');
    const seenOverrideDates = new Set<string>();
    c.overrides = c.overrides.filter((item: DayOverride) => {
      if (item === null || typeof item !== 'object' ||
        typeof item.dateKey !== 'string' || !ScheduleDate.isValidKey(item.dateKey) ||
        typeof item.shiftId !== 'string' ||
        (item.shiftId !== ScheduleDate.UNASSIGNED_SHIFT_ID &&
          !c.shifts.some((shift: Shift) => shift.id === item.shiftId))) return false;
      if (seenOverrideDates.has(item.dateKey)) {
        throw new Error('单日调整包含重复日期，未保存排班');
      }
      seenOverrideDates.add(item.dateKey);
      const offset = ScheduleDate.distance(anchor, new Date(item.dateKey + 'T00:00:00'));
      return offset >= 0 && offset < c.cycleDaysLimit;
    });
    c.schemaVersion = CURRENT_SCHEMA;
    const p = await preferences.getPreferences(context, { name: STORE });
    await p.put('config', JSON.stringify(c));
    await p.flush();
  }
}
