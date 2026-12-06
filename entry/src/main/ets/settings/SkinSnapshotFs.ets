// 设置页用的皮肤文件系统快照（安卓无对应：安卓 SkinSection 经 dataDirs.skinStore() 直接读写本进程文件，
// 这里设置 App 与输入法进程分沙箱，皮肤文件只能经 RPC 取）。
//
// SkinStore 要的是同步的 SkinFileSystem。做法：进页面时把内置皮肤目录、用户皮肤目录、skin_prefs.toml 一次
// 拉成快照（SkinSnapshotFs），SkinStore 照常在快照上 list / activate / setActive / setGeometryAdjust；
// 写（只有 skin_prefs.toml）先改快照，再经 onWrite 交给调用方异步提交——与 RpcTextFile 乐观写同一思路。
// 路径形如 `<根>/<相对路径>`（根 = data / mobile，对应 file.* 的 root），所以 SkinStore 的三个目录参数
// 用 SKIN_BUILTIN_DIR / SKIN_USER_DIR / SKIN_PREFS_FILE。
import { SkinFileSystem } from '../skin/SkinStore';

export const SKIN_BUILTIN_DIR: string = 'data/skins';
export const SKIN_USER_DIR: string = 'mobile/skins';
export const SKIN_PREFS_FILE: string = 'mobile/skin_prefs.toml';

/** 'mobile/skins/x/skin.toml' → ['mobile', 'skins/x/skin.toml']：file.* 的 root 与相对路径 */
export function splitRootPath(path: string): string[] {
  const i = path.indexOf('/');
  return i < 0 ? [path, ''] : [path.substring(0, i), path.substring(i + 1)];
}

function utf8Length(s: string): number {
  let n = 0;
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    if (c < 0x80) {
      n += 1;
    } else if (c < 0x800) {
      n += 2;
    } else if (c >= 0xD800 && c <= 0xDBFF) {
      n += 4;
      i++;
    } else {
      n += 3;
    }
  }
  return n;
}

export class SkinSnapshotFs implements SkinFileSystem {
  private files: Map<string, string> = new Map<string, string>();
  private mtimes: Map<string, number> = new Map<string, number>();
  /** 目录 → 直接子项名 */
  private dirs: Map<string, string[]> = new Map<string, string[]>();
  private onWrite: (path: string, text: string) => void;

  constructor(onWrite: (path: string, text: string) => void) {
    this.onWrite = onWrite;
  }

  putFile(path: string, text: string, mtime: number): void {
    this.files.set(path, text);
    this.mtimes.set(path, mtime);
  }

  /** 目录存在，子项名为 names（含子目录名） */
  putDir(path: string, names: string[]): void {
    this.dirs.set(path, names);
  }

  isFile(path: string): boolean {
    return this.files.has(path);
  }

  isDirectory(path: string): boolean {
    return this.dirs.has(path);
  }

  listNames(dir: string): string[] | null {
    const v = this.dirs.get(dir);
    return v === undefined ? null : v;
  }

  readText(path: string): string {
    const v = this.files.get(path);
    if (v === undefined) {
      throw new Error('文件不存在：' + path);
    }
    return v;
  }

  writeText(path: string, text: string): void {
    this.files.set(path, text);
    // 本地戳只增不减（SkinStore 缓存判据用）
    this.mtimes.set(path, Math.max((this.mtimes.get(path) ?? 0) + 1, Date.now()));
    this.onWrite(path, text);
  }

  lastModified(path: string): number {
    return this.mtimes.get(path) ?? 0;
  }

  length(path: string): number {
    const v = this.files.get(path);
    return v === undefined ? 0 : utf8Length(v);
  }
}
