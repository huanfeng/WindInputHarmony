// 移植自安卓 app/src/test/.../core/TransferBoardTest.kt（用例一一对应）
// 互传列表：待确认的先后、进度与状态的拼接、迟到消息、保活判定与兜底收尾
import { describe, expect, it } from 'vitest';
import {
  TransferBoard, TransferProgress, TransferState, transferStateOf,
} from '../../../entry/src/main/ets/core/TransferBoard';

const board = (): TransferBoard => new TransferBoard();

describe('TransferBoard', () => {
  // 待确认按到达先后列出；列表本身新到旧；同一 id 重复报来不重复
  it('awaitingKeepsArrivalOrder', () => {
    const b = board();
    b.onPending('a', '书房', 'a.zip', 30, 1000, false, 0);
    b.onPending('b', '书房', 'b.exe', 1, 1000, true, 1);
    b.onPending('a', '书房', 'a.zip', 30, 2000, false, 2);
    expect(b.awaiting().map((i) => i.id)).toEqual(['a', 'b']);
    expect(b.items().map((i) => i.id)).toEqual(['b', 'a']);
    expect(b.get('a')!.expiresAtMs).toEqual(2000);
    expect(b.get('b')!.risky).toBe(true);
    expect(b.holdsEngine()).toBe(true);
    expect(b.activeCount()).toEqual(0);
  });

  // 接受后：进度推进、清掉作废时刻；完成后不再保活，迟到的进度与状态都不让它复活
  it('progressAndStateLifecycle', () => {
    const b = board();
    b.onPending('a', '书房', 'a.zip', 100, 1000, false, 0);
    expect(b.onState('a', TransferState.ACTIVE, '', 'a.zip', 100, '书房', false, 1)).toBe(true);
    expect(b.onProgress('a', 40, 100, 2)).toBe(true);
    expect(b.get('a')!.done).toEqual(40);
    expect(b.get('a')!.expiresAtMs).toEqual(0);
    expect(b.activeCount()).toEqual(1);
    expect(b.activeProgress()).toEqual(new TransferProgress(40, 100));
    expect(b.onState('a', TransferState.DONE, '', 'a.zip', 100, '书房', false, 3)).toBe(true);
    expect(b.get('a')!.done).toEqual(100);
    expect(b.holdsEngine()).toBe(false);
    expect(b.onProgress('a', 50, 100, 4)).toBe(false);
    expect(b.onState('a', TransferState.FAILED, '迟到', 'a.zip', 100, '书房', false, 5)).toBe(false);
    expect(b.get('a')!.state).toEqual(TransferState.DONE);
  });

  // 自动接收的文件没有待确认：第一次见到就是状态事件，凭它列出；不认得的进度不建条目
  it('autoAcceptedAppearsFromStateOnly', () => {
    const b = board();
    expect(b.onProgress('x', 1, 2, 0)).toBe(false);
    expect(b.get('x')).toBeNull();
    b.onState('x', TransferState.ACTIVE, '', '说明.pdf', 2, '书房', false, 0);
    expect(b.get('x')!.name).toEqual('说明.pdf');
    expect(b.get('x')!.awaitingUser).toBe(false);
    expect(b.onProgress('x', 1, 2, 1)).toBe(true);
  });

  // 发出的：回执后先记一条等对方的，之后由核心的状态接上（不覆盖名字）
  it('sentPlaceholderThenEngineState', () => {
    const b = board();
    b.onSent('m', '报告.pdf', 9, '书房', 0);
    const p = b.get('m')!;
    expect(p.outgoing).toBe(true);
    expect(p.state).toEqual(TransferState.PENDING);
    expect(p.awaitingUser).toBe(false);
    expect(b.awaiting()).toEqual([]);
    expect(b.holdsEngine()).toBe(true);
    b.onState('m', TransferState.REJECTED, '对方已拒绝', '', 0, '', true, 1);
    const r = b.get('m')!;
    expect(r.name).toEqual('报告.pdf');
    expect(r.size).toEqual(9);
    expect(r.reason).toEqual('对方已拒绝');
    expect(b.holdsEngine()).toBe(false);
    // 回执晚于状态到达：不覆盖已有的
    b.onState('n', TransferState.ACTIVE, '', 'c.bin', 5, '书房', true, 2);
    b.onSent('n', 'c.bin', 5, '书房', 3);
    expect(b.get('n')!.state).toEqual(TransferState.ACTIVE);
  });

  // 兜底：待确认过期一分钟、发出去一直没人取、传输中长时间没进度，都收成失败；正常的不动
  it('sweepEndsStaleItems', () => {
    const b = board();
    b.onPending('p', '书房', 'a.zip', 1, 10000, false, 0);
    b.onSent('o', 'b.zip', 1, '书房', 0);
    b.onState('a', TransferState.ACTIVE, '', 'c.zip', 1, '书房', false, 0);
    b.onPending('fresh', '书房', 'd.zip', 1, 10000000, false, 0);
    expect(b.sweep(10000 + TransferBoard.EXPIRE_GRACE_MS)).toEqual([]);
    const gone = b.sweep(TransferBoard.STALE_OUTGOING_MS + 1);
    expect(new Set(gone)).toEqual(new Set(['p', 'o', 'a']));
    expect(b.get('p')!.reason).toEqual(TransferBoard.REASON_EXPIRED);
    expect(b.get('o')!.reason).toEqual(TransferBoard.REASON_NO_RESPONSE);
    expect(b.get('a')!.reason).toEqual(TransferBoard.REASON_STALLED);
    expect(b.get('fresh')!.state).toEqual(TransferState.PENDING);
    expect(b.holdsEngine()).toBe(true);
  });

  // 结束满一小时移除；超过条数先挤最老的已结束项，没结束的不挤
  it('pruneEndedItems', () => {
    const b = new TransferBoard(3);
    b.onState('e1', TransferState.DONE, '', '1', 1, 'p', false, 0);
    b.onState('e2', TransferState.DONE, '', '2', 1, 'p', false, 1);
    b.onPending('l1', 'p', '3', 1, 1000000, false, 2);
    b.onState('l2', TransferState.ACTIVE, '', '4', 1, 'p', false, 3);
    expect(b.get('e1')).toBeNull();
    expect(b.items().map((i) => i.id)).toEqual(['l2', 'l1', 'e2']);
    b.sweep(1 + TransferBoard.KEEP_ENDED_MS);
    expect(b.get('e2')).toBeNull();
  });

  // 比登记先到的进度：先记下，发出的回执或状态到了再补上；结束了的丢掉
  it('earlyProgressAppliedOnRegistration', () => {
    const b = board();
    expect(b.onProgress('m', 30, 100, 0)).toBe(false);
    b.onSent('m', 'a.bin', 100, '书房', 1);
    expect(b.get('m')!.state).toEqual(TransferState.ACTIVE);
    expect(b.get('m')!.done).toEqual(30);
    // 状态先到也一样
    b.onProgress('n', 5, 10, 0);
    b.onState('n', TransferState.ACTIVE, '', 'b.bin', 10, '书房', false, 1);
    expect(b.get('n')!.done).toEqual(5);
    // 已结束的不补
    b.onProgress('x', 5, 10, 0);
    b.onState('x', TransferState.FAILED, '断了', 'c.bin', 10, '书房', true, 1);
    b.onSent('x', 'c.bin', 10, '书房', 2);
    expect(b.get('x')!.state).toEqual(TransferState.FAILED);
  });

  // 已结束的只放行 DONE → CANCELLED（发送方发完后对方的取消通知才到）；其余转换不动
  it('onlyDoneToCancelledAfterEnd', () => {
    const b = board();
    b.onState('m', TransferState.DONE, '', 'a.bin', 10, '书房', true, 0);
    expect(b.onState('m', TransferState.CANCELLED, '对方已取消', 'a.bin', 10, '书房', true, 1)).toBe(true);
    expect(b.get('m')!.state).toEqual(TransferState.CANCELLED);
    expect(b.get('m')!.reason).toEqual('对方已取消');
    expect(b.onState('m', TransferState.DONE, '', 'a.bin', 10, '书房', true, 2)).toBe(false);
    b.onState('f', TransferState.FAILED, '断了', 'b.bin', 10, '书房', true, 0);
    expect(b.onState('f', TransferState.CANCELLED, '', 'b.bin', 10, '书房', true, 1)).toBe(false);
    b.onState('r', TransferState.REJECTED, '', 'c.bin', 10, '书房', true, 0);
    expect(b.onState('r', TransferState.CANCELLED, '', 'c.bin', 10, '书房', true, 1)).toBe(false);
    b.onState('d', TransferState.DONE, '', 'd.bin', 10, '书房', true, 0);
    expect(b.onState('d', TransferState.FAILED, '', 'd.bin', 10, '书房', true, 1)).toBe(false);
    expect(b.get('d')!.state).toEqual(TransferState.DONE);
  });

  // 鸿蒙补充：状态码与核心 TRANSFER_STATE_* 同序，认不得的为 null（安卓 State.of）
  it('stateOfCode', () => {
    expect([0, 1, 2, 3, 4, 5].map((c) => transferStateOf(c))).toEqual([
      TransferState.PENDING, TransferState.ACTIVE, TransferState.DONE, TransferState.REJECTED,
      TransferState.CANCELLED, TransferState.FAILED,
    ]);
    expect(transferStateOf(6)).toBeNull();
    expect(transferStateOf(-1)).toBeNull();
  });

  // 鸿蒙补充：先到的进度最多记 EARLY_MAX 份，挤掉最早的
  it('earlyProgressIsBounded', () => {
    const b = board();
    for (let i = 0; i <= TransferBoard.EARLY_MAX; i++) {
      b.onProgress(`e${i}`, 5, 10, 0);
    }
    b.onSent('e0', 'a', 10, 'p', 1);
    b.onSent('e1', 'b', 10, 'p', 1);
    expect(b.get('e0')!.state).toBe(TransferState.PENDING);
    expect(b.get('e1')!.state).toBe(TransferState.ACTIVE);
  });
});
