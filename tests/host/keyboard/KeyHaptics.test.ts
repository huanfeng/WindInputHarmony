// 移植自安卓 app/src/test/.../keyboard/KeyHapticsTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { KeyHaptics } from '../../../entry/src/main/ets/keyboard/KeyHaptics';

describe('KeyHaptics', () => {
  /** 强度单调：调大一定不会变轻 */
  it('amplitudeAndDurationGrowWithStrength', () => {
    for (let s = 5; s < 100; s++) {
      expect(KeyHaptics.amplitudeFor(s + 1)).toBeGreaterThanOrEqual(KeyHaptics.amplitudeFor(s));
      expect(KeyHaptics.durationFor(s + 1)).toBeGreaterThanOrEqual(KeyHaptics.durationFor(s));
    }
  });

  /** 两端落在振动器接受的范围里：幅度 0 会抛异常，255 是上限 */
  it('boundsAreValid', () => {
    expect(KeyHaptics.amplitudeFor(100)).toBe(255);
    expect(KeyHaptics.amplitudeFor(0)).toBeGreaterThanOrEqual(1);
    expect(KeyHaptics.durationFor(100)).toBe(20);
  });
});
