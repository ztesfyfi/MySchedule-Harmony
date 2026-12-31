import { promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { i18n } from '@kit.LocalizationKit';
import { util } from '@kit.ArkTS';
import { http } from '@kit.NetworkKit';
import { preferences } from '@kit.ArkData';
import { DayOverride, ScheduleConfig, ScheduleDate, Shift, ShiftReminderConfig } from '../model/ScheduleModel';
import { ScheduleStore } from '../service/ScheduleStore';
import { ReminderAgentService } from '../service/ReminderAgentService';

@Entry
@Component
struct Index {
  @State private month: Date = new Date();
  @State private statsMonth: Date = new Date();
  @State private selected: Date = new Date();
  @State private config: ScheduleConfig = new ScheduleConfig();
  @State private activeTab: number = 0;
  @State private compactCalendar: boolean = false;
  @State private dateFontSize: number = 25;
  @State private lunarFontSize: number = 10;
  @State private shiftFontSize: number = 10;
  @State private showShiftEditor: boolean = false;
  @State private showDayShiftPicker: boolean = false;
  @State private showCycleSettings: boolean = true;
  @State private newShiftName: string = '';
  @State private newStart: string = '08:00';
  @State private newEnd: string = '20:00';
  @State private newColor: string = '#4F8EF7';
  @State private durationText: string = '365';
  @State private showReminderEditor: boolean = false;
  @State private reminderShiftId: string = '';
  @State private reminderIsStart: boolean = true;
  @State private reminderEditIndex: number = -1;
  @State private reminderMinutesText: string = '';
  @State private backupText: string = '';
  @State private backupMessage: string = '';
  @State private reminderStatus: string = '尚未启用系统后台提醒。';
  private reminderSyncRunning: boolean = false;
  private reminderSyncPending: boolean = false;
  private reminderSyncPromise: Promise<boolean> | null = null;
  private reminderEnablePending: boolean = false;
  private displaySaveQueue: Promise<void> = Promise.resolve();
  @State private touchStartX: number = 0;
  @State private lunarDates: Record<string, string> = {};
  private context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
  private weekdays: string[] = ['日','一','二','三','四','五','六'];
  private colors: string[] = ['#4F8EF7','#8B72D9','#39A987','#F29D49','#E56B8A','#26A6A1','#64748B','#D6A62C'];

  aboutToAppear(): void { this.initialize(); }
  private async initialize(): Promise<void> {
    await this.restore();
    await this.loadDisplaySettings();
    await this.refreshReminderQueue();
    await this.loadLunarData();
    await this.fetchHkoMonth(this.month);
  }
  private async loadLunarData(): Promise<void> {
    let bundled: Record<string, string> = {};
    try {
      const bytes = await this.context.resourceManager.getRawFileContent('lunar_dates.json');
      bundled = JSON.parse(new util.TextDecoder().decode(bytes)) as Record<string, string>;
    } catch (_) {}
    try {
      const p = await preferences.getPreferences(this.context, { name: 'hko_lunar_cache' });
      const raw = await p.get('dates', '{}');
      if (typeof raw === 'string' && raw.length > 0) {
        this.lunarDates = { ...bundled, ...(JSON.parse(raw) as Record<string, string>) };
        return;
      }
    } catch (_) {}
    this.lunarDates = bundled;
  }
  private async fetchHkoMonth(month: Date): Promise<void> {
    const year = month.getFullYear();
    const currentYear = new Date().getFullYear();
    if (year < currentYear || year > currentYear + 2) return;
    const total = new Date(year, month.getMonth() + 1, 0).getDate();
    const updates: Record<string, string> = {};
    for (let start = 1; start <= total; start += 5) {
      const tasks: Promise<void>[] = [];
      for (let day = start; day <= Math.min(start + 4, total); day++) {
        tasks.push((async (): Promise<void> => {
          const date = year.toString() + '-' + (month.getMonth() + 1).toString().padStart(2, '0') + '-' + day.toString().padStart(2, '0');
          const client = http.createHttp();
          try {
            const response = await client.request(
              'https://data.weather.gov.hk/weatherAPI/opendata/lunardate.php?date=' + date,
              { method: http.RequestMethod.GET, expectDataType: http.HttpDataType.STRING, connectTimeout: 5000, readTimeout: 5000 }
            );
            if (response.responseCode === 200 && typeof response.result === 'string') {
              const data = JSON.parse(response.result) as Record<string, string>;
              const lunar = (data['LunarDate'] ?? '').replace('閏', '闰').replace('臘', '腊');
              const label = lunar.endsWith('初一') ? lunar.slice(0, -2) : lunar.slice(-2);
              if (label.length > 0) updates[date] = label;
            }
          } catch (_) {
          } finally {
            client.destroy();
          }
        })());
      }
      await Promise.all(tasks);
    }
    if (Object.keys(updates).length > 0) {
      this.lunarDates = { ...this.lunarDates, ...updates };
      try {
        const p = await preferences.getPreferences(this.context, { name: 'hko_lunar_cache' });
        await p.put('dates', JSON.stringify(this.lunarDates));
        await p.flush();
      } catch (_) {}
    }
  }
  private async changeMonth(offset: number): Promise<void> {
    this.month = new Date(this.month.getFullYear(), this.month.getMonth() + offset, 1);
    await this.fetchHkoMonth(this.month);
  }
  private async restore(): Promise<void> {
    this.config = await ScheduleStore.load(this.context);
    this.durationText = this.config.cycleDaysLimit.toString();
  }
  private async loadDisplaySettings(): Promise<void> {
    try {
      const p = await preferences.getPreferences(this.context, { name: 'display_settings' });
      this.compactCalendar = await p.get('compact_calendar', false) === true;
      this.dateFontSize = this.normalizeFontSize(await p.get('date_font_size', 25), 12, 28, 25);
      this.lunarFontSize = this.normalizeFontSize(await p.get('lunar_font_size', 10), 8, 18, 10);
      this.shiftFontSize = this.normalizeFontSize(await p.get('shift_font_size', 10), 8, 18, 10);
    } catch (_) {
      this.compactCalendar = false;
      this.dateFontSize = 25;
      this.lunarFontSize = 10;
      this.shiftFontSize = 10;
    }
  }
  private normalizeFontSize(value: number, min: number, max: number, fallback: number): number {
    return Number.isFinite(value) ? Math.max(min, Math.min(max, Math.round(value))) : fallback;
  }
  private async saveFontSize(key: string, value: number): Promise<void> {
    const ranges: Record<string, number[]> = { date_font_size: [12, 28], lunar_font_size: [8, 18], shift_font_size: [8, 18] };
    const range = ranges[key];
    if (range === undefined) return;
    const normalized = this.normalizeFontSize(value, range[0], range[1], range[0]);
    this.displaySaveQueue = this.displaySaveQueue.then(async () => {
      const p = await preferences.getPreferences(this.context, { name: 'display_settings' });
      await p.put(key, normalized);
      await p.flush();
    }).catch(() => {
      promptAction.showToast({ message: '显示设置保存失败，请重试' });
    });
    await this.displaySaveQueue;
  }
  private async createBackup(): Promise<void> {
    const dataShifts = this.config.shifts.map((shift: Shift) => {
      const colorValue = Number.parseInt(shift.color.replace('#', ''), 16);
      const argb = shift.color.length === 9 ? colorValue : (0xFF000000 + colorValue);
      return { id: shift.id, name: shift.name, start: shift.startTime, end: shift.endTime, color: argb };
    });
    const overrides: Record<string, string> = {};
    this.config.overrides.forEach((item: DayOverride) => overrides[item.dateKey] = item.shiftId);
    this.backupText = JSON.stringify({
      format: 'myschedule',
      version: 2,
      data: {
        shifts: dataShifts,
        cycle: this.config.cycleShiftIds,
        anchor: this.config.anchorDate,
        durationDays: this.config.cycleDaysLimit,
        overrides,
        reminders: this.config.reminders
      }
    }, null, 2);
    this.backupMessage = '已生成 Android/HarmonyOS 通用排班备份，包含班次、循环、单日调整和每班次提醒配置。';
  }
  private async restoreBackup(): Promise<void> {
    const decoded = this.decodeBackup(this.backupText);
    if (decoded === null) {
      this.backupMessage = '备份格式无效或版本不受支持，原排班数据未更改。';
      return;
    }
    const previous = this.config;
    try {
      await ScheduleStore.save(this.context, decoded);
      this.config = await ScheduleStore.load(this.context);
      await ScheduleStore.save(this.context, this.config);
      const remindersSynced = await this.refreshReminderQueue();
      if (!remindersSynced) {
        throw new Error('恢复后的排班已保存，但系统提醒同步未完成');
      }
      this.backupMessage = '恢复成功，已按当前版本规则校验并保存排班数据。';
      promptAction.showToast({ message: '备份恢复成功' });
    } catch (_) {
      this.config = previous;
      try {
        await ScheduleStore.save(this.context, previous);
        const previousRemindersSynced = await this.refreshReminderQueue();
        this.backupMessage = previousRemindersSynced
          ? '恢复失败，已回滚排班数据并重新同步原提醒。'
          : '排班数据已回滚，但原提醒重新同步失败；请保持应用数据并点击刷新提醒状态重试。';
      } catch (_) {
        this.backupMessage = '恢复失败，排班回滚或原提醒恢复失败；请勿退出应用，保留备份文本并重试提醒同步。';
      }
    }
  }
  private decodeBackup(raw: string): ScheduleConfig | null {
    try {
      const envelope = JSON.parse(raw) as Record<string, Object>;
      let config: ScheduleConfig;
      if (envelope['format'] === 'myschedule' && (envelope['version'] === 1 || envelope['version'] === 2)) {
        const data = envelope['data'] as Record<string, Object>;
        if (data === null || typeof data !== 'object' || !Array.isArray(data['shifts']) ||
          !Array.isArray(data['cycle']) || typeof data['anchor'] !== 'string' ||
          !Number.isInteger(data['durationDays'])) return null;
        const rawShifts = data['shifts'] as Array<Record<string, Object>>;
        const shifts: Shift[] = [];
        for (const item of rawShifts) {
          if (item === null || typeof item !== 'object' || typeof item['id'] !== 'string' ||
            typeof item['name'] !== 'string' || typeof item['start'] !== 'string' ||
            typeof item['end'] !== 'string' || typeof item['color'] !== 'number') return null;
          const color = ((item['color'] as number) >>> 0).toString(16).padStart(8, '0').slice(-6);
          shifts.push(new Shift(item['id'] as string, item['name'] as string,
            item['start'] as string, item['end'] as string, '#' + color));
        }
        const rawOverrides = data['overrides'] as Record<string, string>;
        const overrides: DayOverride[] = [];
        if (rawOverrides !== null && typeof rawOverrides === 'object') {
          Object.keys(rawOverrides).forEach((dateKey: string) =>
            overrides.push(new DayOverride(dateKey, rawOverrides[dateKey])));
        }
        const reminders = data['reminders'] as Record<string, ShiftReminderConfig> | undefined;
        config = new ScheduleConfig();
        config.anchorDate = data['anchor'] as string;
        config.cycleDaysLimit = data['durationDays'] as number;
        config.shifts = shifts;
        config.cycleShiftIds = data['cycle'] as string[];
        config.overrides = overrides;
        config.reminders = reminders ?? {};
      } else if (envelope['format'] === 'myschedule-harmony-backup' && envelope['version'] === 1) {
        config = envelope['config'] as ScheduleConfig;
      } else {
        return null;
      }
      if (config === null || typeof config !== 'object' ||
        typeof config.anchorDate !== 'string' || !ScheduleDate.isValidKey(config.anchorDate) ||
        !Array.isArray(config.cycleShiftIds) || !Array.isArray(config.shifts) ||
        !Array.isArray(config.overrides) || !Number.isInteger(config.cycleDaysLimit) ||
        config.cycleDaysLimit < 1 || config.cycleDaysLimit > ScheduleDate.MAX_CYCLE_DAYS) return null;
      if (config.shifts.length === 0 || config.cycleShiftIds.length === 0 ||
        config.cycleShiftIds.length > ScheduleDate.MAX_CYCLE_DAYS) return null;
      const ids = new Set<string>();
      const timePattern = /^(?:[01]\d|2[0-3]):[0-5]\d$/;
      for (const shift of config.shifts) {
        if (shift === null || typeof shift !== 'object' || typeof shift.id !== 'string' ||
          shift.id.length === 0 || ids.has(shift.id) || typeof shift.name !== 'string' ||
          shift.name.trim().length === 0 || typeof shift.startTime !== 'string' ||
          typeof shift.endTime !== 'string' || typeof shift.color !== 'string') return null;
        const noTime = shift.startTime.length === 0 && shift.endTime.length === 0;
        if (!noTime && (!timePattern.test(shift.startTime) || !timePattern.test(shift.endTime) ||
          shift.startTime === shift.endTime)) return null;
        ids.add(shift.id);
      }
      if (!config.cycleShiftIds.every((id: string) => typeof id === 'string' && ids.has(id))) return null;
      for (const override of config.overrides) {
        if (override === null || typeof override !== 'object' ||
          typeof override.dateKey !== 'string' || !ScheduleDate.isValidKey(override.dateKey) ||
          typeof override.shiftId !== 'string' || !ids.has(override.shiftId)) return null;
        const offset = ScheduleDate.distance(new Date(config.anchorDate + 'T00:00:00'),
          new Date(override.dateKey + 'T00:00:00'));
        if (offset < 0 || offset >= config.cycleDaysLimit) return null;
      }
      return config;
    } catch (_) {
      return null;
    }
  }
  private async toggleCompactCalendar(): Promise<void> {
    const next = !this.compactCalendar;
    try {
      const p = await preferences.getPreferences(this.context, { name: 'display_settings' });
      await p.put('compact_calendar', next);
      await p.flush();
      this.compactCalendar = next;
      promptAction.showToast({ message: next ? '已启用简洁月历' : '已恢复标准月历' });
    } catch (_) {
      promptAction.showToast({ message: '显示设置保存失败，请重试' });
    }
  }
  private async save(): Promise<void> {
    await ScheduleStore.save(this.context,this.config);
    const remindersSynced = await this.refreshReminderQueue();
    if (!remindersSynced) {
      promptAction.showToast({ message: '排班已保存，但系统提醒尚未完成同步；请刷新提醒状态重试。' });
    }
  }
  private refreshReminderQueue(): Promise<boolean> {
    if (this.reminderSyncRunning) {
      this.reminderSyncPending = true;
      // Share the in-flight result with callers (notably backup restore) so a
      // queued follow-up sync is not incorrectly reported as an immediate failure.
      return this.reminderSyncPromise ?? Promise.resolve(false);
    }
    this.reminderSyncRunning = true;
    this.reminderSyncPromise = this.runReminderSyncQueue();
    return this.reminderSyncPromise;
  }
  private async runReminderSyncQueue(): Promise<boolean> {
    let synchronized = true;
    try {
      do {
        this.reminderSyncPending = false;
        try {
          const result = this.reminderEnablePending
            ? await ReminderAgentService.requestEnableAndSync(this.context,this.config)
            : await ReminderAgentService.syncIfEnabled(this.context,this.config);
          this.reminderEnablePending = false;
          if (!result.success) synchronized = false;
          if (result.message !== '尚未启用系统后台提醒。') this.reminderStatus = result.message;
        } catch (_) {
          this.reminderEnablePending = false;
          synchronized = false;
          this.reminderStatus = '系统提醒同步失败，请稍后重试。';
        }
      } while (this.reminderSyncPending);
      return synchronized;
    } finally {
      this.reminderSyncRunning = false;
      this.reminderSyncPromise = null;
    }
  }
  private async enableBackgroundReminders(): Promise<void> {
    this.reminderEnablePending = true;
    this.reminderStatus = '正在请求通知授权并同步系统提醒…';
    await this.refreshReminderQueue();
  }
  private cloneConfig(): ScheduleConfig {
    const c=new ScheduleConfig();
    c.anchorDate=this.config.anchorDate;
    c.cycleShiftIds=[...this.config.cycleShiftIds];
    c.cycleDaysLimit=this.config.cycleDaysLimit;
    c.shifts=this.config.shifts.map((s: Shift)=>new Shift(s.id,s.name,s.startTime,s.endTime,s.color));
    c.overrides=this.config.overrides.map((o: DayOverride)=>new DayOverride(o.dateKey,o.shiftId));
    c.reminders={};
    Object.keys(this.config.reminders).forEach((id: string)=>{
      const item=this.config.reminders[id];
      const copy=new ShiftReminderConfig();
      copy.startEnabled=item.startEnabled;
      copy.endEnabled=item.endEnabled;
      copy.startMinutesBefore=[...item.startMinutesBefore];
      copy.endMinutesBefore=[...item.endMinutesBefore];
      copy.soundEnabled=item.soundEnabled;
      copy.vibrationEnabled=item.vibrationEnabled;
      c.reminders[id]=copy;
    });
    return c;
  }
  private shiftContentColor(hex: string): string {
    const normalized = hex.startsWith('#') ? hex.slice(1) : hex;
    if (!/^[0-9A-Fa-f]{6}$/.test(normalized)) return '#FFFFFF';
    const channel = (offset: number): number => {
      const value = Number.parseInt(normalized.slice(offset, offset + 2), 16) / 255;
      return value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4);
    };
    const luminance = 0.2126 * channel(0) + 0.7152 * channel(2) + 0.0722 * channel(4);
    return luminance >= 0.52 ? '#171717' : '#FFFFFF';
  }

  private dates(): (Date|null)[] {
    const first=new Date(this.month.getFullYear(),this.month.getMonth(),1);
    const total=new Date(this.month.getFullYear(),this.month.getMonth()+1,0).getDate();
    const list:(Date|null)[]=[];
    for(let i=0;i<first.getDay();i++) list.push(null);
    for(let d=1;d<=total;d++) list.push(new Date(this.month.getFullYear(),this.month.getMonth(),d));
    while(list.length%7!==0) list.push(null);
    return list;
  }
  private shift(date: Date): Shift { return ScheduleDate.shiftFor(date,this.config); }
  private selectedKey(): string { return ScheduleDate.key(this.selected); }
  private monthLabel(): string { return this.month.getFullYear()+'年'+(this.month.getMonth()+1)+'月'; }
  private lunar(date: Date): string {
    const key = date.getFullYear().toString() + '-' +
      (date.getMonth() + 1).toString().padStart(2, '0') + '-' +
      date.getDate().toString().padStart(2, '0');
    return this.lunarDates[key] ?? '';
  }
  private async replaceSelectedShift(id: string): Promise<void> {
    if (!ScheduleDate.isWithinCycle(this.selected, this.config)) {
      promptAction.showToast({ message: '所选日期不在当前排班周期内，不能设置单日调整' });
      return;
    }
    const key=this.selectedKey();
    const found=this.config.overrides.find((o: DayOverride)=>o.dateKey===key);
    if(found) found.shiftId=id;
    else this.config.overrides.push(new DayOverride(key,id));
    this.config=this.cloneConfig();
    await this.save();
    this.showDayShiftPicker=false;
    const name=this.config.shifts.find((s:Shift)=>s.id===id)?.name??'班次';
    promptAction.showToast({message:key+' 已单独调整为 '+name});
  }
  private async nextShift(): Promise<void> {
    if (!ScheduleDate.isWithinCycle(this.selected, this.config)) {
      promptAction.showToast({ message: '所选日期不在当前排班周期内，不能设置单日调整' });
      return;
    }
    const current=this.shift(this.selected);
    const idx=this.config.shifts.findIndex((s: Shift)=>s.id===current.id);
    const next=this.config.shifts[(idx+1)%this.config.shifts.length];
    const key=this.selectedKey();
    const found=this.config.overrides.find((o: DayOverride)=>o.dateKey===key);
    if(found) found.shiftId=next.id;
    else this.config.overrides.push(new DayOverride(key,next.id));
    this.config=this.cloneConfig();
    await this.save();
    promptAction.showToast({message:key+' 已单独调整为 '+next.name});
  }
  private count(shift: Shift): number {
    let n=0;
    const days=new Date(this.month.getFullYear(),this.month.getMonth()+1,0).getDate();
    for(let d=1;d<=days;d++){
      if(this.shift(new Date(this.month.getFullYear(),this.month.getMonth(),d)).id===shift.id) n++;
    }
    return n;
  }
  private statsMonthLabel(): string {
    return this.statsMonth.getFullYear()+'年'+(this.statsMonth.getMonth()+1)+'月统计';
  }
  private changeStatsMonth(offset: number): void {
    this.statsMonth=new Date(this.statsMonth.getFullYear(),this.statsMonth.getMonth()+offset,1);
  }
  private statsCount(id: string): number {
    const total=new Date(this.statsMonth.getFullYear(),this.statsMonth.getMonth()+1,0).getDate();
    let count=0;
    for(let day=1;day<=total;day++) {
      if(ScheduleDate.shiftFor(new Date(this.statsMonth.getFullYear(),this.statsMonth.getMonth(),day),this.config).id===id) count++;
    }
    return count;
  }
  private statsAssignedDays(): number {
    const total=new Date(this.statsMonth.getFullYear(),this.statsMonth.getMonth()+1,0).getDate();
    let count=0;
    for(let day=1;day<=total;day++) {
      if(ScheduleDate.shiftFor(new Date(this.statsMonth.getFullYear(),this.statsMonth.getMonth(),day),this.config).id!=='none') count++;
    }
    return count;
  }
  private statsMinutes(): number {
    const total=new Date(this.statsMonth.getFullYear(),this.statsMonth.getMonth()+1,0).getDate();
    let minutes=0;
    for(let day=1;day<=total;day++) {
      const shift=ScheduleDate.shiftFor(new Date(this.statsMonth.getFullYear(),this.statsMonth.getMonth(),day),this.config);
      if(shift.id==='none') continue;
      const start=shift.startTime.split(':');
      const end=shift.endTime.split(':');
      if(start.length!==2 || end.length!==2) continue;
      const startMinute=Number(start[0])*60+Number(start[1]);
      const endMinute=Number(end[0])*60+Number(end[1]);
      if(!Number.isInteger(startMinute) || !Number.isInteger(endMinute) ||
        startMinute<0 || startMinute>=1440 || endMinute<0 || endMinute>=1440 ||
        startMinute===endMinute) continue;
      minutes+=(endMinute>startMinute?endMinute-startMinute:1440-startMinute+endMinute);
    }
    return minutes;
  }
  private statsOrderedShifts(): Shift[] {
    return this.config.shifts.filter((shift: Shift)=>this.statsCount(shift.id)>0)
      .sort((a: Shift,b: Shift)=>{
        const ai=this.config.cycleShiftIds.indexOf(a.id);
        const bi=this.config.cycleShiftIds.indexOf(b.id);
        return (ai<0?9999:ai)-(bi<0?9999:bi);
      });
  }
  private statsOverrides(): number {
    return this.config.overrides.filter((item: DayOverride)=>{
      const d=new Date(item.dateKey+'T00:00:00');
      return d.getFullYear()===this.statsMonth.getFullYear() &&
        d.getMonth()===this.statsMonth.getMonth();
    }).length;
  }
  private async addCycleShift(id: string): Promise<void> {
    this.config.cycleShiftIds.push(id);
    this.config=this.cloneConfig();
    await this.save();
  }
  private async removeCycleShift(index: number): Promise<void> {
    if(this.config.cycleShiftIds.length<=1) {
      promptAction.showToast({message:'循环至少需要一个班次'});
      return;
    }
    this.config.cycleShiftIds.splice(index,1);
    this.config=this.cloneConfig();
    await this.save();
  }
  private async updateDuration(value: string): Promise<void> {
    this.durationText=value;
    const n=parseInt(value);
    if(!Number.isNaN(n) && n>=1 && n<=3650) {
      this.config.cycleDaysLimit=n;
      this.config=this.cloneConfig();
      await this.save();
    } else if(value.length>0) {
      promptAction.showToast({message:'排班持续天数必须为 1～3650 天'});
      this.durationText=this.config.cycleDaysLimit.toString();
    }
  }
  private reminderConfig(id: string): ShiftReminderConfig {
    return this.config.reminders[id] ?? new ShiftReminderConfig();
  }
  private async saveReminderConfig(id: string, value: ShiftReminderConfig): Promise<void> {
    this.config.reminders[id]=value;
    this.config=this.cloneConfig();
    await this.save();
  }
  private openReminderEditor(id: string,isStart: boolean,index: number): void {
    const shift=this.config.shifts.find((item: Shift)=>item.id===id);
    if (shift === undefined || shift.startTime.length===0 || shift.endTime.length===0) {
      promptAction.showToast({message:'无时间班次不能设置上下班提醒'});
      return;
    }
    const config=this.reminderConfig(id);
    const values=isStart ? config.startMinutesBefore : config.endMinutesBefore;
    this.reminderShiftId=id;
    this.reminderIsStart=isStart;
    this.reminderEditIndex=index;
    this.reminderMinutesText=index>=0 && index<values.length ? values[index].toString() : '';
    this.showReminderEditor=true;
  }
  private async commitReminderEditor(): Promise<void> {
    const shift=this.config.shifts.find((item: Shift)=>item.id===this.reminderShiftId);
    if (shift === undefined || shift.startTime.length===0 || shift.endTime.length===0) {
      promptAction.showToast({message:'无时间班次不能设置上下班提醒'});
      this.showReminderEditor=false;
      return;
    }
    const value=parseInt(this.reminderMinutesText);
    if(Number.isNaN(value) || value<0 || value>1440 || !Number.isInteger(value)) {
      promptAction.showToast({message:'提前时间必须为 0～1440 分钟'});
      return;
    }
    const current=this.reminderConfig(this.reminderShiftId);
    const values=this.reminderIsStart ? [...current.startMinutesBefore] : [...current.endMinutesBefore];
    if(this.reminderEditIndex>=0 && this.reminderEditIndex<values.length) values[this.reminderEditIndex]=value;
    else values.push(value);
    const normalized=Array.from(new Set<number>(values)).sort((a:number,b:number)=>b-a);
    const updated=new ShiftReminderConfig();
    updated.startEnabled=current.startEnabled;
    updated.endEnabled=current.endEnabled;
    updated.startMinutesBefore=this.reminderIsStart ? normalized : [...current.startMinutesBefore];
    updated.endMinutesBefore=this.reminderIsStart ? [...current.endMinutesBefore] : normalized;
    updated.soundEnabled=current.soundEnabled;
    updated.vibrationEnabled=current.vibrationEnabled;
    await this.saveReminderConfig(this.reminderShiftId,updated);
    this.showReminderEditor=false;
  }
  private async removeReminderTime(id: string,isStart: boolean,index: number): Promise<void> {
    const shift=this.config.shifts.find((item: Shift)=>item.id===id);
    if (shift === undefined || shift.startTime.length===0 || shift.endTime.length===0) {
      promptAction.showToast({message:'无时间班次不能设置上下班提醒'});
      return;
    }
    const current=this.reminderConfig(id);
    const updated=new ShiftReminderConfig();
    updated.startEnabled=current.startEnabled;
    updated.endEnabled=current.endEnabled;
    updated.startMinutesBefore=[...current.startMinutesBefore];
    updated.endMinutesBefore=[...current.endMinutesBefore];
    if(isStart) updated.startMinutesBefore.splice(index,1);
    else updated.endMinutesBefore.splice(index,1);
    updated.soundEnabled=current.soundEnabled;
    updated.vibrationEnabled=current.vibrationEnabled;
    await this.saveReminderConfig(id,updated);
  }
  private validShiftTime(value: string): boolean {
    if(value.length===0) return true;
    if(!/^([01]?[0-9]|2[0-3]):[0-5][0-9]$/.test(value)) return false;
    const parts=value.split(':');
    return parts.length===2 && Number(parts[0])>=0 && Number(parts[0])<=23 &&
      Number(parts[1])>=0 && Number(parts[1])<=59;
  }
  private beginEditShift(s: Shift): void {
    this.editingShiftId=s.id;
    this.newShiftName=s.name;
    this.newStart=s.startTime;
    this.newEnd=s.endTime;
    this.newColor=s.color;
    this.showShiftEditor=true;
  }
  private async addShift(): Promise<void> {
    const name=this.newShiftName.trim();
    if(name.length===0) {
      promptAction.showToast({message:'请填写班次名称'});
      return;
    }
    const noTime=this.newStart.length===0 && this.newEnd.length===0;
    if(!this.validShiftTime(this.newStart) || !this.validShiftTime(this.newEnd) ||
      (!noTime && (this.newStart.length===0 || this.newEnd.length===0)) ||
      (!noTime && this.newStart===this.newEnd)) {
      promptAction.showToast({message:'班次时间格式无效；开始和结束时间不能相同'});
      return;
    }
    if(this.config.shifts.some((s:Shift)=>s.name===name && s.id!==this.editingShiftId)) {
      promptAction.showToast({message:'班次名称已存在'});
      return;
    }
    const isEditing=this.editingShiftId.length>0;
    if(isEditing) {
      const target=this.config.shifts.find((s:Shift)=>s.id===this.editingShiftId);
      if(target) {
        target.name=name;
        target.startTime=this.newStart;
        target.endTime=this.newEnd;
        target.color=this.newColor;
      }
    } else {
      const id='shift_'+new Date().getTime().toString();
      this.config.shifts.push(new Shift(id,name,this.newStart,this.newEnd,this.newColor));
    }
    this.config=this.cloneConfig();
    await this.save();
    this.newShiftName='';
    this.editingShiftId='';
    this.showShiftEditor=false;
    promptAction.showToast({message:isEditing?'班次已修改':'班次已添加'});
  }
  private async removeShift(id: string): Promise<void> {
    if(this.config.shifts.length<=1) {
      promptAction.showToast({message:'至少保留一个班次'});
      return;
    }
    const remaining=this.config.shifts.filter((s:Shift)=>s.id!==id);
    const replacementId=remaining[0].id;
    this.config.shifts=remaining;
    // Match Android: preserve the cycle length and each affected date by
    // redirecting references to the first remaining shift instead of dropping them.
    this.config.cycleShiftIds=this.config.cycleShiftIds.map((shiftId:string)=>
      shiftId===id ? replacementId : shiftId);
    this.config.overrides=this.config.overrides.map((item:DayOverride)=>
      item.shiftId===id ? new DayOverride(item.dateKey,replacementId) : item);
    delete this.config.reminders[id];
    this.config=this.cloneConfig();
    await this.save();
    promptAction.showToast({message:'班次已删除，原循环和单日调整已转到 '+remaining[0].name});
  }

  build() {
    Column() {
      Row() {
        Text('我的排班').fontSize(21).fontWeight(FontWeight.Bold).fontColor('#182230').layoutWeight(1)
        Button('📝 调整班次').height(30).fontSize(11).backgroundColor('#EDF2FA').fontColor('#344054')
          .onClick(()=>this.showDayShiftPicker=true)
        Button('设置循环班表').height(30).fontSize(11).margin({left:6}).backgroundColor('#3478F6').fontColor('#FFFFFF')
          .onClick(()=>this.showCycleSettings=!this.showCycleSettings)
      }.width('100%').padding({left:12,right:12,top:12,bottom:3})

      if(this.activeTab===0) {
        Scroll() {
          Column() {
            Row() {
              Text(this.monthLabel()).fontSize(17).fontWeight(FontWeight.Bold).fontColor('#182230')
              Blank()
              Button('‹').width(32).height(28).backgroundColor('#EDF2FA').fontColor('#344054')
                .onClick(()=>this.changeMonth(-1))
              Button('›').width(32).height(28).margin({left:8}).backgroundColor('#EDF2FA').fontColor('#344054')
                .onClick(()=>this.changeMonth(1))
            }.width('100%').padding({left:12,right:12,top:0,bottom:3})
            GridRow({columns:7}) {
              ForEach(this.weekdays,(w:string)=>{
                GridCol(){ Text(w).width('100%').textAlign(TextAlign.Center).fontSize(11).fontColor('#98A2B3') }
              },(w:string)=>w)
            }.padding({left:8,right:8,bottom:1})
            GridRow({columns:7}) {
              ForEach(this.dates(),(d:Date|null,i:number)=>{
                GridCol() {
                  if(d!==null) {
                    Column({space:0}) {
                      Row({space:3}) {
                        Text(d.getDate().toString()).width(27).height(this.compactCalendar?24:28).textAlign(TextAlign.Center)
                          .fontSize(this.dateFontSize).fontWeight(this.selectedKey()===ScheduleDate.key(d)?FontWeight.Bold:FontWeight.Medium)
                          .fontColor(this.selectedKey()===ScheduleDate.key(d)?'#FFFFFF':'#263445')
                          .borderRadius(15)
                          .backgroundColor(this.selectedKey()===ScheduleDate.key(d)?'#3478F6':Color.Transparent)
                        Column({space:0}) {
                          ForEach(this.lunar(d).split('').slice(0,3),(ch:string,index:number)=>{
                            Text(ch).fontSize(this.lunarFontSize).fontColor('#98A2B3').height(this.compactCalendar?7:8).textAlign(TextAlign.Center)
                          },(ch:string,index:number)=>index.toString())
                        }.justifyContent(FlexAlign.Center)
                      }.width('100%').height(this.compactCalendar?20:24).justifyContent(FlexAlign.Center)
                      Text(this.shift(d).name).width('100%').height(this.compactCalendar?16:20).textAlign(TextAlign.Center)
                        .fontSize(this.shiftFontSize).fontColor(this.shift(d).color).maxLines(2)
                    }.width('100%').height(this.compactCalendar?38:48).justifyContent(FlexAlign.Center)
                      .onClick(()=>this.selected=d as Date)
                      .gesture(LongPressGesture().onAction(()=>{this.selected=d as Date;this.showDayShiftPicker=true}))
                  } else { Column().height(this.compactCalendar?38:48) }
                }
              },(_:Date|null,i:number)=>i.toString())
            }.padding({left:8,right:8})
              .onTouch((event: TouchEvent) => {
                if (event.type === TouchType.Down && event.touches.length > 0) {
                  this.touchStartX = event.touches[0].screenX;
                } else if (event.type === TouchType.Up && event.changedTouches.length > 0) {
                  const delta = event.changedTouches[0].screenX - this.touchStartX;
                  if (Math.abs(delta) >= 60) {
                    this.changeMonth(delta < 0 ? 1 : -1);
                  }
                }
              })
            Divider().color('#E9EDF3').margin({left:20,right:20,top:8,bottom:12})
            Column({space:10}) {
              Row() {
                Text(this.selectedKey()).fontSize(16).fontWeight(FontWeight.Bold).fontColor('#182230')
                Blank()
                Text(this.lunar(this.selected)).fontSize(12).fontColor('#98A2B3')
              }
              Row() {
                Column({space:3}) {
                  Text(this.shift(this.selected).name).fontSize(19).fontWeight(FontWeight.Bold)
                    .fontColor(this.shift(this.selected).color)
                  Text(this.shift(this.selected).startTime.length>0?
                    this.shift(this.selected).startTime+' - '+this.shift(this.selected).endTime:'')
                    .fontSize(12).fontColor('#667085')
                }
                Blank()
                Button('📝 调整当天').backgroundColor('#3478F6').fontColor('#FFFFFF')
                  .onClick(()=>this.showDayShiftPicker=true)
              }
            }.padding(12).backgroundColor('#FFFFFF').borderRadius(14)
              .margin({left:12,right:12,top:1,bottom:5})
            Column({space:6}) {
              Text('本月统计').fontSize(16).fontWeight(FontWeight.Bold).fontColor('#182230')
              Flex({wrap:FlexWrap.Wrap}) {
                ForEach(this.orderedShifts(),(s:Shift)=>{
                  Column({space:4}) {
                    Text(s.name).width('100%').height(20).textAlign(TextAlign.Center).fontSize(8).fontColor(this.shiftContentColor(s.color)).backgroundColor(s.color).borderRadius(5)
                    Text(this.count(s)+' 天').fontSize(17).fontWeight(FontWeight.Bold).fontColor(s.color)
                  }.width(104).padding({left:5,right:5,top:5,bottom:5}).backgroundColor('#FFFFFF').borderRadius(10)
                },(s:Shift)=>s.id)
              }
              if(this.orderedShifts().length===0) {
                Text('本月暂无已排班日期').fontSize(11).fontColor('#98A2B3').width('100%').textAlign(TextAlign.Center)
              }
            }.padding({left:16,right:16,bottom:10})
            if(this.showCycleSettings) {
            Column({space:7}) {
              Row() {
                Row() {
                Text('循环班表设置').fontSize(16).fontWeight(FontWeight.Bold).fontColor('#182230')
                Blank()
                Text('起始日 '+this.config.anchorDate).fontSize(10).fontColor('#98A2B3')
              }
              Text('班次候选（点击添加）').fontSize(12).fontColor('#667085')
              Flex({wrap:FlexWrap.Wrap}) {
                ForEach(this.config.shifts,(s:Shift)=>{
                  Button('+ '+s.name).fontSize(12).height(32)
                    .backgroundColor(s.color+'22').fontColor(s.color)
                    .border({width:1,color:s.color+'66'})
                    .onClick(()=>this.addCycleShift(s.id))
                },(s:Shift)=>s.id)
              }
              Text('排列好的班表 · 点击右上角 × 删除').fontSize(12).fontWeight(FontWeight.Bold).fontColor('#344054')
              Flex({wrap:FlexWrap.Wrap}) {
                ForEach(this.config.cycleShiftIds,(id:string,index:number)=>{
                  const shift=this.config.shifts.find((s:Shift)=>s.id===id);
                  const tint=shift?.color??'#667085';
                  Stack({alignContent:Alignment.TopEnd}) {
                    Text((index+1).toString()+'. '+(shift?.name??'未知班次'))
                      .fontSize(12).fontColor(tint)
                      .padding({left:10,right:23,top:9,bottom:9})
                      .backgroundColor(tint+'22')
                      .border({width:1,color:tint+'88'})
                      .borderRadius(9)
                    Text('×').width(18).height(18).fontSize(12).fontWeight(FontWeight.Bold)
                      .fontColor(tint).textAlign(TextAlign.Center)
                      .backgroundColor(tint+'33').borderRadius(9)
                      .onClick(()=>this.removeCycleShift(index))
                  }
                },(id:string,index:number)=>index.toString())
              }
              if(this.config.cycleShiftIds.length===0) {
                Text('还没有添加班次').fontSize(11).fontColor('#98A2B3')
              }
              Row() {
                Text('排班持续天数').fontSize(13).fontColor('#344054')
                Blank()
                TextInput({text:this.durationText,placeholder:'365'})
                  .type(InputType.Number).width(90).height(38).backgroundColor('#F4F6F9')
                  .onChange((v:string)=>this.updateDuration(v))
                Text('天').fontSize(12).fontColor('#667085')
              }
              Text('例如设置 365 天，起始日期之后只生成 365 天排班；到期后显示“未排班”。')
                .fontSize(10).fontColor('#98A2B3')
            }.padding(12).backgroundColor('#FFFFFF').borderRadius(16)
              .margin({left:16,right:16,bottom:12})
            }
          }
        }.layoutWeight(1)
      } else if(this.activeTab===1) {
        Scroll() {
          Column({space:12}) {
            Row() {
              Text('班次管理').fontSize(20).fontWeight(FontWeight.Bold).fontColor('#182230')
              Blank()
              Button('＋ 添加班次').backgroundColor('#3478F6').fontColor('#FFFFFF')
                .onClick(()=>{
                  this.editingShiftId=''; this.newShiftName='';
                  this.newStart='08:00'; this.newEnd='20:00'; this.newColor=this.colors[0];
                  this.showShiftEditor=true;
                })
            }.width('100%')
            if(this.showShiftEditor) {
              Column({space:10}) {
                Text(this.editingShiftId.length>0?'编辑班次':'新建班次').fontSize(16).fontWeight(FontWeight.Bold)
                TextInput({placeholder:'班次名称，例如：早班',text:this.newShiftName})
                  .onChange((v:string)=>this.newShiftName=v)
                Row() {
                  Text('开始时间').fontSize(12).fontColor('#667085')
                  TextInput({text:this.newStart}).width(100).onChange((v:string)=>this.newStart=v)
                  Text('结束时间').fontSize(12).fontColor('#667085')
                  TextInput({text:this.newEnd}).width(100).onChange((v:string)=>this.newEnd=v)
                }
                Text('选择颜色').fontSize(12).fontColor('#667085')
                Flex({wrap:FlexWrap.Wrap}) {
                  ForEach(this.colors,(c:string)=>{
                    Circle().width(28).height(28).fill(c)
                      .border({width:this.newColor===c?3:0,color:'#243B53'})
                      .margin(4).onClick(()=>this.newColor=c)
                  },(c:string)=>c)
                }
                Row() {
                  Button('取消').backgroundColor('#EDF2FA').fontColor('#344054')
                    .onClick(()=>{this.showShiftEditor=false;this.editingShiftId='';})
                  Blank()
                  Button(this.editingShiftId.length>0?'保存修改':'保存班次').backgroundColor('#3478F6').fontColor('#FFFFFF')
                    .onClick(()=>this.addShift())
                }
              }.padding(16).backgroundColor('#FFFFFF').borderRadius(14)
            }
            ForEach(this.config.shifts,(s:Shift)=>{
              Row({space:12}) {
                Column().width(5).height(42).backgroundColor(s.color).borderRadius(3)
                Column({space:4}) {
                  Text(s.name).fontSize(16).fontWeight(FontWeight.Bold).fontColor('#182230')
                  Text(s.startTime.length>0?s.startTime+' - '+s.endTime:'休息日')
                    .fontSize(12).fontColor('#98A2B3')
                }
                Blank()
                Text(s.color).fontSize(10).fontColor('#98A2B3')
                Button('编辑').fontSize(11).height(30).backgroundColor('#EDF2FA').fontColor('#344054')
                  .onClick(()=>this.beginEditShift(s))
                Button('删除').fontSize(11).height(30).backgroundColor('#FFF0F0').fontColor('#D94848')
                  .onClick(()=>this.removeShift(s.id))
              }.padding(14).backgroundColor('#FFFFFF').borderRadius(12)
            },(s:Shift)=>s.id)
          }.padding(16)
        }.layoutWeight(1)
      } else if(this.activeTab===2) {
        Scroll() {
          Column({space:12}) {
            Text('排班提醒').fontSize(20).fontWeight(FontWeight.Bold).fontColor('#182230')
            Text('每个班次分别设置上班、下班提醒。提前时间可自由添加、修改和删除，0 表示到点提醒。')
              .fontSize(12).fontColor('#667085')
            Column({space:8}) {
              Text(this.reminderStatus).fontSize(11).fontColor('#B7791F')
              Button('启用 / 同步系统后台提醒').width('100%').height(38)
                .backgroundColor('#3478F6').fontColor('#FFFFFF')
                .onClick(()=>this.enableBackgroundReminders())
              Text('说明：手机/平板需获得华为代理提醒开放能力；声明权限不代表已获配额。系统最多管理 30 条近期提醒（此版本按 30 条保守调度），打开应用或修改排班时补充队列。系统代理提醒的声音与震动由系统控制，当前不能按班次分别关闭。')
                .fontSize(10).fontColor('#98A2B3')
            }.padding(12).backgroundColor('#FFFFFF').borderRadius(12)
            ForEach(this.config.shifts,(s:Shift)=>{
              const config=this.reminderConfig(s.id);
              const hasTime=s.startTime.length>0 && s.endTime.length>0;
              Column({space:9}) {
                Row() {
                  Text(s.name).fontSize(16).fontWeight(FontWeight.Bold).fontColor('#182230')
                  Blank()
                  Text(hasTime?s.startTime+' - '+s.endTime:'无时间班次')
                    .fontSize(10).fontColor('#98A2B3')
                }
                Row() {
                  Text('上班提醒').fontSize(13).fontColor('#344054')
                  Blank()
                  Toggle({type:ToggleType.Switch,isOn:config.startEnabled})
                    .enabled(hasTime)
                    .onChange((v:boolean)=>{
                      const next=new ShiftReminderConfig();
                      next.startEnabled=v; next.endEnabled=config.endEnabled;
                      next.startMinutesBefore=[...config.startMinutesBefore];
                      next.endMinutesBefore=[...config.endMinutesBefore];
                      next.soundEnabled=config.soundEnabled; next.vibrationEnabled=config.vibrationEnabled;
                      this.saveReminderConfig(s.id,next);
                    })
                }
                ForEach(config.startMinutesBefore,(minutes:number,index:number)=>{
                  Row() {
                    Text(minutes===0?'上班时提醒':'上班前 '+minutes+' 分钟').fontSize(12).fontColor('#475467')
                    Blank()
                    Button('修改').height(26).fontSize(10).enabled(hasTime).backgroundColor('#EDF2FA').fontColor('#344054')
                      .onClick(()=>this.openReminderEditor(s.id,true,index))
                    Button('删除').height(26).fontSize(10).enabled(hasTime).margin({left:5}).backgroundColor('#FFF0F0').fontColor('#D94848')
                      .onClick(()=>this.removeReminderTime(s.id,true,index))
                  }
                },(minutes:number,index:number)=>'start_'+index.toString())
                Button('＋ 添加上班提醒时间').height(30).fontSize(11).enabled(hasTime)
                  .backgroundColor('#EEF4FF').fontColor('#3478F6')
                  .onClick(()=>this.openReminderEditor(s.id,true,-1))
                Divider().color('#EEF1F5')
                Row() {
                  Text('下班提醒').fontSize(13).fontColor('#344054')
                  Blank()
                  Toggle({type:ToggleType.Switch,isOn:config.endEnabled})
                    .enabled(hasTime)
                    .onChange((v:boolean)=>{
                      const next=new ShiftReminderConfig();
                      next.startEnabled=config.startEnabled; next.endEnabled=v;
                      next.startMinutesBefore=[...config.startMinutesBefore];
                      next.endMinutesBefore=[...config.endMinutesBefore];
                      next.soundEnabled=config.soundEnabled; next.vibrationEnabled=config.vibrationEnabled;
                      this.saveReminderConfig(s.id,next);
                    })
                }
                ForEach(config.endMinutesBefore,(minutes:number,index:number)=>{
                  Row() {
                    Text(minutes===0?'下班时提醒':'下班前 '+minutes+' 分钟').fontSize(12).fontColor('#475467')
                    Blank()
                    Button('修改').height(26).fontSize(10).enabled(hasTime).backgroundColor('#EDF2FA').fontColor('#344054')
                      .onClick(()=>this.openReminderEditor(s.id,false,index))
                    Button('删除').height(26).fontSize(10).enabled(hasTime).margin({left:5}).backgroundColor('#FFF0F0').fontColor('#D94848')
                      .onClick(()=>this.removeReminderTime(s.id,false,index))
                  }
                },(minutes:number,index:number)=>'end_'+index.toString())
                Button('＋ 添加下班提醒时间').height(30).fontSize(11).enabled(hasTime)
                  .backgroundColor('#EEF4FF').fontColor('#3478F6')
                  .onClick(()=>this.openReminderEditor(s.id,false,-1))
                Divider().color('#EEF1F5')
                Text('声音与震动由鸿蒙系统代理提醒统一控制，当前无法按班次单独设置；请在系统通知设置中调整。')
                  .fontSize(10).fontColor('#98A2B3')
              }.padding(14).backgroundColor('#FFFFFF').borderRadius(14)
            },(s:Shift)=>s.id)
          }.padding(16)
        }.layoutWeight(1)
      } else if(this.activeTab===3) {
        Scroll() {
          Column({space:14}) {
            Text(this.statsMonthLabel()).fontSize(20).fontWeight(FontWeight.Bold).fontColor('#182230')
            Row() {
              Button('‹ 上月').fontSize(12).backgroundColor('#EDF2FA').fontColor('#344054')
                .onClick(()=>this.changeStatsMonth(-1))
              Blank()
              Button('下月 ›').fontSize(12).backgroundColor('#EDF2FA').fontColor('#344054')
                .onClick(()=>this.changeStatsMonth(1))
            }
            Column({space:5}) {
              Text('本月预计工时').fontSize(12).fontColor('#667085')
              Text(Math.floor(this.statsMinutes()/60).toString()+'小时'+(this.statsMinutes()%60).toString()+'分')
                .fontSize(26).fontWeight(FontWeight.Bold).fontColor('#182230')
              Text('按班次设置的开始和结束时间计算，跨夜班次按次日结束时间统计。')
                .fontSize(10).fontColor('#98A2B3')
            }.width('100%').padding(16).backgroundColor('#FFFFFF').borderRadius(14)
            Column({space:10}) {
              Text('班次分布').fontSize(16).fontWeight(FontWeight.Bold).fontColor('#182230')
              ForEach(this.statsOrderedShifts(),(s:Shift)=>{
                const count=this.statsCount(s.id);
                const days=this.statsAssignedDays();
                Row({space:8}) {
                  Column().width(5).height(32).backgroundColor(s.color).borderRadius(3)
                  Column({space:3}) {
                    Row() {
                      Text(s.name).fontSize(13).fontWeight(FontWeight.Medium).fontColor('#344054')
                      Blank()
                      Text(count.toString()+' 天 · '+Math.floor(count*100/days).toString()+'%')
                        .fontSize(11).fontColor('#667085')
                    }
                    Stack() {
                      Row().width('100%').height(6).backgroundColor('#EEF1F5').borderRadius(4)
                      Row().width((count*100/days).toString()+'%').height(6).backgroundColor(s.color).borderRadius(4)
                    }.width('100%').height(6)
                  }.layoutWeight(1)
                }
              },(s:Shift)=>s.id)
              if(this.statsOrderedShifts().length===0) {
                Text(this.statsCount('none')>0 ? '本月没有已排班日期' : '本月暂无班次分布数据')
                  .fontSize(12).fontColor('#98A2B3').width('100%').textAlign(TextAlign.Center)
                  .padding({top:12,bottom:12})
              }
              if(this.statsCount('none')>0) {
                Row() {
                  Text('未排班').fontSize(12).fontColor('#667085')
                  Blank()
                  Text(this.statsCount('none').toString()+' 天').fontSize(12).fontColor('#667085')
                }
              }
            }.width('100%').padding(14).backgroundColor('#FFFFFF').borderRadius(14)
            Row() {
              Column({space:4}) {
                Text('循环长度').fontSize(11).fontColor('#667085')
                Text(this.config.cycleShiftIds.length.toString()+' 天').fontSize(17).fontWeight(FontWeight.Bold)
              }.layoutWeight(1)
              Column({space:4}) {
                Text('本月单日调整').fontSize(11).fontColor('#667085')
                Text(this.statsOverrides().toString()+' 天').fontSize(17).fontWeight(FontWeight.Bold)
              }.layoutWeight(1)
              Column({space:4}) {
                Text('本月总天数').fontSize(11).fontColor('#667085')
                Text(new Date(this.statsMonth.getFullYear(),this.statsMonth.getMonth()+1,0).getDate().toString()+' 天')
                  .fontSize(17).fontWeight(FontWeight.Bold)
              }.layoutWeight(1)
            }.padding(14).backgroundColor('#FFFFFF').borderRadius(14)
          }.padding(16)
        }.layoutWeight(1)
      } else {
        Scroll() {
          Column({space:14}) {
            Text('我的').fontSize(22).fontWeight(FontWeight.Bold).fontColor('#182230')
            Column({space:10}) {
              Text('显示设置').fontSize(16).fontWeight(FontWeight.Bold).fontColor('#344054')
              Row() {
                Text('公历日期字体').fontSize(13).fontColor('#344054').layoutWeight(1)
                Text(this.dateFontSize.toString()).fontSize(12).fontColor('#667085')
              }
              Slider({ value: this.dateFontSize, min: 12, max: 28, step: 1, style: SliderStyle.OutSet })
                .onChange((value: number, mode: SliderChangeMode) => { this.dateFontSize = Math.round(value); if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) this.saveFontSize('date_font_size', value); })
              Row() {
                Text('农历字体').fontSize(13).fontColor('#344054').layoutWeight(1)
                Text(this.lunarFontSize.toString()).fontSize(12).fontColor('#667085')
              }
              Slider({ value: this.lunarFontSize, min: 8, max: 18, step: 1, style: SliderStyle.OutSet })
                .onChange((value: number, mode: SliderChangeMode) => { this.lunarFontSize = Math.round(value); if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) this.saveFontSize('lunar_font_size', value); })
              Row() {
                Text('班次字体').fontSize(13).fontColor('#344054').layoutWeight(1)
                Text(this.shiftFontSize.toString()).fontSize(12).fontColor('#667085')
              }
              Slider({ value: this.shiftFontSize, min: 8, max: 18, step: 1, style: SliderStyle.OutSet })
                .onChange((value: number, mode: SliderChangeMode) => { this.shiftFontSize = Math.round(value); if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) this.saveFontSize('shift_font_size', value); })
              Row() {
                Column({space:4}) {
                  Text('简洁月历').fontSize(14).fontColor('#344054')
                  Text('压缩月历日期格高度，让一屏显示更多内容').fontSize(11).fontColor('#98A2B3')
                }.layoutWeight(1)
                Button(this.compactCalendar?'已开启':'已关闭')
                  .backgroundColor(this.compactCalendar?'#3478F6':'#EDF2FA')
                  .fontColor(this.compactCalendar?'#FFFFFF':'#344054')
                  .onClick(()=>this.toggleCompactCalendar())
              }
            }.width('100%').padding(16).backgroundColor('#FFFFFF').borderRadius(14)
            Column({space:10}) {
              Text('数据管理').fontSize(16).fontWeight(FontWeight.Bold).fontColor('#344054')
              Text('支持将排班配置导出为 JSON 文本，复制到安全位置保存；在新设备粘贴后即可恢复。').fontSize(11).fontColor('#667085')
              Row({space:8}) {
                Button('生成备份').layoutWeight(1).backgroundColor('#3478F6').fontColor('#FFFFFF')
                  .onClick(()=>this.createBackup())
                Button('恢复备份').layoutWeight(1).backgroundColor('#EDF2FA').fontColor('#344054')
                  .onClick(()=>this.restoreBackup())
              }
              TextArea({text:this.backupText,placeholder:'点击“生成备份”导出，或在此粘贴之前保存的备份 JSON。'})
                .width('100%').height(170).onChange((value:string)=>this.backupText=value)
              if(this.backupMessage.length>0) Text(this.backupMessage).fontSize(11).fontColor('#667085')
              Text('备份包含循环、班次、单日调整和班次提醒配置；不包含系统提醒 ID、通知授权、农历缓存及设备显示偏好。恢复前会校验格式和版本，成功后自动重新同步后台提醒。')
                .fontSize(10).fontColor('#98A2B3')
            }.width('100%').padding(16).backgroundColor('#FFFFFF').borderRadius(14)
            Column({space:6}) {
              Text('版本与说明').fontSize(16).fontWeight(FontWeight.Bold).fontColor('#344054')
              Text('HarmonyOS 原生版 · 排班、单日调整、班次提醒与月度统计').fontSize(12).fontColor('#667085')
              Text('后台提醒受华为开放能力和系统通知设置限制。').fontSize(11).fontColor('#98A2B3')
            }.width('100%').padding(16).backgroundColor('#FFFFFF').borderRadius(14)
          }.padding(16)
        }.layoutWeight(1)
      }
      if(this.showDayShiftPicker) {
        Column({space:10}) {
          Text(this.selectedKey()+' · 替换当天班次').fontSize(16).fontWeight(FontWeight.Bold).fontColor('#182230')
          Text('只修改这一天，不影响后续循环排班').fontSize(12).fontColor('#98A2B3')
          ForEach(this.config.shifts,(s:Shift)=>{
            Row({space:10}) {
              Column().width(5).height(28).backgroundColor(s.color).borderRadius(3)
              Text(s.name).fontSize(14).fontColor('#344054')
              Blank()
              if(this.shift(this.selected).id===s.id) Text('当前').fontSize(11).fontColor('#3478F6')
            }.width('100%').padding(8).backgroundColor('#F5F7FA').borderRadius(8)
              .onClick(()=>this.replaceSelectedShift(s.id))
          },(s:Shift)=>s.id)
          Button('取消').width('100%').backgroundColor('#EDF2FA').fontColor('#344054')
            .onClick(()=>this.showDayShiftPicker=false)
        }.padding(18).width('86%').backgroundColor('#FFFFFF').borderRadius(16)
          .position({x:'7%',y:'25%'})
      }
      if(this.showReminderEditor) {
        Column({space:10}) {
          Text(this.reminderEditIndex<0?'添加提醒时间':'修改提醒时间')
            .fontSize(16).fontWeight(FontWeight.Bold).fontColor('#182230')
          Text(this.reminderIsStart?'上班前提前多少分钟提醒？':'下班前提前多少分钟提醒？')
            .fontSize(12).fontColor('#667085')
          TextInput({text:this.reminderMinutesText,placeholder:'0～1440'})
            .type(InputType.Number).width('100%').height(42)
            .onChange((v:string)=>this.reminderMinutesText=v)
          Text('0 表示到达上下班时间时提醒，最大 1440 分钟。')
            .fontSize(10).fontColor('#98A2B3')
          Row() {
            Button('取消').backgroundColor('#EDF2FA').fontColor('#344054')
              .onClick(()=>this.showReminderEditor=false)
            Blank()
            Button('保存').backgroundColor('#3478F6').fontColor('#FFFFFF')
              .onClick(()=>this.commitReminderEditor())
          }
        }.padding(18).width('86%').backgroundColor('#FFFFFF').borderRadius(16)
          .position({x:'7%',y:'25%'})
      }
      Row() {
        this.nav('排班',0,'▦')
        this.nav('班次',1,'◷')
        this.nav('提醒',2,'♧')
        this.nav('统计',3,'▥')
        this.nav('我的',4,'●')
      }.height(60).backgroundColor('#FFFFFF').border({width:{top:1},color:'#EEF1F5'})
    }.width('100%').height('100%').backgroundColor('#F5F7FA')
  }

  @Builder
  private nav(label:string,index:number,symbol:string) {
    Column({space:4}) {
      Text(symbol).fontSize(18).fontColor(this.activeTab===index?'#3478F6':'#98A2B3')
      Text(label).fontSize(10).fontColor(this.activeTab===index?'#3478F6':'#98A2B3')
    }.layoutWeight(1).height('100%').justifyContent(FlexAlign.Center)
      .onClick(()=>this.activeTab=index)
  }
}