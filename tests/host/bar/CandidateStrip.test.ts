// 候选条的布局 / 滚动 / 触摸判据（对应安卓 CandidateBarView.kt；安卓只有 a11y 的 androidTest，用例按源码规则新写）
import { describe, expect, it } from 'vitest';
import { CandidateStrip, StripHost } from '../../../entry/src/main/ets/bar/CandidateStrip';
import { FlingScroller, VelocityTracker1D, splinePosition } from '../../../entry/src/main/ets/bar/Fling';
import { TextSegment } from '../../../entry/src/main/ets/keyboard/CandidateText';

class FakeHost extends StripHost {
  clock = 0;
  nextHandle = 1;
  timers = new Map<number, { fn: () => void; at: number }>();
  selected: number[] = [];
  longPressed: number[] = [];
  needMore = 0;
  taps = 0;
  invalidates = 0;
  invalidate(): void { this.invalidates++; }
  schedule(fn: () => void, ms: number): number {
    const h = this.nextHandle++;
    this.timers.set(h, { fn, at: this.clock + ms });
    return h;
  }
  cancel(h: number): void { this.timers.delete(h); }
  tapHaptic(): void { this.taps++; }
  longPressHaptic(): void {}
  onSelected(i: number): void { this.selected.push(i); }
  onLongPressed(i: number): void { this.longPressed.push(i); }
  onNeedMore(): void { this.needMore++; }
  now(): number { return this.clock; }
  advance(ms: number): void {
    this.clock += ms;
    for (const [h, t] of Array.from(this.timers.entries())) {
      if (t.at <= this.clock) {
        this.timers.delete(h);
        t.fn();
      }
    }
  }
}

/** 假量宽：每字 size（全角）；每项宽 = 字数 * 21 + 28 */
const measure = (text: string, size: number): number => Array.from(text).length * size;

function make(n: number, width = 360): { s: CandidateStrip; h: FakeHost } {
  const h = new FakeHost();
  const s = new CandidateStrip(h, measure, 2);
  s.setSize(width, 38);
  const items: string[] = [];
  for (let i = 0; i < n; i++) {
    items.push('字');
  }
  s.setCandidates(items, [], []);
  return { s, h };
}

const W = 21 + 28; // 单字一项宽 49

describe('CandidateStrip layout', () => {
  it('boundsAccumulate', () => {
    const { s } = make(3);
    expect(s.bounds.map((b) => [b.left, b.right])).toEqual([[0, W], [W, 2 * W], [2 * W, 3 * W]]);
    expect(s.contentWidth).toBe(3 * W);
  });

  it('commentAddsGapAndSmallText', () => {
    const { s } = make(0);
    s.setCandidates(['字'], ['ab'], []);
    // 注释 0.6 倍字号：2 字 * 12.6 + gap 3
    expect(s.bounds[0].right).toBeCloseTo(W + 3 + 2 * 12.6, 6);
  });

  it('segmentsMeasuredPerSegment', () => {
    const { s } = make(0);
    s.setCandidates(['苹果'], [], [[new TextSegment('苹', null), new TextSegment('(ping)', TextSegment.ROLE_PINYIN_HINT), new TextSegment('果', null)]]);
    expect(s.bounds[0].right).toBe(8 * 21 + 28);
  });

  it('appendOnlyMeasuresNewAndAlignsComments', () => {
    const { s } = make(2);
    s.appendCandidates(['字'], ['x'], []);
    expect(s.items.length).toBe(3);
    expect(s.comments).toEqual(['', '', 'x']);
    expect(s.bounds[0].right).toBe(W);
    expect(s.bounds[2].left).toBe(2 * W);
  });

  it('setCandidatesResetsScrollReplaceKeepsAndClamps', () => {
    const { s } = make(30);
    s.scrollX = 800;
    s.replaceCandidates(['字', '字'], [], []);
    expect(s.scrollX).toBe(0); // 夹回新范围
    const t = make(30);
    t.s.scrollX = 500;
    t.s.replaceCandidates(new Array<string>(40).fill('字'), [], []);
    expect(t.s.scrollX).toBe(500);
    t.s.setCandidates(['字'], [], []);
    expect(t.s.scrollX).toBe(0);
  });

  it('textSizeChangeRemeasures', () => {
    const { s } = make(2);
    s.setTextSize(15);
    expect(s.bounds[0].right).toBe(15 + 28);
  });

  it('findIndexUsesScroll', () => {
    const { s } = make(30);
    s.scrollX = 3 * W + 1;
    expect(s.findIndex(0)).toBe(3);
    expect(s.findIndex(W)).toBe(4);
    expect(s.findIndex(1e6)).toBe(-1);
  });
});

describe('CandidateStrip touch', () => {
  it('tapSelectsByAbsoluteIndexAfterScroll', () => {
    const { s, h } = make(40);
    s.scrollX = 10 * W;
    s.onDown(W / 2, 10, 0);
    s.onUp(W / 2, 10, 50);
    expect(h.selected).toEqual([10]);
  });

  it('dragBeyondSlopDoesNotSelect', () => {
    const { s, h } = make(40);
    s.onDown(100, 10, 0);
    s.onMove(90, 10, 16);
    s.onMove(70, 10, 32);
    expect(s.dragging).toBe(true);
    expect(s.scrollX).toBe(30);
    s.onUp(70, 10, 48);
    expect(h.selected).toEqual([]);
  });

  it('withinSlopStillSelects', () => {
    const { s, h } = make(40);
    s.onDown(110, 10, 0);
    s.onMove(105, 10, 16);
    s.onUp(105, 10, 32);
    expect(h.selected).toEqual([2]);
  });

  it('upOnDifferentItemDoesNotSelect', () => {
    const { s, h } = make(40);
    s.onDown(10, 10, 0);
    s.onMove(14, 10, 10);
    s.onUp(14 + 0, 10, 20);
    expect(h.selected).toEqual([0]);
    const t = make(40);
    t.s.onDown(48, 10, 0);
    t.s.onMove(52, 10, 10); // 未超 slop 但跨到下一项
    t.s.onUp(52, 10, 20);
    expect(t.h.selected).toEqual([]);
  });

  it('longPressFiresOnceAndSuppressesSelect', () => {
    const { s, h } = make(40);
    s.onDown(60, 10, 0);
    h.advance(499);
    expect(h.longPressed).toEqual([]);
    h.advance(2);
    expect(h.longPressed).toEqual([1]);
    s.onUp(60, 10, 600);
    expect(h.selected).toEqual([]);
  });

  it('dragCancelsLongPress', () => {
    const { s, h } = make(40);
    s.onDown(60, 10, 0);
    s.onMove(40, 10, 20);
    h.advance(1000);
    expect(h.longPressed).toEqual([]);
  });

  it('leavingBarVerticallyCancelsLongPress', () => {
    const { s, h } = make(40);
    s.onDown(60, 10, 0);
    s.onMove(60, -5, 20);
    h.advance(1000);
    expect(h.longPressed).toEqual([]);
  });

  it('upBeforeLongPressCancelsTimer', () => {
    const { s, h } = make(40);
    s.onDown(60, 10, 0);
    s.onUp(60, 10, 100);
    h.advance(1000);
    expect(h.longPressed).toEqual([]);
    expect(h.selected).toEqual([1]);
  });

  it('downOnEmptyAreaDoesNothing', () => {
    const { s, h } = make(2);
    s.onDown(300, 10, 0);
    h.advance(1000);
    s.onUp(300, 10, 1000);
    expect(h.selected).toEqual([]);
    expect(h.taps).toBe(0);
  });

  it('dragClampedToRange', () => {
    const { s } = make(10);
    s.onDown(100, 10, 0);
    s.onMove(300, 10, 16); // 向右拖：scroll 不能为负
    expect(s.scrollX).toBe(0);
    s.onMove(-5000, 10, 32);
    expect(s.scrollX).toBe(s.maxScroll());
  });
});

describe('CandidateStrip needMore', () => {
  it('requestsWhenWithinOneScreenOfTailOnce', () => {
    const { s, h } = make(30);
    s.onDown(300, 10, 0);
    // 内容 1470，宽 360，maxScroll 1110；距尾不足一屏 = scrollX >= 750
    s.onMove(280, 10, 10);
    expect(h.needMore).toBe(0);
    s.scrollX = 740;
    s.onMove(250, 10, 20);
    expect(s.scrollX).toBe(770);
    expect(h.needMore).toBe(1);
    s.onMove(240, 10, 30);
    expect(h.needMore).toBe(1); // 在途挡住重复请求
    s.appendCandidates(['字'], [], []);
    s.onMove(150, 10, 40);
    expect(h.needMore).toBe(2);
  });

  it('noRequestWhenCoreHasNoMore', () => {
    const { s, h } = make(30);
    s.total = 30;
    s.scrollX = 1000;
    s.maybeRequestMore();
    expect(h.needMore).toBe(0);
    s.total = 100;
    s.maybeRequestMore();
    expect(h.needMore).toBe(1);
  });

  it('disabledNeverRequests', () => {
    const { s, h } = make(30);
    s.needMoreEnabled = false;
    s.scrollX = 1000;
    s.maybeRequestMore();
    expect(h.needMore).toBe(0);
  });

  it('setCandidatesClearsLoadingFlag', () => {
    const { s, h } = make(30);
    s.scrollX = 1000;
    s.maybeRequestMore();
    s.setCandidates(new Array<string>(30).fill('字'), [], []);
    s.scrollX = 1000;
    s.maybeRequestMore();
    expect(h.needMore).toBe(2);
  });
});

describe('CandidateStrip fling', () => {
  it('flickStartsFlingAndStepsToEnd', () => {
    const { s, h } = make(60);
    s.onDown(300, 10, 0);
    s.onMove(250, 10, 16);
    s.onMove(200, 10, 32);
    s.onMove(150, 10, 48);
    const before = s.scrollX;
    s.onUp(150, 10, 50);
    expect(s.isFlinging()).toBe(true);
    let frames = 0;
    while (frames < 600) {
      h.clock += 16;
      if (!s.stepFling()) {
        break;
      }
      frames++;
    }
    expect(s.isFlinging()).toBe(false);
    expect(s.scrollX).toBeGreaterThan(before + 100);
    expect(s.scrollX).toBeLessThanOrEqual(s.maxScroll());
  });

  it('slowReleaseDoesNotFling', () => {
    const { s } = make(60);
    s.onDown(300, 10, 0);
    s.onMove(280, 10, 500);
    s.onUp(280, 10, 1000);
    expect(s.isFlinging()).toBe(false);
  });

  it('downStopsFling', () => {
    const { s, h } = make(60);
    s.onDown(300, 10, 0);
    s.onMove(200, 10, 16);
    s.onMove(100, 10, 32);
    s.onUp(100, 10, 33);
    expect(s.isFlinging()).toBe(true);
    s.onDown(100, 10, 40);
    expect(s.isFlinging()).toBe(false);
    void h;
  });
});

describe('Fling', () => {
  it('splineIsMonotonicFrom0To1', () => {
    expect(splinePosition(0)).toBe(0);
    expect(splinePosition(1)).toBe(1);
    let prev = 0;
    for (let i = 1; i <= 20; i++) {
      const p = splinePosition(i / 20);
      expect(p).toBeGreaterThan(prev);
      prev = p;
    }
    // 起手快、收尾慢：前一半走过的距离明显大于一半
    expect(splinePosition(0.5)).toBeGreaterThan(0.7);
  });

  it('distanceMatchesAndroidFormula', () => {
    // 2 倍屏、速度 4000px/s：Android 里 getSplineFlingDistance = f*coeff*exp(r/(r-1)*l)
    const f = new FlingScroller(2);
    f.fling(0, 4000, 0, 1e9, 0);
    f.compute(1e9);
    const coeff = 386.0878 * 160 * 2 * 0.84;
    const l = Math.log(0.35 * 4000 / (0.015 * coeff));
    const r = Math.log(0.78) / Math.log(0.9);
    expect(f.position()).toBe(Math.round(0.015 * coeff * Math.exp(r / (r - 1) * l)));
    expect(f.isRunning()).toBe(false);
  });

  it('stopsAtBoundary', () => {
    const f = new FlingScroller(2);
    f.fling(0, 8000, 0, 100, 0);
    f.compute(5);
    f.compute(2000);
    expect(f.position()).toBe(100);
    expect(f.isRunning()).toBe(false);
  });

  it('velocityTrackerLinearFit', () => {
    const v = new VelocityTracker1D();
    v.add(0, 0);
    v.add(10, 10);
    v.add(20, 20);
    expect(v.velocity(1e9)).toBeCloseTo(1000, 3);
    expect(v.velocity(500)).toBe(500);
  });

  it('velocityTrackerIgnoresOldSamples', () => {
    const v = new VelocityTracker1D();
    v.add(0, 0);
    v.add(500, 1000);
    v.add(510, 1000);
    v.add(520, 1000);
    expect(v.velocity(1e9)).toBeCloseTo(0, 6);
  });
});
