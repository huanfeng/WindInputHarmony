// 要发送的文件核心没法直接随机读时，先拷进临时目录再交给核心（移植自安卓 core/TransferTemp.kt 的纯逻辑）。
// 拷完打开后立即删掉路径，描述符交给核心，核心关闭时空间即释放；崩溃留下的残留在建同步句柄时按 isStale 清掉。
// 放应用的 cacheDir：不进系统备份，空间紧时系统可回收。文件操作经 StaleDirFs 注入。

/** 清理残留要用的文件操作 */
export interface StaleDirFs {
  /** 目录下的条目名（不含路径）；目录不存在或读不了返回空表，不抛 */
  list(dir: string): string[];
  isFile(path: string): boolean;
  /** 修改时间（unix 毫秒） */
  lastModified(path: string): number;
  /** 删文件；失败返回 false，不抛 */
  remove(path: string): boolean;
}

/** 删掉 dir 里判为过期的文件（子目录不动），返回删了几个 */
export function removeStaleFiles(dir: string, fs: StaleDirFs,
  stale: (name: string, lastModifiedMs: number) => boolean): number {
  let n = 0;
  for (const name of fs.list(dir)) {
    const path = `${dir}/${name}`;
    if (fs.isFile(path) && stale(name, fs.lastModified(path)) && fs.remove(path)) {
      n++;
    }
  }
  return n;
}

export class TransferTemp {
  /** cacheDir 下的子目录名 */
  static readonly DIR_NAME: string = 'transfer-tmp';
  /** 多久没动过算残留（正在拷的文件修改时间一直在更新） */
  static readonly STALE_MS: number = 10 * 60000;
  /** 拷之前至少要剩的空间（同核心 SPACE_MARGIN） */
  static readonly SPACE_MARGIN: number = 64 * 1024 * 1024;

  static isStale(lastModifiedMs: number, nowMs: number): boolean {
    return nowMs - lastModifiedMs > TransferTemp.STALE_MS;
  }

  /** 剩余空间够不够拷 size 字节（未知大小按 0 算，拷的时候另有上限） */
  static enoughSpace(free: number, size: number): boolean {
    return free >= Math.max(size, 0) + TransferTemp.SPACE_MARGIN;
  }

  /** 清掉残留，返回删了几个 */
  static cleanStale(dir: string, nowMs: number, fs: StaleDirFs): number {
    return removeStaleFiles(dir, fs, (_name: string, at: number): boolean => TransferTemp.isStale(at, nowMs));
  }
}
