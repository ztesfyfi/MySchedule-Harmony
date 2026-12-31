export class ShiftReminderConfig {
  startEnabled: boolean = false;
  endEnabled: boolean = false;
  startMinutesBefore: number[] = [];
  endMinutesBefore: number[] = [];
  soundEnabled: boolean = true;
  vibrationEnabled: boolean = true;

  normalized(): ShiftReminderConfig {
    const value = new ShiftReminderConfig();
    value.startEnabled = this.startEnabled === true;
    value.endEnabled = this.endEnabled === true;
    value.startMinutesBefore = ShiftReminderConfig.normalizeMinutes(this.startMinutesBefore);
    value.endMinutesBefore = ShiftReminderConfig.normalizeMinutes(this.endMinutesBefore);
    value.soundEnabled = this.soundEnabled !== false;
    value.vibrationEnabled = this.vibrationEnabled !== false;
    return value;
  }

  static normalizeMinutes(values: number[]): number[] {
    if (!Array.isArray(values)) return [];
    const safe = values.filter((value: number) =>
      Number.isInteger(value) && value >= 0 && value <= 1440);
    return Array.from(new Set(safe)).sort((a: number, b: number) => b - a);
  }
}

export class ReminderSettings {
  byShift: Record<string, ShiftReminderConfig> = {};

  forShift(shiftId: string): ShiftReminderConfig {
    const config = this.byShift[shiftId];
    return config ? config.normalized() : new ShiftReminderConfig();
  }
}
