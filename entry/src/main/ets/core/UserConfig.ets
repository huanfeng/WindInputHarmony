// 键盘自己的用户层配置（<用户根>/mobile/keyboard.toml，`ui.android.*`）的最小读写
// （移植自安卓 core/UserConfig.kt）。
//
// 读：文件文本由 TextFile 取来、经注入的 TomlParser（UI 层接绑定层 `tomlToJson`）解析成 TomlTable，
// 再摊平成点分键 → 值。写：整文件重新序列化，**输出须与安卓逐字一致**（头注释、节顺序、转义）——
// 两端的 keyboard.toml 会互相同步 / 被同一份测试脚本比对。
//
// 与安卓的差异：
// - 文件 IO 经 TextFile 接口注入（纯逻辑不碰 fs）；文件长度按 UTF-8 字节数算。
// - JS 的 number 不区分整数与浮点，写出时整数值一律写成 `30`（安卓的 Double 30.0 会写成 `30.0`）；
//   键盘配置里本来只存布尔 / 整数 / 字符串，不受影响。
// - 解析有语法错误时安卓的 tomlj 会给出已解析的部分，绑定层 tomlToJson 整体失败，这里按「读失败」返回空表。

import { TomlTable } from '../common/Toml';
import { flattenConfig } from '../settings/ConfigSnapshot';

/** 一个文本文件（配置文件）的最小读写口 */
export interface TextFile {
  /** 缓存键：同一路径的实例共享解析结果 */
  path: string;
  isFile(): boolean;
  /** 修改时间（毫秒） */
  lastModified(): number;
  /** 字节数 */
  length(): number;
  readText(): string;
  /** 整文件写入；父目录不存在时自动建（同安卓 mkdirs） */
  writeText(text: string): void;
}

/** TOML 文本 → TomlTable；语法错误抛错 */
export type TomlParser = (text: string) => TomlTable;

class Snapshot {
  modified: number;
  length: number;
  values: Map<string, Object>;

  constructor(modified: number, length: number, values: Map<string, Object>) {
    this.modified = modified;
    this.length = length;
    this.values = values;
  }
}

/**
 * 解析结果按文件路径缓存，进程内共享（输入法服务与设置页各有一个实例，同一进程）。
 * 失效：本进程写入直接换上新表；进程外改了文件按修改时间 + 大小发现。
 * （鸿蒙上输入法与设置是两个进程，各有自己的缓存，靠文件戳互相发现。）
 */
const cache: Map<string, Snapshot> = new Map<string, Snapshot>();

function copyMap(src: Map<string, Object>): Map<string, Object> {
  const out = new Map<string, Object>();
  src.forEach((v: Object, k: string) => {
    out.set(k, v);
  });
  return out;
}

function compareStr(a: string, b: string): number {
  return a < b ? -1 : (a > b ? 1 : 0);
}

export class UserConfig {
  private file: TextFile;
  private parseToml: TomlParser;
  private warn: ((msg: string) => void) | null;

  constructor(file: TextFile, parseToml: TomlParser, warn: ((msg: string) => void) | null = null) {
    this.file = file;
    this.parseToml = parseToml;
    this.warn = warn;
  }

  /** 点分键 → 值（string / boolean / number），读取失败返回空表 */
  readAll(): Map<string, Object> {
    if (!this.file.isFile()) {
      return new Map<string, Object>();
    }
    const modified = this.file.lastModified();
    const length = this.file.length();
    const hit = cache.get(this.file.path);
    if (hit !== undefined && hit.modified === modified && hit.length === length) {
      return hit.values;
    }
    const parsed = this.parse();
    cache.set(this.file.path, new Snapshot(modified, length, parsed));
    return parsed;
  }

  private parse(): Map<string, Object> {
    try {
      return flattenConfig(this.parseToml(this.file.readText()));
    } catch (e) {
      if (this.warn !== null) {
        this.warn('read keyboard.toml failed: ' + (e as Error).message);
      }
      return new Map<string, Object>();
    }
  }

  getBoolean(key: string, defaultValue: boolean): boolean {
    const v = this.readAll().get(key);
    return typeof v === 'boolean' ? (v as boolean) : defaultValue;
  }

  getInt(key: string, defaultValue: number): number {
    const v = this.readAll().get(key);
    // 安卓只认 Long：浮点值（30.5）不算整数，读不到按默认
    return typeof v === 'number' && Number.isInteger(v as number) ? (v as number) : defaultValue;
  }

  getString(key: string, defaultValue: string): string {
    const v = this.readAll().get(key);
    return typeof v === 'string' ? (v as string) : defaultValue;
  }

  /** 写回一个键值（读全量 → 改内存 → 重新序列化整文件）。值仅支持标量（boolean / number / string） */
  put(key: string, value: Object): void {
    const all = copyMap(this.readAll());
    all.set(key, value);
    this.writeAndCache(all);
  }

  /** 读全量 → block 改 → 写回：几个键要一起按旧值改时用（避免读改写互相覆盖） */
  edit(block: (values: Map<string, Object>) => void): void {
    const all = copyMap(this.readAll());
    block(all);
    this.writeAndCache(all);
  }

  /** 删掉满足 predicate 的键（「恢复键盘设置」用），返回删了几个；一个都没删就不动文件 */
  removeIf(predicate: (key: string) => boolean): number {
    const all = this.readAll();
    const kept = new Map<string, Object>();
    all.forEach((v: Object, k: string) => {
      if (!predicate(k)) {
        kept.set(k, v);
      }
    });
    const removed = all.size - kept.size;
    if (removed > 0) {
      this.writeAndCache(kept);
    }
    return removed;
  }

  /**
   * 写完直接换上刚写的表：修改时间精度可能只到秒，同一秒内同长度的两次写（30 → 31）
   * 只凭时间 + 大小分不出来。
   */
  private writeAndCache(values: Map<string, Object>): void {
    this.file.writeText(serializeUserConfig(values));
    cache.set(this.file.path, new Snapshot(this.file.lastModified(), this.file.length(), values));
  }
}

/** 一个键值，按节分组前的形态 */
class UserConfigEntry {
  name: string;
  value: Object;

  constructor(name: string, value: Object) {
    this.name = name;
    this.value = value;
  }
}

/** 整份配置序列化成 TOML 文本：按节分组，a.b.c=v → [a.b] 下的 c = v；无点键归根节 */
export function serializeUserConfig(values: Map<string, Object>): string {
  const sections = new Map<string, UserConfigEntry[]>();
  values.forEach((value: Object, key: string) => {
    const lastDot = key.lastIndexOf('.');
    const section = lastDot < 0 ? '' : key.substring(0, lastDot);
    const name = lastDot < 0 ? key : key.substring(lastDot + 1);
    let list = sections.get(section);
    if (list === undefined) {
      list = [];
      sections.set(section, list);
    }
    list.push(new UserConfigEntry(name, value));
  });
  const sectionNames = Array.from(sections.keys()).sort(compareStr);
  let sb = '# WindInput Android 用户层配置（设置页写入）\n';
  for (const section of sectionNames) {
    if (section.length > 0) {
      sb += '\n[' + section + ']\n';
    }
    const entries = (sections.get(section) as UserConfigEntry[]).slice();
    entries.sort((a: UserConfigEntry, b: UserConfigEntry) => compareStr(a.name, b.name));
    for (const e of entries) {
      sb += e.name + ' = ' + serializeValue(e.value) + '\n';
    }
  }
  return sb;
}

function serializeValue(value: Object): string {
  if (typeof value === 'boolean' || typeof value === 'number') {
    return value.toString();
  }
  // 基本字符串里不能有裸换行（数字键盘左列符号表按换行分隔），转成 \n
  return '"' + value.toString().replace(/\\/g, '\\\\').replace(/"/g, '\\"').replace(/\n/g, '\\n') + '"';
}
