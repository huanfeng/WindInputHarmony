import { describe, expect, it } from 'vitest';
import { truncateStart, preeditFontSize, splitPua, isPua } from '../../../entry/src/main/ets/bar/BarText';
import { buildTooltipRows, chunk, menuMaxBody, tooltipMaxBody } from '../../../entry/src/main/ets/bar/PopupLogic';

describe('truncateStart', () => {
  const m = (s: string): number => Array.from(s).length * 10;
  it('fitsUnchanged', () => {
    expect(truncateStart('abc', 30, m)).toBe('abc');
  });
  it('keepsTailWithEllipsis', () => {
    expect(truncateStart('abcdefgh', 50, m)).toBe('…efgh');
  });
  it('doesNotSplitSurrogatePairs', () => {
    expect(truncateStart('a𠀀b𠀀c', 30, m)).toBe('…𠀀c');
  });
  it('onlyEllipsisWhenNothingFits', () => {
    expect(truncateStart('abcdef', 5, m)).toBe('…');
  });
});

describe('preeditFontSize', () => {
  it('keeps16WhenLineFits', () => {
    expect(preeditFontSize(1.05, 19)).toBe(16);
  });
  it('shrinksWhenFontLineTooTall', () => {
    expect(preeditFontSize(1.4, 19)).toBeCloseTo(17 / 1.4, 6);
  });
  it('compactRow', () => {
    expect(preeditFontSize(1.17, 16)).toBeCloseTo(14 / 1.17, 6);
  });
});

describe('splitPua', () => {
  it('splitsRuns', () => {
    const runs = splitPua('拆:的');
    expect(runs.map((r) => r.text)).toEqual(['拆:', '', '的']);
    expect(runs.map((r) => r.pua)).toEqual([false, true, false]);
  });
  it('supplementaryPlanes', () => {
    expect(isPua(0xF0000)).toBe(true);
    expect(isPua(0x4E00)).toBe(false);
    expect(splitPua('\u{F0001}a')[0].pua).toBe(true);
  });
  it('emptyIsEmpty', () => {
    expect(splitPua('')).toEqual([]);
  });
});

describe('PopupLogic', () => {
  it('tooltipRowsInlineAndBlock', () => {
    const rows = buildTooltipRows([
      { title: '读音', inline: true, lines: ['ping', 'guo'] },
      { title: '释义', inline: false, lines: ['水果'] },
      { inline: false, lines: ['无标题'] },
      { title: '', inline: true, lines: ['空标题'] },
    ]);
    expect(rows.map((r) => [r.head, r.text])).toEqual([
      [false, '读音：ping'], [false, 'guo'],
      [true, '释义'], [false, '水果'],
      [false, '无标题'],
      [false, '空标题'],
    ]);
  });
  it('chunkRows', () => {
    expect(chunk([1, 2, 3, 4, 5], 4)).toEqual([[1, 2, 3, 4], [5]]);
    expect(chunk([], 4)).toEqual([]);
  });
  it('maxBodyBounds', () => {
    expect(menuMaxBody(500)).toBe(436);
    expect(menuMaxBody(100)).toBe(120);
    expect(tooltipMaxBody(400)).toBe(220);
    expect(tooltipMaxBody(50)).toBe(80);
  });
});

import { argbToCss } from '../../../entry/src/main/ets/bar/BarText';

describe('argbToCss', () => {
  it('opaque', () => {
    expect(argbToCss(0xFF112233)).toBe('rgba(17,34,51,1)');
  });
  it('alpha', () => {
    expect(argbToCss(0x80FFFFFF)).toBe('rgba(255,255,255,0.502)');
    expect(argbToCss(0xFF000000, 140 / 255)).toBe('rgba(0,0,0,0.549)');
  });
});
