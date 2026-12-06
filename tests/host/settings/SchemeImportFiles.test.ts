// 移植自安卓 app/src/test/.../settings/SchemeImportFilesTest.kt（用例一一对应）
// 安卓的临时文件换成内存里的 ByteSink / ByteSource
import { describe, expect, it } from 'vitest';
import { ByteSource } from '../../../entry/src/main/ets/settings/DictBackup';
import { ByteSink, copyLimited } from '../../../entry/src/main/ets/settings/SchemeImport';

class MemSink implements ByteSink {
  chunks: number[] = [];
  exists = true;
  write(buf: Uint8Array, off: number, len: number): void {
    for (let i = 0; i < len; i++) {
      this.chunks.push(buf[off + i]);
    }
  }
  close(): void {}
  delete(): void {
    this.exists = false;
  }
}

function sourceOf(data: Uint8Array): ByteSource {
  let pos = 0;
  return {
    read(buf: Uint8Array): number {
      if (pos >= data.length) {
        return -1;
      }
      const n = Math.min(buf.length, data.length - pos);
      buf.set(data.subarray(pos, pos + n));
      pos += n;
      return n;
    },
  };
}

describe('SchemeImportFiles', () => {
  it('copiesWhenWithinLimit', () => {
    const data = new Uint8Array(300_000).map((_, i) => i % 251);
    const dest = new MemSink();
    expect(copyLimited(sourceOf(data), dest, 300_000)).toBe(true);
    expect(Uint8Array.from(dest.chunks)).toEqual(data);
  });

  // 超限：返回 false 且不留半截文件（描述符报的长度不可信，所以按实际读到的字节判）
  it('overLimitStopsAndDeletesPartialFile', () => {
    const dest = new MemSink();
    const endless: ByteSource = {
      read(buf: Uint8Array): number {
        buf.fill(1);
        return buf.length;
      },
    };
    expect(copyLimited(endless, dest, 1_000_000)).toBe(false);
    expect(dest.exists).toBe(false);
  });
});
