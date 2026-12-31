import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { ReminderSettings, ShiftReminderConfig } from '../model/ReminderModel';

const STORE = 'shift_reminder_v1';
const CONFIG_KEY = 'shift_configs_v2';

export class ReminderStore {
  // Serialize read-modify-write operations. Concurrent edits to different shifts
  // must not overwrite each other's preferences with stale snapshots.
  private static writeQueue: Promise<void> = Promise.resolve();

  private static enqueueWrite(operation: () => Promise<void>): Promise<void> {
    const run = ReminderStore.writeQueue.then(() => operation());
    ReminderStore.writeQueue = run.then(() => undefined, () => undefined);
    return run;
  }

  static async load(context: common.UIAbilityContext): Promise<ReminderSettings> {
    const settings = new ReminderSettings();
    const p = await preferences.getPreferences(context, { name: STORE });
    const raw = await p.get(CONFIG_KEY, '{}');
    if (typeof raw !== 'string' || raw.length === 0) {
      throw new Error('提醒配置存储类型异常，原始数据已保留');
    }
    let parsed: Record<string, Object>;
    try {
      const decoded = JSON.parse(raw) as Object;
      if (decoded === null || typeof decoded !== 'object' || Array.isArray(decoded)) {
        throw new Error('invalid reminder object');
      }
      parsed = decoded as Record<string, Object>;
    } catch (_) {
      throw new Error('提醒配置 JSON/结构损坏，原始数据已保留');
    }
    Object.keys(parsed).forEach((shiftId: string) => {
      if (shiftId.trim().length === 0) throw new Error('提醒配置包含空班次 ID，原始数据已保留');
      const item = parsed[shiftId];
      if (item === null || typeof item !== 'object' || Array.isArray(item)) {
        throw new Error('班次提醒配置结构异常，原始数据已保留：' + shiftId);
      }
      const values = item as Record<string, Object>;
      const booleanKeys: string[] = ['startEnabled', 'endEnabled', 'soundEnabled', 'vibrationEnabled'];
      booleanKeys.forEach((key: string) => {
        if (values[key] !== undefined && typeof values[key] !== 'boolean') {
          throw new Error('提醒开关类型异常，原始数据已保留：' + shiftId);
        }
      });
      const config = new ShiftReminderConfig();
      config.startEnabled = values['startEnabled'] === true;
      config.endEnabled = values['endEnabled'] === true;
      config.soundEnabled = values['soundEnabled'] !== false;
      config.vibrationEnabled = values['vibrationEnabled'] !== false;
      config.startMinutesBefore = ReminderStore.readMinutes(values['startMinutesBefore']);
      config.endMinutesBefore = ReminderStore.readMinutes(values['endMinutesBefore']);
      settings.byShift[shiftId] = config.normalized();
    });
    return settings;
  }

  private static readMinutes(value: Object): number[] {
    if (value === undefined) return [];
    if (!Array.isArray(value)) throw new Error('提醒提前时间列表格式异常，原始数据已保留');
    const values = value as Object[];
    const result: number[] = [];
    values.forEach((item: Object) => {
      if (typeof item !== 'number' || !Number.isInteger(item) || item < 0 || item > 1440) {
        throw new Error('提醒提前分钟数无效，原始数据已保留');
      }
      result.push(item as number);
    });
    return ReminderModelMinutes(result);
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
    return ReminderStore.enqueueWrite(async (): Promise<void> => {
      const settings = await ReminderStore.load(context);
      settings.byShift[shiftId] = config.normalized();
      await ReminderStore.write(context, settings, validShiftIds);
    });
  }

  static async retainShiftIds(
    context: common.UIAbilityContext,
    validShiftIds: string[]
  ): Promise<void> {
    return ReminderStore.enqueueWrite(async (): Promise<void> => {
      const settings = await ReminderStore.load(context);
      const retained: Record<string, ShiftReminderConfig> = {};
      Object.keys(settings.byShift).forEach((id: string) => {
        if (validShiftIds.includes(id)) retained[id] = settings.byShift[id].normalized();
      });
      settings.byShift = retained;
      await ReminderStore.write(context, settings, validShiftIds);
    });
  }

  static async replaceAll(
    context: common.UIAbilityContext,
    settings: ReminderSettings,
    validShiftIds: string[]
  ): Promise<void> {
    return ReminderStore.enqueueWrite(async (): Promise<void> => {
      const allowed = new Set<string>(validShiftIds);
      const safe: Record<string, ShiftReminderConfig> = {};
      Object.keys(settings.byShift).forEach((id: string) => {
        if (id.trim().length === 0 || !allowed.has(id)) {
          throw new Error('备份包含无效班次提醒 ID，未写入提醒配置');
        }
        const config = settings.byShift[id];
        if (config === null || typeof config !== 'object') {
          throw new Error('备份包含无效提醒配置，未写入提醒配置');
        }
        safe[id] = config.normalized();
      });
      const p = await preferences.getPreferences(context, { name: STORE });
      await p.put(CONFIG_KEY, JSON.stringify(safe));
      await p.flush();
    });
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
