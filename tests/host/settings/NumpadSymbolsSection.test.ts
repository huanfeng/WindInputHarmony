// 数字键盘符号页的文案（安卓 NumpadSymbolsSection.kt 里的字符串逻辑；增删挪的用例在 keyboard/ 下）
import { describe, expect, it } from 'vitest';
import { NumberSideSymbols } from '../../../entry/src/main/ets/keyboard/NumberSideSymbols';
import {
  numpadEntrySummary, sideSymbolsRestoreText, sideSymbolsTitle,
} from '../../../entry/src/main/ets/settings/NumpadSymbolsSection';

describe('NumpadSymbolsSection', () => {
  it('entrySummaryShowsFirstSixThenEllipsis', () => {
    expect(numpadEntrySummary(NumberSideSymbols.DEFAULTS)).toBe('数字框九宫格左列：+ - * / % = …');
    expect(numpadEntrySummary(['+', '-'])).toBe('数字框九宫格左列：+ -');
    expect(numpadEntrySummary(['a', 'b', 'c', 'd', 'e', 'f'])).toBe('数字框九宫格左列：a b c d e f');
  });

  it('entrySummaryWhenCleared', () => {
    expect(numpadEntrySummary([])).toBe('数字框九宫格左列：已清空');
  });

  it('restoreAndTitleText', () => {
    expect(sideSymbolsRestoreText(['，', '。'])).toBe('符号列表回到出厂的 2 个：， 。');
    expect(sideSymbolsTitle(12)).toBe('左列符号 · 12 个');
  });
});
