export class Shift {
  id: string;
  name: string;
  startTime: string;
  endTime: string;
  color: string;
  constructor(id: string, name: string, startTime: string, endTime: string, color: string) {
    this.id=id; this.name=name; this.startTime=startTime; this.endTime=endTime; this.color=color;
  }
}
export class DayOverride {
  dateKey: string; shiftId: string;
  constructor(dateKey: string, shiftId: string) { this.dateKey=dateKey; this.shiftId=shiftId; }
}
export class ScheduleConfig {
  schemaVersion: number = 1;
  anchorDate: string = ScheduleDate.key(new Date());
  cycleShiftIds: string[] = ['day','night','off'];
  cycleDaysLimit: number = 365;
  shifts: Shift[] = [
    new Shift('day','白班','08:00','20:00','#4F8EF7'),
    new Shift('night','夜班','20:00','08:00','#8B72D9'),
    new Shift('off','休息','','','#39A987')
  ];
  overrides: DayOverride[] = [];
}
export class ScheduleDate {
  static readonly MAX_CYCLE_DAYS: number = 3650;
  static readonly UNASSIGNED_SHIFT_ID: string = 'unassigned';

  static key(d: Date): string {
    return d.getFullYear()+'-'+(d.getMonth()+1).toString().padStart(2,'0')+'-'+d.getDate().toString().padStart(2,'0');
  }
  static isValidKey(value: string): boolean {
    if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
    const date = new Date(value + 'T00:00:00');
    return !Number.isNaN(date.getTime()) && ScheduleDate.key(date) === value;
  }
  static distance(a: Date,b: Date): number {
    return Math.round((Date.UTC(b.getFullYear(),b.getMonth(),b.getDate())-
      Date.UTC(a.getFullYear(),a.getMonth(),a.getDate()))/86400000);
  }
  static isWithinCycle(date: Date,c: ScheduleConfig): boolean {
    if (!ScheduleDate.isValidKey(c.anchorDate) ||
      !Number.isFinite(c.cycleDaysLimit) || c.cycleDaysLimit < 1) return false;
    const limit = Math.min(ScheduleDate.MAX_CYCLE_DAYS, Math.floor(c.cycleDaysLimit));
    const offset = ScheduleDate.distance(new Date(c.anchorDate+'T00:00:00'),date);
    return offset >= 0 && offset < limit;
  }
  static unassigned(): Shift {
    return new Shift('none','未排班','','','#B8C0CC');
  }
  static shiftFor(date: Date,c: ScheduleConfig): Shift {
    if (!ScheduleDate.isWithinCycle(date,c)) return ScheduleDate.unassigned();
    const dayOffset=ScheduleDate.distance(new Date(c.anchorDate+'T00:00:00'),date);
    const n=c.cycleShiftIds.length;
    if (n===0) return ScheduleDate.unassigned();
    const override=c.overrides.find((x: DayOverride)=>
      x.dateKey===ScheduleDate.key(date) &&
      (x.shiftId===ScheduleDate.UNASSIGNED_SHIFT_ID || c.shifts.some((s: Shift)=>s.id===x.shiftId)));
    if (override !== undefined && override.shiftId === ScheduleDate.UNASSIGNED_SHIFT_ID) {
      return ScheduleDate.unassigned();
    }
    const idx=dayOffset%n;
    const id=override ? override.shiftId : c.cycleShiftIds[idx];
    const found=c.shifts.find((s: Shift)=>s.id===id);
    return found ? found : ScheduleDate.unassigned();
  }
}