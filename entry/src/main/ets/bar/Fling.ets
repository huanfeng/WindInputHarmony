// 惯性滑行（纯逻辑，复刻安卓 OverScroller.SplineOverScroller 的 fling 曲线）。
//
// 候选条拖动抬手后的滑行手感要与安卓一致：同一个摩擦系数、同一条样条曲线。
// 单位统一用 px（vp × density），时间毫秒。无过冲：碰到边界即止。

const INFLEXION: number = 0.35;
const START_TENSION: number = 0.5;
const END_TENSION: number = 1.0;
const P1: number = START_TENSION * INFLEXION;
const P2: number = 1.0 - END_TENSION * (1.0 - INFLEXION);
const DECELERATION_RATE: number = Math.log(0.78) / Math.log(0.9);
/** ViewConfiguration.getScrollFriction() */
const SCROLL_FRICTION: number = 0.015;

/** 样条位置：时间占比 alpha ∈ [0,1] → 已走距离占比（对应 SPLINE_POSITION 表的连续形式） */
export function splinePosition(alpha: number): number {
  if (alpha <= 0) {
    return 0;
  }
  if (alpha >= 1) {
    return 1;
  }
  let xMin = 0;
  let xMax = 1;
  let x = 0.5;
  let coef = 0;
  for (let i = 0; i < 64; i++) {
    x = xMin + (xMax - xMin) / 2;
    coef = 3 * x * (1 - x);
    const tx = coef * ((1 - x) * P1 + x * P2) + x * x * x;
    if (Math.abs(tx - alpha) < 1e-6) {
      break;
    }
    if (tx > alpha) {
      xMax = x;
    } else {
      xMin = x;
    }
  }
  return coef * ((1 - x) * START_TENSION + x * END_TENSION) + x * x * x;
}

export class FlingScroller {
  private readonly physicalCoeff: number;
  private start: number = 0;
  private total: number = 0;
  private durationMs: number = 0;
  private t0: number = 0;
  private min: number = 0;
  private max: number = 0;
  private running: boolean = false;
  private cur: number = 0;

  /** density：屏幕密度（px / dp），决定物理系数（与安卓 ppi = 160 × density 一致） */
  constructor(density: number) {
    this.physicalCoeff = 386.0878 * 160 * density * 0.84;
  }

  isRunning(): boolean {
    return this.running;
  }

  forceFinished(): void {
    this.running = false;
  }

  /** 以速度 velocity（px/s，带符号）从 start 起滑，范围 [min, max] */
  fling(start: number, velocity: number, min: number, max: number, nowMs: number): void {
    this.start = start;
    this.cur = start;
    this.min = min;
    this.max = max;
    this.t0 = nowMs;
    const v = Math.abs(velocity);
    if (v < 1e-3) {
      this.running = false;
      return;
    }
    const l = Math.log(INFLEXION * v / (SCROLL_FRICTION * this.physicalCoeff));
    const decel = DECELERATION_RATE - 1.0;
    this.durationMs = 1000 * Math.exp(l / decel);
    const dist = SCROLL_FRICTION * this.physicalCoeff * Math.exp(DECELERATION_RATE / decel * l);
    this.total = Math.round(dist) * (velocity < 0 ? -1 : 1);
    this.running = true;
    // 起点已在边界且朝外滑：直接结束
    if ((start >= max && velocity > 0) || (start <= min && velocity < 0)) {
      this.running = false;
    }
  }

  /** 算当前位置；返回 false 表示已结束（位置仍取 position()） */
  compute(nowMs: number): boolean {
    if (!this.running) {
      return false;
    }
    const elapsed = nowMs - this.t0;
    if (elapsed >= this.durationMs) {
      this.cur = this.start + this.total;
      this.running = false;
    } else {
      this.cur = this.start + Math.round(this.total * splinePosition(elapsed / this.durationMs));
    }
    if (this.cur <= this.min) {
      this.cur = this.min;
      this.running = false;
    } else if (this.cur >= this.max) {
      this.cur = this.max;
      this.running = false;
    }
    return true;
  }

  position(): number {
    return this.cur;
  }
}

/** 触摸速度（px/s）：取最近 100ms 内的采样做线性最小二乘（安卓 VelocityTracker 的 LSQ 取窗口同为 100ms） */
export class VelocityTracker1D {
  private ts: number[] = [];
  private xs: number[] = [];
  private static readonly HORIZON_MS: number = 100;

  clear(): void {
    this.ts = [];
    this.xs = [];
  }

  add(t: number, x: number): void {
    this.ts.push(t);
    this.xs.push(x);
    while (this.ts.length > 0 && t - this.ts[0] > VelocityTracker1D.HORIZON_MS) {
      this.ts.shift();
      this.xs.shift();
    }
  }

  /** px/s；采样不足 2 个为 0；按 maxVelocity 夹取 */
  velocity(maxVelocity: number): number {
    const n = this.ts.length;
    if (n < 2) {
      return 0;
    }
    const tb = this.ts[n - 1];
    let sumT = 0;
    let sumX = 0;
    for (let i = 0; i < n; i++) {
      sumT += this.ts[i] - tb;
      sumX += this.xs[i];
    }
    const meanT = sumT / n;
    const meanX = sumX / n;
    let num = 0;
    let den = 0;
    for (let i = 0; i < n; i++) {
      const dt = this.ts[i] - tb - meanT;
      num += dt * (this.xs[i] - meanX);
      den += dt * dt;
    }
    if (den <= 0) {
      return 0;
    }
    const v = num / den * 1000;
    return Math.max(-maxVelocity, Math.min(maxVelocity, v));
  }
}
