// 布局 / 键位 / 符号页解析共用的「严格读取」：键存在但类型不对时抛错，缺失返回 null。
//
// 安卓用 tomlj 的 getString / getBoolean / getTable，它们遇到类型不符会抛 TomlInvalidTypeException，
// 调用方（仓库层）据此整份回退。common/Toml.ets 的读取助手是「类型不对一律 null」，语义更宽，
// 所以这里单独包一层，保证两端「整份失效 / 逐项跳过」的粒度一致。

import { TomlTable, asTable, tomlGet } from '../common/Toml';

export function strictString(t: TomlTable, key: string): string | null {
  const v = tomlGet(t, key);
  if (v === null) {
    return null;
  }
  if (typeof v !== 'string') {
    throw new Error(`TOML 键 ${key} 不是字符串`);
  }
  return v as string;
}

export function strictBool(t: TomlTable, key: string): boolean | null {
  const v = tomlGet(t, key);
  if (v === null) {
    return null;
  }
  if (typeof v !== 'boolean') {
    throw new Error(`TOML 键 ${key} 不是布尔值`);
  }
  return v as boolean;
}

/** 键存在但不是数组时抛错；缺失返回 null */
export function strictArray(t: TomlTable, key: string): Object[] | null {
  const v = tomlGet(t, key);
  if (v === null) {
    return null;
  }
  if (!Array.isArray(v)) {
    throw new Error(`TOML 键 ${key} 不是数组`);
  }
  return v as Object[];
}

/** 数组第 i 项当表读；不是表抛错 */
export function strictTableAt(arr: Object[], i: number): TomlTable {
  const t = asTable(arr[i]);
  if (t === null) {
    throw new Error(`TOML 数组第 ${i} 项不是表`);
  }
  return t;
}

/** 键存在但不是表时抛错；缺失返回 null */
export function strictTable(t: TomlTable, key: string): TomlTable | null {
  const v = tomlGet(t, key);
  if (v === null) {
    return null;
  }
  const tb = asTable(v);
  if (tb === null) {
    throw new Error(`TOML 键 ${key} 不是表`);
  }
  return tb;
}
