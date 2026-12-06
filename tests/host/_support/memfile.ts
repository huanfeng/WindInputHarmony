// 测试用：内存里的 TextFile（对应安卓测试里的 TemporaryFolder 临时文件）。
// 修改时间用递增计数模拟，另可 setLastModified 手动拨动（模拟进程外改文件）。
import type { TextFile } from '../../../entry/src/main/ets/core/UserConfig';

let seq = 0;

export class MemTextFile implements TextFile {
  path: string;
  private text: string | null = null;
  private modified = 0;

  constructor(path?: string) {
    this.path = path ?? `mem://${++seq}`;
  }

  isFile(): boolean {
    return this.text !== null;
  }

  lastModified(): number {
    return this.modified;
  }

  setLastModified(ms: number): void {
    this.modified = ms;
  }

  length(): number {
    return this.text === null ? 0 : Buffer.byteLength(this.text, 'utf8');
  }

  readText(): string {
    if (this.text === null) {
      throw new Error('文件不存在');
    }
    return this.text;
  }

  writeText(text: string): void {
    this.text = text;
    this.modified = Math.max(this.modified + 1, Date.now());
  }
}
