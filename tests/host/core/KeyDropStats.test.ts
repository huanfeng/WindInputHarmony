// 移植自安卓 app/src/test/.../core/KeyDropStatsTest.kt（用例一一对应）
import { beforeEach, describe, expect, it } from 'vitest';
import { KeyDropReason as Reason, KeyDropStats } from '../../../entry/src/main/ets/core/KeyDropStats';

describe('KeyDropStats', () => {
  let t: number;
  let stats: KeyDropStats;
  beforeEach(() => {
    t = 1000;
    stats = new KeyDropStats(3, () => t++);
  });

  it('counts_each_reason_independently', () => {
    stats.record(Reason.DRIFT_CANCEL);
    stats.record(Reason.DRIFT_CANCEL);
    stats.record(Reason.CANCEL_ACTION);
    expect(stats.count(Reason.DRIFT_CANCEL)).toBe(2);
    expect(stats.count(Reason.CANCEL_ACTION)).toBe(1);
    expect(stats.count(Reason.POPUP_CANCEL)).toBe(0);
  });

  it('recent_keeps_only_last_n_in_order_with_timestamps', () => {
    for (const r of ['a', 'b', 'c', 'd']) stats.record(Reason.SECOND_FINGER_IGNORED, r);
    const recent = stats.recent();
    expect(recent.map((e) => e.detail)).toEqual(['b', 'c', 'd']);
    expect(recent.map((e) => e.timeMs)).toEqual([1001, 1002, 1003]);
  });

  it('counts_survive_ring_overflow', () => {
    for (let i = 0; i < 10; i++) stats.record(Reason.CORE_BUSY_BYPASS);
    expect(stats.count(Reason.CORE_BUSY_BYPASS)).toBe(10);
    expect(stats.recent().length).toBe(3);
  });

  it('summary_lists_nonzero_reasons_only', () => {
    stats.record(Reason.POPUP_CANCEL);
    const s = stats.summary();
    expect(s).toContain('POPUP_CANCEL=1');
    expect(s).not.toContain('DRIFT_CANCEL');
  });

  it('reset_clears_everything', () => {
    stats.record(Reason.NO_INPUT_CONNECTION);
    stats.reset();
    expect(stats.count(Reason.NO_INPUT_CONNECTION)).toBe(0);
    expect(stats.recent().length).toBe(0);
  });
});
