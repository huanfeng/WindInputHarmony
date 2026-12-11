// 方案属性（schema_settings）的模型与纯函数（移植自安卓 settings/SchemaDetailSection.kt 的「纯逻辑」段）。
//
// 行控件（BoolSettingRow / ChoiceSettingRow）与页面留给 UI 层。绑定层返回的
// SchemaSettingsInfo / InstalledSchemaInfo 在这里有同形的本地类，UI 层从 index.d.ts 的接口转进来
// （group / kind 的数值与 index.d.ts 一致）。

import { stringMapOf } from './ItemValues';

/** 方案属性分组：0=基础 1=自定义行为 2=码表覆盖 3=辅助码 4=实验性（同 index.d.ts） */
export enum SchemaSettingGroup {
  BASIC = 0,
  BEHAVIOR = 1,
  CODE_TABLE = 2,
  AUX_CODE = 3,
  EXPERIMENTAL = 4,
}

/** 0=bool 1=int 2=choice（值在 options 里） */
export enum SchemaSettingKind {
  BOOL = 0,
  INT = 1,
  CHOICE = 2,
}

export class SchemaSettingItem {
  /** 覆盖层点分路径 */
  key: string;
  group: SchemaSettingGroup;
  kind: SchemaSettingKind;
  /** 当前生效值（一律字符串："true" / "3" / "english"） */
  value: string;
  /** 恢复后的值 */
  defaultValue: string;
  /** 用户覆盖层里有这个键 */
  overridden: boolean;
  options: string[];

  constructor(key: string, group: SchemaSettingGroup, kind: SchemaSettingKind, value: string,
    defaultValue: string, overridden: boolean, options: string[]) {
    this.key = key;
    this.group = group;
    this.kind = kind;
    this.value = value;
    this.defaultValue = defaultValue;
    this.overridden = overridden;
    this.options = options;
  }
}

export class SchemaSettingsInfo {
  id: string;
  name: string;
  /** pinyin / shuangpin / codetable / mixed / english */
  engineType: string;
  version: string;
  author: string;
  description: string;
  items: SchemaSettingItem[];

  constructor(id: string, name: string, engineType: string, version: string, author: string,
    description: string, items: SchemaSettingItem[]) {
    this.id = id;
    this.name = name;
    this.engineType = engineType;
    this.version = version;
    this.author = author;
    this.description = description;
    this.items = items;
  }
}

export class InstalledSchemaInfo {
  id: string;
  name: string;
  enabled: boolean;
  /** 关不掉（英文是中英键切换的目标） */
  locked: boolean;
  /** 用户层有同名方案文件 */
  user: boolean;
  /** 随包自带层也有同名方案 */
  builtin: boolean;

  constructor(id: string, name: string, enabled: boolean, locked: boolean, user: boolean, builtin: boolean) {
    this.id = id;
    this.name = name;
    this.enabled = enabled;
    this.locked = locked;
    this.user = user;
    this.builtin = builtin;
  }
}

export class ChoiceEntries {
  values: string[];
  names: string[];

  constructor(values: string[], names: string[]) {
    this.values = values;
    this.names = names;
  }
}

/**
 * 下拉的值与文字。当前值不在值域里（PC / 手改写了清单外的整数、双拼布局已删）时追加一项
 * 「原值（自定义）」，不然下拉会静默显示成第一项，与实际值对不上。
 */
export function choiceEntries(item: SchemaSettingItem, labels: Map<string, string>): ChoiceEntries {
  const base: string[] = item.options.length > 0 ? item.options : Array.from(labels.keys());
  const values: string[] = base.includes(item.value) ? base : base.concat([item.value]);
  const names: string[] = values.map((v: string) => {
    const label = labels.get(v);
    if (label !== undefined) {
      return label;
    }
    return base.includes(v) ? v : v + '（自定义）';
  });
  return new ChoiceEntries(values, names);
}

export const KEY_SHUANGPIN_LAYOUT: string = 'engine.pinyin.shuangpin.layout';
export const KEY_AUX_ENABLED: string = 'engine.aux_code.enabled';
export const KEY_AUX_FILES: string = 'engine.aux_code.files';

/** 辅助码来源的显示名：键是核心给的值（码表文件相对路径，或 `schema:<方案 id>`）；没列的显示原值 */
export const AUX_SOURCE_LABELS: Map<string, string> = stringMapOf([
  'aux_code/flypy_full.txt', '小鹤形码',
  'aux_code/ZRM-wanxiang.txt', '自然码形码',
  'aux_code/shouyou.txt', '首右辅助码 2.0',
  'aux_code/shouyou_plus.txt', '首右 Plus 辅助码',
  'aux_code/stroke.txt', '笔画码表',
  'schema:stroke', '笔画（码表方案）',
  'schema:wubi86', '五笔 86（码表方案）',
]);

export const KEY_SENTENCE: string = 'engine.codetable.sentence_input';
export const KEY_SPLIT: string = 'engine.codetable.split_input';

/** 自定义行为一节里一行的标题与说明 */
export class BehaviorRow {
  title: string;
  hint: string;

  constructor(title: string, hint: string) {
    this.title = title;
    this.hint = hint;
  }
}

/**
 * 自定义行为一节列的项：标题与说明。
 *
 * 不列 `candidate.layout`（候选横排 / 竖排）：手机候选条没有这个区分，核心的布局意图在移动端
 * 没有消费者，开了没反应（核心照样给这一项，数据与 PC 对等）。
 */
export const BEHAVIOR_ROWS: Map<string, BehaviorRow> = buildBehaviorRows();

function buildBehaviorRows(): Map<string, BehaviorRow> {
  const m = new Map<string, BehaviorRow>();
  m.set('punct.mode', new BehaviorRow('标点', '切到本方案时用中文还是英文标点；正在使用的方案要切走再切回才生效'));
  m.set('phrases.enabled', new BehaviorRow('加载命令短语', '关掉后本方案不出短语候选（如 date、tel 这类码）'));
  return m;
}

export const PUNCT_LABELS: Map<string, string> = stringMapOf([
  'follow', '跟随全局',
  'chinese', '中文标点',
  'english', '英文标点',
]);

export enum SchemaWriteKind {
  SET,
  RESET,
  RESET_ALL,
}

/** 一次方案属性写入：Set(key, value) / Reset(key) / ResetAll */
export class SchemaWrite {
  kind: SchemaWriteKind;
  key: string;
  value: string;

  constructor(kind: SchemaWriteKind, key: string, value: string) {
    this.kind = kind;
    this.key = key;
    this.value = value;
  }

  static set(key: string, value: string): SchemaWrite {
    return new SchemaWrite(SchemaWriteKind.SET, key, value);
  }

  static reset(key: string): SchemaWrite {
    return new SchemaWrite(SchemaWriteKind.RESET, key, '');
  }

  static resetAll(): SchemaWrite {
    return new SchemaWrite(SchemaWriteKind.RESET_ALL, '', '');
  }
}

/** 选回默认值就是恢复（删覆盖、回到跟随），否则写新值 */
export function writeFor(item: SchemaSettingItem, value: string): SchemaWrite {
  return value === item.defaultValue ? SchemaWrite.reset(item.key) : SchemaWrite.set(item.key, value);
}

export function infoSummary(s: SchemaSettingsInfo, installed: InstalledSchemaInfo | null): string {
  const factList: string[] = [engineTypeLabel(s.engineType)];
  if (installed !== null) {
    factList.push(sourceLabel(installed.user, installed.builtin));
  }
  if (s.version.length > 0) {
    factList.push('版本 ' + s.version);
  }
  if (s.author.length > 0) {
    factList.push('作者 ' + s.author);
  }
  const facts = factList.join(' · ');
  return [facts, s.description].filter((x: string) => x.length > 0).join('\n');
}

export function engineTypeLabel(t: string): string {
  if (t === 'pinyin') {
    return '全拼';
  }
  if (t === 'shuangpin') {
    return '双拼';
  }
  if (t === 'codetable') {
    return '码表';
  }
  if (t === 'mixed') {
    return '混输';
  }
  if (t === 'english') {
    return '英文';
  }
  return t;
}

export function sourceLabel(user: boolean, builtin: boolean): string {
  if (user && builtin) {
    return '用户导入（覆盖了自带版本）';
  }
  if (user) {
    return '用户导入';
  }
  return '应用自带';
}
