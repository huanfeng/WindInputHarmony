// 词库 / 短语 / 统计页显示逻辑的单测（安卓把这些判断内联在 Composable 里，无对应 Kotlin 测试；
// 用例按安卓界面的行为写：PhrasesSection 的搜索与分组、StatsSection 的柱状图归一）
import { describe, expect, it } from 'vitest';
import {
  PhraseLike, chartBarHeights, chartCaption, chartMax, chartRange, countTitle, isoDate, phrasePreviewText,
  phraseShowsSource, samePhrase, splitPhrases, wordsEntrySummary, wordsMoreSummary,
} from '../../../entry/src/main/ets/settings/DictPagesLogic';

const ph = (code: string, text: string, isSystem: boolean, preview: string = ''): PhraseLike =>
  ({ code, text, enabled: true, isSystem, preview });

describe('DictPagesLogic', () => {
  it('splitPhrasesPartitionsBySystemFlag', () => {
    const g = splitPhrases([ph('dz', '北京', false), ph('date', '$Y', true)], '');
    expect(g.mine.map((p) => p.code)).toEqual(['dz']);
    expect(g.system.map((p) => p.code)).toEqual(['date']);
  });

  it('splitPhrasesMatchesCodeOrTextAndTrimsQuery', () => {
    const all = [ph('dz', '北京', false), ph('hf', '好的', false), ph('date', '$Y', true)];
    expect(splitPhrases(all, ' 北 ').mine.map((p) => p.code)).toEqual(['dz']);
    expect(splitPhrases(all, 'da').system.map((p) => p.code)).toEqual(['date']);
    expect(splitPhrases(all, 'zzz').mine).toEqual([]);
  });

  it('previewFallsBackToTextAndSourceShownOnlyWhenDifferent', () => {
    expect(phrasePreviewText(ph('a', '原文', false))).toBe('原文');
    expect(phraseShowsSource(ph('a', '原文', false))).toBe(false);
    const t = ph('rq', '$Y年', true, '2026年');
    expect(phrasePreviewText(t)).toBe('2026年');
    expect(phraseShowsSource(t)).toBe(true);
  });

  it('samePhraseComparesCodeAndText', () => {
    expect(samePhrase(ph('a', 'b', false), ph('a', 'b', true))).toBe(true);
    expect(samePhrase(ph('a', 'b', false), ph('a', 'c', false))).toBe(false);
    expect(samePhrase(null, ph('a', 'b', false))).toBe(false);
  });

  it('summaries', () => {
    expect(wordsEntrySummary(12)).toBe('共 12 条 · 搜索、删除、清空');
    expect(wordsMoreSummary(50, 120)).toBe('已显示 50 / 120 条');
    expect(countTitle('我的短语', 3)).toBe('我的短语 · 3 条');
  });

  it('isoDatePadsAndRangeCoversThirtyDays', () => {
    expect(isoDate(new Date(2026, 2, 5))).toBe('2026-03-05');
    const r = chartRange(new Date(2026, 2, 5));
    expect(r.to).toBe('2026-03-05');
    expect(r.from).toBe('2026-02-04');
  });

  it('chartBarsNormalizeToMax', () => {
    expect(chartMax([3, 9, 0])).toBe(9);
    expect(chartBarHeights([0, 5, 10], 100)).toEqual([0, 50, 100]);
    expect(chartBarHeights([0, 0], 100)).toEqual([0, 0]);
    expect(chartBarHeights([], 100)).toEqual([]);
  });

  it('chartCaption', () => {
    expect(chartCaption(0)).toBe('还没有输入记录');
    expect(chartCaption(321)).toBe('最高一天 321 字');
  });
});
