import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { http } from '@kit.NetworkKit';
import { preferences } from '@kit.ArkData';

/** Hong Kong Observatory lunar date lookup and local cache. */
export class HkoLunarCalendar {
  static async load(context: common.UIAbilityContext): Promise<Record<string, string>> {
    let bundled: Record<string, string> = {};
    try {
      const bytes = await context.resourceManager.getRawFileContent('lunar_dates.json');
      bundled = JSON.parse(new util.TextDecoder().decode(bytes)) as Record<string, string>;
    } catch (_) {}
    try {
      const p = await preferences.getPreferences(context, { name: 'hko_lunar_cache' });
      const raw = await p.get('dates', '{}');
      if (typeof raw === 'string' && raw.length > 0) {
        return { ...bundled, ...(JSON.parse(raw) as Record<string, string>) };
      }
    } catch (_) {}
    return bundled;
  }

  static async fetchMonth(
    context: common.UIAbilityContext,
    month: Date,
    existing: Record<string, string>
  ): Promise<Record<string, string>> {
    const year = month.getFullYear();
    const currentYear = new Date().getFullYear();
    if (year < currentYear || year > currentYear + 2) return existing;
    const total = new Date(year, month.getMonth() + 1, 0).getDate();
    const updates: Record<string, string> = {};
    for (let start = 1; start <= total; start += 5) {
      const tasks: Promise<void>[] = [];
      for (let day = start; day <= Math.min(start + 4, total); day++) {
        tasks.push((async (): Promise<void> => {
          const date = year.toString() + '-' +
            (month.getMonth() + 1).toString().padStart(2, '0') + '-' +
            day.toString().padStart(2, '0');
          const client = http.createHttp();
          try {
            const response = await client.request(
              'https://data.weather.gov.hk/weatherAPI/opendata/lunardate.php?date=' + date,
              {
                method: http.RequestMethod.GET,
                expectDataType: http.HttpDataType.STRING,
                connectTimeout: 5000,
                readTimeout: 5000
              }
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
    if (Object.keys(updates).length === 0) return existing;
    const merged = { ...existing, ...updates };
    try {
      const p = await preferences.getPreferences(context, { name: 'hko_lunar_cache' });
      await p.put('dates', JSON.stringify(merged));
      await p.flush();
    } catch (_) {}
    return merged;
  }
}
