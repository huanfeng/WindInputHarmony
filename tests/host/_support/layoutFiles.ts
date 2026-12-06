// Layout 区测试的公共小工具：内存 DataFile、随包数据读取。
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import type { DataFile } from '../../../entry/src/main/ets/keyboard/LayoutRepository';

/** 随包数据根（rawfile/data，由 scripts/sync-data.sh 从安卓 assets/data 同步） */
export function bundledDataPath(rel: string): string {
  return fileURLToPath(new URL(`../../../entry/src/main/resources/rawfile/data/${rel}`, import.meta.url));
}

export function readBundled(rel: string): string {
  return readFileSync(bundledDataPath(rel), 'utf8');
}

/** 内存里的「文件」：写入即改长度，mtime 由测试显式控制（对应 File.setLastModified） */
export class MemFile implements DataFile {
  path: string;
  exists = false;
  text = '';
  modified = 0;

  constructor(path: string) {
    this.path = path;
  }

  isFile(): boolean {
    return this.exists;
  }

  lastModified(): number {
    return this.exists ? this.modified : 0;
  }

  length(): number {
    return this.exists ? Buffer.byteLength(this.text, 'utf8') : 0;
  }

  readText(): string {
    if (!this.exists) {
      throw new Error('ENOENT');
    }
    return this.text;
  }

  /** 写文件：mtime 默认推进 1ms，模拟真实写入 */
  write(text: string, mtime?: number): void {
    this.exists = true;
    this.text = text;
    this.modified = mtime === undefined ? this.modified + 1 : mtime;
  }

  delete(): void {
    this.exists = false;
  }
}
