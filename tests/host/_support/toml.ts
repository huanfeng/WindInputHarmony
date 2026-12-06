// 测试用：TOML 文本 → TomlTable，形状对齐运行时绑定层 `tomlToJson`（Rust toml → JSON）：
// 日期时间转成 RFC 3339 字符串，其余原样。解析失败照样抛（同绑定层返回 Err）。
import { parse } from 'smol-toml';
import type { TomlTable } from '../../../entry/src/main/ets/common/Toml';

function normalize(v: unknown): unknown {
  if (v instanceof Date) {
    return v.toISOString();
  }
  if (Array.isArray(v)) {
    return v.map(normalize);
  }
  if (v !== null && typeof v === 'object') {
    // smol-toml 的 TomlDate 也是 Date 子类；普通表逐键转换
    const out: Record<string, unknown> = {};
    for (const [k, x] of Object.entries(v as Record<string, unknown>)) {
      out[k] = normalize(x);
    }
    return out;
  }
  return v;
}

export function parseToml(text: string): TomlTable {
  return normalize(parse(text)) as TomlTable;
}
