// 移植自安卓 app/src/test/.../keyboard/NumberSideSymbolsTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { AddResult, NumberSideSymbols } from '../../../entry/src/main/ets/keyboard/NumberSideSymbols';

describe('NumberSideSymbols', () => {
  const defaults = NumberSideSymbols.DEFAULTS;

  it('missingKeyMeansFactoryList', () => {
    expect(NumberSideSymbols.parse(null)).toEqual(defaults);
  });

  it('emptyStringMeansEmptyList', () => {
    expect(NumberSideSymbols.parse('')).toEqual([]);
  });

  it('parseSplitsOnNewlineAndKeepsComma', () => {
    expect(NumberSideSymbols.parse(',\n+\n（）')).toEqual([',', '+', '（）']);
  });

  it('parseDropsBlankTooLongAndDuplicateItems', () => {
    expect(NumberSideSymbols.parse('+\n \n\nabcde\nabcd\n+')).toEqual(['+', 'abcd']);
  });

  it('parseTrimsSpacesAroundItems', () => {
    expect(NumberSideSymbols.parse(' + \n\t-')).toEqual(['+', '-']);
  });

  it('formatRoundTrips', () => {
    const list = [',', '+', '@#'];
    expect(NumberSideSymbols.parse(NumberSideSymbols.format(list))).toEqual(list);
  });

  it('formatOfEmptyListIsEmptyString', () => {
    expect(NumberSideSymbols.format([])).toBe('');
  });

  it('addAppendsCleanedInput', () => {
    expect(NumberSideSymbols.add(['+'], ' ≈ ')).toEqual(AddResult.added(['+', '≈']));
  });

  it('addStripsInnerWhitespace', () => {
    expect(NumberSideSymbols.add([], '( )')).toEqual(AddResult.added(['()']));
  });

  it('addRejectsBlank', () => {
    expect(NumberSideSymbols.add(['+'], '  ').isRejected()).toBe(true);
  });

  it('addRejectsDuplicate', () => {
    const r = NumberSideSymbols.add(['+', '-'], '-');
    expect(r).toEqual(AddResult.rejected('已有「-」'));
  });

  it('addRejectsMoreThanFourChars', () => {
    expect(NumberSideSymbols.add([], '12345').isRejected()).toBe(true);
  });

  it('addCountsSupplementaryCharAsOne', () => {
    // 😂 是一个代码点、两个 UTF-16 单元：四个 😂 仍算 4 个字符
    expect(NumberSideSymbols.add([], '😂😂😂😂')).toEqual(AddResult.added(['😂😂😂😂']));
  });

  it('removeDropsThatIndex', () => {
    expect(NumberSideSymbols.remove(['+', '-', '*'], 1)).toEqual(['+', '*']);
  });

  it('moveForwardAndBackward', () => {
    const list = ['a', 'b', 'c', 'd'];
    expect(NumberSideSymbols.move(list, 0, 2)).toEqual(['b', 'c', 'a', 'd']);
    expect(NumberSideSymbols.move(list, 3, 0)).toEqual(['d', 'a', 'b', 'c']);
    expect(NumberSideSymbols.move(list, 1, 1)).toEqual(list);
  });

  it('dragTargetSwapsPastHalfARow', () => {
    expect(NumberSideSymbols.dragTarget(0, 40, 100, 4)).toBe(0);
    expect(NumberSideSymbols.dragTarget(0, 60, 100, 4)).toBe(1);
    expect(NumberSideSymbols.dragTarget(2, -200, 100, 4)).toBe(0);
  });

  it('dragTargetStaysInsideList', () => {
    expect(NumberSideSymbols.dragTarget(2, 900, 100, 4)).toBe(3);
    expect(NumberSideSymbols.dragTarget(1, -900, 100, 4)).toBe(0);
  });

  it('factoryListIsValidUnderOwnRules', () => {
    expect(NumberSideSymbols.parse(NumberSideSymbols.format(defaults))).toEqual(defaults);
  });
});
