// 一行设置的值从哪读、往哪写（移植自安卓 settings/ItemValues.kt）。
//
// 全局设置页用 SettingsValues（核心用户层 + 键盘配置），方案设置页用 SchemeFormValues（某个方案的
// 覆盖层）。行控件只认 ItemValues 这个接口。
// 安卓的 ConfigValue / ConfigException 来自 UniFFI 绑定；鸿蒙纯逻辑不 import 绑定层，这里用同形的
// 本地类型，UI 层接线时在边界上与 libwind_harmony 的 ConfigValue 互转（kind 取值与 index.d.ts 一致）。

import { SettingItem } from './SettingsManifest';

/** 绑定层 ConfigValue.kind：0=bool 1=int 2=float 3=str 4=str_list（同 index.d.ts） */
export enum ConfigValueKind {
  BOOL = 0,
  INT = 1,
  FLOAT = 2,
  STR = 3,
  STR_LIST = 4,
}

export class ConfigValue {
  kind: ConfigValueKind;
  b: boolean = false;
  i: number = 0;
  f: number = 0;
  s: string = '';
  list: string[] = [];

  constructor(kind: ConfigValueKind) {
    this.kind = kind;
  }

  static bool(v: boolean): ConfigValue {
    const c = new ConfigValue(ConfigValueKind.BOOL);
    c.b = v;
    return c;
  }

  static int(v: number): ConfigValue {
    const c = new ConfigValue(ConfigValueKind.INT);
    c.i = v;
    return c;
  }

  static float(v: number): ConfigValue {
    const c = new ConfigValue(ConfigValueKind.FLOAT);
    c.f = v;
    return c;
  }

  static str(v: string): ConfigValue {
    const c = new ConfigValue(ConfigValueKind.STR);
    c.s = v;
    return c;
  }

  static strList(v: string[]): ConfigValue {
    const c = new ConfigValue(ConfigValueKind.STR_LIST);
    c.list = v;
    return c;
  }
}

/** 由「键, 值, 键, 值…」平铺数组建字符串表（ArkTS 不用元组，免得写 `[[k, v], …]`） */
export function stringMapOf(flat: string[]): Map<string, string> {
  const m = new Map<string, string>();
  for (let i = 0; i + 1 < flat.length; i += 2) {
    m.set(flat[i], flat[i + 1]);
  }
  return m;
}

/** 核心配置读写失败的基类（对应安卓 ConfigException） */
export class ConfigException extends Error {
  constructor(message: string) {
    super(message);
  }
}

/** 核心拒绝这次写入，reason 是给用户看的原因（对应 ConfigException.Rejected） */
export class ConfigRejected extends ConfigException {
  reason: string;

  constructor(reason: string) {
    super(reason);
    this.reason = reason;
  }
}

/** 写入失败的说明：核心给了原因就用原因，否则退回异常自己的文字 */
export function configErrorText(e: ConfigException): string {
  if (e instanceof ConfigRejected) {
    return e.reason;
  }
  return e.message;
}

/** 警告日志口（安卓是 Log.w）：纯逻辑不碰 hilog，由 UI 层按需接 */
export type WarnFn = (msg: string) => void;

export interface ItemValues {
  /** 每次写入后自增，供界面重组 */
  version: number;
  available(item: SettingItem): boolean;
  visible(item: SettingItem, all: SettingItem[]): boolean;
  bool(item: SettingItem): boolean;
  int(item: SettingItem): number;
  text(item: SettingItem): string;
  choice(item: SettingItem): string;

  /** 行副标题（清单 summary） */
  summary(item: SettingItem): string | null;

  /** 写入。value 是 boolean / number / string；返回错误说明（成功为 null） */
  set(item: SettingItem, value: Object): string | null;

  /** items 里改过（与默认不同）的项：页面「恢复默认」据此计数 */
  customized(items: SettingItem[]): SettingItem[];

  /** 把 items 里改过的项恢复默认。返回错误说明（成功为 null） */
  reset(items: SettingItem[]): string | null;
}

/** 界面值是不是「真」：boolean true 或字符串 "true"（安卓的 `value == true || value == "true"`） */
export function isTrueValue(v: Object | null | undefined): boolean {
  if (typeof v === 'boolean') {
    return v as boolean;
  }
  if (typeof v === 'string') {
    return (v as string) === 'true';
  }
  return false;
}

/** Kotlin `toLong()`：非整数文本抛错（安卓是 NumberFormatException） */
export function toLongStrict(s: string): number {
  if (!/^[+-]?\d+$/.test(s)) {
    throw new Error('不是整数：' + s);
  }
  return Number(s);
}

/** Kotlin `toDouble()`：不是数字抛错 */
export function toDoubleStrict(s: string): number {
  const t = s.trim();
  const n = Number(t);
  if (t.length === 0 || Number.isNaN(n)) {
    throw new Error('不是数字：' + s);
  }
  return n;
}

/** Kotlin `toIntOrNull()`：整数文本且在 Int 范围内，否则 null */
export function toIntOrNull(s: string): number | null {
  if (!/^[+-]?\d+$/.test(s)) {
    return null;
  }
  const n = Number(s);
  return n >= -2147483648 && n <= 2147483647 ? n : null;
}

/** Kotlin `toDoubleOrNull()` */
export function toDoubleOrNull(s: string): number | null {
  const t = s.trim();
  if (t.length === 0) {
    return null;
  }
  const n = Number(t);
  return Number.isNaN(n) ? null : n;
}

/** 值转成字符串（安卓的 `toString()`；数组按 Kotlin List 的 `[a, b]` 写法） */
export function valueToString(v: Object): string {
  if (Array.isArray(v)) {
    const parts: string[] = [];
    for (const x of v as Object[]) {
      parts.push(valueToString(x));
    }
    return '[' + parts.join(', ') + ']';
  }
  return v.toString();
}

/** 列表型配置在文本框 / 下拉值里的分隔：空白或逗号（配对字符、键名里都不会出现这两种） */
const LIST_SEPARATOR = /[,\x20\t\n\x0B\f\r]+/;

/** 按核心注册表的类型（bool / int / float / str_list / 其它按字符串）把界面上的值转成写入值 */
export function configValueOf(type: string | null, value: Object): ConfigValue {
  if (type === 'bool') {
    return ConfigValue.bool(isTrueValue(value));
  }
  if (type === 'int') {
    return ConfigValue.int(toLongStrict(valueToString(value)));
  }
  if (type === 'float') {
    return ConfigValue.float(toDoubleStrict(valueToString(value)));
  }
  if (type === 'str_list') {
    // 触发键类（trigger_keys）：下拉里一项 = 逗号分隔的一组键名，空串 = 一个都不绑
    const out: string[] = [];
    for (const p of valueToString(value).split(LIST_SEPARATOR)) {
      if (p.trim().length > 0) {
        out.push(p);
      }
    }
    return ConfigValue.strList(out);
  }
  return ConfigValue.str(valueToString(value));
}

/**
 * 出厂快照里摊平后的值（boolean / number / string / 数组）按注册表类型转成写入值，
 * 页面「恢复默认」用它把出厂值写回（核心写入等于出厂值时会直接删键）
 */
export function rawConfigValue(type: string | null, raw: Object): ConfigValue {
  if (Array.isArray(raw)) {
    const out: string[] = [];
    for (const x of raw as Object[]) {
      out.push(valueToString(x));
    }
    return ConfigValue.strList(out);
  }
  if (type === 'bool') {
    return ConfigValue.bool(RawValue.bool(raw));
  }
  if (type === 'int') {
    return ConfigValue.int(typeof raw === 'number' ? Math.trunc(raw as number) : toLongStrict(valueToString(raw)));
  }
  if (type === 'float') {
    return ConfigValue.float(typeof raw === 'number' ? (raw as number) : toDoubleStrict(valueToString(raw)));
  }
  if (typeof raw === 'boolean') {
    return ConfigValue.bool(raw as boolean);
  }
  return ConfigValue.str(valueToString(raw));
}

/** 摊平后的配置值按设置项形态读出来，两种值来源共用 */
export class RawValue {
  static bool(v: Object | null | undefined): boolean {
    if (typeof v === 'boolean') {
      return v as boolean;
    }
    if (typeof v === 'string') {
      return (v as string) === 'true';
    }
    return false;
  }

  static int(v: Object | null | undefined): number {
    if (typeof v === 'number') {
      return Math.trunc(v as number);
    }
    if (typeof v === 'string') {
      const n = toIntOrNull(v as string);
      return n === null ? 0 : n;
    }
    return 0;
  }

  /** text 项的当前值：列表型配置拼成空格分隔的一行 */
  static text(v: Object | null | undefined): string {
    if (v === null || v === undefined) {
      return '';
    }
    if (Array.isArray(v)) {
      return joinValues(v as Object[], ' ');
    }
    return v.toString();
  }

  /** select 的当前值，与选项的 value 同形（字符串）；键名列表（trigger_keys）按逗号拼回下拉项的值 */
  static choice(v: Object | null | undefined): string {
    if (v === null || v === undefined) {
      return '';
    }
    if (Array.isArray(v)) {
      return joinValues(v as Object[], ',');
    }
    return v.toString();
  }
}

function joinValues(list: Object[], sep: string): string {
  const parts: string[] = [];
  for (const x of list) {
    parts.push(valueToString(x));
  }
  return parts.join(sep);
}
