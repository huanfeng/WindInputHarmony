// 候选条的数据、布局、滚动与触摸判据（纯逻辑，移植自安卓 keyboard/CandidateBarView.kt）。
//
// 绘制（Canvas）与计时器（setTimeout / setInterval）在 CandidateStripView.ets；
// 这里只管：每个候选的命中区域、可滚动范围、点选 / 拖动 / 长按 / 续取的判据，
// 计时由宿主 StripHost 提供，host 上单测可用假宿主驱动。
//
// 拖动与点选共用一片触摸区，判据是位移是否超过 touchSlop：超过即进入滚动、本次抬手不选词；
// 未超过才算点选。没有这条，轻微手抖会变成误选词。
//
// 分「设置」与「追加」两个入口：续取时只量新来的一段，已有的量过就不再动
// （候选全量可达上千条，重量一遍是主线程上的实打实开销，还发生在用户正在滑动的时候）。
import { CandidateText, TextSegment } from '../keyboard/CandidateText';
import { FlingScroller, VelocityTracker1D } from './Fling';

/** 一个候选的命中区域（内容坐标系，未减滚动量；纵向恒为 0..height） */
export class ItemBound {
  left: number;
  right: number;

  constructor(left: number, right: number) {
    this.left = left;
    this.right = right;
  }
}

/** 宿主能力：重绘、计时、触感、事件上报 */
export abstract class StripHost {
  abstract invalidate(): void;

  /** 计划 ms 后执行 fn，返回句柄 */
  abstract schedule(fn: () => void, ms: number): number;

  abstract cancel(handle: number): void;

  /** 按下一下 */
  abstract tapHaptic(): void;

  /** 长按触发 */
  abstract longPressHaptic(): void;

  abstract onSelected(index: number): void;

  abstract onLongPressed(index: number): void;

  /** 滚到接近尾部且还有更多：请求续取 */
  abstract onNeedMore(): void;

  /** 一个单调递增的毫秒时钟 */
  abstract now(): number;
}

export class CandidateStrip {
  /** 注释灰字相对候选字号的比例 */
  static readonly COMMENT_SCALE: number = 0.6;
  static readonly ITEM_PADDING_H: number = 14;
  static readonly COMMENT_GAP: number = 3;
  static readonly PILL_HEIGHT: number = 34;
  static readonly PILL_INSET_H: number = 2;
  static readonly PILL_RADIUS: number = 11;
  static readonly DEFAULT_TEXT_SIZE: number = 21;
  /** 安卓 ViewConfiguration 缺省：touchSlop 8dp、最小 / 最大 fling 速度 50 / 8000 dp/s、长按 500ms */
  static readonly TOUCH_SLOP: number = 8;
  static readonly MIN_FLING_VELOCITY: number = 50;
  static readonly MAX_FLING_VELOCITY: number = 8000;
  static readonly LONG_PRESS_MS: number = 500;

  private readonly host: StripHost;
  /** 量宽：measure(text, 字号)，单位与 left/right 相同（vp） */
  private readonly measureFn: (text: string, size: number) => number;
  private readonly density: number;

  items: string[] = [];
  /** 与 items 一一对应的注释；可以比它短（没开注释时为空） */
  comments: string[] = [];
  /** 与 items 一一对应的分段正文；可以比它短，缺的那条按原文画 */
  segments: TextSegment[][] = [];
  bounds: ItemBound[] = [];

  height: number = 38;
  width: number = 0;
  /** 候选字号（fp，设置项 ui.android.candidate_text_sp） */
  textSize: number = CandidateStrip.DEFAULT_TEXT_SIZE;
  /** 内容总宽 */
  contentWidth: number = 0;
  scrollX: number = 0;
  pressedIndex: number = -1;
  dragging: boolean = false;

  /** 核心那边还有没有更多（宿主据此续取）；total < 0 = 不知道，按有更多处理 */
  needMoreEnabled: boolean = true;
  total: number = -1;
  /** 已请求续取、尚未到货：挡住重复请求（一次滑动会产生几十个 MOVE 事件） */
  private loadingMore: boolean = false;

  private longPressFired: boolean = false;
  private longPressHandle: number = -1;
  private downX: number = 0;
  private readonly scroller: FlingScroller;
  private readonly velocity: VelocityTracker1D = new VelocityTracker1D();

  constructor(host: StripHost, measure: (text: string, size: number) => number, density: number) {
    this.host = host;
    this.measureFn = measure;
    this.density = density;
    this.scroller = new FlingScroller(density);
  }

  // ── 数据 ──

  /** 新一轮候选（替换全部）：从头看起，保留上一轮的滚动位置会让用户以为候选没更新 */
  setCandidates(items: string[], comments: string[], segments: TextSegment[][]): void {
    this.items = items;
    this.comments = comments;
    this.segments = segments;
    this.pressedIndex = -1;
    this.loadingMore = false;
    this.scrollX = 0;
    this.scroller.forceFinished();
    this.remeasureAll();
    this.host.invalidate();
  }

  /** 核心扩容重建后整份替换：全部重量；滚动位置保留（夹回新范围）——用户正往后滑，跳回开头会以为列表被清空了 */
  replaceCandidates(items: string[], comments: string[], segments: TextSegment[][]): void {
    this.items = items;
    this.comments = comments;
    this.segments = segments;
    this.pressedIndex = -1;
    this.loadingMore = false;
    this.remeasureAll();
    this.scrollX = Math.min(Math.max(this.scrollX, 0), this.maxScroll());
    this.host.invalidate();
  }

  /** 续取到货：只量新来的这一段 */
  appendCandidates(more: string[], moreComments: string[], moreSegments: TextSegment[][]): void {
    this.loadingMore = false;
    if (more.length === 0) {
      return;
    }
    const from = this.items.length;
    // 注释与候选按下标对齐：前面那段若没带注释（中途开了开关），先用空串补齐
    if (moreComments.length > 0) {
      this.comments = CandidateText.align(this.comments, from, '').concat(moreComments);
    }
    if (moreSegments.length > 0) {
      this.segments = CandidateText.align(this.segments, from, [] as TextSegment[]).concat(moreSegments);
    }
    this.items = this.items.concat(more);
    this.measureFrom(from);
    this.host.invalidate();
  }

  /** 字号变了全部重量（保留滚动位置，夹回范围） */
  setTextSize(size: number): void {
    if (this.textSize === size) {
      return;
    }
    this.textSize = size;
    this.remeasureAll();
    this.scrollX = Math.min(this.scrollX, this.maxScroll());
    this.host.invalidate();
  }

  setSize(width: number, height: number): void {
    this.width = width;
    if (height > 0 && height !== this.height) {
      this.height = height;
      this.remeasureAll();
    }
    this.host.invalidate();
  }

  commentAt(i: number): string {
    return i < this.comments.length ? this.comments[i] : '';
  }

  segmentsAt(i: number): TextSegment[] | null {
    return i < this.segments.length ? this.segments[i] : null;
  }

  /** 第 i 条正文宽（分段时逐段按各自的笔量；提示段与正文同字号） */
  bodyWidth(i: number): number {
    const size = this.textSize;
    return CandidateText.width(this.items[i], this.segmentsAt(i),
      (text: string, hint: boolean): number => this.measureFn(text, size));
  }

  commentSize(): number {
    return this.textSize * CandidateStrip.COMMENT_SCALE;
  }

  private remeasureAll(): void {
    this.bounds = [];
    this.contentWidth = 0;
    this.measureFrom(0);
  }

  /** 从第 from 项起量文字宽度并累加命中区域 */
  private measureFrom(from: number): void {
    let x = from === 0 ? 0 : this.contentWidth;
    for (let i = from; i < this.items.length; i++) {
      const comment = this.commentAt(i);
      const commentW = comment.length === 0 ? 0 :
        CandidateStrip.COMMENT_GAP + this.measureFn(comment, this.commentSize());
      const w = this.bodyWidth(i) + commentW + CandidateStrip.ITEM_PADDING_H * 2;
      this.bounds.push(new ItemBound(x, x + w));
      x += w;
    }
    this.contentWidth = x;
  }

  maxScroll(): number {
    return Math.max(this.contentWidth - this.width, 0);
  }

  /** 视口 x → 候选下标（内部换算滚动量），没有为 -1 */
  findIndex(viewX: number): number {
    const cx = viewX + this.scrollX;
    for (let i = 0; i < this.bounds.length; i++) {
      if (cx >= this.bounds[i].left && cx < this.bounds[i].right) {
        return i;
      }
    }
    return -1;
  }

  /** 视口里看得见的下标范围 [first, last]（含），没有时 first > last；用于视口裁剪 */
  visibleRange(): number[] {
    let first = -1;
    let last = -2;
    for (let i = 0; i < this.bounds.length; i++) {
      const b = this.bounds[i];
      if (b.right < this.scrollX) {
        continue;
      }
      if (b.left > this.scrollX + this.width) {
        break;
      }
      if (first < 0) {
        first = i;
      }
      last = i;
    }
    return [first, last];
  }

  // ── 续取 ──

  /** 核心那边还有没取的候选吗 */
  moreAvailable(): boolean {
    return this.needMoreEnabled && (this.total < 0 || this.items.length < this.total);
  }

  /** 视口右缘距内容尾部不足一屏时续取：留一屏的余量，滑到尽头前就到货 */
  maybeRequestMore(): void {
    if (!this.moreAvailable() || this.loadingMore) {
      return;
    }
    if (this.scrollX < this.maxScroll() - this.width) {
      return;
    }
    this.loadingMore = true;
    this.host.onNeedMore();
  }

  // ── 触摸 ──

  onDown(x: number, y: number, t: number): void {
    this.scroller.forceFinished();
    this.velocity.clear();
    this.velocity.add(t, x);
    this.downX = x;
    this.dragging = false;
    this.pressedIndex = this.findIndex(x);
    this.longPressFired = false;
    if (this.pressedIndex >= 0) {
      this.host.tapHaptic();
      this.cancelLongPress();
      this.longPressHandle = this.host.schedule((): void => this.fireLongPress(), CandidateStrip.LONG_PRESS_MS);
    }
    this.host.invalidate();
  }

  private fireLongPress(): void {
    this.longPressHandle = -1;
    const index = this.pressedIndex;
    if (index >= 0 && !this.dragging) {
      this.longPressFired = true;
      this.pressedIndex = -1;
      this.host.longPressHaptic();
      this.host.invalidate();
      this.host.onLongPressed(index);
    }
  }

  private cancelLongPress(): void {
    if (this.longPressHandle >= 0) {
      this.host.cancel(this.longPressHandle);
      this.longPressHandle = -1;
    }
  }

  onMove(x: number, y: number, t: number): void {
    this.velocity.add(t, x);
    // 手指竖着滑出候选条：不再算长按（多半是想去按键盘）
    if (y < 0 || y > this.height) {
      this.cancelLongPress();
    }
    const dx = this.downX - x;
    if (!this.dragging && Math.abs(dx) > CandidateStrip.TOUCH_SLOP) {
      this.dragging = true;
      // 一旦判定为拖动就取消按下态：本次抬手不再算点选
      this.pressedIndex = -1;
      this.cancelLongPress();
    }
    if (this.dragging) {
      this.scrollX = Math.min(Math.max(this.scrollX + dx, 0), this.maxScroll());
      this.downX = x;
      this.maybeRequestMore();
      this.host.invalidate();
    }
  }

  onUp(x: number, y: number, t: number): void {
    this.velocity.add(t, x);
    this.cancelLongPress();
    const index = this.longPressFired ? -1 : this.pressedIndex;
    this.pressedIndex = -1;
    if (this.dragging) {
      const d = this.density;
      const vx = this.velocity.velocity(CandidateStrip.MAX_FLING_VELOCITY * d);
      if (Math.abs(vx) > CandidateStrip.MIN_FLING_VELOCITY * d) {
        // 滑行在 px 里算（物理系数与密度相关），位置回写时再除回 vp
        this.scroller.fling(this.scrollX * d, -vx, 0, this.maxScroll() * d, this.host.now());
        this.host.invalidate();
      }
    } else if (index >= 0 && this.findIndex(x) === index) {
      this.host.onSelected(index);
    }
    this.dragging = false;
    this.velocity.clear();
    this.host.invalidate();
  }

  onCancel(): void {
    this.cancelLongPress();
    this.pressedIndex = -1;
    this.dragging = false;
    this.velocity.clear();
    this.host.invalidate();
  }

  // ── 惯性滑行 ──

  isFlinging(): boolean {
    return this.scroller.isRunning();
  }

  /** 每帧调用（宿主的帧计时器）：推进滑行位置；返回是否还要继续帧 */
  stepFling(): boolean {
    if (!this.scroller.compute(this.host.now())) {
      return false;
    }
    this.scrollX = Math.min(Math.max(this.scroller.position() / this.density, 0), this.maxScroll());
    // 惯性滑行同样要能触发续取：甩一下就到尾部是最常见的用法
    this.maybeRequestMore();
    this.host.invalidate();
    return this.scroller.isRunning();
  }

  /** 组件销毁 / 输入视图重建：待触发的长按不能再弹到新条上 */
  dispose(): void {
    this.cancelLongPress();
    this.scroller.forceFinished();
  }
}
