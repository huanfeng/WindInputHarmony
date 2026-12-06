// SVG 图标形状 → 路径数据串（安卓 keyboard/IconSet.kt 的 toPath 在鸿蒙的对应物，纯逻辑）。
//
// 安卓用 PathParser / addCircle 等把每个形状建成 android.graphics.Path；ArkUI 的 Path2D 能直接吃
// SVG 路径数据串（new Path2D(d)），所以这里把圆、椭圆、线、折线、矩形（含圆角）统一翻成 d 串，
// 每个形状一条，绘制时逐条 stroke（与安卓逐 Path 绘制一致）。
import { SvgCircle, SvgEllipse, SvgIcon, SvgLine, SvgPathData, SvgPoly, SvgRect, SvgShape, SvgShapeKind }
  from '../keyboard/SvgIcon';

/** 数字转串：去掉多余的小数尾巴，保持 d 串紧凑可读 */
function n(v: number): string {
  return String(Math.round(v * 10000) / 10000);
}

function ellipsePath(cx: number, cy: number, rx: number, ry: number): string {
  // 两段半椭圆弧合成整圈
  return `M${n(cx - rx)} ${n(cy)}A${n(rx)} ${n(ry)} 0 1 0 ${n(cx + rx)} ${n(cy)}` +
    `A${n(rx)} ${n(ry)} 0 1 0 ${n(cx - rx)} ${n(cy)}Z`;
}

function rectPath(s: SvgRect): string {
  const rx = Math.min(s.rx, s.w / 2);
  const ry = Math.min(s.ry, s.h / 2);
  if (rx <= 0 || ry <= 0) {
    return `M${n(s.x)} ${n(s.y)}H${n(s.x + s.w)}V${n(s.y + s.h)}H${n(s.x)}Z`;
  }
  const r = s.x + s.w;
  const b = s.y + s.h;
  return `M${n(s.x + rx)} ${n(s.y)}H${n(r - rx)}A${n(rx)} ${n(ry)} 0 0 1 ${n(r)} ${n(s.y + ry)}` +
    `V${n(b - ry)}A${n(rx)} ${n(ry)} 0 0 1 ${n(r - rx)} ${n(b)}` +
    `H${n(s.x + rx)}A${n(rx)} ${n(ry)} 0 0 1 ${n(s.x)} ${n(b - ry)}` +
    `V${n(s.y + ry)}A${n(rx)} ${n(ry)} 0 0 1 ${n(s.x + rx)} ${n(s.y)}Z`;
}

function polyPath(s: SvgPoly): string {
  let d = '';
  for (let i = 0; i + 1 < s.points.length; i += 2) {
    d += `${i === 0 ? 'M' : 'L'}${n(s.points[i])} ${n(s.points[i + 1])}`;
  }
  return s.closed ? d + 'Z' : d;
}

/** 一个形状的路径数据串 */
export function shapePathData(shape: SvgShape): string {
  switch (shape.kind) {
    case SvgShapeKind.PATH_DATA:
      return (shape as SvgPathData).d;
    case SvgShapeKind.CIRCLE: {
      const c = shape as SvgCircle;
      return ellipsePath(c.cx, c.cy, c.r, c.r);
    }
    case SvgShapeKind.ELLIPSE: {
      const e = shape as SvgEllipse;
      return ellipsePath(e.cx, e.cy, e.rx, e.ry);
    }
    case SvgShapeKind.LINE: {
      const l = shape as SvgLine;
      return `M${n(l.x1)} ${n(l.y1)}L${n(l.x2)} ${n(l.y2)}`;
    }
    case SvgShapeKind.POLY:
      return polyPath(shape as SvgPoly);
    default:
      return rectPath(shape as SvgRect);
  }
}

/** 图标的全部路径数据串（顺序同 shapes） */
export function iconPathData(icon: SvgIcon): string[] {
  return icon.shapes.map((s: SvgShape): string => shapePathData(s));
}

/** 圆角矩形的路径数据串（气泡 / 药丸底这类自己画的圆角框用；圆角钳到半边） */
export function roundedRectPathData(x: number, y: number, w: number, h: number, r: number): string {
  const c = Math.min(r, w / 2, h / 2);
  return rectPath(new SvgRect(x, y, w, h, c, c));
}
