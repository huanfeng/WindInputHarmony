// 测试用：把 node:fs 适配成纯逻辑模块要的文件系统接口（SkinFileSystem / IconOverlayFs）。
import * as fs from 'node:fs';
import * as path from 'node:path';
import type { SkinFileSystem } from '../../../entry/src/main/ets/skin/SkinStore';
import { IconDirEntry } from '../../../entry/src/main/ets/keyboard/IconSet';
import type { IconOverlayFs } from '../../../entry/src/main/ets/keyboard/IconSet';

export class NodeSkinFs implements SkinFileSystem, IconOverlayFs {
  isFile(p: string): boolean {
    try {
      return fs.statSync(p).isFile();
    } catch {
      return false;
    }
  }
  isDirectory(p: string): boolean {
    try {
      return fs.statSync(p).isDirectory();
    } catch {
      return false;
    }
  }
  listNames(dir: string): string[] | null {
    try {
      return fs.readdirSync(dir);
    } catch {
      return null;
    }
  }
  readText(p: string): string {
    return fs.readFileSync(p, 'utf8');
  }
  writeText(p: string, text: string): void {
    fs.mkdirSync(path.dirname(p), { recursive: true });
    fs.writeFileSync(p, text, 'utf8');
  }
  lastModified(p: string): number {
    try {
      return fs.statSync(p).mtimeMs;
    } catch {
      return 0;
    }
  }
  length(p: string): number {
    try {
      return fs.statSync(p).size;
    } catch {
      return 0;
    }
  }
  listEntries(dir: string): IconDirEntry[] | null {
    const names = this.listNames(dir);
    if (names === null) {
      return null;
    }
    return names.map((n) => {
      const p = `${dir}/${n}`;
      return new IconDirEntry(n, this.isFile(p), this.lastModified(p), this.length(p));
    });
  }
}
