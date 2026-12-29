// 词库 / 短语 / 统计页的显示逻辑（纯逻辑，host 上可测）。
// 对应安卓 DictSection.kt、PhrasesSection.kt、StatsSection.kt 里写在 Composable 内的那几处判断：
// 一级入口的摘要句、短语搜索与分组、近 30 天柱状图的归一与日期区间。安卓内联在界面里，这里抽出来好写单测。

/** 短语行里用到的字段（对应绑定层 PhraseInfo；不 import 绑定类型，纯逻辑模块不碰 .so） */
export interface PhraseLike {
  code: string;
  text: string;
  enabled: boolean;
  isSystem: boolean;
  /** 候选上显示的样子；求值落空为空串 */
  preview: string;
}

/** 短语组 / 分库共有的字段（对应绑定层 PhraseGroupInfo、PhraseLibInfo） */
export interface PhraseSetLike {
  enabled: boolean;
  entries: number;
  broken: boolean;
}

// ── 「命令短语」页的第三层：某个系统短语组、某个用户短语分库（路由的 detail 值）──

export const PHRASE_GROUP_PREFIX: string = 'phrase-group:';
export const PHRASE_LIB_PREFIX: string = 'phrase-lib:';

export function phraseGroupDetail(id: string): string {
  return PHRASE_GROUP_PREFIX + id;
}

export function phraseLibDetail(name: string): string {
  return PHRASE_LIB_PREFIX + name;
}

/** detail 是不是短语组 / 分库的页面 */
export function isPhraseSetDetail(detail: string | null): boolean {
  return detail !== null && (detail.startsWith(PHRASE_GROUP_PREFIX) || detail.startsWith(PHRASE_LIB_PREFIX));
}

/** 「默认」库（核心里名字是空串）的显示名 */
export function phraseLibLabel(name: string): string {
  return name.length === 0 ? '默认' : name;
}

/** 组 / 分库一行的副标题：「24 条」「已关闭 · 24 条」「文件有误」 */
export function phraseSetSummary(entries: number, enabled: boolean, broken: boolean): string {
  if (broken) {
    return '文件有误，读不出内容';
  }
  return enabled ? entries + ' 条' : '已关闭 · ' + entries + ' 条';
}

/** 要不要列出分库：有分库，或「默认」库被整库关掉（电脑上关的，得有地方开回来） */
export function showPhraseLibs(libs: PhraseSetLike[]): boolean {
  return libs.length > 1 || libs.some((l: PhraseSetLike): boolean => !l.enabled);
}

/** 搜索后的短语分组：自己加的 / 系统的 */
export class PhraseGroups {
  mine: PhraseLike[];
  system: PhraseLike[];

  constructor(mine: PhraseLike[], system: PhraseLike[]) {
    this.mine = mine;
    this.system = system;
  }
}

/** 编码或内容含搜索词（去首尾空白后）的短语，按「我的 / 系统」分两组；搜索词为空则不过滤 */
export function splitPhrases(all: PhraseLike[], query: string): PhraseGroups {
  const q = query.trim();
  const mine: PhraseLike[] = [];
  const system: PhraseLike[] = [];
  for (const p of all) {
    if (q.length > 0 && !p.code.includes(q) && !p.text.includes(q)) {
      continue;
    }
    if (p.isSystem) {
      system.push(p);
    } else {
      mine.push(p);
    }
  }
  return new PhraseGroups(mine, system);
}

/** 一行先给打出来的样子（模板展开后的日期等），求值落空时退回原文 */
export function phrasePreviewText(p: PhraseLike): string {
  return p.preview.length > 0 ? p.preview : p.text;
}

/** 样子与原文不同才把模板原文小字附在下面（只有原文的话，普通用户看不懂这条是干什么的） */
export function phraseShowsSource(p: PhraseLike): boolean {
  return phrasePreviewText(p) !== p.text;
}

/** 同一条短语（编码 + 内容）；列表里「点一下露出删除」的选中判据 */
export function samePhrase(a: PhraseLike | null, b: PhraseLike | null): boolean {
  return a !== null && b !== null && a.code === b.code && a.text === b.text;
}

/** 词库页入口「我的词条」的摘要 */
export function wordsEntrySummary(total: number): string {
  return '共 ' + total + ' 条 · 搜索、删除、清空';
}

/** 「显示更多」的副标题 */
export function wordsMoreSummary(shown: number, total: number): string {
  return '已显示 ' + shown + ' / ' + total + ' 条';
}

/** 「我的短语 · N 条」这类分组标题 */
export function countTitle(name: string, n: number): string {
  return name + ' · ' + n + ' 条';
}

/** 统计页每日图覆盖的天数 */
export const STATS_CHART_DAYS: number = 30;

/** 本地日期的 ISO 形式（yyyy-MM-dd，同 LocalDate.toString()） */
export function isoDate(d: Date): string {
  const p = (n: number, w: number): string => {
    let s = n.toString();
    while (s.length < w) {
      s = '0' + s;
    }
    return s;
  };
  return p(d.getFullYear(), 4) + '-' + p(d.getMonth() + 1, 2) + '-' + p(d.getDate(), 2);
}

/** 近 days 天的区间：[今天 - (days-1), 今天] */
export class DateRange {
  from: string;
  to: string;

  constructor(from: string, to: string) {
    this.from = from;
    this.to = to;
  }
}

export function chartRange(now: Date, days: number = STATS_CHART_DAYS): DateRange {
  const start = new Date(now.getFullYear(), now.getMonth(), now.getDate() - (days - 1));
  return new DateRange(isoDate(start), isoDate(now));
}

/** 区间内最高一天的字数（没有数据为 0） */
export function chartMax(totals: number[]): number {
  let m = 0;
  for (const t of totals) {
    if (t > m) {
      m = t;
    }
  }
  return m;
}

/** 柱状图下方的一句话 */
export function chartCaption(max: number): string {
  return max > 0 ? '最高一天 ' + max + ' 字' : '还没有输入记录';
}

/**
 * 每根柱子的高度：按区间最大值归一到 height；没数据的日子为 0（界面在底部画一条细线）。
 * 全为 0 时最大值按 1 算，避免除零。
 */
export function chartBarHeights(totals: number[], height: number): number[] {
  const max = Math.max(chartMax(totals), 1);
  return totals.map((t: number): number => height * t / max);
}
