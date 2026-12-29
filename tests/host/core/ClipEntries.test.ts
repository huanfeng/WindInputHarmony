// 移植自安卓 app/src/test/.../core/ClipEntriesTest.kt（用例一一对应）
// 未移植：sensitiveFlagIsReadRegardlessOfType（鸿蒙剪贴板没有 IS_SENSITIVE 标记，只认本包的 tag，见 ClipboardStore.test）
import { describe, expect, it } from 'vitest';
import { ClipEntries, ClipEntry } from '../../../entry/src/main/ets/core/ClipEntries';

/** 恰好只有一条时取它（同 Kotlin 的 list().single()） */
function single(c: ClipEntries): ClipEntry {
  const l = c.list();
  expect(l.length).toBe(1);
  return l[0];
}

describe('ClipEntries', () => {
  it('syncedItemIsAddedOnceById', () => {
    const c = new ClipEntries();
    expect(c.addFromSync('账号', 'desk', 'desk-1-0001', 1)).toBe(true);
    expect(c.addFromSync('密码', 'desk', 'desk-2-0002', 2)).toBe(true);
    expect(c.addFromSync('账号', 'desk', 'desk-1-0001', 3), '同 id 再到不重复收').toBe(false);
    expect(c.list().map((i) => i.text)).toEqual(['密码', '账号']);
    expect(c.list().at(-1)!.time).toEqual(1);
  });

  it('syncedItemCarriesSourceDevice', () => {
    const c = new ClipEntries();
    c.addFromSync('t', '我的电脑', 'a-1-0001', 1);
    expect(single(c).from).toEqual('我的电脑');
    c.add('本机', 2);
    expect(c.list()[0].from).toBeNull();
  });

  it('syncedItemsStayInMemoryUntilPinned', () => {
    const c = new ClipEntries();
    c.add('本机', 1);
    c.addFromSync('同步', 'desk', 'd-1-0001', 2);
    expect(c.persistable().map((i) => i.text)).toEqual(['本机']);
    c.setPinned('同步', true);
    expect(new Set(c.persistable().map((i) => i.text))).toEqual(new Set(['本机', '同步']));
  });

  it('syncedTextAlreadyCopiedLocallyKeepsBeingPersisted', () => {
    const c = new ClipEntries();
    c.add('同一段', 1);
    c.addFromSync('同一段', 'desk', 'd-1-0001', 2);
    const e = single(c);
    expect(e.from).toEqual('desk');
    expect(e.time).toEqual(2);
    expect(c.persistable().map((i) => i.text)).toEqual(['同一段']);
  });

  it('seenIdsAreBounded', () => {
    const c = new ClipEntries(10, 2);
    c.addFromSync('1', 'd', 'id1', 1);
    c.addFromSync('2', 'd', 'id2', 2);
    c.addFromSync('3', 'd', 'id3', 3);
    expect(c.addFromSync('1', 'd', 'id1', 4), '最早的 id 已被挤出，可再收').toBe(true);
    expect(c.addFromSync('3', 'd', 'id3', 5)).toBe(false);
  });

  it('capAppliesToSyncedItemsToo', () => {
    const c = new ClipEntries(2);
    c.add('a', 1);
    c.addFromSync('b', 'd', 'i1', 2);
    c.addFromSync('c', 'd', 'i2', 3);
    expect(c.list().map((i) => i.text)).toEqual(['c', 'b']);
  });

  // 自动写入：同步写进系统剪贴板、监听随即报回的那一次，只留内存，不进历史文件
  it('textWrittenBySyncStaysInMemory', () => {
    const c = new ClipEntries();
    c.expectSyncWrite('收到的密码');
    c.add('收到的密码', 1);
    expect(c.list().map((i) => i.text)).toEqual(['收到的密码']);
    expect(c.persistable().length === 0, '不落盘').toBe(true);
    // 同步条目随后才到：标上来源，仍只在内存
    expect(c.addFromSync('收到的密码', 'desk', 'd-1-0001', 2)).toBe(true);
    expect(single(c).from).toEqual('desk');
    expect(c.persistable().length === 0).toBe(true);
    // 只抵一次：之后本机再复制别的照常落盘
    c.add('本机的', 3);
    expect(c.persistable().map((i) => i.text)).toEqual(['本机的']);
  });

  it('syncWriteExpectationIsConsumedOnce', () => {
    const c = new ClipEntries();
    c.expectSyncWrite('x');
    expect(c.consumeSyncWrite('x')).toBe(true);
    expect(c.consumeSyncWrite('x')).toBe(false);
    expect(c.consumeSyncWrite('y')).toBe(false);
  });

  // 关掉同步剪贴板：同步来的（未置顶）条目清掉，本机与置顶的留着
  it('clearSyncKeepsLocalAndPinned', () => {
    const c = new ClipEntries();
    c.add('本机', 1);
    c.addFromSync('同步一', 'desk', 'd-1', 2);
    c.addFromSync('同步二', 'desk', 'd-2', 3);
    c.setPinned('同步二', true);
    c.addImageFromSync('img-1', 'desk', 10, new Uint8Array([1]), 4);
    expect(c.clearSync()).toBe(true);
    expect(new Set(c.list().map((i) => i.text))).toEqual(new Set(['本机', '同步二']));
    expect(c.clearSync(), '没有可清的').toBe(false);
  });

  // 只有 text/ 类型的剪贴板才当文字发出去（content:// 之类的地址串不发）
  it('onlyTextMimeIsSent', () => {
    expect(ClipEntries.isText(['text/plain'])).toBe(true);
    expect(ClipEntries.isText(['text/html', 'text/plain'])).toBe(true);
    expect(ClipEntries.isText(['application/pdf'])).toBe(false);
    expect(ClipEntries.isText(['text/uri-list'])).toBe(false);
    expect(ClipEntries.isText([])).toBe(false);
  });

  // 鸿蒙补充：剪贴板的地址与应用跳转类型也以 text/ 开头，同样不算文字
  it('harmonyUriAndWantAreNotText', () => {
    expect(ClipEntries.isText(['text/uri'])).toBe(false);
    expect(ClipEntries.isText(['text/want'])).toBe(false);
    expect(ClipEntries.isText(['text/uri', 'text/plain'])).toBe(true);
  });
});
