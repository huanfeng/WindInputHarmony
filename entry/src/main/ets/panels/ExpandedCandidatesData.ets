// 展开候选面板的数据与续取规则（移植自安卓 panels/ExpandedCandidatesWindow.kt 的 CandidateAdapter
// 与滚动预取判据，纯逻辑）。
//
// 三份按下标对应的数据：候选正文、编码提示灰字（可以比正文短，没开提示时为空）、分段正文
// （正确拼音提示；可以比正文短，缺的那条按原文显示）。
import { CandidateText, TextSegment } from '../keyboard/CandidateText';
import { PanelMetrics } from './PanelMetrics';

export class ExpandedCandidatesData {
  items: string[] = [];
  /** 与 items 按下标对应的编码提示灰字 */
  comments: string[] = [];
  /** 与 items 按下标对应的分段正文 */
  segments: TextSegment[][] = [];

  /** 已请求续取、尚未到货：挡住重复请求 */
  loadingMore: boolean = false;

  /**
   * 整份替换：新一轮候选（调用方滚回顶部）与核心扩容重建后的原地替换（调用方不回顶部）共用，
   * 区别只在视图要不要回顶。
   */
  submit(items: string[], comments: string[], segments: TextSegment[][]): void {
    this.loadingMore = false;
    this.items = items;
    this.comments = comments;
    this.segments = segments;
  }

  /**
   * 续取到货：追加。返回新增区间起点（视图只通知新增区间，不整体刷新——
   * 整体刷新会让正在滑动的列表一顿，滚动位置也保不住）；没有新增返回 -1。
   */
  append(more: string[], moreComments: string[], moreSegments: TextSegment[][]): number {
    this.loadingMore = false;
    if (more.length === 0) {
      return -1;
    }
    const from = this.items.length;
    if (moreComments.length !== 0) {
      this.comments = CandidateText.align(this.comments, from, '').concat(moreComments);
    }
    if (moreSegments.length !== 0) {
      this.segments = CandidateText.align(this.segments, from, [] as TextSegment[]).concat(moreSegments);
    }
    this.items = this.items.concat(more);
    return from;
  }

  commentAt(i: number): string {
    return i >= 0 && i < this.comments.length ? this.comments[i] : '';
  }

  /** 缺的 / 空的返回 null，按原文显示 */
  segmentsAt(i: number): TextSegment[] | null {
    if (i < 0 || i >= this.segments.length || this.segments[i].length === 0) {
      return null;
    }
    return this.segments[i];
  }

  /**
   * 滚动时是否该请求续取：往下滚（dy > 0）、没有请求在途、最后可见项已进入距底 PREFETCH_ROWS 行内。
   * 返回 true 时已把 loadingMore 置位，调用方只管发请求。
   */
  takePrefetch(lastVisible: number, dy: number, spanCount: number): boolean {
    if (this.loadingMore || dy <= 0) {
      return false;
    }
    const threshold = this.items.length - PanelMetrics.PREFETCH_ROWS * spanCount;
    if (lastVisible >= threshold) {
      this.loadingMore = true;
      return true;
    }
    return false;
  }
}
