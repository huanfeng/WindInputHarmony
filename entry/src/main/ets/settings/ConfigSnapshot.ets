// 引擎配置快照摊平成「点分键 → 值」（移植自安卓 settings/ConfigSnapshot.kt）。
//
// 设置页按注册表里的点分键（`input.association.max_count`）取值，不关心 TOML 的分段写法。
// 安卓入参是 TOML 全文、自己用 tomlj 解析；鸿蒙不在 ArkTS 里解析 TOML，入参改为调用方经绑定层
// `tomlToJson` 转好的 TomlTable。
// 值的类型：boolean / number / string / Object[]（数组，整体当叶子）；表继续往下摊。
// 差异：JS 的 number 不区分整数与浮点，安卓的 Long / Double 在这里都是 number。

import { TomlTable, asTable } from '../common/Toml';

export function flattenConfig(table: TomlTable): Map<string, Object> {
  const out = new Map<string, Object>();
  walk(table, '', out);
  return out;
}

function walk(table: TomlTable, prefix: string, out: Map<string, Object>): void {
  const keys = Object.keys(table);
  for (const key of keys) {
    const path = prefix.length === 0 ? key : prefix + '.' + key;
    const v: Object | undefined = table[key];
    if (v === undefined || v === null) {
      continue;
    }
    const sub = asTable(v);
    if (sub !== null) {
      walk(sub, path, out);
    } else {
      out.set(path, v);
    }
  }
}

/**
 * 两个摊平值是否相等：数组按元素比，其余按值比（安卓 `!=` 的结构相等）。
 * 一边缺失（undefined）与另一边有值不等。
 */
export function sameFlatValue(a: Object | undefined | null, b: Object | undefined | null): boolean {
  if (a === undefined || a === null || b === undefined || b === null) {
    return (a === undefined || a === null) && (b === undefined || b === null);
  }
  if (Array.isArray(a) && Array.isArray(b)) {
    const x = a as Object[];
    const y = b as Object[];
    if (x.length !== y.length) {
      return false;
    }
    for (let i = 0; i < x.length; i++) {
      if (!sameFlatValue(x[i], y[i])) {
        return false;
      }
    }
    return true;
  }
  return a === b;
}
