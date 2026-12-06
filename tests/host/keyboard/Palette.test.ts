// 安卓没有对应单测的补充：Palette 的深浅色选择（安卓 Palette.resolve 的纯逻辑，系统深浅色由入参给）
// 与 Kotlin 默认参数等价的回退槽位。
import { afterEach, describe, expect, it } from 'vitest';
import { Palette } from '../../../entry/src/main/ets/keyboard/Palette';
import {
  applyPalette, currentPalette, paletteLight, resetAppliedPalette, resolvePalette
} from '../../../entry/src/main/ets/keyboard/PaletteResolve';
import { SkinRuntime } from '../../../entry/src/main/ets/skin/SkinRuntime';

describe('PaletteResolve', () => {
  afterEach(() => {
    resetAppliedPalette();
    SkinRuntime.active = SkinRuntime.DEFAULT;
  });

  it('light and dark modes ignore the system setting', () => {
    expect(resolvePalette('light', true)).toBe(SkinRuntime.active.light);
    expect(resolvePalette('dark', false)).toBe(SkinRuntime.active.dark);
  });

  it('any other mode follows the system', () => {
    expect(resolvePalette('system', true)).toBe(SkinRuntime.active.dark);
    expect(resolvePalette('', false)).toBe(SkinRuntime.active.light);
  });

  it('current defaults to light until applied', () => {
    expect(currentPalette()).toBe(paletteLight());
    expect(applyPalette('dark', false)).toBe(SkinRuntime.DEFAULT.dark);
    expect(currentPalette()).toBe(SkinRuntime.DEFAULT.dark);
  });

  it('withDefaults fills derived slots from base slots', () => {
    const p = Palette.withDefaults(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15);
    expect(p.keyText).toBe(6);
    expect(p.keyHint).toBe(7);
    expect(p.keyAccent).toBe(8);
    expect(p.barBackground).toBe(1);
    expect(p.candidateSelected).toBe(11);
    expect(p.popupBackground).toBe(3);
    expect(p.popupBorder).toBe(15);
    expect(p.popupSelected).toBe(10);
    expect(p.panelBackground).toBe(2);
    expect(p.keyBorder).toBe(0);
    expect(p.scrim).toBe(0);
  });
});
