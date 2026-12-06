// 无安卓对应单测：按 panels/ScrollThumb.kt 的几何与时序（先亮 1500ms、滑动常亮、停手留 800ms、淡出 300ms、不可滚不画）。
import { describe, expect, it } from 'vitest';
import {
  ScrollThumbController, ThumbTimer, thumbRect, THUMB_FADE_MS, THUMB_FIRST_HOLD_MS, THUMB_HOLD_MS,
} from '../../../entry/src/main/ets/panels/ScrollThumb';

class FakeTimer implements ThumbTimer {
  pending: { delay: number; task: () => void } | null = null;
  cancels = 0;

  postDelayed(delayMs: number, task: () => void): void {
    this.pending = { delay: delayMs, task };
  }

  cancel(): void {
    this.cancels++;
    this.pending = null;
  }
}

describe('thumbRect', () => {
  it('内容不超出可视区不画', () => {
    expect(thumbRect(180, 180, 0, 400)).toBeNull();
    expect(thumbRect(100, 180, 0, 400)).toBeNull();
    expect(thumbRect(300, 0, 0, 400)).toBeNull();
  });

  it('滑块高 = 轨道 × 可视 / 总高，不小于 24；位置随偏移线性走', () => {
    // 总高 360、可视 180：轨道 172，滑块 86
    const top = thumbRect(360, 180, 0, 400) as NonNullable<ReturnType<typeof thumbRect>>;
    expect(top.height).toBeCloseTo(86);
    expect(top.top).toBe(4);
    expect(top.width).toBe(3);
    expect(top.left).toBe(400 - 2 - 3);
    const bottom = thumbRect(360, 180, 180, 400) as NonNullable<ReturnType<typeof thumbRect>>;
    expect(bottom.top).toBeCloseTo(4 + (172 - 86));
  });

  it('内容很长时滑块取下限 24', () => {
    const r = thumbRect(100000, 180, 0, 400) as NonNullable<ReturnType<typeof thumbRect>>;
    expect(r.height).toBe(24);
  });
});

describe('ScrollThumbController', () => {
  it('flash：立即亮，hold 之后淡出 300ms', () => {
    const t = new FakeTimer();
    const calls: number[][] = [];
    const c = new ScrollThumbController(t, (a: number, d: number): void => {
      calls.push([a, d]);
    });
    c.flash();
    expect(calls).toEqual([[1, 0]]);
    expect(t.pending?.delay).toBe(THUMB_FIRST_HOLD_MS);
    t.pending?.task();
    expect(calls[1]).toEqual([0, THUMB_FADE_MS]);
  });

  it('滑动中常亮并撤销待发的淡出；停手后留 800ms', () => {
    const t = new FakeTimer();
    const calls: number[][] = [];
    const c = new ScrollThumbController(t, (a: number, d: number): void => {
      calls.push([a, d]);
    });
    c.flash();
    c.scrollStateChanged(false);
    expect(t.pending).toBeNull();
    expect(calls[calls.length - 1]).toEqual([1, 0]);
    c.scrollStateChanged(true);
    expect(t.pending?.delay).toBe(THUMB_HOLD_MS);
  });

  it('重复 flash 只留最后一次的淡出', () => {
    const t = new FakeTimer();
    const c = new ScrollThumbController(t, (_a: number, _d: number): void => {});
    c.flash(1500);
    c.flash(800);
    expect(t.pending?.delay).toBe(800);
  });
});
