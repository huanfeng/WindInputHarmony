// 皮肤的发现、选择与载入（移植自安卓 skin/SkinStore.kt 的纯逻辑）。
//
// 目录（全在移动端独有的 mobile/ 下）：
// - 内置：<filesDir>/data/skins/<id>.toml（随 App 升级重放；经与用户皮肤同一个加载器）
// - 用户：<userRoot>/mobile/skins/<id>/skin.toml
// - 选择：<userRoot>/mobile/skin_prefs.toml，active = "<id>"；没有 = SKIN_DEFAULT_ID
//
// SKIN_DEFAULT_ID 永远指向 SkinRuntime.DEFAULT（不读文件），所以出厂外观不依赖任何文件，也无法被
// 同名用户皮肤盖掉。载入失败（缺文件、读不出、版本过高）一律回退默认并给出提示，不抛。
//
// 平台边界：安卓直接用 java.io.File；这里把文件访问收成 SkinFileSystem 接口（UI 层用 fs 模块实现，
// 测试用 node:fs 实现），TOML 解析由调用方注入（绑定层 tomlToJson，语法错抛 Error）。
import { TomlTable, asTable, tomlGet, tomlString } from '../common/Toml';
import { contrastWarnings } from './SkinContrast';
import { parseSkinText } from './SkinParser';
import {
  GeometryAdjust, SKIN_DEFAULT_ID, SKIN_DEFAULT_NAME, SkinPrefs, isValidSkinId, readSkinPrefs, writeSkinPrefs
} from './SkinPrefs';
import { SkinRuntime } from './SkinRuntime';

/** 皮肤相关的最小文件系统抽象；路径一律用 '/' 连接 */
export interface SkinFileSystem {
  isFile(path: string): boolean;
  isDirectory(path: string): boolean;
  /** 目录下的直接子项名（不含路径）；目录不存在返回 null */
  listNames(dir: string): string[] | null;
  /** 读文本；读不出抛错 */
  readText(path: string): string;
  /** 整个写入（含创建父目录） */
  writeText(path: string, text: string): void;
  lastModified(path: string): number;
  length(path: string): number;
}

export class SkinEntry {
  readonly id: string;
  readonly name: string;
  readonly builtin: boolean;

  constructor(id: string, name: string, builtin: boolean) {
    this.id = id;
    this.name = name;
    this.builtin = builtin;
  }
}

/** warnings 含解析告警与对比度告警；fellBack = 想用的皮肤没载入成功，已退回默认 */
export class SkinActivation {
  readonly id: string;
  readonly skin: SkinRuntime;
  readonly warnings: string[];
  readonly fellBack: boolean;

  constructor(id: string, skin: SkinRuntime, warnings: string[], fellBack: boolean) {
    this.id = id;
    this.skin = skin;
    this.warnings = warnings;
    this.fellBack = fellBack;
  }
}

/** 缓存判据：（id、文件路径、修改时间、长度）都没变就不重读 */
class SkinStamp {
  readonly id: string;
  readonly path: string | null;
  readonly modified: number;
  readonly length: number;

  constructor(id: string, path: string | null, modified: number, length: number) {
    this.id = id;
    this.path = path;
    this.modified = modified;
    this.length = length;
  }

  sameAs(o: SkinStamp): boolean {
    return this.id === o.id && this.path === o.path && this.modified === o.modified && this.length === o.length;
  }
}

/** 文件名去掉最后一个扩展名（Kotlin nameWithoutExtension） */
function nameWithoutExtension(name: string): string {
  const i = name.lastIndexOf('.');
  return i < 0 ? name : name.substring(0, i);
}

function extensionOf(name: string): string {
  const i = name.lastIndexOf('.');
  return i < 0 ? '' : name.substring(i + 1);
}

export class SkinStore {
  private readonly fs: SkinFileSystem;
  private readonly parseToml: (text: string) => TomlTable;
  private readonly builtinDir: string;
  private readonly userSkinsDir: string;
  private readonly prefsFile: string;
  private stamp: SkinStamp | null = null;
  private last: SkinActivation | null = null;

  constructor(fs: SkinFileSystem, parseToml: (text: string) => TomlTable, builtinDir: string,
    userSkinsDir: string, prefsFile: string) {
    this.fs = fs;
    this.parseToml = parseToml;
    this.builtinDir = builtinDir;
    this.userSkinsDir = userSkinsDir;
    this.prefsFile = prefsFile;
  }

  /** 内置在前（默认置顶），再是用户皮肤；名字取 [meta] name，没有就用 id */
  list(): SkinEntry[] {
    const out: SkinEntry[] = [new SkinEntry(SKIN_DEFAULT_ID, SKIN_DEFAULT_NAME, true)];
    const builtinNames = this.fs.listNames(this.builtinDir);
    if (builtinNames !== null) {
      const files = builtinNames
        .filter((n: string) => this.fs.isFile(`${this.builtinDir}/${n}`) && extensionOf(n) === 'toml')
        .sort();
      for (const n of files) {
        const id = nameWithoutExtension(n);
        if (id !== SKIN_DEFAULT_ID && isValidSkinId(id)) {
          const nm = this.nameOf(`${this.builtinDir}/${n}`);
          out.push(new SkinEntry(id, nm !== null ? nm : id, true));
        }
      }
    }
    const userNames = this.fs.listNames(this.userSkinsDir);
    if (userNames !== null) {
      const dirs = userNames.filter((n: string) => this.fs.isDirectory(`${this.userSkinsDir}/${n}`)).sort();
      for (const id of dirs) {
        if (id !== SKIN_DEFAULT_ID && isValidSkinId(id) && out.filter((e: SkinEntry) => e.id === id).length === 0) {
          const f = `${this.userSkinsDir}/${id}/skin.toml`;
          if (this.fs.isFile(f)) {
            const nm = this.nameOf(f);
            out.push(new SkinEntry(id, nm !== null ? nm : id, false));
          }
        }
      }
    }
    return out;
  }

  private readPrefs(): SkinPrefs {
    if (!this.fs.isFile(this.prefsFile)) {
      return new SkinPrefs();
    }
    try {
      return readSkinPrefs(this.parseToml(this.fs.readText(this.prefsFile)));
    } catch (e) {
      return new SkinPrefs();
    }
  }

  private writePrefs(prefs: SkinPrefs): void {
    this.fs.writeText(this.prefsFile, writeSkinPrefs(prefs));
  }

  activeId(): string {
    return this.readPrefs().active;
  }

  /** id 不合法抛 Error（同安卓 require） */
  setActive(id: string): void {
    if (!(id === SKIN_DEFAULT_ID || isValidSkinId(id))) {
      throw new Error(`皮肤 id 不合法：${id}`);
    }
    this.writePrefs(this.readPrefs().withActive(id));
  }

  /** 用户调的几何旋钮（没调过 = 空）；叠到 SkinRuntime.active 的几何上用 GeometryAdjust.applyTo */
  geometryAdjust(): GeometryAdjust {
    return this.readPrefs().adjust;
  }

  /** 写入几何旋钮并保留所选皮肤；全 null = 恢复默认（段落一并删掉） */
  setGeometryAdjust(adjust: GeometryAdjust): void {
    this.writePrefs(this.readPrefs().withAdjust(adjust));
  }

  /**
   * 载入当前选中的皮肤并设为 SkinRuntime.active。按（id、文件修改时间、长度）缓存：没变就不重读，
   * 每次弹键盘调一次的代价就是几次 stat。force = 设置页「重新载入」。
   */
  activate(force: boolean = false): SkinActivation {
    const id = this.activeId();
    const file = this.fileOf(id);
    const now = new SkinStamp(id, file, file !== null ? this.fs.lastModified(file) : 0,
      file !== null ? this.fs.length(file) : 0);
    const old = this.stamp;
    const cached = this.last;
    if (!force && cached !== null && old !== null && old.sameAs(now)) {
      return cached;
    }
    const result = this.load(id, file);
    this.stamp = now;
    this.last = result;
    SkinRuntime.active = result.skin;
    return result;
  }

  private load(id: string, file: string | null): SkinActivation {
    if (id === SKIN_DEFAULT_ID) {
      return new SkinActivation(id, SkinRuntime.DEFAULT, [], false);
    }
    if (file === null) {
      return new SkinActivation(SKIN_DEFAULT_ID, SkinRuntime.DEFAULT, [`皮肤「${id}」不存在，已用默认皮肤`], true);
    }
    let text: string;
    try {
      text = this.fs.readText(file);
    } catch (e) {
      return new SkinActivation(SKIN_DEFAULT_ID, SkinRuntime.DEFAULT,
        [`皮肤「${id}」读取失败：${(e as Error).message}，已用默认皮肤`], true);
    }
    const parsed = parseSkinText(text, this.parseToml);
    // 整份读不出（语法错 / 版本过高）：SkinParser 给的是 DEFAULT + 警告，这里明确算回退
    const broken = parsed.tooNew ||
      (parsed.skin === SkinRuntime.DEFAULT && parsed.warnings.some((w: string) => w.includes('无法解析')));
    if (broken) {
      return new SkinActivation(SKIN_DEFAULT_ID, SkinRuntime.DEFAULT,
        parsed.warnings.concat([`皮肤「${id}」不可用，已用默认皮肤`]), true);
    }
    const contrast = contrastWarnings(parsed.skin.light, '浅色').concat(contrastWarnings(parsed.skin.dark, '深色'));
    return new SkinActivation(id, parsed.skin, parsed.warnings.concat(contrast), false);
  }

  /** 内置优先于用户同名；default 不对应文件 */
  private fileOf(id: string): string | null {
    if (id === SKIN_DEFAULT_ID) {
      return null;
    }
    const builtin = `${this.builtinDir}/${id}.toml`;
    if (this.fs.isFile(builtin)) {
      return builtin;
    }
    const user = `${this.userSkinsDir}/${id}/skin.toml`;
    return this.fs.isFile(user) ? user : null;
  }

  private nameOf(path: string): string | null {
    try {
      const meta = asTable(tomlGet(this.parseToml(this.fs.readText(path)), 'meta'));
      if (meta === null) {
        return null;
      }
      const n = tomlString(meta, 'name');
      return n !== null && n.trim().length > 0 ? n : null;
    } catch (e) {
      return null;
    }
  }
}
