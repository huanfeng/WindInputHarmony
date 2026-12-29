// 移植自安卓 app/src/test/.../core/TransferPolicyTest.kt
// 鸿蒙没有前台服务，FgTracker / serviceStep 的 8 条用例不移植：trackerStartsRefreshesAndReevaluates、
// startImmediatelyFollowedByStop、doneThenPublishingWhileServiceStopping、reevaluateFailureResets、
// repeatedStartOnlyRefreshes、stopWhileNotForegroundDoesNothing、reevaluateRacesWithNewTransfer、
// startForegroundFailureDegrades
import { describe, expect, it } from 'vitest';
import { NotifAfterOp, TransferPolicy } from '../../../entry/src/main/ets/core/TransferPolicy';

describe('TransferPolicy', () => {
  // 通知上点了接受 / 拒绝：成功撤；失败且仍待确认留着写原因；失败但已不在待确认（过期）撤
  it('notificationAfterOp', () => {
    expect(TransferPolicy.afterNotificationOp(false, true)).toBe(NotifAfterOp.CANCEL);
    expect(TransferPolicy.afterNotificationOp(true, true)).toBe(NotifAfterOp.KEEP_WITH_REASON);
    expect(TransferPolicy.afterNotificationOp(true, false)).toBe(NotifAfterOp.CANCEL);
  });

  // 同核心 transfer_size_text
  it('sizeText', () => {
    expect(TransferPolicy.sizeText(0)).toBe('0 B');
    expect(TransferPolicy.sizeText(1023)).toBe('1023 B');
    expect(TransferPolicy.sizeText(2048)).toBe('2 KB');
    expect(TransferPolicy.sizeText(3 * 512 * 1024)).toBe('1.5 MB');
    expect(TransferPolicy.sizeText(2 * 1024 * 1024 * 1024)).toBe('2.00 GB');
  });

  it('percentAndCountdown', () => {
    expect(TransferPolicy.percent(5, 0)).toBe(0);
    expect(TransferPolicy.percent(50, 100)).toBe(50);
    expect(TransferPolicy.percent(200, 100)).toBe(100);
    expect(TransferPolicy.percent(-1, 100)).toBe(0);
    // 2 GiB 不溢出
    expect(TransferPolicy.percent(1024 * 1024 * 1024, 2 * 1024 * 1024 * 1024)).toBe(50);
    expect(TransferPolicy.secondsLeft(2000, 500)).toBe(2);
    expect(TransferPolicy.secondsLeft(1001, 1000)).toBe(1);
    expect(TransferPolicy.secondsLeft(1000, 1000)).toBe(0);
    expect(TransferPolicy.secondsLeft(1000, 5000)).toBe(0);
  });

  // 鸿蒙补充：通知 id 是 32 位有符号整数，与同一份的「已收到」通知（id 的哈希）不同号
  it('pendingNotificationIdIsInt32', () => {
    // Java "a".hashCode() = 97
    expect(TransferPolicy.pendingNotificationId('a')).toBe(97 ^ 0x5f3759df);
    const n = TransferPolicy.pendingNotificationId('desk-1700000000000-0001');
    expect(n | 0).toBe(n);
  });
});
