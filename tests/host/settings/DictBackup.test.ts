// 移植自安卓 app/src/test/.../settings/DictBackupTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import {
  ByteSource, DictBackupSection, LocalDateTime, describeDictImport, dictBackupFileName, readLimited,
} from '../../../entry/src/main/ets/settings/DictBackup';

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

describe('DictBackup', () => {
  // 与电脑版导出同名同后缀，电脑版的文件对话框按 yaml 过滤才看得见
  it('fileNameMatchesDesktop', () => {
    expect(dictBackupFileName('wubi86', new LocalDateTime(2026, 10, 20, 9, 5, 7))).toBe('wubi86-20261020-090507.wdict.yaml');
  });

  it('describeListsNonZeroCountsPerSection', () => {
    const text = describeDictImport([
      new DictBackupSection('userWords', 3, 1, 9, 0),
      new DictBackupSection('freq', 120, 0, 0, 2),
    ]);
    expect(text).toBe('已导入：个人词新增 3、更新 1；词频 120 条、跳过 2');
  });

  // 重导同一份文件：全是 unchanged，要说清楚不是失败
  it('describeSaysNothingNewWhenAllUnchanged', () => {
    expect(describeDictImport([new DictBackupSection('userWords', 0, 0, 42, 0)])).toBe('导入完成，没有新内容');
  });

  // 全被跳过：要说「没导入」和怎么改，不能写成「已导入：跳过 1」
  it('describeAllSkippedExplainsFormat', () => {
    expect(describeDictImport([new DictBackupSection('userWords', 0, 0, 0, 1)]))
      .toBe('没有导入任何词条：1 行认不出。文本词表每行写「编码<Tab>词」');
  });

  // 读到上限以内照常返回；超出就停下返回 null，不靠文件描述符报的长度
  it('readLimitedStopsPastTheCap', () => {
    const small = new Uint8Array(100).fill(1);
    expect(readLimited(sourceOf(small), 100)!.length).toBe(100);
    expect(readLimited(sourceOf(new Uint8Array(101)), 100)).toBeNull();
  });
});
