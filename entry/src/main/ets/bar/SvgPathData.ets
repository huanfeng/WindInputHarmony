// SVG 路径数据（path 的 d 属性）展开成 M / L / C / Z 四种绝对命令（纯逻辑）。
//
// 为什么自己展开而不用 ArkUI 的 new Path2D(d)：实测它对 d 的坐标单位处理与 ctx.scale 不一致，
// 图标会缩成一小点；展开成 moveTo / lineTo / bezierCurveTo 后与圆、矩形走同一套坐标，缩放才一致。
// 相对命令、H/V、S/T、二次曲线、椭圆弧（A，转成三次贝塞尔）都支持。
export class PathCmd {
  /** 'M' | 'L' | 'C' | 'Z' */
  readonly op: string;
  readonly v: number[];

  constructor(op: string, v: number[]) {
    this.op = op;
    this.v = v;
  }
}

const NUM_RE_SRC: string = '[-+]?(?:\\d+\\.?\\d*|\\.\\d+)(?:[eE][-+]?\\d+)?';

class Reader {
  private readonly s: string;
  private i: number = 0;

  constructor(s: string) {
    this.s = s;
  }

  private skip(): void {
    while (this.i < this.s.length && (this.s[this.i] === ' ' || this.s[this.i] === ',' || this.s[this.i] === '\n' ||
      this.s[this.i] === '\t' || this.s[this.i] === '\r')) {
      this.i++;
    }
  }

  /** 下一个字符是不是命令字母（不前进） */
  peekCommand(): string | null {
    this.skip();
    if (this.i >= this.s.length) {
      return null;
    }
    const c = this.s[this.i];
    return /[A-Za-z]/.test(c) ? c : null;
  }

  takeCommand(): string {
    const c = this.s[this.i];
    this.i++;
    return c;
  }

  atEnd(): boolean {
    this.skip();
    return this.i >= this.s.length;
  }

  hasNumber(): boolean {
    this.skip();
    if (this.i >= this.s.length) {
      return false;
    }
    const re = new RegExp(NUM_RE_SRC, 'y');
    re.lastIndex = this.i;
    return re.test(this.s);
  }

  number(): number {
    this.skip();
    const re = new RegExp(NUM_RE_SRC, 'y');
    re.lastIndex = this.i;
    const m = re.exec(this.s);
    if (m === null) {
      throw new Error('bad path data');
    }
    this.i += m[0].length;
    return Number(m[0]);
  }

  /** 弧的标志位：单个 0/1，可以紧贴着后面的数字 */
  flag(): number {
    this.skip();
    const c = this.s[this.i];
    if (c !== '0' && c !== '1') {
      throw new Error('bad arc flag');
    }
    this.i++;
    return c === '1' ? 1 : 0;
  }
}

/** 椭圆弧 → 三次贝塞尔（端点参数化转中心参数化，按 ≤90° 分段） */
function arcToCubics(x1: number, y1: number, rxIn: number, ryIn: number, phiDeg: number, fa: number, fs: number,
  x2: number, y2: number, out: PathCmd[]): void {
  let rx = Math.abs(rxIn);
  let ry = Math.abs(ryIn);
  if (rx === 0 || ry === 0 || (x1 === x2 && y1 === y2)) {
    out.push(new PathCmd('L', [x2, y2]));
    return;
  }
  const phi = phiDeg * Math.PI / 180;
  const cosP = Math.cos(phi);
  const sinP = Math.sin(phi);
  const dx = (x1 - x2) / 2;
  const dy = (y1 - y2) / 2;
  const x1p = cosP * dx + sinP * dy;
  const y1p = -sinP * dx + cosP * dy;
  const lam = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry);
  if (lam > 1) {
    const sq = Math.sqrt(lam);
    rx *= sq;
    ry *= sq;
  }
  const num = rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p;
  const den = rx * rx * y1p * y1p + ry * ry * x1p * x1p;
  let coef = Math.sqrt(Math.max(0, num / den));
  if (fa === fs) {
    coef = -coef;
  }
  const cxp = coef * (rx * y1p / ry);
  const cyp = coef * -(ry * x1p / rx);
  const cx = cosP * cxp - sinP * cyp + (x1 + x2) / 2;
  const cy = sinP * cxp + cosP * cyp + (y1 + y2) / 2;
  const ang = (ux: number, uy: number, vx: number, vy: number): number => {
    const a = Math.atan2(ux * vy - uy * vx, ux * vx + uy * vy);
    return a;
  };
  const th1 = ang(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry);
  let dth = ang((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry);
  if (fs === 0 && dth > 0) {
    dth -= 2 * Math.PI;
  } else if (fs === 1 && dth < 0) {
    dth += 2 * Math.PI;
  }
  const segs = Math.max(1, Math.ceil(Math.abs(dth) / (Math.PI / 2) - 1e-9));
  const delta = dth / segs;
  const t = 4 / 3 * Math.tan(delta / 4);
  let a = th1;
  for (let k = 0; k < segs; k++) {
    const cosA = Math.cos(a);
    const sinA = Math.sin(a);
    const cosB = Math.cos(a + delta);
    const sinB = Math.sin(a + delta);
    // 单位圆上的控制点，再按 rx/ry 缩放、旋转 phi、平移到圆心
    const p = (ux: number, uy: number): number[] => {
      const ex = rx * ux;
      const ey = ry * uy;
      return [cosP * ex - sinP * ey + cx, sinP * ex + cosP * ey + cy];
    };
    const c1 = p(cosA - t * sinA, sinA + t * cosA);
    const c2 = p(cosB + t * sinB, sinB - t * cosB);
    const e = k === segs - 1 ? [x2, y2] : p(cosB, sinB);
    out.push(new PathCmd('C', [c1[0], c1[1], c2[0], c2[1], e[0], e[1]]));
    a += delta;
  }
}

/** 解析失败（语法错）抛错；调用方（图标建路径）会跳过这个形状 */
export function parsePathData(d: string): PathCmd[] {
  const r = new Reader(d);
  const out: PathCmd[] = [];
  let cx = 0;
  let cy = 0;
  let sx = 0;
  let sy = 0;
  // 上一条曲线的第二控制点（S / T 的反射用）与上一条命令类型
  let lcx = 0;
  let lcy = 0;
  let last = '';
  let cmd = '';
  while (!r.atEnd()) {
    const c = r.peekCommand();
    if (c !== null) {
      cmd = r.takeCommand();
    } else if (cmd === '') {
      throw new Error('path must start with a command');
    } else if (!r.hasNumber()) {
      throw new Error('bad path data');
    } else if (cmd === 'M') {
      cmd = 'L'; // 隐式重复的 M 是 L
    } else if (cmd === 'm') {
      cmd = 'l';
    }
    const rel = cmd >= 'a' && cmd <= 'z';
    const up = cmd.toUpperCase();
    const ox = rel ? cx : 0;
    const oy = rel ? cy : 0;
    if (up === 'Z') {
      out.push(new PathCmd('Z', []));
      cx = sx;
      cy = sy;
      last = 'Z';
      continue;
    }
    if (up === 'M') {
      cx = r.number() + ox;
      cy = r.number() + oy;
      sx = cx;
      sy = cy;
      out.push(new PathCmd('M', [cx, cy]));
    } else if (up === 'L') {
      cx = r.number() + ox;
      cy = r.number() + oy;
      out.push(new PathCmd('L', [cx, cy]));
    } else if (up === 'H') {
      cx = r.number() + ox;
      out.push(new PathCmd('L', [cx, cy]));
    } else if (up === 'V') {
      cy = r.number() + oy;
      out.push(new PathCmd('L', [cx, cy]));
    } else if (up === 'C' || up === 'S') {
      let x1 = cx;
      let y1 = cy;
      if (up === 'C') {
        x1 = r.number() + ox;
        y1 = r.number() + oy;
      } else if (last === 'C' || last === 'S') {
        x1 = 2 * cx - lcx;
        y1 = 2 * cy - lcy;
      }
      const x2 = r.number() + ox;
      const y2 = r.number() + oy;
      const x = r.number() + ox;
      const y = r.number() + oy;
      out.push(new PathCmd('C', [x1, y1, x2, y2, x, y]));
      lcx = x2;
      lcy = y2;
      cx = x;
      cy = y;
    } else if (up === 'Q' || up === 'T') {
      let qx = cx;
      let qy = cy;
      if (up === 'Q') {
        qx = r.number() + ox;
        qy = r.number() + oy;
      } else if (last === 'Q' || last === 'T') {
        qx = 2 * cx - lcx;
        qy = 2 * cy - lcy;
      }
      const x = r.number() + ox;
      const y = r.number() + oy;
      out.push(new PathCmd('C', [cx + 2 / 3 * (qx - cx), cy + 2 / 3 * (qy - cy),
        x + 2 / 3 * (qx - x), y + 2 / 3 * (qy - y), x, y]));
      lcx = qx;
      lcy = qy;
      cx = x;
      cy = y;
    } else if (up === 'A') {
      const rx = r.number();
      const ry = r.number();
      const rot = r.number();
      const fa = r.flag();
      const fs = r.flag();
      const x = r.number() + ox;
      const y = r.number() + oy;
      arcToCubics(cx, cy, rx, ry, rot, fa, fs, x, y, out);
      cx = x;
      cy = y;
    } else {
      throw new Error(`unknown path command ${cmd}`);
    }
    last = up;
  }
  return out;
}
