import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { DayOverride, ScheduleConfig, ScheduleDate, Shift, ShiftReminderConfig } from '../model/ScheduleModel';
const STORE='my_schedule_data';
export class ScheduleStore {
  private static isValidShiftTimePair(start: string, end: string): boolean {
    if (start.length === 0 && end.length === 0) return true;
    const pattern = /^(?:[01]\\d|2[0-3]):[0-5]\\d$/;
    return pattern.test(start) && pattern.test(end) && start !== end;
  }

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
      const seenShiftIds = new Set<string>();
      obj.shifts = [];
      rawShifts.forEach((s: Shift) => {
        if (s === null || typeof s !== 'object' || typeof s.id !== 'string' ||
          s.id.length === 0 || seenShiftIds.has(s.id) || typeof s.name !== 'string' ||
          s.name.trim().length === 0 || typeof s.startTime !== 'string' ||
          typeof s.endTime !== 'string' || !ScheduleStore.isValidShiftTimePair(s.startTime, s.endTime) ||
          typeof s.color !== 'string') return;
        seenShiftIds.add(s.id);
        obj.shifts.push(s);
      });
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

      const rawReminders=obj.reminders && typeof obj.reminders==='object' ? obj.reminders : {};
      const normalizedReminders: Record<string, ShiftReminderConfig> = {};
      Object.keys(rawReminders).forEach((shiftId: string)=>{
        if(!validShiftIds.has(shiftId)) return;
        const item=rawReminders[shiftId] as ShiftReminderConfig;
        if(item===null || typeof item!=='object') return;
        const normalizeMinutes=(values: number[]): number[]=>{
          if(!Array.isArray(values)) return [];
          return Array.from(new Set<number>(values.filter((value: number)=>
            typeof value==='number' && Number.isInteger(value) && value>=0 && value<=1440)))
            .sort((a: number,b: number)=>b-a);
        };
        const safe=new ShiftReminderConfig();
        safe.startEnabled=item.startEnabled===true;
        safe.endEnabled=item.endEnabled===true;
        safe.startMinutesBefore=normalizeMinutes(item.startMinutesBefore);
        safe.endMinutesBefore=normalizeMinutes(item.endMinutesBefore);
        safe.soundEnabled=item.soundEnabled!==false;
        safe.vibrationEnabled=item.vibrationEnabled!==false;
        normalizedReminders[shiftId]=safe;
      });
      obj.reminders=normalizedReminders;
      return obj;
    } catch (_) { return new ScheduleConfig(); }
  }
  static async save(context: common.UIAbilityContext,c: ScheduleConfig): Promise<void> {
    const p=await preferences.getPreferences(context,{name:STORE});
    await p.put('config',JSON.stringify(c));
    await p.flush();
  }
}
