// 移植自安卓 app/src/test/.../keyboard/TapHitTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { HitRect, shouldCancelOnMove, tapMargin, withinTapZone } from '../../../entry/src/main/ets/keyboard/TapHit';

describe('TapHit', () => {
  // 按下的键：x 100..140、y 200..250；键缝 6px、touchSlop 24px => 容差 27px
  const rect = new HitRect(100, 200, 140, 250);
  const margin = tapMargin(6, 24);
  const swipeThreshold = 80;

  it('margin_is_half_gap_plus_slop', () => {
    expect(margin).toBe(27);
  });

  it('inside_key_is_within_zone', () => {
    expect(withinTapZone(rect, 120, 225, margin)).toBe(true);
  });

  it('drift_into_gap_toward_neighbour_still_counts_as_same_key', () => {
    expect(withinTapZone(rect, 150, 225, margin)).toBe(true);
  });

  it('drift_beyond_margin_leaves_the_zone', () => {
    expect(withinTapZone(rect, 140 + margin + 1, 225, margin)).toBe(false);
    expect(withinTapZone(rect, 120, 250 + margin + 1, margin)).toBe(false);
  });

  it('small_drift_does_not_cancel_the_tap', () => {
    expect(shouldCancelOnMove(rect, 150, 225, margin, 0, swipeThreshold)).toBe(false);
  });

  it('clear_slide_to_another_key_cancels', () => {
    expect(shouldCancelOnMove(rect, 200, 225, margin, 0, swipeThreshold)).toBe(true);
  });

  it('upward_move_toward_swipe_never_cancels_here', () => {
    expect(shouldCancelOnMove(rect, 200, 120, margin, 40, swipeThreshold)).toBe(false);
  });

  it('slide_down_out_of_key_cancels', () => {
    expect(shouldCancelOnMove(rect, 120, 250 + margin + 5, margin, -60, swipeThreshold)).toBe(true);
  });
});
