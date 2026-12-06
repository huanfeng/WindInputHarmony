// 点按期间「手指漂了多远还算按在原键上」的纯判定（同安卓 keyboard/TapHit.kt）。
//
// 键在**抬手**时才提交。判据以按下的键为准：手指仍在该键矩形外扩 margin（键缝一半 + touchSlop）
// 之内就还算这个键——快打时拇指滚动几像素、或按在键边缘，不至于整次点按静默丢掉。

export class HitRect {
  left: number;
  top: number;
  right: number;
  bottom: number;

  constructor(left: number, top: number, right: number, bottom: number) {
    this.left = left;
    this.top = top;
    this.right = right;
    this.bottom = bottom;
  }
}

/** 容差 = 键缝的一半（缝在两键之间，各归一半）+ 系统 touchSlop */
export function tapMargin(gapPx: number, slopPx: number): number {
  return gapPx / 2 + slopPx;
}

export function withinTapZone(rect: HitRect, x: number, y: number, margin: number): boolean {
  return x >= rect.left - margin && x <= rect.right + margin &&
    y >= rect.top - margin && y <= rect.bottom + margin;
}

/**
 * 移动中是否该取消这次点按：已经明显离开按下键的扩展命中区，且没有上滑意图
 * （dyUp = 按下点 y − 当前 y，向上为正；超过上滑阈值一半归上滑气泡那条路，不在此取消）。
 */
export function shouldCancelOnMove(rect: HitRect, x: number, y: number, margin: number,
  dyUp: number, swipeThresholdPx: number): boolean {
  return !withinTapZone(rect, x, y, margin) && dyUp < swipeThresholdPx / 2;
}
