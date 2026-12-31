import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { ScheduleConfig } from '../model/ScheduleModel';
const STORE='my_schedule_data';
export class ScheduleStore {
  static async load(context: common.UIAbilityContext): Promise<ScheduleConfig> {
    const p=await preferences.getPreferences(context,{name:STORE});
    const raw=await p.get('config','');
    if(typeof raw!=='string'||raw.length===0) return new ScheduleConfig();
    try {
      const obj=JSON.parse(raw) as ScheduleConfig;
      if(!obj.anchorDate||!obj.cycleShiftIds||obj.cycleShiftIds.length===0) return new ScheduleConfig();
      if(typeof obj.cycleDaysLimit!=='number'||obj.cycleDaysLimit<=0) obj.cycleDaysLimit=365;
      if(!obj.overrides) obj.overrides=[];
      if(!obj.shifts||obj.shifts.length===0) obj.shifts=new ScheduleConfig().shifts;
      const anchor = new Date(obj.anchorDate + 'T00:00:00');
      const limit = Math.max(1, Math.min(36500, Math.floor(obj.cycleDaysLimit)));
      obj.cycleDaysLimit = limit;
      obj.overrides = obj.overrides.filter((item) => {
        const date = new Date(item.dateKey + 'T00:00:00');
        const offset = Math.round((new Date(date.getFullYear(),date.getMonth(),date.getDate()).getTime() -
          new Date(anchor.getFullYear(),anchor.getMonth(),anchor.getDate()).getTime()) / 86400000);
        return Number.isFinite(date.getTime()) && offset >= 0 && offset < limit &&
          obj.shifts.some((shift) => shift.id === item.shiftId);
      });
      return obj;
    } catch (_) { return new ScheduleConfig(); }
  }
  static async save(context: common.UIAbilityContext,c: ScheduleConfig): Promise<void> {
    const p=await preferences.getPreferences(context,{name:STORE});
    const anchor = new Date(c.anchorDate + 'T00:00:00');
    const limit = Math.max(1, Math.min(36500, Math.floor(c.cycleDaysLimit)));
    c.cycleDaysLimit = limit;
    c.overrides = c.overrides.filter((item) => {
      const date = new Date(item.dateKey + 'T00:00:00');
      const offset = Math.round((new Date(date.getFullYear(),date.getMonth(),date.getDate()).getTime() -
        new Date(anchor.getFullYear(),anchor.getMonth(),anchor.getDate()).getTime()) / 86400000);
      return Number.isFinite(date.getTime()) && offset >= 0 && offset < limit &&
        c.shifts.some((shift) => shift.id === item.shiftId);
    });
    await p.put('config',JSON.stringify(c));
    await p.flush();
  }
}