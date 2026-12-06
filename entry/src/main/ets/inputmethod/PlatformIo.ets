// 输入法进程的文件 / 偏好读写落地（安卓 java.io.File、SharedPreferences 在纯逻辑模块里被抽成接口，
// 这里给出鸿蒙实现）。路径布局同安卓 core/DataDirs.kt：
//
//   <userRoot>/mobile/keyboard.toml        键盘配置（ui.android.*）
//   <userRoot>/mobile/keymap.toml          用户手写键位覆盖
//   <userRoot>/mobile/keymap_editor.toml   设置页「自定义键位」写的差异
//   <userRoot>/mobile/skins/<id>/skin.toml 用户皮肤；<dataDir>/skins 是内置皮肤
//   <userRoot>/mobile/skin_prefs.toml      皮肤选择与几何旋钮
//   <userRoot>/mobile/icons/               覆盖图标
//
// 覆盖解析（resolveDataFile）与安卓同语义：mobile/ 下同名文件整体替代 data/ 下那份，都没有返回 null。
import { fileIo as fs } from '@kit.CoreFileKit';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { tomlToJson } from 'libwind_harmony.so';
import { TomlTable } from '../common/Toml';
import { DataDirs } from '../core/DataDirs';
import { TextFile } from '../core/UserConfig';
import { DataFile } from '../keyboard/LayoutRepository';
import { SkinFileSystem } from '../skin/SkinStore';
import { ClipboardFs } from '../core/ClipboardStore';
import { RecentPrefs, decodePrefsText, encodePrefsText } from '../core/RecentStore';

/** TOML 文本 → TomlTable（绑定层 tomlToJson，与核心同一份解析器）；语法错抛 Error */
export function parseToml(text: string): TomlTable {
  return JSON.parse(tomlToJson(text)) as TomlTable;
}

function parentOf(path: string): string {
  const i = path.lastIndexOf('/');
  return i > 0 ? path.substring(0, i) : path;
}

function ensureDir(path: string): void {
  if (!fs.accessSync(path)) {
    fs.mkdirSync(path, true);
  }
}

function statOrNull(path: string): fs.Stat | null {
  try {
    return fs.statSync(path);
  } catch (e) {
    return null;
  }
}

function isFileAt(path: string): boolean {
  const st = statOrNull(path);
  return st !== null && st.isFile();
}

/** 修改时间（毫秒）：Stat.mtime 是秒，有纳秒字段时用它，分辨率高一些（同一秒两次写也分得出） */
function mtimeMs(path: string): number {
  const st = statOrNull(path);
  if (st === null) {
    return 0;
  }
  const ns = st.mtimeNs;
  return ns !== undefined && ns > 0 ? Math.floor(Number(ns) / 1000000) : st.mtime * 1000;
}

function sizeOf(path: string): number {
  const st = statOrNull(path);
  return st === null ? 0 : st.size;
}

function readTextAt(path: string): string {
  return fs.readTextSync(path);
}

function writeTextAt(path: string, text: string): void {
  ensureDir(parentOf(path));
  const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(file.fd, text);
  } finally {
    fs.closeSync(file);
  }
}

/** 一个普通文件：同时满足 UserConfig 的 TextFile 与布局 / 键位仓库的 DataFile */
export class FsFile implements TextFile, DataFile {
  path: string;

  constructor(path: string) {
    this.path = path;
  }

  isFile(): boolean {
    return isFileAt(this.path);
  }

  lastModified(): number {
    return mtimeMs(this.path);
  }

  length(): number {
    return sizeOf(this.path);
  }

  readText(): string {
    return readTextAt(this.path);
  }

  writeText(text: string): void {
    writeTextAt(this.path, text);
  }
}

/** 安卓 DataDirs 里移动端独有的那一组路径 */
export class MobilePaths {
  readonly dirs: DataDirs;
  readonly mobileDir: string;
  readonly keyboardConfigFile: string;
  readonly keymapFile: string;
  readonly keymapEditorFile: string;
  readonly userSkinsDir: string;
  readonly skinPrefsFile: string;
  readonly builtinSkinsDir: string;
  readonly iconsDir: string;

  constructor(dirs: DataDirs) {
    this.dirs = dirs;
    this.mobileDir = dirs.userRoot + '/mobile';
    this.keyboardConfigFile = this.mobileDir + '/keyboard.toml';
    this.keymapFile = this.mobileDir + '/keymap.toml';
    this.keymapEditorFile = this.mobileDir + '/keymap_editor.toml';
    this.userSkinsDir = this.mobileDir + '/skins';
    this.skinPrefsFile = this.mobileDir + '/skin_prefs.toml';
    this.builtinSkinsDir = dirs.dataDir + '/skins';
    this.iconsDir = this.mobileDir + '/icons';
  }

  ensureCreated(): void {
    ensureDir(this.mobileDir);
  }

  /** 覆盖解析：mobile/ 优先、data/ 兜底；都没有返回 null（调用方回退内置） */
  resolveDataFile(rel: string): FsFile | null {
    const user = this.mobileDir + '/' + rel;
    if (isFileAt(user)) {
      return new FsFile(user);
    }
    const factory = this.dirs.dataDir + '/' + rel;
    if (isFileAt(factory)) {
      return new FsFile(factory);
    }
    return null;
  }
}

export class FsSkinFs implements SkinFileSystem {
  isFile(path: string): boolean {
    return isFileAt(path);
  }

  isDirectory(path: string): boolean {
    const st = statOrNull(path);
    return st !== null && st.isDirectory();
  }

  listNames(dir: string): string[] | null {
    if (!this.isDirectory(dir)) {
      return null;
    }
    try {
      return fs.listFileSync(dir);
    } catch (e) {
      return null;
    }
  }

  readText(path: string): string {
    return readTextAt(path);
  }

  writeText(path: string, text: string): void {
    writeTextAt(path, text);
  }

  lastModified(path: string): number {
    return mtimeMs(path);
  }

  length(path: string): number {
    return sizeOf(path);
  }
}

export class FsClipboardFs implements ClipboardFs {
  isFile(path: string): boolean {
    return isFileAt(path);
  }

  readText(path: string): string {
    return readTextAt(path);
  }

  writeText(path: string, text: string): void {
    writeTextAt(path, text);
  }

  rename(from: string, to: string): boolean {
    try {
      fs.renameSync(from, to);
      return true;
    } catch (e) {
      return false;
    }
  }
}

/** 最近使用（表情 / 符号）各用一个 preferences 文件，名字沿用安卓的 recent_emoji / recent_symbol */
export class PrefsRecent implements RecentPrefs {
  private prefs: preferences.Preferences;

  constructor(ctx: common.Context, name: string) {
    this.prefs = preferences.getPreferencesSync(ctx, { name: name } as preferences.Options);
  }

  getString(key: string): string | null {
    const v = this.prefs.getSync(key, '') as string;
    return v.length === 0 ? null : decodePrefsText(v);
  }

  putString(key: string, value: string): void {
    // 条目以控制字符分隔，原样存重启后读不回（见 encodePrefsText）
    this.prefs.putSync(key, encodePrefsText(value));
    // 同步落盘：最近使用 / 键盘状态写完进程可能马上被杀（force-stop、系统回收），异步 flush 会丢
    this.prefs.flushSync();
  }
}

/** 键盘自己的小状态（安卓 SharedPreferences：ime_state / ime_onboarding） */
export class StatePrefs {
  private prefs: preferences.Preferences;

  constructor(ctx: common.Context, name: string) {
    this.prefs = preferences.getPreferencesSync(ctx, { name: name } as preferences.Options);
  }

  getString(key: string): string | null {
    const v = this.prefs.getSync(key, '') as string;
    return v.length === 0 ? null : v;
  }

  putString(key: string, value: string): void {
    this.prefs.putSync(key, value);
    // 同步落盘：最近使用 / 键盘状态写完进程可能马上被杀（force-stop、系统回收），异步 flush 会丢
    this.prefs.flushSync();
  }

  getBoolean(key: string, def: boolean): boolean {
    return this.prefs.getSync(key, def) as boolean;
  }

  putBoolean(key: string, value: boolean): void {
    this.prefs.putSync(key, value);
    // 同步落盘：最近使用 / 键盘状态写完进程可能马上被杀（force-stop、系统回收），异步 flush 会丢
    this.prefs.flushSync();
  }

  /** 字符串集合（安卓 putStringSet）：存成 JSON 数组 */
  getStringSet(key: string): Set<string> {
    const raw = this.getString(key);
    if (raw === null) {
      return new Set<string>();
    }
    try {
      return new Set<string>(JSON.parse(raw) as string[]);
    } catch (e) {
      return new Set<string>();
    }
  }

  putStringSet(key: string, value: Set<string>): void {
    this.putString(key, JSON.stringify(Array.from(value)));
  }
}
