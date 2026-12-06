// 移植自安卓 app/src/test/.../keyboard/LayoutTweaksTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import {
  KeyAction, KeyboardLayer, KeyboardLayouts, KeyDef,
} from '../../../entry/src/main/ets/keyboard/KeyboardLayout';
import {
  BOTTOM_MERGE, BOTTOM_SPLIT, BOTTOM_SYM, LayoutTweaks, NUMBER_FULL, NUMBER_PAD9,
} from '../../../entry/src/main/ets/keyboard/LayoutTweaks';

const letters = KeyboardLayouts.qwerty;

function bottom(mode: string): KeyDef[] {
  const rows = LayoutTweaks.apply(letters, KeyboardLayer.LETTERS, mode, NUMBER_FULL);
  return rows[rows.length - 1];
}

function total(row: KeyDef[]): number {
  return row.reduce((s, k) => s + k.widthWeight, 0);
}

function actions(row: KeyDef[]): KeyAction[] {
  return row.map((k) => k.action);
}

describe('LayoutTweaks', () => {
  it('splitIsUntouched', () => {
    const out = LayoutTweaks.apply(letters, KeyboardLayer.LETTERS, BOTTOM_SPLIT, NUMBER_FULL);
    expect(out).toEqual(letters);
  });

  it('symMergesCommaPeriodIntoOneKey', () => {
    const row = bottom(BOTTOM_SYM);
    expect(actions(row)).toEqual([
      KeyAction.SYMBOL_PAGE, KeyAction.SWITCH_SYMBOLS, KeyAction.text(','),
      KeyAction.SPACE, KeyAction.SWITCH_LANG, KeyAction.ENTER,
    ]);
    const merged = row[2];
    expect(merged.swipeUp).toBe('.');
    expect(merged.textFor(true)).toBe('.');
    expect(Math.abs(total(letters[letters.length - 1]) - total(row))).toBeLessThanOrEqual(1e-4);
  });

  it('mergeAlsoFoldsSymbolKeyIntoNumberKey', () => {
    const row = bottom(BOTTOM_MERGE);
    expect(actions(row)).toEqual([
      KeyAction.SWITCH_SYMBOLS, KeyAction.text(','),
      KeyAction.SPACE, KeyAction.SWITCH_LANG, KeyAction.ENTER,
    ]);
    expect(Math.abs(total(letters[letters.length - 1]) - total(row))).toBeLessThanOrEqual(1e-4);
    // 123 键吃掉符号键的宽度，空格仍是最宽的
    const widest = row.reduce((a, b) => (b.widthWeight > a.widthWeight ? b : a));
    expect(widest.action.equals(KeyAction.SPACE)).toBe(true);
  });

  it('customBottomRowIsLeftAlone', () => {
    const custom = [new KeyDef('空格', KeyAction.SPACE), new KeyDef('换行', KeyAction.ENTER)];
    expect(LayoutTweaks.bottomRow(custom, BOTTOM_MERGE)).toBe(custom);
  });

  it('otherRowsAndLayersKeepTheirShape', () => {
    const out = LayoutTweaks.apply(letters, KeyboardLayer.LETTERS, BOTTOM_MERGE, NUMBER_FULL);
    expect(out.slice(0, -1)).toEqual(letters.slice(0, -1));
    expect(LayoutTweaks.apply(KeyboardLayouts.symbols, KeyboardLayer.SYMBOLS, BOTTOM_MERGE, NUMBER_PAD9))
      .toEqual(KeyboardLayouts.symbols);
  });

  it('pad9SwapsSymbolKeyForNumberToggleOnNumberPage', () => {
    const pad = LayoutTweaks.apply(KeyboardLayouts.number, KeyboardLayer.NUMBER, BOTTOM_SPLIT, NUMBER_PAD9);
    const keys = pad.flat();
    expect(keys.some((k) => k.action.equals(KeyAction.SYMBOL_PAGE))).toBe(false);
    expect(keys.some((k) => k.action.equals(KeyAction.NUMBER_PAD) && k.label === '123')).toBe(true);
    // 默认（全键盘数字）数字页原样
    expect(LayoutTweaks.apply(KeyboardLayouts.number, KeyboardLayer.NUMBER, BOTTOM_SPLIT, NUMBER_FULL))
      .toEqual(KeyboardLayouts.number);
  });
});
