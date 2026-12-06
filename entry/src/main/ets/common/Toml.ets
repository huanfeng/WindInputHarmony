// TOML 解析结果的类型化读取。
//
// ArkTS 里不解析 TOML：文本经绑定层 `tomlToJson`（Rust toml crate，与核心同一份解析器）转成 JSON，
// `JSON.parse` 后得到 TomlTable，纯逻辑模块只吃 TomlTable——host 测试里用 smol-toml 造同形对象。
// 约定：日期时间一律是 RFC 3339 字符串；整数与浮点都是 number。
//
// 读不到 / 类型不对一律返回 null（调用方决定回退与告警），从不抛。

export type TomlTable = Record<string, Object>;

function isPlainTable(v: Object | null | undefined): boolean {
  return v !== null && v !== undefined && typeof v === 'object' && !Array.isArray(v);
}

/** 把任意值当表看；不是表返回 null */
export function asTable(v: Object | null | undefined): TomlTable | null {
  return isPlainTable(v) ? v as TomlTable : null;
}

export function tomlKeys(t: TomlTable): string[] {
  return Object.keys(t);
}

export function tomlHas(t: TomlTable, key: string): boolean {
  return t[key] !== undefined;
}

export function tomlGet(t: TomlTable, key: string): Object | null {
  const v: Object | undefined = t[key];
  return v === undefined ? null : v;
}

export function tomlTable(t: TomlTable, key: string): TomlTable | null {
  return asTable(tomlGet(t, key));
}

export function tomlString(t: TomlTable, key: string): string | null {
  const v = tomlGet(t, key);
  return typeof v === 'string' ? v as string : null;
}

export function tomlNumber(t: TomlTable, key: string): number | null {
  const v = tomlGet(t, key);
  return typeof v === 'number' ? v as number : null;
}

export function tomlBool(t: TomlTable, key: string): boolean | null {
  const v = tomlGet(t, key);
  return typeof v === 'boolean' ? v as boolean : null;
}

export function tomlArray(t: TomlTable, key: string): Object[] | null {
  const v = tomlGet(t, key);
  return Array.isArray(v) ? v as Object[] : null;
}

/** 数组里的字符串项（非字符串项跳过）；键不存在或不是数组返回 null */
export function tomlStringArray(t: TomlTable, key: string): string[] | null {
  const arr = tomlArray(t, key);
  if (arr === null) {
    return null;
  }
  const out: string[] = [];
  for (const item of arr) {
    if (typeof item === 'string') {
      out.push(item as string);
    }
  }
  return out;
}

/** 数组里的表项（非表项跳过）；键不存在或不是数组返回 null */
export function tomlTableArray(t: TomlTable, key: string): TomlTable[] | null {
  const arr = tomlArray(t, key);
  if (arr === null) {
    return null;
  }
  const out: TomlTable[] = [];
  for (const item of arr) {
    const tb = asTable(item);
    if (tb !== null) {
      out.push(tb);
    }
  }
  return out;
}

/** 点分路径取值：`tomlPath(t, 'ui.android.theme')` */
export function tomlPath(t: TomlTable, dotted: string): Object | null {
  const parts = dotted.split('.');
  let cur: TomlTable | null = t;
  for (let i = 0; i < parts.length - 1; i++) {
    if (cur === null) {
      return null;
    }
    cur = tomlTable(cur, parts[i]);
  }
  return cur === null ? null : tomlGet(cur, parts[parts.length - 1]);
}
