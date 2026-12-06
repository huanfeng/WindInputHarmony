// 移植自安卓 app/src/test/.../keyboard/T9SideSymbolsTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { NumberSideSymbols } from '../../../entry/src/main/ets/keyboard/NumberSideSymbols';
import { T9SideSymbols } from '../../../entry/src/main/ets/keyboard/T9SideSymbols';

describe('T9SideSymbols', () => {
  it('missing key falls back to Chinese punctuation', () => {
    expect(T9SideSymbols.parse(null)).toEqual(T9SideSymbols.DEFAULTS);
    expect(T9SideSymbols.DEFAULTS[0]).toBe('，');
  });

  it('empty string means cleared', () => {
    expect(T9SideSymbols.parse('')).toEqual([]);
  });

  it('stored list round trips', () => {
    const list = ['。', '，', '……'];
    expect(T9SideSymbols.parse(NumberSideSymbols.format(list))).toEqual(list);
  });

  it('defaults are independent of number pad defaults', () => {
    expect(NumberSideSymbols.parse(null)).toEqual(NumberSideSymbols.DEFAULTS);
  });
});
