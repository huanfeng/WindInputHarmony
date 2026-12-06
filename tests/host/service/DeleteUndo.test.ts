// 移植自安卓 app/src/test/.../service/DeleteUndoTest.kt（用例一一对应）
import { beforeEach, describe, expect, it } from 'vitest';
import { DeleteUndo, DeleteUndoEntry } from '../../../entry/src/main/ets/service/DeleteUndo';

describe('DeleteUndo', () => {
  let u: DeleteUndo;
  beforeEach(() => {
    u = new DeleteUndo();
  });

  /** Kotlin 的 take(...)!!：断言非 null 后取值 */
  function must(e: DeleteUndoEntry | null): DeleteUndoEntry {
    expect(e).not.toBeNull();
    return e as DeleteUndoEntry;
  }

  // ── 删掉的是哪段 ─────────────────────────────────────────────

  it('单删取两次光标之间的那段', () => {
    expect(DeleteUndo.deletedBefore('abc', '', 3, 2, 2)).toBe('c');
  });

  it('单删emoji按两次光标的差取整个代理对', () => {
    const text = 'a\u{1F600}';   // a😀
    expect(DeleteUndo.deletedBefore(text, '', 3, 1, 1)).toBe('\u{1F600}');
  });

  it('有选区时删的是选区', () => {
    expect(DeleteUndo.deletedBefore('a', 'bc', 1, 1, 1)).toBe('bc');
  });

  it('光标没动就是没删', () => {
    expect(DeleteUndo.deletedBefore('abc', '', 3, 3, 3)).toBe('');
  });

  it('删后还有选区或光标右移或超出读到的范围都不认', () => {
    expect(DeleteUndo.deletedBefore('abc', '', 3, 1, 2)).toBeNull();
    expect(DeleteUndo.deletedBefore('abc', '', 3, 4, 4)).toBeNull();
    expect(DeleteUndo.deletedBefore('abc', '', 9, 2, 2)).toBeNull();
  });

  // ── 记录与合并 ───────────────────────────────────────────────

  it('没删过不能恢复', () => {
    expect(u.canRestore).toBe(false);
    expect(u.take(0, 0)).toBeNull();
  });

  it('连续单删合成一条且恢复点跟着左移', () => {
    u.recordBackward('c', 2);
    u.recordBackward('b', 1);
    u.recordBackward('a', 0);
    const e = must(u.take(0, 0));
    expect(e.before).toBe('abc');
    expect(e.after).toBe('');
    expect(e.anchor).toBe(0);
  });

  it('两次单删不相邻时只留后一次', () => {
    u.recordBackward('c', 5);
    u.recordBackward('x', 1);
    expect(must(u.take(1, 1)).before).toBe('x');
  });

  it('扩选删与删光标前各记一条不和单删合并', () => {
    u.recordBackward('c', 2);
    u.record('ab', '', 0);
    expect(must(u.take(0, 0)).before).toBe('ab');
  });

  it('扩选删之后的单删另起一条', () => {
    u.record('bc', '', 1);
    u.recordBackward('a', 0);
    expect(must(u.take(0, 0)).before).toBe('a');
  });

  it('清空记前后两段', () => {
    u.record('ab', 'cd', 0);
    const e = must(u.take(0, 0));
    expect(e.before).toBe('ab');
    expect(e.after).toBe('cd');
  });

  it('什么都没删不记', () => {
    u.recordBackward('', 3);
    u.record('', '', 0);
    expect(u.canRestore).toBe(false);
  });

  it('恢复后清掉只能恢复一次', () => {
    u.recordBackward('c', 2);
    u.take(2, 2);
    expect(u.canRestore).toBe(false);
    expect(u.take(2, 2)).toBeNull();
  });

  it('恢复时光标不在记录点不恢复并作废', () => {
    u.recordBackward('c', 2);
    expect(u.take(5, 5)).toBeNull();
    expect(u.canRestore).toBe(false);
  });

  it('恢复时有选区不恢复', () => {
    u.recordBackward('c', 2);
    expect(u.take(0, 2)).toBeNull();
  });

  // ── 作废 ─────────────────────────────────────────────────────

  it('主动作废', () => {
    u.recordBackward('c', 2);
    u.invalidate();
    expect(u.canRestore).toBe(false);
  });

  it('删除自己引起的光标回报不作废', () => {
    u.recordBackward('c', 2);
    u.onSelectionUpdate(3, 3, 2, 2, 0);
    expect(u.canRestore).toBe(true);
  });

  it('删除之前的旧回报晚到也不作废', () => {
    // 连删：上一下的回报（光标在 3）在这一下删完（光标到 2）之后才到
    u.recordBackward('d', 3);
    u.recordBackward('c', 2);
    u.onSelectionUpdate(4, 4, 3, 3, 0);
    u.onSelectionUpdate(3, 3, 2, 2, 0);
    expect(u.canRestore).toBe(true);
    expect(must(u.take(2, 2)).before).toBe('cd');
  });

  it('回报到了记录点之后光标再动就作废', () => {
    u.recordBackward('c', 2);
    u.onSelectionUpdate(3, 3, 2, 2, 0);
    u.onSelectionUpdate(2, 2, 0, 0, 0);
    expect(u.canRestore).toBe(false);
  });

  it('回报到了记录点之后出现选区也作废', () => {
    u.recordBackward('c', 2);
    u.onSelectionUpdate(3, 3, 2, 2, 0);
    u.onSelectionUpdate(2, 2, 1, 2, 0);
    expect(u.canRestore).toBe(false);
  });

  it('回到记录点的回报重复到达不作废', () => {
    u.recordBackward('c', 2);
    u.onSelectionUpdate(3, 3, 2, 2, 0);
    u.onSelectionUpdate(2, 2, 2, 2, 0);
    expect(u.canRestore).toBe(true);
  });

  it('打字让光标右移回到旧位置也作废', () => {
    u.recordBackward('c', 2);
    u.onSelectionUpdate(3, 3, 2, 2, 0);
    u.onSelectionUpdate(2, 2, 3, 3, 0);
    expect(u.canRestore).toBe(false);
  });

  // ── 删除结果晚到（KEYCODE_DEL 由应用再投递一次才删） ───────────────

  it('删完立刻读光标已动就当场记', () => {
    u.onBackwardDelete('abc', '', 3, 3, 2, 2, 0);
    expect(must(u.take(2, 2)).before).toBe('c');
  });

  it('删完光标还没动先挂起等回报再记', () => {
    u.onBackwardDelete('abc', '', 3, 3, 3, 3, 0);
    expect(u.canRestore).toBe(false);
    u.onSelectionUpdate(3, 3, 2, 2, 50);
    expect(u.canRestore).toBe(true);
    expect(must(u.take(2, 2)).before).toBe('c');
  });

  it('挂起的回报就是删除自己的回报之后光标再动就作废', () => {
    u.onBackwardDelete('abc', '', 3, 3, 3, 3, 0);
    u.onSelectionUpdate(3, 3, 2, 2, 50);
    u.onSelectionUpdate(2, 2, 0, 0, 90);
    expect(u.canRestore).toBe(false);
  });

  it('连删两下都挂起按回报顺序合并', () => {
    u.onBackwardDelete('abc', '', 3, 3, 3, 3, 0);
    u.onBackwardDelete('ab', '', 2, 2, 2, 2, 50);
    u.onSelectionUpdate(3, 3, 2, 2, 60);
    u.onSelectionUpdate(2, 2, 1, 1, 110);
    expect(must(u.take(1, 1)).before).toBe('bc');
  });

  it('有选区的单删挂起后按选区记一条', () => {
    u.onBackwardDelete('a', 'bc', 1, 3, 1, 3, 0);
    u.onSelectionUpdate(1, 3, 1, 1, 40);
    expect(must(u.take(1, 1)).before).toBe('bc');
  });

  it('挂起太久没等到回报就丢掉', () => {
    u.onBackwardDelete('abc', '', 3, 3, 3, 3, 0);
    u.onSelectionUpdate(3, 3, 1, 1, DeleteUndo.PENDING_TTL_MS + 1);
    expect(u.canRestore).toBe(false);
  });

  it('作废时连挂起的一起丢', () => {
    u.onBackwardDelete('abc', '', 3, 3, 3, 3, 0);
    u.invalidate();
    u.onSelectionUpdate(3, 3, 2, 2, 50);
    expect(u.canRestore).toBe(false);
  });
});
