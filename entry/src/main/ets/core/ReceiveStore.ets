// 互传收到的文件（移植自安卓 core/ReceiveStore.kt 的纯逻辑）：核心先落在应用私有目录，再转存到用户看得到的地方。
// 这里只有类型、目录核对、同名去重与过期残留的判定；转存、发通知是平台层的事。
import { removeStaleFiles, StaleDirFs } from './TransferTemp';

export class ReceiveStore {
  /** 下载目录下的子目录名 */
  static readonly FOLDER: string = '清风接收';
  /** 相对存储根的路径 */
  static readonly RELATIVE_PATH: string = 'Download/清风接收';
  /** 核心落盘的私有接收目录（filesDir 下的子目录名） */
  static readonly PRIVATE_DIR_NAME: string = 'transfer';

  /** 核心回调里的 kind（与 wind-mobile TRANSFER_KIND_* 一致） */
  static readonly KIND_FILE: number = 0;
  static readonly KIND_IMAGE: number = 1;
  static readonly KIND_TEXT: number = 2;

  /** 私有接收目录里的残留多久算过期：转存失败留下的 24 小时，没写完的 .qfpart（旧版 .part）10 分钟没动过 */
  static readonly STALE_MS: number = 24 * 3600000;
  static readonly STALE_PART_MS: number = 10 * 60000;

  /** 按落盘名的扩展名定 MIME（名字由核心按种类定扩展名）；文本一律 text/plain */
  static mimeFor(name: string, kind: number): string {
    if (kind === ReceiveStore.KIND_TEXT) {
      return 'text/plain';
    }
    const dot = name.lastIndexOf('.');
    switch (dot < 0 ? '' : name.substring(dot + 1).toLowerCase()) {
      case 'png':
        return 'image/png';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'webp':
        return 'image/webp';
      case 'gif':
        return 'image/gif';
      case 'bmp':
        return 'image/bmp';
      case 'heic':
        return 'image/heic';
      case 'txt':
        return 'text/plain';
      default:
        return 'application/octet-stream';
    }
  }

  /** 绝对路径按字面规整：去掉重复的斜杠、`.` 与 `..` */
  static normalizePath(path: string): string {
    const out: string[] = [];
    for (const seg of path.split('/')) {
      if (seg === '..') {
        out.pop();
      } else if (seg.length > 0 && seg !== '.') {
        out.push(seg);
      }
    }
    return '/' + out.join('/');
  }

  /**
   * file 是否直接位于 dir 下（规整后比较，防 `..`）；只转存核心自己落的文件。
   * @param canonical 路径规整，抛错按「不在」算。默认只按字面规整、不解析符号链接，
   *   要防链接的调用方传能解析链接的实现，或另查文件本身不是链接
   */
  static isInside(dir: string, file: string,
    canonical: (path: string) => string = (p: string): string => ReceiveStore.normalizePath(p)): boolean {
    try {
      const f = canonical(file);
      const d = canonical(dir);
      const slash = f.lastIndexOf('/');
      if (slash < 0 || slash === f.length - 1) {
        return false;
      }
      return (slash === 0 ? '/' : f.substring(0, slash)) === d;
    } catch (e) {
      return false;
    }
  }

  /** 目录里不存在的文件名：`a.png`、`a (2).png`…；exists 查同目录下有没有这个名字 */
  static uniqueName(name: string, exists: (name: string) => boolean): string {
    const dot = name.lastIndexOf('.');
    const stem = dot > 0 ? name.substring(0, dot) : name;
    const ext = dot > 0 ? name.substring(dot) : '';
    let out = name;
    let n = 2;
    while (exists(out)) {
      out = `${stem} (${n})${ext}`;
      n++;
    }
    return out;
  }

  static isStale(name: string, lastModifiedMs: number, nowMs: number): boolean {
    const part = name.endsWith('.qfpart') || name.endsWith('.part');
    return nowMs - lastModifiedMs > (part ? ReceiveStore.STALE_PART_MS : ReceiveStore.STALE_MS);
  }

  /** 清掉 dir 里过期的残留，返回删了几个 */
  static cleanStale(dir: string, nowMs: number, fs: StaleDirFs): number {
    return removeStaleFiles(dir, fs, (name: string, at: number): boolean => ReceiveStore.isStale(name, at, nowMs));
  }
}
