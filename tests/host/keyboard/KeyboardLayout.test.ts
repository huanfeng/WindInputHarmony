// KeyboardLayout 的补充用例（安卓无对应 KeyboardLayoutTest）：钉住内置布局的关键形态与 KeyboardDimens 的像素取整，
// 防止移植时 Float / 取整口径漂移。
import { describe, expect, it } from 'vitest';
import {
  KeyAction, KeyboardDimens, KeyboardLayer, KeyboardLayouts, SkinGeometry,
} from '../../../entry/src/main/ets/keyboard/KeyboardLayout';

describe('KeyboardLayouts 内置布局', () => {
  it('qwertyShape', () => {
    const q = KeyboardLayouts.qwerty;
    expect(q.map((r) => r.length)).toEqual([10, 11, 9, 7]);
    expect(q[1][0].action).toEqual(KeyAction.SPACER);
    expect(q[1][0].widthWeight).toBe(0.5);
    // 逗号 / 句号底行键：长按气泡字符集逐字照抄
    expect(q[3][2].longPress).toBe(',;:"\'\\');
    expect(q[3][4].longPress).toBe('.?!^');
    // h / j / m 的英文上滑
    const byId = new Map(q.flat().map((k) => [k.id, k]));
    expect(byId.get('h')!.enSwipeUp).toBe("'");
    expect(byId.get('j')!.enSwipeUp).toBe('&');
    expect(byId.get('m')!.enSwipeUp).toBe('/');
    expect(byId.get('a')!.enSwipeUp).toBeNull();
  });

  it('layerRowsAndCaching', () => {
    expect(KeyboardLayouts.rows(KeyboardLayer.LETTERS)).toBe(KeyboardLayouts.qwerty);
    expect(KeyboardLayouts.rows(KeyboardLayer.SYMBOLS)).toBe(KeyboardLayouts.symbols);
    expect(KeyboardLayouts.rows(KeyboardLayer.NUMBER)).toBe(KeyboardLayouts.number);
  });

  it('digitKeysAreCommit', () => {
    const k = KeyboardLayouts.number[0][1];
    expect(k.action).toEqual(KeyAction.commit('1'));
    expect(k.widthWeight).toBe(Math.fround(1.4));
    expect(k.id).toBe('c_1');
  });
});

describe('KeyboardDimens', () => {
  it('pixelHeightsTruncateLikeKotlinToInt', () => {
    KeyboardDimens.rowHeightDp = 60;
    expect(KeyboardDimens.rowHeightPx(2.625)).toBe(157);
    expect(KeyboardDimens.keyboardHeightPx(2.625, 4)).toBe(628);
    expect(KeyboardDimens.barHeightPx(2.625)).toBe(149);
  });

  it('keyGapDefaultDerivesFromRowHeightMinusKeyHeight', () => {
    KeyboardDimens.rowHeightDp = 60;
    KeyboardDimens.geometry = new SkinGeometry();
    // 60dp 行高 − 51dp 键帽 = 9dp 间隙，一半 4.5dp；density=2 时 9px
    expect(KeyboardDimens.keyGapVPx(2)).toBe(9);
  });

  it('keyGapFixedIsClampedAndRadiusClampedToHalfHeight', () => {
    KeyboardDimens.rowHeightDp = 60;
    const g = new SkinGeometry();
    g.rowGapFixed = true;
    g.rowGapDp = 100; // 超大间隙：钳到「行高 − 36dp 最小键帽」
    g.keyRadiusDp = 1000;
    KeyboardDimens.geometry = g;
    expect(KeyboardDimens.keyGapVPx(1)).toBe(12);
    expect(KeyboardDimens.keyRadiusPx(1)).toBe(18);
    KeyboardDimens.geometry = new SkinGeometry();
  });
});
