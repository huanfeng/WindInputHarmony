// 移植自安卓 app/src/test/.../skin/SkinRuntimeGoldenTest.kt（用例一一对应）
//
// 黄金对照：默认皮肤必须与重构前的 Palette.light / dark 与 KeyboardDimens 常量逐项相等。
// 期望值是重构前（2026-11-24）的字面量，不是从 SkinRuntime 反推。
import { describe, expect, it } from 'vitest';
import { Palette } from '../../../entry/src/main/ets/keyboard/Palette';
import { paletteDark, paletteLight } from '../../../entry/src/main/ets/keyboard/PaletteResolve';
import { KeyboardDimensMin } from '../../../entry/src/main/ets/skin/SkinKeyboardDims';
import { SkinRuntime } from '../../../entry/src/main/ets/skin/SkinRuntime';

function slots(p: Palette): [string, number][] {
  return [
    ['background', p.background], ['surface', p.surface], ['key', p.key],
    ['keySpecial', p.keySpecial], ['keyPressed', p.keyPressed], ['text', p.text],
    ['hint', p.hint], ['accent', p.accent], ['onAccent', p.onAccent],
    ['accentSoft', p.accentSoft], ['accentText', p.accentText], ['preedit', p.preedit],
    ['separator', p.separator], ['icon', p.icon], ['border', p.border],
  ];
}

const lightGolden: [string, number][] = [
  ['background', 0xFFE0E3E9], ['surface', 0xFFE9ECF1], ['key', 0xFFFFFFFF],
  ['keySpecial', 0xFFC9CFD9], ['keyPressed', 0xFFBAC2CF], ['text', 0xFF1A1D24],
  ['hint', 0xFF8A91A0], ['accent', 0xFF2F6FEB], ['onAccent', 0xFFFFFFFF],
  ['accentSoft', 0x1A2F6FEB], ['accentText', 0xFF2563EB], ['preedit', 0xFF5A6072],
  ['separator', 0xFFCBD0D9], ['icon', 0xFF4A5163], ['border', 0xFFE2E5EB],
];

const darkGolden: [string, number][] = [
  ['background', 0xFF12151C], ['surface', 0xFF1B1F2A], ['key', 0xFF2E3442],
  ['keySpecial', 0xFF232833], ['keyPressed', 0xFF444C5E], ['text', 0xFFF2F3F7],
  ['hint', 0xFF8F97A8], ['accent', 0xFF3A74E2], ['onAccent', 0xFFFFFFFF],
  ['accentSoft', 0x3360A5FA], ['accentText', 0xFF7AB0FF], ['preedit', 0xFF9AA3B4],
  ['separator', 0xFF2A3040], ['icon', 0xFFB4BBC9], ['border', 0xFF3A4152],
];

describe('SkinRuntimeGolden', () => {
  it('defaultLightColorsMatchPreRefactorPalette', () => {
    expect(slots(SkinRuntime.DEFAULT.light)).toEqual(lightGolden);
  });

  it('defaultDarkColorsMatchPreRefactorPalette', () => {
    expect(slots(SkinRuntime.DEFAULT.dark)).toEqual(darkGolden);
  });

  // Service 用 resolve(...) !== current 判断要不要重建视图，必须是同一个实例
  it('paletteLightAndDarkAreTheSkinInstances', () => {
    expect(paletteLight()).toBe(SkinRuntime.DEFAULT.light);
    expect(paletteDark()).toBe(SkinRuntime.DEFAULT.dark);
  });

  it('defaultGeometryMatchesKeyboardDimensConstants', () => {
    const g = SkinRuntime.DEFAULT.geometry;
    const dims = new KeyboardDimensMin();
    // 默认几何即键盘区注入前的出厂常量（KEY_GAP_DP 2.7 等逐项）
    expect(dims.keyGapDp).toBe(g.keyGapHalfDp);
    expect(g.keyGapHalfDp).toBe(Math.fround(2.7));
    expect(g.edgePadDp).toBe(Math.fround(3.4));
    expect(g.keyRadiusDp).toBe(8);
    expect(g.keyHeightDp).toBe(51);
    expect(g.padTopDp).toBe(KeyboardDimensMin.PAD_TOP_DP);
    expect(g.swipeActivateDp).toBe(KeyboardDimensMin.SWIPE_ACTIVATE_DP);
    expect(g.swipeThresholdDp).toBe(KeyboardDimensMin.SWIPE_THRESHOLD_DP);
    expect(g.cursorStepDp).toBe(KeyboardDimensMin.CURSOR_STEP_DP);
    // 行高 60、条区 19 / 38 是 KeyboardDimens 的可变初值（非 const），按其初值对照
    expect(g.defaultRowHeightDp).toBe(dims.rowHeightDp);
    expect(g.barPreeditDp).toBe(dims.barPreeditDp);
    expect(g.barMainRowDp).toBe(dims.barMainRowDp);
  });

  // 文档 §3.3：key_gap_h 对外写整数 5.4，内部存一半；row_gap = 行高 − 键帽高 = 9
  it('derivedGeometryValuesMatchDocumentedDefaults', () => {
    const g = SkinRuntime.DEFAULT.geometry;
    expect(g.keyGapHDp).toBeCloseTo(5.4, 6);
    expect(g.rowGapDp).toBeCloseTo(9, 6);
  });
});
