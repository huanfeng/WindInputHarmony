// 一个方案的设置值（方案设置页）（移植自安卓 settings/SchemeFormValues.kt）。
//
// 值来自核心 `scheme_form`：生效值 / 方案默认 / 方案预设三张表，键为 `schema.<类型>.<项>`，
// 与电脑版方案对话框同口径。核心经 SchemeFormIo 接口调用（安卓的 CoreSchemeFormIo 直连核心，留给
// UI 层）；三张表在接口里已是转好的 TomlTable（绑定层给的是 TOML 文本，调用方先 tomlToJson）。
//
// - 选回方案默认值 = 恢复（发 reset，覆盖层删键），否则写值。
// - 键盘自己的项（source = android，如英文的句首自动大写）不按方案存，委托给 global。
// - typeOf 是核心注册表的键类型，决定写入值的形态（与全局设置页同一套转换）。

import { TomlTable } from '../common/Toml';
import { flattenConfig, sameFlatValue } from './ConfigSnapshot';
import {
  ConfigException, ConfigValue, ItemValues, RawValue, WarnFn, configErrorText, configValueOf, isTrueValue,
  toDoubleOrNull, valueToString,
} from './ItemValues';
import { SettingItem, SettingSource } from './SettingsManifest';

/** 方案表单的一项写入（对应绑定层 SchemeFormSet） */
export class SchemeFormSet {
  key: string;
  value: ConfigValue;

  constructor(key: string, value: ConfigValue) {
    this.key = key;
    this.value = value;
  }
}

/** `scheme_form` 的回包：三张表已转成 TomlTable，members 是混输的 [主成员, 次成员]（其它方案为空） */
export class SchemeFormData {
  /** 生效值 */
  effective: TomlTable;
  /** 方案默认值（恢复默认后的值） */
  defaultValues: TomlTable;
  /** 方案文件改过的项在类型内置默认里的值 */
  builtin: TomlTable;
  members: string[];

  constructor(effective: TomlTable, defaultValues: TomlTable, builtin: TomlTable, members: string[]) {
    this.effective = effective;
    this.defaultValues = defaultValues;
    this.builtin = builtin;
    this.members = members;
  }
}

/** 方案表单的读写口：生产实现直连核心，单测换假的 */
export interface SchemeFormIo {
  load(id: string): SchemeFormData;

  /** 写入后核心随即重载配置；失败抛 ConfigException */
  apply(id: string, sets: SchemeFormSet[], resets: string[]): void;
}

export class SchemeFormValues implements ItemValues {
  schemeId: string;
  private ownVersion: number = 0;
  /** 混输方案的成员 `[主成员, 次成员]` */
  members: string[] = [];
  private io: SchemeFormIo;
  private typeOfKey: (key: string) => string | null;
  private global: ItemValues | null;
  private warn: WarnFn | null;
  private effective: Map<string, Object> = new Map<string, Object>();
  private defaults: Map<string, Object> = new Map<string, Object>();
  private builtin: Map<string, Object> = new Map<string, Object>();

  constructor(schemeId: string, io: SchemeFormIo, typeOf: (key: string) => string | null,
    global: ItemValues | null, warn: WarnFn | null = null) {
    this.schemeId = schemeId;
    this.io = io;
    this.typeOfKey = typeOf;
    this.global = global;
    this.warn = warn;
  }

  /** 带上 global 的版本：键盘自己的项写在那边，只算自己的话改完看不出变化 */
  get version(): number {
    return this.ownVersion + (this.global !== null ? this.global.version : 0);
  }

  /** 读核心。失败返回原因 */
  load(): string | null {
    try {
      const f = this.io.load(this.schemeId);
      this.effective = flattenConfig(f.effective);
      this.defaults = flattenConfig(f.defaultValues);
      this.builtin = flattenConfig(f.builtin);
      this.members = f.members;
      this.ownVersion++;
      return null;
    } catch (e) {
      if (e instanceof ConfigException) {
        return configErrorText(e);
      }
      const msg = (e as Error).message;
      if (this.warn !== null) {
        this.warn('读方案 ' + this.schemeId + ' 的设置失败：' + msg);
      }
      return msg.length > 0 ? msg : (e as Error).toString();
    }
  }

  private isAndroid(item: SettingItem): boolean {
    return item.source === SettingSource.ANDROID;
  }

  available(item: SettingItem): boolean {
    if (this.isAndroid(item)) {
      return this.global !== null ? this.global.available(item) : false;
    }
    return this.effective.has(item.key);
  }

  visible(item: SettingItem, all: SettingItem[]): boolean {
    const dep = item.enabledWhen;
    if (dep === null) {
      return true;
    }
    let depItem: SettingItem | null = null;
    for (const it of all) {
      if (it.key === dep) {
        depItem = it;
        break;
      }
    }
    if (depItem === null) {
      return true;
    }
    return this.bool(depItem) && this.visible(depItem, all);
  }

  bool(item: SettingItem): boolean {
    if (this.isAndroid(item)) {
      return this.global !== null ? this.global.bool(item) : false;
    }
    return RawValue.bool(this.effective.get(item.key));
  }

  int(item: SettingItem): number {
    if (this.isAndroid(item)) {
      return this.global !== null ? this.global.int(item) : 0;
    }
    return RawValue.int(this.effective.get(item.key));
  }

  text(item: SettingItem): string {
    if (this.isAndroid(item)) {
      return this.global !== null ? this.global.text(item) : '';
    }
    return RawValue.text(this.effective.get(item.key));
  }

  choice(item: SettingItem): string {
    if (this.isAndroid(item)) {
      return this.global !== null ? this.global.choice(item) : '';
    }
    return RawValue.choice(this.effective.get(item.key));
  }

  /** 这一项与方案默认不同 */
  overridden(item: SettingItem): boolean {
    return !this.isAndroid(item) && this.defaults.has(item.key) &&
      !sameFlatValue(this.effective.get(item.key), this.defaults.get(item.key));
  }

  /** 不在行里标「已自定义」：行高随值变、界面抖；改没改过由标题栏的「恢复默认」统一处理 */
  summary(item: SettingItem): string | null {
    if (this.isAndroid(item)) {
      const g = this.global !== null ? this.global.summary(item) : null;
      return g !== null ? g : item.summary;
    }
    return item.summary;
  }

  set(item: SettingItem, value: Object): string | null {
    if (this.isAndroid(item)) {
      return this.global === null ? '设置未就绪' : this.global.set(item, value);
    }
    const type = this.typeOfKey(item.key);
    const toDefault = this.defaults.has(item.key) && sameValue(type, this.defaults.get(item.key), value);
    if (toDefault) {
      return this.write([], [item.key]);
    }
    return this.write([new SchemeFormSet(item.key, configValueOf(type, value))], []);
  }

  /** items 里与方案默认不同的项（键盘自己的项不按方案存，不算） */
  customized(items: SettingItem[]): SettingItem[] {
    return items.filter((it: SettingItem) => this.overridden(it));
  }

  /** 把 items 里改过的项全部恢复方案默认 */
  reset(items: SettingItem[]): string | null {
    const keys = items.filter((it: SettingItem) => this.overridden(it)).map((it: SettingItem) => it.key);
    return keys.length === 0 ? null : this.write([], keys);
  }

  /** 方案文件改过的项在类型内置默认里的值（「本方案预设」） */
  presets(): Map<string, Object> {
    return this.builtin;
  }

  private write(sets: SchemeFormSet[], resets: string[]): string | null {
    let err: string | null = null;
    try {
      this.io.apply(this.schemeId, sets, resets);
    } catch (e) {
      if (!(e instanceof ConfigException)) {
        throw e as Error;
      }
      if (this.warn !== null) {
        this.warn('写方案 ' + this.schemeId + ' 的设置失败：' + e.message);
      }
      err = configErrorText(e);
    }
    // 成败都重读：失败时界面也要与文件对得上
    this.load();
    return err;
  }
}

/**
 * 界面值与方案默认按核心类型比：数值按数比（清单的整数滑块写 30，浮点键默认给 30.0），
 * 其余按下拉 / 文本形态比。
 * 沿用安卓的一个特性：数值类型下两边都解析不出数时（null == null）算相等。
 */
function sameValue(type: string | null, defaultValue: Object | undefined, value: Object): boolean {
  if (type === 'int' || type === 'float') {
    const d: number | null = typeof defaultValue === 'number' ? (defaultValue as number) : null;
    return d === toDoubleOrNull(valueToString(value));
  }
  if (type === 'bool') {
    return RawValue.bool(defaultValue) === isTrueValue(value);
  }
  return RawValue.choice(defaultValue) === valueToString(value);
}
