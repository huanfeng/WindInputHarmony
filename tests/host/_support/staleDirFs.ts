// 测试用：内存里的一个平铺目录（对应安卓测试里的临时目录），路径 → 修改时间；子目录另记。
import type { StaleDirFs } from '../../../entry/src/main/ets/core/TransferTemp';

export class MemStaleDirFs implements StaleDirFs {
  files: Map<string, number> = new Map();
  dirs: Set<string> = new Set();

  list(dir: string): string[] {
    const prefix = dir + '/';
    return [...this.files.keys(), ...this.dirs].filter((p) => p.startsWith(prefix)).map((p) => p.substring(prefix.length));
  }

  isFile(path: string): boolean {
    return this.files.has(path);
  }

  lastModified(path: string): number {
    return this.files.get(path) ?? 0;
  }

  remove(path: string): boolean {
    return this.files.delete(path);
  }
}
