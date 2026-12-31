import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { ScheduleConfig } from '../model/ScheduleModel';

const STORE='my_schedule_data';
const CURRENT_SCHEMA=1;

export class ScheduleStore {
  static async load(context: common.UIAbilityContext): Promise<ScheduleConfig> {
    const p=await preferences.getPreferences(context,{name:STORE});
    const raw=await p.get('config','');
    if(typeof raw!=='string'||raw.length===0) return new ScheduleConfig();
    let obj: ScheduleConfig;
    try {
      obj=JSON.parse(raw) as ScheduleConfig;
    } catch (error) {
      throw new Error('排班数据格式损坏，已停止加载以保护原数据：' + String(error));
    }
    if (obj.schemaVersion !== undefined && obj.schemaVersion !== CURRENT_SCHEMA) {
      throw new Error('排班数据版本不受支持，已停止加载以保护原数据');
    }
    obj.schemaVersion=CURRENT_SCHEMA;
    if (!obj.anchorDate || !Number.isFinite(new Date(obj.anchorDate + 'T00:00:00').getTime())) {
      throw new Error('排班起始日期无效，已停止加载以保护原数据');
    }
    if (!Array.isArray(obj.shifts) || obj.shifts.length===0) {
      throw new Error('排班数据不包含有效班次，已停止加载以保护原数据');
    }
    if (!Array.isArray(obj.cycleShiftIds)) {
      throw new Error('循环班表格式异常，已停止加载以保护原数据');
    }
    if (typeof obj.cycleDaysLimit!=='number' || !Number.isInteger(obj.cycleDaysLimit) ||
      obj.cycleDaysLimit<1 || obj.cycleDaysLimit>3650) {
      throw new Error('排班持续天数异常，已停止加载以保护原数据');
    }
    const validIds = obj.shifts.map((shift) => shift.id);
    const validCycle = obj.cycleShiftIds.filter((id) => validIds.includes(id));
    obj.cycleShiftIds = validCycle.length>0 ? validCycle : [obj.shifts[0].id];
    if (obj.overrides === undefined || obj.overrides === null) obj.overrides=[];
    if (!Array.isArray(obj.overrides)) {
      throw new Error('单日调整数据格式异常，已停止加载以保护原数据');
    }
    const anchor = new Date(obj.anchorDate + 'T00:00:00');
    const limit = obj.cycleDaysLimit;
    obj.overrides = obj.overrides.filter((item) => {
      const date = new Date(item.dateKey + 'T00:00:00');
      const offset = Math.round((new Date(date.getFullYear(),date.getMonth(),date.getDate()).getTime() -
        new Date(anchor.getFullYear(),anchor.getMonth(),anchor.getDate()).getTime()) / 86400000);
      return Number.isFinite(date.getTime()) && offset>=0 && offset<limit &&
        validIds.includes(item.shiftId);
    });
    return obj;
  }

  static async save(context: common.UIAbilityContext,c: ScheduleConfig): Promise<void> {
    if (!Array.isArray(c.shifts) || c.shifts.length===0) throw new Error('至少保留一个有效班次');
    if (!Array.isArray(c.cycleShiftIds) || c.cycleShiftIds.length===0 ||
      c.cycleShiftIds.some((id) => !c.shifts.some((shift) => shift.id===id))) {
      throw new Error('循环班表不能为空或包含无效班次');
    }
    if (!Number.isInteger(c.cycleDaysLimit) || c.cycleDaysLimit<1 || c.cycleDaysLimit>3650) {
      throw new Error('排班持续天数应在 1–3650 天之间');
    }
    c.schemaVersion=CURRENT_SCHEMA;
    const p=await preferences.getPreferences(context,{name:STORE});
    const anchor = new Date(c.anchorDate + 'T00:00:00');
    if (!Number.isFinite(anchor.getTime())) throw new Error('排班起始日期无效');
    const limit = c.cycleDaysLimit;
    c.overrides = c.overrides.filter((item) => {
      const date = new Date(item.dateKey + 'T00:00:00');
      const offset = Math.round((new Date(date.getFullYear(),date.getMonth(),date.getDate()).getTime() -
        new Date(anchor.getFullYear(),anchor.getMonth(),anchor.getDate()).getTime()) / 86400000);
      return Number.isFinite(date.getTime()) && offset>=0 && offset<limit &&
        c.shifts.some((shift) => shift.id===item.shiftId);
    });
    await p.put('config',JSON.stringify(c));
    await p.flush();
  }
}
