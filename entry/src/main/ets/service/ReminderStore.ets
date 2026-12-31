import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { ReminderSettings, ShiftReminderConfig } from '../model/ReminderModel';

const STORE = 'shift_reminder_v1';
const CONFIG_KEY = 'shift_configs_v2';

export class ReminderStore {
  static async load(context: common.UIAbilityContext): Promise<ReminderSettings> {
    const settings = new ReminderSettings();
    const p = await preferences.getPreferences(context, { name: STORE });
    const raw = await p.get(CONFIG_KEY, '{}');
    if (typeof raw !== 'string' || raw.length === 0) {
      throw new Error('提醒配置存储类型或内容异常，原始数据已保留');
    }
    let parsed: Record<string, Object>;
    try {
      const decoded = JSON.parse(raw) as Object;
      if (decoded === null || typeof decoded !== 'object' || Array.isArray(decoded)) {
        throw new Error('提醒配置格式损坏，原始数据已保留');
      }
      parsed = decoded as Record<string, Object>;
    } catch (_) {
      // Abort the caller's write path; never replace malformed source data with defaults.
      throw new Error('提醒配置 JSON 损坏，原始数据已保留');
    }
    Object.keys(parsed).forEach((shiftId: string) => {
      if (shiftId.trim().length === 0) {
        throw new Error('提醒配置包含空班次 ID，原始数据已保留');
      }
      const item = parsed[shiftId];
      if (item === null || typeof item !== 'object' || Array.isArray(item)) {
        throw new Error('班次提醒配置格式异常：' + shiftId + '；原始数据已保留');
      }
      const values = item as Record<string, Object>;
      const booleanKeys = ['startEnabled', 'endEnabled', 'soundEnabled', 'vibrationEnabled'];
      booleanKeys.forEach((key: string) => {
        if (values[key] !== undefined && typeof values[key] !== 'boolean') {
          throw new Error('提醒配置字段类型异常：' + key + '；原始数据已保留');
        }
      });
      const config = new ShiftReminderConfig();
      config.startEnabled = values['startEnabled'] === true;
      config.endEnabled = values['endEnabled'] === true;
      config.soundEnabled = values['soundEnabled'] !== false;
      config.vibrationEnabled = values['vibrationEnabled'] !== false;
      config.startMinutesBefore = ReminderStore.readMinutesStrict(values['startMinutesBefore'], 'startMinutesBefore');
      config.endMinutesBefore = ReminderStore.readMinutesStrict(values['endMinutesBefore'], 'endMinutesBefore');
      settings.byShift[shiftId] = config.normalized();
    });
    return settings;
  }

  private static readMinutesStrict(value: Object | undefined, field: string): number[] {
    if (value === undefined) return [];
    if (!Array.isArray(value) || value.some((minute: Object) =>
      typeof minute !== 'number' || !Number.isInteger(minute) || minute < 0 || minute > 1440)) {
      throw new Error('提醒配置分钟列表异常：' + field + '；原始数据已保留');
    }
    return ReminderModelMinutes(value as number[]);
  }

  static async save(
    context: common.UIAbilityContext,
    shiftId: string,
    config: ShiftReminderConfig,
    validShiftIds: string[]
  ): Promise<void> {
    if (shiftId.trim().length === 0 || !validShiftIds.includes(shiftId)) {
      throw new Error('班次 ID 无效，提醒设置未保存');
    }
    const settings = await ReminderStore.load(context);
    settings.byShift[shiftId] = config.normalized();
    await ReminderStore.write(context, settings, validShiftIds);
  }

  static async retainShiftIds(
    context: common.UIAbilityContext,
    validShiftIds: string[]
  ): Promise<void> {
    const settings = await ReminderStore.load(context);
    const retained: Record<string, ShiftReminderConfig> = {};
    Object.keys(settings.byShift).forEach((id: string) => {
      if (validShiftIds.includes(id)) retained[id] = settings.byShift[id].normalized();
    });
    settings.byShift = retained;
    await ReminderStore.write(context, settings, validShiftIds);
  }

  private static async write(
    context: common.UIAbilityContext,
    settings: ReminderSettings,
    validShiftIds: string[]
  ): Promise<void> {
    const safe: Record<string, ShiftReminderConfig> = {};
    Object.keys(settings.byShift).forEach((id: string) => {
      if (validShiftIds.includes(id) && id.trim().length > 0) {
        safe[id] = settings.byShift[id].normalized();
      }
    });
    const p = await preferences.getPreferences(context, { name: STORE });
    await p.put(CONFIG_KEY, JSON.stringify(safe));
    await p.flush();
  }
}

function ReminderModelMinutes(values: number[]): number[] {
  return values.filter((value: number) =>
    Number.isInteger(value) && value >= 0 && value <= 1440)
    .filter((value: number, index: number, all: number[]) => all.indexOf(value) === index)
    .sort((a: number, b: number) => b - a);
}
