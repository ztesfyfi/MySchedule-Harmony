import { promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { DayOverride, ScheduleConfig, ScheduleDate, Shift } from '../model/ScheduleModel';
import { ScheduleStore } from '../service/ScheduleStore';
import { HkoLunarCalendar } from '../service/HkoLunarCalendar';
import { ReminderSettings, ShiftReminderConfig } from '../model/ReminderModel';
import { ReminderStore } from '../service/ReminderStore';
import { ScheduleMutationCoordinator } from '../service/ScheduleMutationCoordinator';
import { ReminderScheduler } from '../service/ReminderScheduler';
import { ScheduleBackupService, ScheduleBackupData } from '../service/ScheduleBackupService';

@Entry
@Component
struct Index {
  @State private month: Date = new Date();
  @State private selected: Date = new Date();
  @State private config: ScheduleConfig = new ScheduleConfig();
  @State private activeTab: number = 0;
  @State private showShiftEditor: boolean = false;
  @State private showDayShiftPicker: boolean = false;
  @State private showCycleSettings: boolean = true;
  @State private newShiftName: string = '';
  @State private newStart: string = '08:00';
  @State private newEnd: string = '20:00';
  @State private newColor: string = '#4F8EF7';
  @State private shiftEditorError: string = '';
  @State private durationText: string = '365';
  @State private touchStartX: number = 0;
  @State private calendarCellScale: number = 1;
  @State private lunarDates: Record<string, string> = {};
  @State private scheduleReadOnlyWarning: string = '';
  @State private reminderSettings: ReminderSettings = new ReminderSettings();
  @State private notificationGranted: boolean = false;
  @State private reminderStatus: string = '';
  @State private showReminderEditor: boolean = false;
  @State private isRestoringBackup: boolean = false;
  @State private reminderEditShiftId: string = '';
  @State private reminderEditStart: boolean = true;
  @State private reminderEditIndex: number = -1;
  @State private reminderMinutesText: string = '';
  @State private backupText: string = '';
  @State private backupMessage: string = '';
  private context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
  private weekdays: string[] = ['日','一','二','三','四','五','六'];
  private colors: string[] = this.createPalette();

  private createPalette(): string[] {
    const colors: string[] = [];
    for (let index = 0; index < 128; index++) {
      const hue = index * 360 / 128;
      const saturation = 0.78;
      const value = 0.92;
      const chroma = value * saturation;
      const x = chroma * (1 - Math.abs((hue / 60) % 2 - 1));
      const match = value - chroma;
      let red = 0;
      let green = 0;
      let blue = 0;
      if (hue < 60) { red = chroma; green = x; }
      else if (hue < 120) { red = x; green = chroma; }
      else if (hue < 180) { green = chroma; blue = x; }
      else if (hue < 240) { green = x; blue = chroma; }
      else if (hue < 300) { red = x; blue = chroma; }
      else { red = chroma; blue = x; }
      const toHex = (channel: number): string =>
        Math.round((channel + match) * 255).toString(16).padStart(2, '0').toUpperCase();
      colors.push('#' + toHex(red) + toHex(green) + toHex(blue));
    }
    return colors;
  }

  aboutToAppear(): void { this.initialize(); }
  private async initialize(): Promise<void> {
    await this.restore();
    try {
      this.reminderSettings = await ReminderStore.load(this.context);
    } catch (error) {
      this.reminderStatus = '提醒配置读取失败，已保留原数据：' + String(error);
    }
    this.notificationGranted = await ReminderScheduler.notificationEnabled();
    if (this.scheduleReadOnlyWarning.length === 0) {
      try {
        this.reminderStatus = await ReminderScheduler.reschedule(this.context, this.config);
        this.reminderSettings = await ReminderStore.load(this.context);
      } catch (error) {
        this.reminderStatus = '提醒初始化失败，排班数据未受影响：' + String(error);
      }
    }
    this.lunarDates = await HkoLunarCalendar.load(this.context);
    this.lunarDates = await HkoLunarCalendar.fetchMonth(this.context, this.month, this.lunarDates);
  }
  private async saveShiftReminder(shiftId: string, config: ShiftReminderConfig): Promise<void> {
    if (this.isRestoringBackup) {
      promptAction.showToast({ message: '备份恢复中，请稍后再修改提醒设置' });
      return;
    }
    const releaseMutation = await ScheduleMutationCoordinator.acquire();
    try {
    if (this.isRestoringBackup) {
      promptAction.showToast({ message: '备份恢复中，请稍后再修改提醒设置' });
      return;
    }
    const validIds = this.config.shifts.map((shift: Shift) => shift.id);
    try {
      await ReminderStore.save(this.context, shiftId, config.normalized(), validIds);
    } catch (error) {
      this.reminderStatus = '提醒设置保存失败，原配置未确认更改：' + String(error);
      promptAction.showToast({ message: this.reminderStatus });
      return;
    }

    let reloadWarning = '';
    try {
      this.reminderSettings = await ReminderStore.load(this.context);
    } catch (error) {
      // The write has already completed; do not misreport a subsequent read
      // failure as a failed save or revert the user's visible configuration.
      reloadWarning = '；配置已写入，但界面重新读取失败：' + String(error);
    }
    try {
      this.reminderStatus = await ReminderScheduler.reschedule(this.context, this.config);
    } catch (error) {
      this.reminderStatus = '提醒配置已保存，但系统后台提醒同步失败：' + String(error);
    }
    this.reminderStatus += reloadWarning;
    promptAction.showToast({ message: this.reminderStatus });
    } finally {
      releaseMutation();
    }
  }
  private async requestReminderPermission(): Promise<void> {
    if (this.isRestoringBackup) {
      promptAction.showToast({ message: '备份恢复中，请稍后再申请通知权限' });
      return;
    }
    try {
      await ReminderScheduler.requestNotificationPermission(this.context);
      this.notificationGranted = await ReminderScheduler.notificationEnabled();
      if (this.notificationGranted) {
        this.reminderStatus = await ReminderScheduler.reschedule(this.context, this.config);
      } else {
        this.reminderStatus = '通知权限仍未开启，请在系统设置中允许通知';
      }
    } catch (error) {
      this.notificationGranted = await ReminderScheduler.notificationEnabled();
      this.reminderStatus = '通知授权未完成：' + String(error);
    }
  }
  private async refreshReminderPermission(): Promise<void> {
    if (this.isRestoringBackup) return;
    const releaseMutation = await ScheduleMutationCoordinator.acquire();
    try {
      if (this.isRestoringBackup) return;
      this.notificationGranted = await ReminderScheduler.notificationEnabled();
      if (!this.notificationGranted) {
        this.reminderStatus = '通知未开启；若此前拒绝授权，请到系统设置的应用通知管理中手动开启';
        return;
      }
      try {
        this.reminderStatus = await ReminderScheduler.reschedule(this.context, this.config);
      } catch (error) {
        this.reminderStatus = '通知权限已开启，但系统后台提醒同步失败：' + String(error);
      }
    } finally {
      releaseMutation();
    }
  }
  private openReminderEditor(shiftId: string, isStart: boolean, index: number): void {
    const config = this.reminderSettings.forShift(shiftId);
    const values = isStart ? config.startMinutesBefore : config.endMinutesBefore;
    this.reminderEditShiftId = shiftId;
    this.reminderEditStart = isStart;
    this.reminderEditIndex = index;
    this.reminderMinutesText = index >= 0 && index < values.length ? values[index].toString() : '';
    this.showReminderEditor = true;
  }
  private async commitReminderMinute(): Promise<void> {
    if (this.isRestoringBackup) return;
    if (!/^\d{1,4}$/.test(this.reminderMinutesText)) {
      promptAction.showToast({ message: '请填写 0–1440 的提前分钟数' });
      return;
    }
    const minutes = Number(this.reminderMinutesText);
    if (!Number.isInteger(minutes) || minutes < 0 || minutes > 1440) {
      promptAction.showToast({ message: '提前分钟数必须在 0–1440 之间' });
      return;
    }
    const current = this.reminderSettings.forShift(this.reminderEditShiftId);
    const updated = new ShiftReminderConfig();
    updated.startEnabled = current.startEnabled;
    updated.endEnabled = current.endEnabled;
    updated.startMinutesBefore = [...current.startMinutesBefore];
    updated.endMinutesBefore = [...current.endMinutesBefore];
    updated.soundEnabled = current.soundEnabled;
    updated.vibrationEnabled = current.vibrationEnabled;
    const values = this.reminderEditStart ? updated.startMinutesBefore : updated.endMinutesBefore;
    if (this.reminderEditIndex >= 0 && this.reminderEditIndex < values.length) {
      values[this.reminderEditIndex] = minutes;
    } else {
      values.push(minutes);
    }
    const normalized = updated.normalized();
    this.showReminderEditor = false;
    await this.saveShiftReminder(this.reminderEditShiftId, normalized);
  }
  private async removeReminderMinute(shiftId: string, isStart: boolean, index: number): Promise<void> {
    if (this.isRestoringBackup) return;
    const current = this.reminderSettings.forShift(shiftId);
    const updated = new ShiftReminderConfig();
    updated.startEnabled = current.startEnabled;
    updated.endEnabled = current.endEnabled;
    updated.startMinutesBefore = [...current.startMinutesBefore];
    updated.endMinutesBefore = [...current.endMinutesBefore];
    updated.soundEnabled = current.soundEnabled;
    updated.vibrationEnabled = current.vibrationEnabled;
    const values = isStart ? updated.startMinutesBefore : updated.endMinutesBefore;
    if (index >= 0 && index < values.length) values.splice(index, 1);
    await this.saveShiftReminder(shiftId, updated.normalized());
  }
  private async toggleReminder(shiftId: string, isStart: boolean): Promise<void> {
    if (this.isRestoringBackup) return;
    const current = this.reminderSettings.forShift(shiftId);
    const updated = new ShiftReminderConfig();
    updated.startEnabled = isStart ? !current.startEnabled : current.startEnabled;
    updated.endEnabled = isStart ? current.endEnabled : !current.endEnabled;
    updated.startMinutesBefore = [...current.startMinutesBefore];
    updated.endMinutesBefore = [...current.endMinutesBefore];
    updated.soundEnabled = current.soundEnabled;
    updated.vibrationEnabled = current.vibrationEnabled;
    await this.saveShiftReminder(shiftId, updated.normalized());
  }
  private async changeMonth(offset: number): Promise<void> {
    this.month = new Date(this.month.getFullYear(), this.month.getMonth() + offset, 1);
    this.lunarDates = await HkoLunarCalendar.fetchMonth(this.context, this.month, this.lunarDates);
  }
  private isReminderSyncIncomplete(status: string): boolean {
    return status.includes('未能取消') ||
      status.includes('发布失败') ||
      status.includes('已暂停重新排程') ||
      status.includes('记录写入也失败') ||
      status.includes('通知权限未开启') ||
      status.includes('通知未开启') ||
      status.includes('另有 ');
  }

  private async createBackup(): Promise<void> {
    if (this.isRestoringBackup) {
      this.backupMessage = '备份恢复中，请稍后再生成备份。';
      return;
    }
    try {
      const settings = await ReminderStore.load(this.context);
      this.backupText = ScheduleBackupService.encode(this.config, settings);
      this.backupMessage = '备份已生成，包含排班、循环、单日调整和每班次提醒配置；不包含系统提醒 ID 与设备授权状态。';
    } catch (error) {
      this.backupMessage = '读取提醒配置失败，未生成不完整备份：' + String(error);
    }
  }

  private async restoreBackup(): Promise<void> {
    if (this.isRestoringBackup) return;
    if (this.scheduleReadOnlyWarning.length > 0) {
      this.backupMessage = '当前排班处于只读保护，不能恢复覆盖原数据。';
      return;
    }
    let decoded: ScheduleBackupData;
    try {
      decoded = ScheduleBackupService.decode(this.backupText);
    } catch (error) {
      this.backupMessage = '备份校验失败，原数据未更改：' + String(error);
      return;
    }
    this.isRestoringBackup = true;
    const releaseMutation = await ScheduleMutationCoordinator.acquire();
    // Block new foreground refills and wait for any already queued reminder
    // mutation before taking the rollback snapshot or writing restored data.
    await ReminderScheduler.beginBackupRestore();
    let previousSchedule: ScheduleConfig;
    let previousReminders: ReminderSettings;
    try {
      previousSchedule = this.cloneConfig();
      previousReminders = await ReminderStore.load(this.context);
    } catch (error) {
      ReminderScheduler.endBackupRestore();
      releaseMutation();
      this.isRestoringBackup = false;
      this.backupMessage = '读取当前数据失败，已取消恢复：' + String(error);
      return;
    }
    try {
      await ScheduleStore.save(this.context, decoded.schedule);
      const savedSchedule = await ScheduleStore.load(this.context);
      const validIds = savedSchedule.shifts.map((shift: Shift) => shift.id);
      await ReminderStore.replaceAll(this.context, decoded.reminders, validIds);
      this.config = savedSchedule;
      this.durationText = savedSchedule.cycleDaysLimit.toString();
      this.reminderSettings = await ReminderStore.load(this.context);
      try {
        this.reminderStatus = await ReminderScheduler.reschedule(this.context, this.config, true);
      } catch (error) {
        this.reminderStatus = '配置已恢复，但系统后台提醒同步失败：' + String(error);
      }
      const reminderSyncIncomplete = this.isReminderSyncIncomplete(this.reminderStatus);
      this.backupMessage = reminderSyncIncomplete
        ? '排班与提醒配置已恢复，但系统后台提醒未完整同步：' + this.reminderStatus
        : '排班与提醒配置恢复成功。' + this.reminderStatus;
      promptAction.showToast({
        message: reminderSyncIncomplete ? '备份配置已恢复，但后台提醒同步未完整完成' : '备份恢复完成'
      });
    } catch (error) {
      let rollbackScheduleOk = false;
      let rollbackRemindersOk = false;
      try {
        await ScheduleStore.save(this.context, previousSchedule);
        this.config = await ScheduleStore.load(this.context);
        this.durationText = this.config.cycleDaysLimit.toString();
        rollbackScheduleOk = true;
      } catch (_) {
        rollbackScheduleOk = false;
      }
      try {
        const oldIds = previousSchedule.shifts.map((shift: Shift) => shift.id);
        const rollbackReminders = new ReminderSettings();
        Object.keys(previousReminders.byShift).forEach((id: string) => {
          if (oldIds.includes(id)) rollbackReminders.byShift[id] = previousReminders.byShift[id].normalized();
        });
        await ReminderStore.replaceAll(this.context, rollbackReminders, oldIds);
        this.reminderSettings = await ReminderStore.load(this.context);
        rollbackRemindersOk = true;
      } catch (_) {
        rollbackRemindersOk = false;
      }
      if (rollbackScheduleOk && rollbackRemindersOk) {
        try {
          this.reminderStatus = await ReminderScheduler.reschedule(this.context, this.config, true);
          this.backupMessage = this.isReminderSyncIncomplete(this.reminderStatus)
            ? '恢复失败，排班与提醒配置已回滚，但系统提醒未完整恢复：' + this.reminderStatus
            : '恢复失败，排班与提醒配置已回滚；系统提醒状态：' + this.reminderStatus;
        } catch (rollbackError) {
          this.backupMessage = '恢复失败，配置已回滚，但原系统提醒同步失败：' + String(rollbackError);
        }
      } else {
        this.backupMessage = '恢复失败且回滚不完整（排班：' + (rollbackScheduleOk ? '成功' : '失败') +
          '，提醒：' + (rollbackRemindersOk ? '成功' : '失败') +
          '）。请勿清除应用数据，保留备份文本并立即重试。';
      }
      promptAction.showToast({ message: '备份恢复失败，已尝试回滚' });
    } finally {
      ReminderScheduler.endBackupRestore();
      releaseMutation();
      this.isRestoringBackup = false;
    }
  }

  private async restore(): Promise<void> {
    try {
      this.config = await ScheduleStore.load(this.context);
      this.durationText = this.config.cycleDaysLimit.toString();
      this.scheduleReadOnlyWarning = '';
    } catch (error) {
      this.scheduleReadOnlyWarning = '排班数据读取失败，已进入只读保护。请勿清除应用数据，保留现有数据并联系反馈。' + String(error);
    }
  }
  private async save(): Promise<void> {
    if (this.isRestoringBackup) {
      promptAction.showToast({ message: '备份恢复中，请稍后再修改排班' });
      return;
    }
    const releaseMutation = await ScheduleMutationCoordinator.acquire();
    try {
      if (this.isRestoringBackup) {
        promptAction.showToast({ message: '备份恢复中，请稍后再修改排班' });
        return;
      }
      if (this.scheduleReadOnlyWarning.length>0) {
        promptAction.showToast({message:'排班数据异常，当前为只读保护，未覆盖原数据'});
        return;
      }
      await ScheduleStore.save(this.context,this.config);
      try {
        this.reminderStatus = await ReminderScheduler.reschedule(this.context,this.config);
        this.reminderSettings = await ReminderStore.load(this.context);
      } catch (error) {
        this.reminderStatus = '排班已保存，但提醒更新失败：' + String(error);
      }
    } finally {
      releaseMutation();
    }
  }
  private cloneConfig(): ScheduleConfig {
    const c=new ScheduleConfig();
    c.anchorDate=this.config.anchorDate;
    c.cycleShiftIds=[...this.config.cycleShiftIds];
    c.cycleDaysLimit=this.config.cycleDaysLimit;
    c.shifts=this.config.shifts.map((s: Shift)=>new Shift(s.id,s.name,s.startTime,s.endTime,s.color));
    c.overrides=this.config.overrides.map((o: DayOverride)=>new DayOverride(o.dateKey,o.shiftId));
    return c;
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
    if (this.isRestoringBackup) return;
    if (!ScheduleDate.isWithinCycle(this.selected, this.config)) {
      promptAction.showToast({ message: '所选日期不在有效排班周期内，无法调整班次' });
      return;
    }
    if (id !== ScheduleDate.UNASSIGNED_SHIFT_ID &&
      !this.config.shifts.some((shift: Shift) => shift.id === id)) {
      promptAction.showToast({ message: '所选班次不存在，请刷新后重试' });
      return;
    }
    const key=this.selectedKey();
    const found=this.config.overrides.find((o: DayOverride)=>o.dateKey===key);
    if(found) found.shiftId=id;
    else this.config.overrides.push(new DayOverride(key,id));
    this.config=this.cloneConfig();
    await this.save();
    this.showDayShiftPicker=false;
    const name=id===ScheduleDate.UNASSIGNED_SHIFT_ID
      ? '未排班' : (this.config.shifts.find((s:Shift)=>s.id===id)?.name??'班次');
    promptAction.showToast({message:key+' 已单独调整为 '+name});
  }
  private async restoreSelectedCycle(): Promise<void> {
    if (this.isRestoringBackup) return;
    if (!ScheduleDate.isWithinCycle(this.selected, this.config)) {
      promptAction.showToast({ message: '所选日期不在有效排班周期内，无法调整班次' });
      return;
    }
    const key = this.selectedKey();
    const before = this.config.overrides.length;
    this.config.overrides = this.config.overrides.filter((item: DayOverride) => item.dateKey !== key);
    if (this.config.overrides.length === before) {
      promptAction.showToast({ message: '当天已按循环班表自动排班' });
      this.showDayShiftPicker = false;
      return;
    }
    this.config = this.cloneConfig();
    await this.save();
    this.showDayShiftPicker = false;
    promptAction.showToast({ message: key + ' 已恢复循环自动排班' });
  }
  private async nextShift(): Promise<void> {
    if (this.isRestoringBackup) return;
    if (!ScheduleDate.isWithinCycle(this.selected, this.config)) {
      promptAction.showToast({ message: '所选日期不在有效排班周期内，无法调整班次' });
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
  private monthlyWorkMinutes(): number {
    let total = 0;
    const days = new Date(this.month.getFullYear(), this.month.getMonth() + 1, 0).getDate();
    for (let day = 1; day <= days; day++) {
      const shift = this.shift(new Date(this.month.getFullYear(), this.month.getMonth(), day));
      if (shift.startTime.length === 0 || shift.endTime.length === 0) continue;
      const startParts = shift.startTime.split(':');
      const endParts = shift.endTime.split(':');
      if (startParts.length !== 2 || endParts.length !== 2) continue;
      const startHour = Number(startParts[0]);
      const startMinute = Number(startParts[1]);
      const endHour = Number(endParts[0]);
      const endMinute = Number(endParts[1]);
      if (![startHour, startMinute, endHour, endMinute].every((value: number) => Number.isInteger(value))) continue;
      if (startHour < 0 || startHour > 23 || endHour < 0 || endHour > 23 ||
        startMinute < 0 || startMinute > 59 || endMinute < 0 || endMinute > 59) continue;
      const start = startHour * 60 + startMinute;
      let duration = endHour * 60 + endMinute - start;
      if (duration < 0) duration += 1440;
      if (duration > 0) total += duration;
    }
    return total;
  }
  private workHoursLabel(): string {
    const minutes = this.monthlyWorkMinutes();
    return Math.floor(minutes / 60).toString() + ' 小时 ' + (minutes % 60).toString() + ' 分钟';
  }

  private count(shift: Shift): number {
    let n=0;
    const days=new Date(this.month.getFullYear(),this.month.getMonth()+1,0).getDate();
    for(let d=1;d<=days;d++){
      if(this.shift(new Date(this.month.getFullYear(),this.month.getMonth(),d)).id===shift.id) n++;
    }
    return n;
  }
  private async addCycleShift(id: string): Promise<void> {
    if (this.isRestoringBackup) return;
    this.config.cycleShiftIds.push(id);
    this.config=this.cloneConfig();
    await this.save();
  }
  private async removeCycleShift(index: number): Promise<void> {
    if (this.isRestoringBackup) return;
    if(this.config.cycleShiftIds.length<=1) {
      promptAction.showToast({message:'循环至少需要一个班次'});
      return;
    }
    this.config.cycleShiftIds.splice(index,1);
    this.config=this.cloneConfig();
    await this.save();
  }
  private async updateDuration(value: string): Promise<void> {
    if (this.isRestoringBackup) return;
    this.durationText=value;
    const n=parseInt(value);
    if(!Number.isNaN(n) && n>0 && n<=36500) {
      this.config.cycleDaysLimit=n;
      this.config=this.cloneConfig();
      await this.save();
    }
  }
  private beginEditShift(s: Shift): void {
    if (this.isRestoringBackup) return;
    this.shiftEditorError='';
    this.editingShiftId=s.id;
    this.newShiftName=s.name;
    this.newStart=s.startTime;
    this.newEnd=s.endTime;
    this.newColor=s.color;
    this.showShiftEditor=true;
  }
  private async addShift(): Promise<void> {
    if (this.isRestoringBackup) return;
    const name=this.newShiftName.trim();
    if(name.length===0) {
      promptAction.showToast({message:'请填写班次名称'});
      return;
    }
    if(this.config.shifts.some((s:Shift)=>s.name===name && s.id!==this.editingShiftId)) {
      promptAction.showToast({message:'班次名称已存在'});
      return;
    }
    const hasStart = this.newStart.trim().length > 0;
    const hasEnd = this.newEnd.trim().length > 0;
    const validTime = (value: string): boolean => /^([01]\d|2[0-3]):[0-5]\d$/.test(value);
    if (hasStart !== hasEnd || (hasStart && (!validTime(this.newStart) || !validTime(this.newEnd)))) {
      promptAction.showToast({message:'请填写有效的开始和结束时间'});
      return;
    }
    if (hasStart && this.newStart === this.newEnd) {
      this.shiftEditorError='开始和结束时间不能相同，请调整其中一个时间';
      promptAction.showToast({message:this.shiftEditorError});
      return;
    }
    this.shiftEditorError='';
    const isEditing=this.editingShiftId.length>0;
    if(isEditing) {
      const target=this.config.shifts.find((s:Shift)=>s.id===this.editingShiftId);
      if (!target) {
        this.shiftEditorError='正在编辑的班次已不存在，请刷新班次列表后重试';
        promptAction.showToast({message:this.shiftEditorError});
        this.editingShiftId='';
        return;
      }
      target.name=name;
      target.startTime=this.newStart;
      target.endTime=this.newEnd;
      target.color=this.newColor;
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
  private cloneReminderSettings(source: ReminderSettings): ReminderSettings {
    const copy = new ReminderSettings();
    Object.keys(source.byShift).forEach((shiftId: string) => {
      copy.byShift[shiftId] = source.byShift[shiftId].normalized();
    });
    return copy;
  }

  private async confirmRemoveShift(id: string): Promise<void> {
    if (this.isRestoringBackup) return;
    const target = this.config.shifts.find((shift: Shift) => shift.id === id);
    const others = this.config.shifts.filter((shift: Shift) => shift.id !== id);
    if (!target || others.length === 0) {
      promptAction.showToast({ message: '至少保留一个班次' });
      return;
    }
    const cycleCount = this.config.cycleShiftIds.filter((shiftId: string) => shiftId === id).length;
    const overrideCount = this.config.overrides.filter((item: DayOverride) => item.shiftId === id).length;
    const buttons = others.map((shift: Shift) => ({ text: '替换为 ' + shift.name, color: '#3478F6' }));
    buttons.push({ text: '取消', color: '#667085' });
    try {
      const result = await promptAction.showDialog({
        title: '删除“' + target.name + '”？',
        message: '该班次出现在 ' + cycleCount + ' 个循环位置和 ' + overrideCount +
          ' 条单日调整中。删除后这些记录将替换为所选班次。',
        buttons
      });
      if (result.index >= 0 && result.index < others.length) {
        await this.removeShift(id, others[result.index].id);
      }
    } catch (error) {
      promptAction.showToast({ message: '未能打开删除确认：' + String(error) });
    }
  }

  private async removeShift(id: string, replacementId: string): Promise<void> {
    if (this.isRestoringBackup) {
      promptAction.showToast({ message: '备份恢复中，请稍后再删除班次' });
      return;
    }
    const releaseMutation = await ScheduleMutationCoordinator.acquire();
    try {
    if (this.isRestoringBackup) {
      promptAction.showToast({ message: '备份恢复中，请稍后再删除班次' });
      return;
    }
    if (this.scheduleReadOnlyWarning.length > 0) {
      promptAction.showToast({ message: '排班数据处于只读保护，不能删除班次' });
      return;
    }
    if (this.config.shifts.length <= 1) {
      promptAction.showToast({ message: '至少保留一个班次' });
      return;
    }
    if (!this.config.shifts.some((shift: Shift) => shift.id === id)) {
      promptAction.showToast({ message: '班次不存在，请刷新后重试' });
      return;
    }

    let previousSchedule: ScheduleConfig;
    let previousReminders: ReminderSettings;
    try {
      previousSchedule = this.cloneConfig();
      previousReminders = await ReminderStore.load(this.context);
    } catch (error) {
      promptAction.showToast({ message: '读取当前数据失败，未删除班次：' + String(error) });
      return;
    }

    const remainingShifts = previousSchedule.shifts.filter((shift: Shift) => shift.id !== id);
    const replacement = remainingShifts.find((shift: Shift) => shift.id === replacementId);
    if (replacement === undefined) {
      promptAction.showToast({ message: '替代班次已不存在，请刷新后重试' });
      return;
    }
    const nextSchedule = new ScheduleConfig();
    nextSchedule.anchorDate = previousSchedule.anchorDate;
    nextSchedule.cycleDaysLimit = previousSchedule.cycleDaysLimit;
    nextSchedule.shifts = remainingShifts.map((shift: Shift) =>
      new Shift(shift.id, shift.name, shift.startTime, shift.endTime, shift.color));
    nextSchedule.cycleShiftIds = previousSchedule.cycleShiftIds.map((shiftId: string) =>
      shiftId === id ? replacementId : shiftId);
    nextSchedule.overrides = previousSchedule.overrides.map((item: DayOverride) =>
      new DayOverride(item.dateKey, item.shiftId === id ? replacementId : item.shiftId));

    const validIds = remainingShifts.map((shift: Shift) => shift.id);
    const nextReminders = new ReminderSettings();
    Object.keys(previousReminders.byShift).forEach((shiftId: string) => {
      if (shiftId !== id && validIds.includes(shiftId)) {
        nextReminders.byShift[shiftId] = previousReminders.byShift[shiftId].normalized();
      }
    });

    try {
      // Persist both domains before exposing the new in-memory state.
      await ScheduleStore.save(this.context, nextSchedule);
      await ReminderStore.replaceAll(this.context, nextReminders, validIds);
      this.config = await ScheduleStore.load(this.context);
      this.reminderSettings = this.cloneReminderSettings(nextReminders);
      this.durationText = this.config.cycleDaysLimit.toString();
      try {
        this.reminderStatus = await ReminderScheduler.reschedule(this.context, this.config);
        if (this.reminderStatus.includes('未能取消') ||
          this.reminderStatus.includes('发布失败') ||
          this.reminderStatus.includes('已暂停重新排程')) {
          throw new Error(this.reminderStatus);
        }
      } catch (error) {
        throw new Error('系统提醒未能完整切换到新排班：' + String(error));
      }
      if (this.editingShiftId === id) {
        this.editingShiftId = '';
        this.showShiftEditor = false;
        this.shiftEditorError = '';
        this.newShiftName = '';
      }
      promptAction.showToast({
        message: '班次已删除，相关循环和单日调整已转到「' + replacement.name +
          '」；提醒配置已清理。' + this.reminderStatus
      });
    } catch (error) {
      let scheduleRollbackOk = false;
      let reminderRollbackOk = false;
      try {
        await ScheduleStore.save(this.context, previousSchedule);
        this.config = await ScheduleStore.load(this.context);
        this.durationText = this.config.cycleDaysLimit.toString();
        scheduleRollbackOk = true;
      } catch (_) {
        scheduleRollbackOk = false;
      }
      try {
        const oldIds = previousSchedule.shifts.map((shift: Shift) => shift.id);
        const rollbackReminders = new ReminderSettings();
        Object.keys(previousReminders.byShift).forEach((shiftId: string) => {
          if (oldIds.includes(shiftId)) {
            rollbackReminders.byShift[shiftId] = previousReminders.byShift[shiftId].normalized();
          }
        });
        await ReminderStore.replaceAll(this.context, rollbackReminders, oldIds);
        this.reminderSettings = await ReminderStore.load(this.context);
        reminderRollbackOk = true;
      } catch (_) {
        reminderRollbackOk = false;
      }
      if (scheduleRollbackOk && reminderRollbackOk) {
        try {
          this.reminderStatus = await ReminderScheduler.reschedule(this.context, this.config);
          const reminderRestoreIncomplete =
            this.reminderStatus.includes('未能取消') ||
            this.reminderStatus.includes('发布失败') ||
            this.reminderStatus.includes('已暂停重新排程') ||
            this.reminderStatus.includes('记录写入也失败');
          promptAction.showToast({
            message: reminderRestoreIncomplete
              ? '排班和提醒配置已回滚，但系统提醒未能完整恢复：' + this.reminderStatus
              : '删除失败，班次与提醒配置已回滚。' + this.reminderStatus
          });
        } catch (rollbackError) {
          promptAction.showToast({
            message: '删除失败，配置已回滚，但原提醒恢复失败：' + String(rollbackError)
          });
        }
      } else {
        promptAction.showToast({
          message: '删除失败且回滚不完整（排班：' + (scheduleRollbackOk ? '成功' : '失败') +
            '，提醒：' + (reminderRollbackOk ? '成功' : '失败') +
            '）。请保留应用数据并导出可用备份。'
        });
      }
    }
    } finally {
      releaseMutation();
    }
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

      if(this.scheduleReadOnlyWarning.length>0) {
        Text(this.scheduleReadOnlyWarning).fontSize(12).fontColor('#B42318')
          .backgroundColor('#FEE4E2').padding(10).margin({left:12,right:12,bottom:6})
      }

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
                        Text(d.getDate().toString()).width(27).height(28).textAlign(TextAlign.Center)
                          .fontSize(Math.max(11, 15 * this.calendarCellScale))
                          .fontWeight(this.selectedKey()===ScheduleDate.key(d)?FontWeight.Bold:FontWeight.Medium)
                          .fontColor(this.selectedKey()===ScheduleDate.key(d)
                            ? '#FFFFFF'
                            : (d.getDay()===0 || d.getDay()===6 ? '#B42318' : '#263445'))
                          .borderRadius(15)
                          .backgroundColor(this.selectedKey()===ScheduleDate.key(d)?'#3478F6':Color.Transparent)
                        Column({space:0}) {
                          ForEach(this.lunar(d).split('').slice(0,3),(ch:string,index:number)=>{
                            Text(ch).fontSize(Math.max(8, 8 * this.calendarCellScale)).fontColor('#667085').height(8).textAlign(TextAlign.Center)
                          },(ch:string,index:number)=>index.toString())
                        }.justifyContent(FlexAlign.Center)
                      }.width('100%').height(24).justifyContent(FlexAlign.Center)
                      Text(this.shift(d).name).width('100%').height(20).textAlign(TextAlign.Center)
                        .fontSize(Math.max(8, 8 * this.calendarCellScale)).fontColor(this.shift(d).color).maxLines(2)
                    }.width('100%').height(48).justifyContent(FlexAlign.Center)
                      .backgroundColor(this.selectedKey()===ScheduleDate.key(d)
                        ? '#EAF1FF'
                        : (d.getDay()===0 || d.getDay()===6 ? '#FFF4F2' : Color.Transparent))
                      .border({width:this.selectedKey()===ScheduleDate.key(d)?1:0,color:'#3478F6'})
                      .borderRadius(7)
                      .onClick(()=>this.selected=d as Date)
                      .gesture(LongPressGesture().onAction(()=>{this.selected=d as Date;this.showDayShiftPicker=true}))
                  } else { Column().height(48) }
                }.onAreaChange((oldArea: Area, newArea: Area) => {
                  const width = Number(newArea.width);
                  if (width > 0) {
                    this.calendarCellScale = Math.min(1, Math.max(0.72, width / 44));
                  }
                })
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
              Row({space:8}) {
                ForEach(this.orderedShifts(),(s:Shift)=>{
                  Column({space:4}) {
                    Text(s.name).width('100%').height(20).textAlign(TextAlign.Center).fontSize(8).fontColor('#FFFFFF').backgroundColor(s.color).borderRadius(5)
                    Text(this.count(s)+' 天').fontSize(17).fontWeight(FontWeight.Bold).fontColor(s.color)
                  }.layoutWeight(1).padding({left:5,right:5,top:5,bottom:5}).backgroundColor('#FFFFFF').borderRadius(10)
                },(s:Shift)=>s.id)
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
                  this.shiftEditorError=''; this.editingShiftId=''; this.newShiftName='';
                  this.newStart='08:00'; this.newEnd='20:00'; this.newColor=this.colors[0];
                  this.showShiftEditor=true;
                })
            }.width('100%')
            if(this.showShiftEditor) {
              Column({space:10}) {
                Text(this.editingShiftId.length>0?'编辑班次':'新建班次').fontSize(16).fontWeight(FontWeight.Bold)
                TextInput({placeholder:'班次名称，例如：早班',text:this.newShiftName})
                  .onChange((v:string)=>{this.newShiftName=v;this.shiftEditorError='';})
                Row() {
                  Text('开始时间').fontSize(12).fontColor('#667085')
                  TextInput({text:this.newStart}).width(100).onChange((v:string)=>{this.newStart=v;this.shiftEditorError='';})
                  Text('结束时间').fontSize(12).fontColor('#667085')
                  TextInput({text:this.newEnd}).width(100).onChange((v:string)=>{this.newEnd=v;this.shiftEditorError='';})
                }
                if (this.shiftEditorError.length > 0) {
                  Text(this.shiftEditorError).fontSize(12).fontColor('#B42318')
                }
                Text('选择颜色（128 色） · 当前 '+this.newColor).fontSize(12).fontColor('#667085')
                Flex({wrap:FlexWrap.Wrap}) {
                  ForEach(this.colors,(c:string,index:number)=>{
                    Stack({alignContent:Alignment.Center}) {
                      Circle().width(24).height(24).fill(c)
                        .border({width:this.newColor===c?3:1,color:this.newColor===c?'#243B53':'#D0D5DD'})
                      if(this.newColor===c) {
                        Text('✓').fontSize(14).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
                      }
                    }.width(40).height(40)
                      .onClick(()=>this.newColor=c)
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
                  .onClick(()=>this.confirmRemoveShift(s.id))
              }.padding(14).backgroundColor('#FFFFFF').borderRadius(12)
            },(s:Shift)=>s.id)
          }.padding(16)
        }.layoutWeight(1)
      } else if (this.activeTab === 2) {
        Scroll() {
          Column({space:12}) {
            Text('排班提醒').fontSize(20).fontWeight(FontWeight.Bold).fontColor('#182230')
            Column({space:8}) {
              Text(this.notificationGranted ? '通知权限已开启' : '通知权限未开启')
                .fontSize(14).fontWeight(FontWeight.Bold)
                .fontColor(this.notificationGranted ? '#16803C' : '#B42318')
              Text('使用鸿蒙后台代理提醒，应用退出后由系统负责触发。系统最多保留 30 条有效提醒。若拒绝通知授权，请到系统设置中手动开启。')
                .fontSize(11).fontColor('#667085')
              if (!this.notificationGranted) {
                Button('申请通知权限').width('100%').backgroundColor('#3478F6').fontColor('#FFFFFF')
                  .onClick(()=>this.requestReminderPermission())
              } else {
                Button('刷新提醒状态').width('100%').backgroundColor('#EDF2FA').fontColor('#344054')
                  .onClick(()=>this.refreshReminderPermission())
              }
              Text(this.reminderStatus).fontSize(11).fontColor('#667085')
            }.width('100%').padding(14).backgroundColor('#FFFFFF').borderRadius(12)
            Text('每个班次分别设置上班和下班提醒。提前时间可设为 0–1440 分钟，0 表示到点提醒。')
              .fontSize(11).fontColor('#667085')
            ForEach(this.config.shifts,(s:Shift)=>{
              Column({space:8}) {
                Row() {
                  Column({space:3}) {
                    Text(s.name).fontSize(16).fontWeight(FontWeight.Bold).fontColor('#182230')
                    Text(s.startTime.length>0?s.startTime+' - '+s.endTime:'该班次没有上下班时间')
                      .fontSize(11).fontColor('#98A2B3')
                  }.layoutWeight(1)
                  Text(s.startTime.length>0?'可设置':'不可提醒')
                    .fontSize(10).fontColor(s.startTime.length>0?'#16803C':'#98A2B3')
                }
                if (s.startTime.length>0 && s.endTime.length>0) {
                  const reminder = this.reminderSettings.forShift(s.id);
                  Row() {
                    Text('上班提醒').fontSize(13).fontWeight(FontWeight.Medium).fontColor('#344054')
                    Blank()
                    Button(reminder.startEnabled?'已开启':'已关闭').height(28).fontSize(11)
                      .backgroundColor(reminder.startEnabled?'#E7F6EC':'#EDF2FA')
                      .fontColor(reminder.startEnabled?'#16803C':'#667085')
                      .onClick(()=>this.toggleReminder(s.id,true))
                  }
                  ForEach(reminder.startMinutesBefore,(minutes:number,index:number)=>{
                    Row() {
                      Text(minutes===0?'上班时提醒':'上班前 '+minutes.toString()+' 分钟')
                        .fontSize(12).fontColor('#344054').layoutWeight(1)
                      Button('修改').height(26).fontSize(10).backgroundColor('#EDF2FA').fontColor('#344054')
                        .onClick(()=>this.openReminderEditor(s.id,true,index))
                      Button('删除').height(26).fontSize(10).margin({left:5})
                        .backgroundColor('#FFF0F0').fontColor('#D94848')
                        .onClick(()=>this.removeReminderMinute(s.id,true,index))
                    }
                  },(minutes:number,index:number)=>index.toString())
                  Button('＋ 添加上班提醒时间').width('100%').height(30).fontSize(11)
                    .backgroundColor('#F2F6FF').fontColor('#3478F6')
                    .onClick(()=>this.openReminderEditor(s.id,true,-1))
                  Divider().color('#EEF1F5')
                  Row() {
                    Text('下班提醒').fontSize(13).fontWeight(FontWeight.Medium).fontColor('#344054')
                    Blank()
                    Button(reminder.endEnabled?'已开启':'已关闭').height(28).fontSize(11)
                      .backgroundColor(reminder.endEnabled?'#E7F6EC':'#EDF2FA')
                      .fontColor(reminder.endEnabled?'#16803C':'#667085')
                      .onClick(()=>this.toggleReminder(s.id,false))
                  }
                  ForEach(reminder.endMinutesBefore,(minutes:number,index:number)=>{
                    Row() {
                      Text(minutes===0?'下班时提醒':'下班前 '+minutes.toString()+' 分钟')
                        .fontSize(12).fontColor('#344054').layoutWeight(1)
                      Button('修改').height(26).fontSize(10).backgroundColor('#EDF2FA').fontColor('#344054')
                        .onClick(()=>this.openReminderEditor(s.id,false,index))
                      Button('删除').height(26).fontSize(10).margin({left:5})
                        .backgroundColor('#FFF0F0').fontColor('#D94848')
                        .onClick(()=>this.removeReminderMinute(s.id,false,index))
                    }
                  },(minutes:number,index:number)=>index.toString())
                  Button('＋ 添加下班提醒时间').width('100%').height(30).fontSize(11)
                    .backgroundColor('#F2F6FF').fontColor('#3478F6')
                    .onClick(()=>this.openReminderEditor(s.id,false,-1))
                  Divider().color('#EEF1F5')
                  Text('声音和震动由鸿蒙系统通知通道控制；当前后台代理提醒 API 不支持按班次独立设置这两项。')
                    .fontSize(10).fontColor('#98A2B3')
                    .fontSize(10).fontColor('#98A2B3')
                }
              }.width('100%').padding(14).backgroundColor('#FFFFFF').borderRadius(12)
            },(s:Shift)=>s.id)
            Text('提醒依据实际循环班表和单日调整计算；跨午夜班次的下班提醒按次日时间处理。')
              .fontSize(11).fontColor('#667085')
          }.padding(16)
        }.layoutWeight(1)
      } else if (this.activeTab === 3) {
        Scroll() {
          Column({space:14}) {
            Row() {
              Text('工时统计').fontSize(20).fontWeight(FontWeight.Bold).fontColor('#182230')
              Blank()
              Button('‹').width(32).height(28).backgroundColor('#EDF2FA').fontColor('#344054')
                .onClick(()=>this.changeMonth(-1))
              Button('›').width(32).height(28).margin({left:8}).backgroundColor('#EDF2FA').fontColor('#344054')
                .onClick(()=>this.changeMonth(1))
            }.width('100%')
            Text(this.monthLabel()).fontSize(14).fontColor('#667085')
            Column({space:6}) {
              Text('本月总工时').fontSize(12).fontColor('#667085')
              Text(this.workHoursLabel()).fontSize(25).fontWeight(FontWeight.Bold).fontColor('#3478F6')
              Text('跨午夜班次的全部工时归入排班开始日期，不按自然日拆分。')
                .fontSize(11).fontColor('#98A2B3')
            }.width('100%').padding(16).backgroundColor('#FFFFFF').borderRadius(14)
            Text('班次分布').fontSize(16).fontWeight(FontWeight.Bold).fontColor('#182230')
            ForEach(this.orderedShifts(),(s:Shift)=>{
              Row({space:10}) {
                Column().width(5).height(34).backgroundColor(s.color).borderRadius(3)
                Text(s.name).fontSize(14).fontColor('#344054').layoutWeight(1)
                Text(this.count(s).toString()+' 天').fontSize(14).fontWeight(FontWeight.Bold).fontColor(s.color)
              }.width('100%').padding(12).backgroundColor('#FFFFFF').borderRadius(10)
            },(s:Shift)=>s.id)
          }.padding(16)
        }.layoutWeight(1)
      } else {
        Scroll() {
          Column({space:14}) {
            Text('我的').fontSize(22).fontWeight(FontWeight.Bold).fontColor('#182230')
            Column({space:10}) {
              Text('数据备份与恢复').fontSize(16).fontWeight(FontWeight.Bold).fontColor('#344054')
              Text('备份包含排班、循环、单日调整和班次提醒设置；系统提醒 ID、通知授权及设备显示偏好不会迁移。')
                .fontSize(11).fontColor('#667085')
              Row({space:8}) {
                Button('生成备份').layoutWeight(1).backgroundColor('#3478F6').fontColor('#FFFFFF')
                  .onClick(()=>this.createBackup())
                Button('恢复备份').layoutWeight(1).backgroundColor('#EDF2FA').fontColor('#344054')
                  .onClick(()=>this.restoreBackup())
              }
              TextArea({ text: this.backupText, placeholder: '生成备份后复制保存；恢复时粘贴备份 JSON。' })
                .width('100%').height(170).onChange((value: string)=>this.backupText=value)
              if (this.backupMessage.length > 0) {
                Text(this.backupMessage).fontSize(11).fontColor('#667085')
              }
            }.width('100%').padding(16).backgroundColor('#FFFFFF').borderRadius(14)
            Text('鸿蒙原生排班 · 日历、班次、提醒与工时统计')
              .fontSize(11).fontColor('#98A2B3')
          }.padding(16)
        }.layoutWeight(1)
      }
      if (this.showReminderEditor) {
        Column({space:12}) {
          Text(this.reminderEditIndex < 0 ? '添加提醒时间' : '修改提醒时间')
            .fontSize(16).fontWeight(FontWeight.Bold).fontColor('#182230')
          Text(this.reminderEditStart?'上班前提前多少分钟提醒？':'下班前提前多少分钟提醒？')
            .fontSize(12).fontColor('#667085')
          TextInput({text:this.reminderMinutesText,placeholder:'0–1440'})
            .type(InputType.Number).width('100%')
            .onChange((value:string)=>this.reminderMinutesText=value)
          Text('填写 0 表示到达上下班时间时提醒，最大 1440 分钟。')
            .fontSize(10).fontColor('#98A2B3')
          Row() {
            Button('取消').backgroundColor('#EDF2FA').fontColor('#344054')
              .onClick(()=>this.showReminderEditor=false)
            Blank()
            Button('保存').backgroundColor('#3478F6').fontColor('#FFFFFF')
              .onClick(()=>this.commitReminderMinute())
          }
        }.padding(18).width('86%').backgroundColor('#FFFFFF').borderRadius(16)
          .position({x:'7%',y:'28%'})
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
          Row({space:10}) {
            Column().width(5).height(28).backgroundColor('#B8C0CC').borderRadius(3)
            Text('未排班').fontSize(14).fontColor('#344054')
            Blank()
            if(this.shift(this.selected).id===ScheduleDate.UNASSIGNED_SHIFT_ID) Text('当前').fontSize(11).fontColor('#3478F6')
          }.width('100%').padding(8).backgroundColor('#F5F7FA').borderRadius(8)
            .onClick(()=>this.replaceSelectedShift(ScheduleDate.UNASSIGNED_SHIFT_ID))
          Button('恢复循环自动排班').width('100%').backgroundColor('#EDF2FA').fontColor('#344054')
            .onClick(()=>this.restoreSelectedCycle())
          Button('取消').width('100%').backgroundColor('#EDF2FA').fontColor('#344054')
            .onClick(()=>this.showDayShiftPicker=false)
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