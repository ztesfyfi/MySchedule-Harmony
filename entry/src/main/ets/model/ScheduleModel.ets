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
  static key(d: Date): string {
    return d.getFullYear()+'-'+(d.getMonth()+1).toString().padStart(2,'0')+'-'+d.getDate().toString().padStart(2,'0');
  }
  static distance(a: Date,b: Date): number {
    return Math.round((new Date(b.getFullYear(),b.getMonth(),b.getDate()).getTime()-
      new Date(a.getFullYear(),a.getMonth(),a.getDate()).getTime())/86400000);
  }
  static shiftFor(date: Date,c: ScheduleConfig): Shift {
    const key=ScheduleDate.key(date);
    const dayOffset=ScheduleDate.distance(new Date(c.anchorDate+'T00:00:00'),date);
    if (dayOffset<0 || dayOffset>=c.cycleDaysLimit) {
      return new Shift('none','未排班','','','#B8C0CC');
    }
    const override=c.overrides.find((x: DayOverride)=>x.dateKey===key);
    const n=c.cycleShiftIds.length;
    if (n===0) return new Shift('none','未排班','','','#B8C0CC');
    const idx=((dayOffset%n)+n)%n;
    const id=override ? override.shiftId : c.cycleShiftIds[idx];
    const found=c.shifts.find((s: Shift)=>s.id===id);
    return found ? found : new Shift('none','未排班','','','#B8C0CC');
  }
}