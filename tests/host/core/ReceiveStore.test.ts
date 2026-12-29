// 移植自安卓 app/src/test/.../core/ReceiveStoreTest.kt（用例一一对应；临时目录换成内存实现）
// 互传转存的纯逻辑：相对路径、MIME、私有目录核对、同名去重
import { describe, expect, it } from 'vitest';
import { ReceiveStore } from '../../../entry/src/main/ets/core/ReceiveStore';
import { MemStaleDirFs } from '../_support/staleDirFs';

describe('ReceiveStore', () => {
  it('relativePathIsDownloadSubfolder', () => {
    expect(ReceiveStore.RELATIVE_PATH).toBe('Download/清风接收');
    expect(ReceiveStore.RELATIVE_PATH).toBe('Download/' + ReceiveStore.FOLDER);
  });

  it('mimeFromExtension', () => {
    expect(ReceiveStore.mimeFor('图片-1.jpg', ReceiveStore.KIND_IMAGE)).toBe('image/jpeg');
    expect(ReceiveStore.mimeFor('a.JPEG', ReceiveStore.KIND_IMAGE)).toBe('image/jpeg');
    expect(ReceiveStore.mimeFor('a.png', ReceiveStore.KIND_IMAGE)).toBe('image/png');
    expect(ReceiveStore.mimeFor('a.webp', ReceiveStore.KIND_IMAGE)).toBe('image/webp');
    expect(ReceiveStore.mimeFor('a.gif', ReceiveStore.KIND_IMAGE)).toBe('image/gif');
    expect(ReceiveStore.mimeFor('a.bmp', ReceiveStore.KIND_IMAGE)).toBe('image/bmp');
    expect(ReceiveStore.mimeFor('a.heic', ReceiveStore.KIND_IMAGE)).toBe('image/heic');
    expect(ReceiveStore.mimeFor('a', ReceiveStore.KIND_FILE)).toBe('application/octet-stream');
    expect(ReceiveStore.mimeFor('a.exe', ReceiveStore.KIND_FILE)).toBe('application/octet-stream');
  });

  it('textKindIsAlwaysPlainText', () => {
    expect(ReceiveStore.mimeFor('文本-1.txt', ReceiveStore.KIND_TEXT)).toBe('text/plain');
    expect(ReceiveStore.mimeFor('x.png', ReceiveStore.KIND_TEXT)).toBe('text/plain');
  });

  it('onlyFilesDirectlyInReceiveDirArePublished', () => {
    const dir = '/data/files/transfer';
    expect(ReceiveStore.isInside(dir, `${dir}/a.png`)).toBe(true);
    expect(ReceiveStore.isInside(dir + '/', `${dir}//./a.png`)).toBe(true);
    expect(ReceiveStore.isInside(dir, `${dir}/../a.png`)).toBe(false);
    expect(ReceiveStore.isInside(dir, `${dir}/sub/a.png`)).toBe(false);
    expect(ReceiveStore.isInside(dir, '/data/files/a.png')).toBe(false);
    expect(ReceiveStore.isInside(dir, dir)).toBe(false);
  });

  // 鸿蒙补充：能解析链接的规整由调用方传入，链接到别处的不算；规整抛错按「不在」算
  it('isInsideUsesGivenCanonicalizer', () => {
    const dir = '/data/files/transfer';
    const link = (p: string): string => p === `${dir}/link.png` ? '/data/files/secret.png' : p;
    expect(ReceiveStore.isInside(dir, `${dir}/link.png`, link)).toBe(false);
    expect(ReceiveStore.isInside(dir, `${dir}/a.png`, link)).toBe(true);
    expect(ReceiveStore.isInside(dir, `${dir}/a.png`, (): string => {
      throw new Error('读不了');
    })).toBe(false);
  });

  it('uniqueFileAddsNumberBeforeExtension', () => {
    const names = new Set<string>();
    const exists = (n: string): boolean => names.has(n);
    expect(ReceiveStore.uniqueName('a.png', exists)).toBe('a.png');
    names.add('a.png');
    expect(ReceiveStore.uniqueName('a.png', exists)).toBe('a (2).png');
    names.add('a (2).png');
    expect(ReceiveStore.uniqueName('a.png', exists)).toBe('a (3).png');
    names.add('noext');
    expect(ReceiveStore.uniqueName('noext', exists)).toBe('noext (2)');
    names.add('.hidden');
    expect(ReceiveStore.uniqueName('.hidden', exists)).toBe('.hidden (2)');
  });

  it('staleRulesByAge', () => {
    const now = 100 * 24 * 3600_000;
    expect(ReceiveStore.isStale('a.png', now - ReceiveStore.STALE_MS, now)).toBe(false);
    expect(ReceiveStore.isStale('a.png', now - ReceiveStore.STALE_MS - 1, now)).toBe(true);
    // 正在写的 .part 不动；10 分钟没动过的算中断残留
    expect(ReceiveStore.isStale('a.png.part', now - ReceiveStore.STALE_PART_MS, now)).toBe(false);
    expect(ReceiveStore.isStale('a.png.part', now - ReceiveStore.STALE_PART_MS - 1, now)).toBe(true);
    // 核心的临时后缀是 .qfpart
    expect(ReceiveStore.isStale('a.zip.qfpart', now - ReceiveStore.STALE_PART_MS, now)).toBe(false);
    expect(ReceiveStore.isStale('a.zip.qfpart', now - ReceiveStore.STALE_PART_MS - 1, now)).toBe(true);
  });

  it('cleanStaleRemovesOnlyExpired', () => {
    const now = 1_000_000_000;
    const fs = new MemStaleDirFs();
    fs.files.set('/d/old.png', now - ReceiveStore.STALE_MS - 60_000);
    fs.files.set('/d/fresh.png', now - 60_000);
    fs.files.set('/d/b.jpg.part', now - 60_000);
    fs.files.set('/d/c.jpg.part', now - ReceiveStore.STALE_PART_MS - 60_000);
    expect(ReceiveStore.cleanStale('/d', now, fs)).toBe(2);
    expect([...fs.files.keys()]).toEqual(['/d/fresh.png', '/d/b.jpg.part']);
    // 目录不存在也不出错
    expect(ReceiveStore.cleanStale('/missing', now, fs)).toBe(0);
  });
});
