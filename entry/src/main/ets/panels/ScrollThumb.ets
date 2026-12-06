// 竖向滚动指示（右缘细条）的几何与时序（移植自安卓 panels/ScrollThumb.kt，纯逻辑）。
//
// 符号页、剪贴板这类「默认只露几行、其余要上下滑」的列表用，告诉用户这里还有内容。
// 平时淡出，打开 / 换类别时先亮 FIRST_HOLD_MS，滑动时亮着、停手后再留 HOLD_MS，然后淡出 FADE_MS。
// 内容不超出可视区（不可滚）时什么都不画。颜色取调色板 hint。
//
// 绘制与动画属 UI 层：这里只出「画哪、透明度往哪去」。尺寸单位 vp。

export const THUMB_FIRST_HOLD_MS: number = 1500;
export const THUMB_HOLD_MS: number = 800;
export const THUMB_FADE_MS: number = 300;
export const THUMB_WIDTH_VP: number = 3;
export const THUMB_EDGE_VP: number = 2;
export const THUMB_TRACK_INSET_VP: number = 4;
export const THUMB_MIN_VP: number = 24;
/** 滑块不透明度上限（安卓 alpha 200 / 255） */
export const THUMB_ALPHA: number = 200 / 255;

/** 滑块位置：left/top 相对列表左上角，单位 vp */
export class ThumbRect {
  left: number;
  top: number;
  width: number;
  height: number;

  constructor(left: number, top: number, width: number, height: number) {
    this.left = left;
    this.top = top;
    this.width = width;
    this.height = height;
  }
}

/**
 * @param range 内容总高（computeVerticalScrollRange）
 * @param extent 可视高度（computeVerticalScrollExtent）
 * @param offset 已滚过的距离（computeVerticalScrollOffset）
 * @param parentWidth 列表宽度
 * @returns 不可滚返回 null
 */
export function thumbRect(range: number, extent: number, offset: number, parentWidth: number): ThumbRect | null {
  if (range <= extent || extent <= 0) {
    return null;
  }
  const trackTop = THUMB_TRACK_INSET_VP;
  const track = extent - 2 * trackTop;
  const thumb = Math.max(track * extent / range, THUMB_MIN_VP);
  const top = trackTop + (track - thumb) * offset / (range - extent);
  const right = parentWidth - THUMB_EDGE_VP;
  return new ThumbRect(right - THUMB_WIDTH_VP, top, THUMB_WIDTH_VP, thumb);
}

/** 单个待发的延迟任务（安卓 postDelayed / removeCallbacks 的最小口） */
export interface ThumbTimer {
  /** 取消已排的任务，再排一个 */
  postDelayed(delayMs: number, task: () => void): void;
  cancel(): void;
}

/**
 * 亮 / 淡出的时序。onAlpha(target, durationMs)：把透明度动画到 target（0 或 1），durationMs 为 0 = 立即。
 */
export class ScrollThumbController {
  private timer: ThumbTimer;
  private onAlpha: (target: number, durationMs: number) => void;

  constructor(timer: ThumbTimer, onAlpha: (target: number, durationMs: number) => void) {
    this.timer = timer;
    this.onAlpha = onAlpha;
  }

  /** 亮 holdMs 后淡出；打开面板 / 换类别时调 */
  flash(holdMs: number = THUMB_FIRST_HOLD_MS): void {
    this.show();
    this.timer.postDelayed(holdMs, (): void => this.onAlpha(0, THUMB_FADE_MS));
  }

  /** 立刻亮起并撤销待发的淡出 */
  show(): void {
    this.timer.cancel();
    this.onAlpha(1, 0);
  }

  /** 滚动状态变化（安卓 onScrollStateChanged）：停下后再留 HOLD_MS，滑动中常亮 */
  scrollStateChanged(idle: boolean): void {
    if (idle) {
      this.flash(THUMB_HOLD_MS);
    } else {
      this.show();
    }
  }

  dispose(): void {
    this.timer.cancel();
  }
}
