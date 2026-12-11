// 方案设置页的数据模型（移植自安卓 settings/SchemeSettingsScreen.kt 的纯函数部分）。
//
// 第一屏是方案信息与分组入口，每组一个子页，组内项直接列出、不折叠。设计见安卓仓
// docs/superpowers/specs/2026-11-25-scheme-settings-mobile-design.md。
// 页面本身、SchemeData 装载（读核心）、groupSummary / resetScope（依赖装载后的页面状态）、
// 九宫格组页留给 UI 层；这里只放分组、总开关、「恢复默认」覆盖范围、预设行这些纯逻辑。

import { ItemValues, valueToString } from './ItemValues';
import {
  BEHAVIOR_ROWS, KEY_AUX_ENABLED, KEY_AUX_FILES, KEY_SENTENCE, KEY_SHUANGPIN_LAYOUT, KEY_SPLIT, SchemaSettingItem,
} from './SchemaDetailSection';
import { SectionItems, SettingItem, SettingsManifestData } from './SettingsManifest';

/** 方案设置页里一组的种类 */
export enum SchemeGroupKind {
  /** 清单表单项 */
  FORM,

  /** 九宫格键盘布局（全拼 / 纯字母双拼） */
  T9,

  /** 辅助码：表单项 + 来源下拉 */
  AUX,

  /** 扩展词库开关 */
  DICTS,

  /** 自定义行为：标点、命令短语 */
  BEHAVIOR,

  /** 码表整句输入（实验） */
  SENTENCE,

  /** 码表逆切分输入（实验）：一个开关 */
  SPLIT,

  /** 混输的成员方案入口 */
  MEMBERS,
}

/** 方案设置页里的一组 */
export class SchemeGroup {
  name: string;
  kind: SchemeGroupKind;
  items: SettingItem[];

  constructor(name: string, kind: SchemeGroupKind, items: SettingItem[] = []) {
    this.name = name;
    this.kind = kind;
    this.items = items;
  }
}

export const GROUP_T9: string = '九宫格键盘';
export const GROUP_AUX: string = '辅助码';

/** 双拼布局画在这一组的顶上 */
const GROUP_BASIC: string = '基本';
const GROUP_DICTS: string = '扩展词库';
const GROUP_BEHAVIOR: string = '自定义行为';
export const GROUP_SENTENCE: string = '整句输入（实验性）';
export const GROUP_SPLIT: string = '切分输入（实验性）';
const GROUP_MEMBERS: string = '成员方案';

function itemsOfGroup(groups: SectionItems[], name: string): SettingItem[] {
  for (const g of groups) {
    if (g.name === name) {
      return g.items;
    }
  }
  return [];
}

/**
 * 某方案的分组，按设计 §4.1 的顺序：清单分组（拼音的「九宫格键盘」插在「基本」之后），再是代码画的
 * 辅助码 / 整句 / 扩展词库 / 自定义行为 / 成员方案。辅助码只在核心判定可用（props 里有开关）时出现。
 */
export function schemeGroups(engineType: string, manifest: SettingsManifestData, props: SchemaSettingItem[],
  t9Capable: boolean, hasDicts: boolean, hasMembers: boolean): SchemeGroup[] {
  const auxUsable = props.some((p: SchemaSettingItem) => p.key === KEY_AUX_ENABLED);
  const out: SchemeGroup[] = [];
  const manifestGroups = manifest.schemeGroups(engineType);
  for (const g of manifestGroups) {
    if (g.name === GROUP_AUX) {
      if (auxUsable) {
        out.push(new SchemeGroup(g.name, SchemeGroupKind.AUX, g.items));
      }
    } else if (g.name === GROUP_T9) {
      // 清单里九宫格组只有随开关显示的项（全拼的读法栏）；组本身由代码定位在「基本」之后
    } else if (g.name === GROUP_SENTENCE) {
      // 整句的调参项挂在代码画的整句组里（开关是方案属性，不在清单）
    } else {
      out.push(new SchemeGroup(g.name, SchemeGroupKind.FORM, g.items));
    }
    if (out.length === 1 && t9Capable && !out.some((x: SchemeGroup) => x.kind === SchemeGroupKind.T9)) {
      out.push(new SchemeGroup(GROUP_T9, SchemeGroupKind.T9, itemsOfGroup(manifestGroups, GROUP_T9)));
    }
  }
  if (props.some((p: SchemaSettingItem) => p.key === KEY_SENTENCE)) {
    out.push(new SchemeGroup(GROUP_SENTENCE, SchemeGroupKind.SENTENCE, itemsOfGroup(manifestGroups, GROUP_SENTENCE)));
  }
  if (props.some((p: SchemaSettingItem) => p.key === KEY_SPLIT)) {
    out.push(new SchemeGroup(GROUP_SPLIT, SchemeGroupKind.SPLIT));
  }
  if (hasDicts) {
    out.push(new SchemeGroup(GROUP_DICTS, SchemeGroupKind.DICTS));
  }
  if (props.some((p: SchemaSettingItem) => BEHAVIOR_ROWS.has(p.key))) {
    out.push(new SchemeGroup(GROUP_BEHAVIOR, SchemeGroupKind.BEHAVIOR));
  }
  if (hasMembers) {
    out.push(new SchemeGroup(GROUP_MEMBERS, SchemeGroupKind.MEMBERS));
  }
  return out;
}

/** 这些组没有「恢复默认」：九宫格开关是键盘配置、扩展词库与成员方案不是可恢复的设置 */
export function groupResettable(name: string): boolean {
  return name !== GROUP_T9 && name !== GROUP_DICTS && name !== GROUP_MEMBERS;
}

/** 一组「恢复默认」顺带恢复的方案属性（不在清单表单里、画在这组页上的那几行） */
export function groupPropKeys(g: SchemeGroup): Set<string> {
  if (g.kind === SchemeGroupKind.FORM) {
    return g.name === GROUP_BASIC ? new Set<string>([KEY_SHUANGPIN_LAYOUT]) : new Set<string>();
  }
  if (g.kind === SchemeGroupKind.AUX) {
    return new Set<string>([KEY_AUX_FILES]);
  }
  if (g.kind === SchemeGroupKind.SENTENCE) {
    return new Set<string>([KEY_SENTENCE]);
  }
  if (g.kind === SchemeGroupKind.SPLIT) {
    return new Set<string>([KEY_SPLIT]);
  }
  if (g.kind === SchemeGroupKind.BEHAVIOR) {
    return new Set<string>(Array.from(BEHAVIOR_ROWS.keys()));
  }
  return new Set<string>();
}

/** 组的总开关：打头的开关项，且组里有别的项随它显隐（调频、自动学习、英文候选……） */
export function groupMaster(items: SettingItem[]): SettingItem | null {
  if (items.length === 0) {
    return null;
  }
  const head = items[0];
  if (head.type === 'toggle' && items.some((it: SettingItem) => it.enabledWhen === head.key)) {
    return head;
  }
  return null;
}

/** 表单里辅助码总开关的键（`engine.aux_code.enabled` 的别名） */
export const AUX_FORM_ENABLED: string = 'schema.pinyin.aux_code.enabled';

/** 「恢复默认」的范围：要恢复的表单项、方案属性键，以及改过的项数与确认文案 */
export class ResetScope {
  items: SettingItem[];
  propKeys: string[];
  count: number;
  wholeScheme: boolean;
  message: string;

  constructor(items: SettingItem[], propKeys: string[], count: number, wholeScheme: boolean, message: string) {
    this.items = items;
    this.propKeys = propKeys;
    this.count = count;
    this.wholeScheme = wholeScheme;
    this.message = message;
  }
}

/**
 * 「恢复默认」的范围（安卓的 resetScope，把装载后的 SchemeData 拆成参数）：group 为 null = 整个方案，
 * 否则只恢复该组。overriddenProps 是方案属性里用户覆盖过的键。
 */
export function resetScope(engineType: string, manifest: SettingsManifestData, props: SchemaSettingItem[],
  t9Capable: boolean, hasDicts: boolean, hasMembers: boolean, form: ItemValues, group: string | null): ResetScope {
  const groups = schemeGroups(engineType, manifest, props, t9Capable, hasDicts, hasMembers);
  let g: SchemeGroup | null = null;
  if (group !== null) {
    for (const x of groups) {
      if (x.name === group) {
        g = x;
        break;
      }
    }
  }
  const overridden = props.filter((p: SchemaSettingItem) => p.overridden).map((p: SchemaSettingItem) => p.key);
  if (g === null) {
    const items: SettingItem[] = [];
    for (const sec of manifest.schemeGroups(engineType)) {
      for (const it of sec.items) {
        items.push(it);
      }
    }
    const n = form.customized(items).length + overridden.length;
    return new ResetScope(items, overridden, n, true, '本方案改过的 ' + n + ' 项设置回到方案默认。扩展词库开关不受影响。');
  }
  const keys = groupPropKeys(g);
  const propKeys = overridden.filter((k: string) => keys.has(k));
  const n = form.customized(g.items).length + propKeys.length;
  return new ResetScope(g.items, propKeys, n, false, '「' + g.name + '」里改过的 ' + n + ' 项回到方案默认。');
}

/** 「本方案预设」：方案文件改过的项（标题 当前值，类型默认值） */
export function presetsLine(builtin: Map<string, Object>, items: SettingItem[], values: ItemValues): string | null {
  const lines: string[] = [];
  for (const item of items) {
    const preset = builtin.get(item.key);
    if (preset === undefined) {
      continue;
    }
    let now: string;
    if (item.type === 'toggle') {
      now = values.bool(item) ? '开' : '关';
    } else if (item.type === 'select') {
      const c = values.choice(item);
      let label = c;
      for (const o of item.options) {
        if (o.value === c) {
          label = o.label;
          break;
        }
      }
      now = label;
    } else {
      now = values.text(item);
    }
    lines.push(item.title + ' ' + now + '（类型默认 ' + valueToString(preset) + '）');
  }
  return lines.length === 0 ? null : lines.join('\n');
}
