// 方案设置「复制到其它方案」（移植自安卓 settings/SchemeCopy.kt）：按组挑出源方案的生效值，
// 写进同类目标方案的覆盖层。照电脑版（wind-setting `scheme_copy.rs`）：
//
// - 一次性复制，不建立跟随关系；写入走 `scheme_form` apply，与目标方案默认相同的项由核心删掉，
//   所以复制后目标方案在这些组上的生效值与源方案一致。
// - 同类才能互相复制，全拼与双拼算同类（双拼专有项按清单的 schemes 滤掉）。
// - 辅助码不复制：每个方案配的字形码表各不相同。键盘自己的项（九宫格读法栏）不按方案存，也不复制。
// - 方案属性（整句开关、标点、命令短语）不在表单里，不复制。

import { flattenConfig } from './ConfigSnapshot';
import { ConfigException, RawValue, configErrorText, configValueOf } from './ItemValues';
import { GROUP_AUX } from './SchemeSettingsScreen';
import { SchemeFormIo, SchemeFormSet } from './SchemeFormValues';
import { SectionItems, SettingItem, SettingSource, SettingsManifestData } from './SettingsManifest';

export class CopyTarget {
  id: string;
  name: string;
  type: string;

  constructor(id: string, name: string, type: string) {
    this.id = id;
    this.name = name;
    this.type = type;
  }
}

/** 复制失败的一个目标：方案名与原因 */
export class CopyFailure {
  name: string;
  reason: string;

  constructor(name: string, reason: string) {
    this.name = name;
    this.reason = reason;
  }
}

export class CopyResult {
  copied: string[];
  failed: CopyFailure[];

  constructor(copied: string[], failed: CopyFailure[]) {
    this.copied = copied;
    this.failed = failed;
  }
}

/** 能互相复制的类：全拼、双拼同属拼音 */
export function schemeFamily(type: string): string {
  return type === 'shuangpin' ? 'pinyin' : type;
}

/** 源方案可复制的组（清单顺序）：组名 → 引擎项；辅助码组与键盘项除外 */
export function copyBlocks(type: string, manifest: SettingsManifestData): SectionItems[] {
  const out: SectionItems[] = [];
  for (const g of manifest.schemeGroups(type)) {
    if (g.name === GROUP_AUX) {
      continue;
    }
    const engineItems = g.items.filter((it: SettingItem) => it.source === SettingSource.ENGINE);
    if (engineItems.length > 0) {
      out.push(new SectionItems(g.name, engineItems));
    }
  }
  return out;
}

/** 写给 targetType 方案的项：items 里目标类型收、源方案有值的 */
export function copySets(items: SettingItem[], sourceEffective: Map<string, Object>, targetType: string,
  typeOf: (key: string) => string | null): SchemeFormSet[] {
  const out: SchemeFormSet[] = [];
  for (const item of items) {
    if (!item.schemes.includes(targetType)) {
      continue;
    }
    const v = sourceEffective.get(item.key);
    if (v === undefined) {
      continue;
    }
    out.push(new SchemeFormSet(item.key, configValueOf(typeOf(item.key), Array.isArray(v) ? RawValue.choice(v) : v)));
  }
  return out;
}

/** 读源方案最新的生效值，逐个写目标。一个目标失败不影响其它目标 */
export function copyToTargets(sourceId: string, items: SettingItem[], targets: CopyTarget[], io: SchemeFormIo,
  typeOf: (key: string) => string | null): CopyResult {
  const eff = flattenConfig(io.load(sourceId).effective);
  const copied: string[] = [];
  const failed: CopyFailure[] = [];
  for (const t of targets) {
    try {
      const sets = copySets(items, eff, t.type, typeOf);
      if (sets.length > 0) {
        io.apply(t.id, sets, []);
      }
      copied.push(t.name);
    } catch (e) {
      const err = e as Error;
      const reason = e instanceof ConfigException ? configErrorText(e) : (err.message.length > 0 ? err.message : err.toString());
      failed.push(new CopyFailure(t.name, reason));
    }
  }
  return new CopyResult(copied, failed);
}
