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
      return obj;
    } catch (_) { return new ScheduleConfig(); }
  }
  static async save(context: common.UIAbilityContext,c: ScheduleConfig): Promise<void> {
    const p=await preferences.getPreferences(context,{name:STORE});
    await p.put('config',JSON.stringify(c));
    await p.flush();
  }
}