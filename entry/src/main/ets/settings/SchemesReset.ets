// 「恢复所有方案设置」（移植自安卓 settings/SchemesReset.kt）：每个已装方案，表单里与方案默认不同的项
// 发 reset（覆盖层删键），再清自定义行为（标点 / 短语等）。扩展词库开关、导入的方案、词库都不动。
// 一个方案失败不影响其它方案。

import { flattenConfig, sameFlatValue } from './ConfigSnapshot';
import { SchemeFormIo } from './SchemeFormValues';

/**
 * 返回表单项有改动、被恢复了的方案数。resetBehavior 清某方案的自定义行为（标点 / 短语），
 * warn 记失败（安卓是 Log.w，失败只记录、不影响结果）。
 */
export function resetAllSchemes(ids: string[], io: SchemeFormIo, resetBehavior: (id: string) => void,
  warn: ((msg: string) => void) | null = null): number {
  let changed = 0;
  for (const id of ids) {
    try {
      const form = io.load(id);
      const eff = flattenConfig(form.effective);
      const def = flattenConfig(form.defaultValues);
      const keys: string[] = [];
      def.forEach((v: Object, k: string) => {
        if (!sameFlatValue(eff.get(k), v)) {
          keys.push(k);
        }
      });
      if (keys.length > 0) {
        io.apply(id, [], keys);
        changed++;
      }
    } catch (e) {
      if (warn !== null) {
        warn('恢复方案 ' + id + ' 的设置失败：' + (e as Error).message);
      }
    }
    try {
      resetBehavior(id);
    } catch (e) {
      if (warn !== null) {
        warn('恢复方案 ' + id + ' 的自定义行为失败：' + (e as Error).message);
      }
    }
  }
  return changed;
}
