// 移植自安卓 app/src/test/.../core/TransferTempTest.kt（用例一一对应；临时目录换成内存实现）
// 分享文件的临时拷贝：残留判定、空间判定
import { describe, expect, it } from 'vitest';
import { TransferTemp } from '../../../entry/src/main/ets/core/TransferTemp';
import { MemStaleDirFs } from '../_support/staleDirFs';

describe('TransferTemp', () => {
  it('staleAndSpace', () => {
    expect(TransferTemp.isStale(0, TransferTemp.STALE_MS)).toBe(false);
    expect(TransferTemp.isStale(0, TransferTemp.STALE_MS + 1)).toBe(true);
    expect(TransferTemp.enoughSpace(TransferTemp.SPACE_MARGIN + 10, 10)).toBe(true);
    expect(TransferTemp.enoughSpace(TransferTemp.SPACE_MARGIN + 9, 10)).toBe(false);
    // 大小未知按 0
    expect(TransferTemp.enoughSpace(TransferTemp.SPACE_MARGIN, -1)).toBe(true);
  });

  // 只删残留，正在拷的（刚动过）留着；目录不存在不出错
  it('cleanStaleOnlyRemovesOld', () => {
    const now = 1_000_000_000;
    const fs = new MemStaleDirFs();
    fs.files.set('/tmp/send-1.tmp', now - TransferTemp.STALE_MS - 60_000);
    fs.files.set('/tmp/send-2.tmp', now);
    fs.dirs.add('/tmp/sub');
    expect(TransferTemp.cleanStale('/tmp', now, fs)).toBe(1);
    expect([...fs.files.keys()]).toEqual(['/tmp/send-2.tmp']);
    expect(TransferTemp.cleanStale('/none', now, fs)).toBe(0);
  });
});
