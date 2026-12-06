// 移植自安卓 app/src/test/.../keyboard/OneHandStripTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { OneHandStrip } from '../../../entry/src/main/ets/keyboard/OneHandStrip';

describe('OneHandStrip', () => {
  /** 开关：关着 → 上次那一侧（没用过是右手）；开着 → 关 */
  it('toggleRemembersLastSide', () => {
    expect(OneHandStrip.toggled(OneHandStrip.OFF, '')).toBe(OneHandStrip.RIGHT);
    expect(OneHandStrip.toggled(OneHandStrip.OFF, OneHandStrip.LEFT)).toBe(OneHandStrip.LEFT);
    expect(OneHandStrip.toggled(OneHandStrip.RIGHT, OneHandStrip.RIGHT)).toBe(OneHandStrip.OFF);
    expect(OneHandStrip.toggled(OneHandStrip.LEFT, OneHandStrip.RIGHT)).toBe(OneHandStrip.OFF);
  });

  it('switchSideFlips', () => {
    expect(OneHandStrip.otherSide(OneHandStrip.RIGHT)).toBe(OneHandStrip.LEFT);
    expect(OneHandStrip.otherSide(OneHandStrip.LEFT)).toBe(OneHandStrip.RIGHT);
  });
});
