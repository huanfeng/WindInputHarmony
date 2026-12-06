// 候选条的模型（对应安卓 keyboard/CandidateBarView 被服务调用的那些方法）。
//
// 不是 @Observed：候选条是 Canvas 自绘，数据一变就直接通知 Canvas 重画（redraw 回调），
// 不走 ArkUI 的状态刷新。数据 / 布局 / 触摸判据都在纯逻辑 CandidateStrip 里；
// 这里补上宿主能力：计时器、帧循环、触感、事件上报。
import { display } from '@kit.ArkUI';
import { CandidateBarListener } from '../inputmethod/ViewContracts';
import type { CandidateWindow, TextSegment as CoreTextSegment } from 'libwind_harmony.so';
import { CandidateText, TextSegment } from '../keyboard/CandidateText';
import { Palette } from '../keyboard/Palette';
import { currentPalette } from '../keyboard/PaletteResolve';
import { BarHaptics } from './BarHaptics';
import { CandidateStrip, StripHost } from './CandidateStrip';
import { TextMeasurer } from './TextMeasurer';

const FRAME_MS: number = 16;

class ModelStripHost extends StripHost {
  private readonly owner: CandidateBarModel;

  constructor(owner: CandidateBarModel) {
    super();
    this.owner = owner;
  }

  invalidate(): void {
    this.owner.requestRedraw();
  }

  schedule(fn: () => void, ms: number): number {
    return setTimeout(fn, ms);
  }

  cancel(handle: number): void {
    clearTimeout(handle);
  }

  tapHaptic(): void {
    BarHaptics.tap();
  }

  longPressHaptic(): void {
    BarHaptics.longPress();
  }

  onSelected(index: number): void {
    const l = this.owner.listener;
    if (l !== null) {
      l.onCandidateSelected(index);
    }
  }

  onLongPressed(index: number): void {
    const l = this.owner.listener;
    if (l !== null) {
      l.onCandidateLongPressed(index);
    }
  }

  onNeedMore(): void {
    const h = this.owner.needMoreHandler;
    if (h !== null) {
      h();
    }
  }

  now(): number {
    return Date.now();
  }
}

export class CandidateBarModel {
  readonly strip: CandidateStrip;
  palette: Palette = currentPalette();
  /** 系统字体缩放（fp → vp）；由视图在出现时按系统配置写入 */
  fontScale: number = 1;
  /** 候选之间的竖分隔线（设置项 ui.android.candidate_divider）；很淡，只起分格作用 */
  showDividers: boolean = true;
  /** 事件往上报（ViewContracts.CandidateBarListener）；BarView 出现时挂上 */
  listener: CandidateBarListener | null = null;
  /** 滚到接近尾部且还有更多时的回调（BarView 把它接到 BarViewListener.onNeedMoreCandidates） */
  needMoreHandler: (() => void) | null = null;
  /** Canvas 的重画入口（视图出现时挂上，销毁时置空） */
  redraw: (() => void) | null = null;
  private frameTimer: number = -1;

  /** 屏幕密度（px / vp）：惯性滑行的物理系数按它算；线宽 1px = 1/density vp */
  readonly density: number;

  constructor() {
    let d = 3;
    try {
      d = display.getDefaultDisplaySync().densityPixels;
    } catch (e) {
      // 取不到屏幕信息时按常见的 3 倍屏估
    }
    this.density = d;
    this.strip = new CandidateStrip(new ModelStripHost(this),
      (text: string, size: number): number => TextMeasurer.measure(text, size * this.fontScale), d);
  }

  requestRedraw(): void {
    if (this.redraw !== null) {
      this.redraw();
    }
  }

  // ── 服务调用的入口（安卓 CandidateBarView / BarView 同名方法）──

  /** 新一轮候选（替换全部，滚动位置归零） */
  setCandidates(items: string[], comments: string[] = [], segments: TextSegment[][] = []): void {
    this.stopFrames();
    this.strip.setCandidates(items, comments, segments);
  }

  /** 核心扩容重建后整份替换（保留滚动位置） */
  replaceCandidates(items: string[], comments: string[] = [], segments: TextSegment[][] = []): void {
    this.strip.replaceCandidates(items, comments, segments);
  }

  /** 续取到货：只量新来的一段 */
  appendCandidates(more: string[], moreComments: string[] = [], moreSegments: TextSegment[][] = []): void {
    this.strip.appendCandidates(more, moreComments, moreSegments);
  }

  /**
   * 候选窗口（核心 candidates / candidatesWithComments 的返回）一步喂入：
   * offset = 0 且不是续取 → 替换；rebuilt → 整份替换保留滚动；否则按 offset 判断是续取（offset 等于已加载条数）。
   * 同时记下 total 供「还有没有更多」判断（total ≤ 已加载则不再请求续取）。
   */
  applyWindow(w: CandidateWindow): void {
    const comments: string[] = CandidateText.align(w.comments, w.items.length, '');
    const segments: TextSegment[][] = CandidateBarModel.fromCoreSegments(w.textSegments, w.items.length);
    this.strip.total = w.total;
    if (w.rebuilt) {
      this.replaceCandidates(w.items, comments, segments);
    } else if (w.offset > 0 && w.offset === this.strip.items.length) {
      this.appendCandidates(w.items, comments, segments);
    } else {
      this.setCandidates(w.items, comments, segments);
    }
  }

  /** 核心的分段（interface）→ 条区的分段（class）；按条数对齐，缺的补空 */
  static fromCoreSegments(src: CoreTextSegment[][] | undefined, size: number): TextSegment[][] {
    const out: TextSegment[][] = [];
    if (src === undefined) {
      return out;
    }
    for (let i = 0; i < src.length && i < size; i++) {
      const row: TextSegment[] = [];
      for (const s of src[i]) {
        row.push(new TextSegment(s.text, s.role === undefined ? null : s.role));
      }
      out.push(row);
    }
    return out;
  }

  /** 候选字号（fp，设置项 ui.android.candidate_text_sp）；改后全部重量 */
  setTextSizeSp(sp: number): void {
    this.strip.setTextSize(sp);
  }

  setShowDividers(on: boolean): void {
    if (this.showDividers !== on) {
      this.showDividers = on;
      this.requestRedraw();
    }
  }

  setPalette(p: Palette): void {
    this.palette = p;
    this.requestRedraw();
  }

  /** 核心那边是否还有更多：宿主取完时置 false（安卓 onNeedMore = null） */
  setNeedMoreEnabled(on: boolean): void {
    this.strip.needMoreEnabled = on;
  }

  // ── Canvas 转发的触摸 ──

  touchDown(x: number, y: number, t: number): void {
    this.stopFrames();
    this.strip.onDown(x, y, t);
  }

  touchMove(x: number, y: number, t: number): void {
    this.strip.onMove(x, y, t);
  }

  touchUp(x: number, y: number, t: number): void {
    this.strip.onUp(x, y, t);
    if (this.strip.isFlinging()) {
      this.startFrames();
    }
  }

  touchCancel(): void {
    this.strip.onCancel();
  }

  // ── 惯性滑行的帧循环 ──

  private startFrames(): void {
    if (this.frameTimer >= 0) {
      return;
    }
    this.frameTimer = setInterval((): void => {
      if (!this.strip.stepFling()) {
        this.stopFrames();
      }
    }, FRAME_MS);
  }

  private stopFrames(): void {
    if (this.frameTimer >= 0) {
      clearInterval(this.frameTimer);
      this.frameTimer = -1;
    }
  }

  /** 输入视图销毁：帧计时与待触发的长按都清掉 */
  dispose(): void {
    this.stopFrames();
    this.strip.dispose();
    this.redraw = null;
  }
}
