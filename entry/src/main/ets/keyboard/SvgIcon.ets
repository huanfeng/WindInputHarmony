// 线性图标的 SVG 子集模型与解析（移植自安卓 keyboard/SvgIcon.kt，纯逻辑）。
//
// 只认图标集（Lucide 一类）实际用到的写法：根元素的 viewBox / stroke-width，子元素
// path / circle / ellipse / line / polyline / polygon / rect（含 rx/ry 圆角）。
// 颜色、填充一律不读——图标色由键盘主题给。解析不了的元素直接跳过，坏文件不会让键盘崩。
// 把形状变成可画的路径（安卓 IconSet.toPath）属绘制，留给 UI 层。
import { f32 } from '../skin/KotlinFloat';

export enum SvgShapeKind {
  PATH_DATA = 0,
  CIRCLE = 1,
  ELLIPSE = 2,
  LINE = 3,
  POLY = 4,
  RECT = 5,
}

export abstract class SvgShape {
  readonly kind: SvgShapeKind;

  constructor(kind: SvgShapeKind) {
    this.kind = kind;
  }
}

export class SvgPathData extends SvgShape {
  readonly d: string;

  constructor(d: string) {
    super(SvgShapeKind.PATH_DATA);
    this.d = d;
  }
}

export class SvgCircle extends SvgShape {
  readonly cx: number;
  readonly cy: number;
  readonly r: number;

  constructor(cx: number, cy: number, r: number) {
    super(SvgShapeKind.CIRCLE);
    this.cx = cx;
    this.cy = cy;
    this.r = r;
  }
}

export class SvgEllipse extends SvgShape {
  readonly cx: number;
  readonly cy: number;
  readonly rx: number;
  readonly ry: number;

  constructor(cx: number, cy: number, rx: number, ry: number) {
    super(SvgShapeKind.ELLIPSE);
    this.cx = cx;
    this.cy = cy;
    this.rx = rx;
    this.ry = ry;
  }
}

export class SvgLine extends SvgShape {
  readonly x1: number;
  readonly y1: number;
  readonly x2: number;
  readonly y2: number;

  constructor(x1: number, y1: number, x2: number, y2: number) {
    super(SvgShapeKind.LINE);
    this.x1 = x1;
    this.y1 = y1;
    this.x2 = x2;
    this.y2 = y2;
  }
}

export class SvgPoly extends SvgShape {
  readonly points: number[];
  readonly closed: boolean;

  constructor(points: number[], closed: boolean) {
    super(SvgShapeKind.POLY);
    this.points = points;
    this.closed = closed;
  }
}

export class SvgRect extends SvgShape {
  readonly x: number;
  readonly y: number;
  readonly w: number;
  readonly h: number;
  readonly rx: number;
  readonly ry: number;

  constructor(x: number, y: number, w: number, h: number, rx: number, ry: number) {
    super(SvgShapeKind.RECT);
    this.x = x;
    this.y = y;
    this.w = w;
    this.h = h;
    this.rx = rx;
    this.ry = ry;
  }
}

export class SvgIcon {
  /** viewBox 边长（图标集都是正方形；取宽高较大者） */
  readonly viewBox: number;
  /** 根元素声明的线宽（viewBox 单位） */
  readonly strokeWidth: number;
  readonly shapes: SvgShape[];

  constructor(viewBox: number, strokeWidth: number, shapes: SvgShape[]) {
    this.viewBox = viewBox;
    this.strokeWidth = strokeWidth;
    this.shapes = shapes;
  }
}

// 与安卓同一份正则（Kotlin 的 Regex 对应 JS 的全局正则；每次使用前新建，避免 lastIndex 状态串扰）
const ATTR_SRC: string = '([A-Za-z_:][\\w:.-]*)\\s*=\\s*"([^"]*)"';
const TAG_SRC: string = '<\\s*([A-Za-z]+)\\b([^>]*?)/?>';
const NUM_SRC: string = '-?\\d*\\.?\\d+(?:[eE][-+]?\\d+)?';

/** 同 Kotlin String.toFloatOrNull()：十进制 / 科学计数法，可带 f/d 后缀；收窄成 Float */
function toFloatOrNull(s: string | undefined): number | null {
  if (s === undefined) {
    return null;
  }
  const t = s.trim();
  if (!/^[-+]?(\d+\.?\d*|\.\d+)([eE][-+]?\d+)?[fFdD]?$/.test(t)) {
    return null;
  }
  const n = Number(t.replace(/[fFdD]$/, ''));
  return Number.isNaN(n) ? null : f32(n);
}

function numbersIn(s: string): number[] {
  const out: number[] = [];
  const re = new RegExp(NUM_SRC, 'g');
  let m = re.exec(s);
  while (m !== null) {
    const n = toFloatOrNull(m[0]);
    if (n !== null) {
      out.push(n);
    }
    m = re.exec(s);
  }
  return out;
}

/** 解析失败（没有 <svg> 根、没有任何可画元素）返回 null */
export function parseSvgIcon(text: string): SvgIcon | null {
  let viewBox = 24;
  let strokeWidth = 2;
  let sawRoot = false;
  const shapes: SvgShape[] = [];
  const tagRe = new RegExp(TAG_SRC, 'g');
  let m = tagRe.exec(text);
  while (m !== null) {
    const attrs = new Map<string, string>();
    const attrRe = new RegExp(ATTR_SRC, 'g');
    let am = attrRe.exec(m[2]);
    while (am !== null) {
      attrs.set(am[1], am[2]);
      am = attrRe.exec(m[2]);
    }
    const f = (key: string, def: number = 0): number => {
      const v = toFloatOrNull(attrs.get(key));
      return v !== null ? v : def;
    };
    const tag = m[1].toLowerCase();
    if (tag === 'svg') {
      sawRoot = true;
      const vb = attrs.get('viewBox');
      if (vb !== undefined) {
        const n = numbersIn(vb);
        if (n.length === 4 && n[2] > 0 && n[3] > 0) {
          viewBox = Math.max(n[2], n[3]);
        }
      }
      strokeWidth = f('stroke-width', 2);
    } else if (tag === 'path') {
      const d = attrs.get('d');
      if (d !== undefined && d.trim().length > 0) {
        shapes.push(new SvgPathData(d));
      }
    } else if (tag === 'circle') {
      if (f('r') > 0) {
        shapes.push(new SvgCircle(f('cx'), f('cy'), f('r')));
      }
    } else if (tag === 'ellipse') {
      if (f('rx') > 0 && f('ry') > 0) {
        shapes.push(new SvgEllipse(f('cx'), f('cy'), f('rx'), f('ry')));
      }
    } else if (tag === 'line') {
      shapes.push(new SvgLine(f('x1'), f('y1'), f('x2'), f('y2')));
    } else if (tag === 'polyline' || tag === 'polygon') {
      const p = attrs.get('points');
      const pts = p !== undefined ? numbersIn(p) : null;
      if (pts !== null && pts.length >= 4) {
        shapes.push(new SvgPoly(pts, tag === 'polygon'));
      }
    } else if (tag === 'rect') {
      if (f('width') > 0 && f('height') > 0) {
        // SVG 规则：只写了 rx 或 ry 之一时，另一个取同值
        const rxA = toFloatOrNull(attrs.get('rx'));
        const ryA = toFloatOrNull(attrs.get('ry'));
        shapes.push(new SvgRect(
          f('x'), f('y'), f('width'), f('height'),
          rxA !== null ? rxA : (ryA !== null ? ryA : 0),
          ryA !== null ? ryA : (rxA !== null ? rxA : 0)));
      }
    }
    m = tagRe.exec(text);
  }
  if (!sawRoot || shapes.length === 0) {
    return null;
  }
  return new SvgIcon(viewBox, strokeWidth, shapes);
}
