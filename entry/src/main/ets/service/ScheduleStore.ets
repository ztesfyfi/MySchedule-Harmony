import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { DayOverride, ScheduleConfig, ScheduleDate, Shift } from '../model/ScheduleModel';
const STORE='my_schedule_data';
export class ScheduleStore {
  static async load(context: common.UIAbilityContext): Promise<ScheduleConfig> {
    const p=await preferences.getPreferences(context,{name:STORE});
    const raw=await p.get('config','');
    if(typeof raw!=='string'||raw.length===0) return new ScheduleConfig();
    try {
      const obj=JSON.parse(raw) as ScheduleConfig;
      if(!ScheduleDate.isValidKey(obj.anchorDate) || !Array.isArray(obj.cycleShiftIds)) {
        return new ScheduleConfig();
      }

      const defaults=new ScheduleConfig();
      obj.cycleDaysLimit=Number.isFinite(obj.cycleDaysLimit) ?
        Math.min(ScheduleDate.MAX_CYCLE_DAYS,Math.max(1,Math.floor(obj.cycleDaysLimit))) :
        defaults.cycleDaysLimit;

      const rawShifts=Array.isArray(obj.shifts) ? obj.shifts : defaults.shifts;
      obj.shifts=rawShifts.filter((s: Shift)=>s!==null && typeof s==='object' &&
        typeof s.id==='string' && s.id.length>0 &&
        typeof s.name==='string' && typeof s.startTime==='string' &&
        typeof s.endTime==='string' && typeof s.color==='string');
      if(obj.shifts.length===0) obj.shifts=defaults.shifts;

      const validShiftIds=new Set<string>(obj.shifts.map((s: Shift)=>s.id));
      obj.cycleShiftIds=obj.cycleShiftIds.filter((id: string)=>
        typeof id==='string' && validShiftIds.has(id));
      if(obj.cycleShiftIds.length===0) obj.cycleShiftIds=[obj.shifts[0].id];

      const rawOverrides=Array.isArray(obj.overrides) ? obj.overrides : [];
      obj.overrides=rawOverrides.filter((o: DayOverride)=>{
        if(o===null || typeof o!=='object' || typeof o.dateKey!=='string' ||
          typeof o.shiftId!=='string' || !ScheduleDate.isValidKey(o.dateKey) ||
          !validShiftIds.has(o.shiftId)) return false;
        const offset=ScheduleDate.distance(
          new Date(obj.anchorDate+'T00:00:00'),new Date(o.dateKey+'T00:00:00'));
        return offset>=0 && offset<obj.cycleDaysLimit;
      });
      return obj;
    } catch (_) { return new ScheduleConfig(); }
  }
  static async save(context: common.UIAbilityContext,c: ScheduleConfig): Promise<void> {
    const p=await preferences.getPreferences(context,{name:STORE});
    await p.put('config',JSON.stringify(c));
    await p.flush();
  }
}
