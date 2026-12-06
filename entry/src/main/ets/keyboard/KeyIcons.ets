// 功能键图标（矢量，移植自安卓 keyboard/KeyIcons.kt）与面板图标的画法（安卓 PanelIcon.kt 的 GlyphPainter）。
//
// 不用字体里的 ⇧ / ⌫：笔画细、各家字体字形不一，和字母键面放一起很突兀（真机反馈）。
// 图标以 (cx, cy) 为中心、ICON_VP 为基准尺寸画；坐标单位 vp（Canvas 缺省单位）。
//
// 平台差异：安卓用 CornerPathEffect(2dp) 把折线拐角磨圆，ArkUI Canvas 没有对应的路径效果，
// 用 lineJoin = 'round' 近似（拐角圆而不削角，视觉上差别在 1px 以内）。
import { resourceManager } from '@kit.LocalizationKit';
import util from '@ohos.util';
import { IconOverlayFs, IconSetCore, IconDirEntry, LoadedIcon } from './IconSet';
import {
  SvgCircle, SvgEllipse, SvgIcon, SvgLine, SvgPathData, SvgPoly, SvgRect, SvgShape, SvgShapeKind,
} from './SvgIcon';
import { Glyph, glyphFilled, glyphIconName } from './PanelGlyph';

export const ICON_VP = 20;

/** 0xAARRGGBB → Canvas 颜色串 */
export function cssColor(argb: number): string {
  const a = ((argb >>> 24) & 0xff) / 255;
  const r = (argb >>> 16) & 0xff;
  const g = (argb >>> 8) & 0xff;
  const b = argb & 0xff;
  return `rgba(${r},${g},${b},${a.toFixed(3)})`;
}

/** 图标笔：线宽 1.8vp、圆头圆角（安卓 KeyIcons.strokePaint） */
function stroke(ctx: CanvasRenderingContext2D, color: number): void {
  ctx.strokeStyle = cssColor(color);
  ctx.fillStyle = cssColor(color);
  ctx.lineWidth = 1.8;
  ctx.lineJoin = 'round';
  ctx.lineCap = 'round';
}

function line(ctx: CanvasRenderingContext2D, x1: number, y1: number, x2: number, y2: number): void {
  ctx.beginPath();
  ctx.moveTo(x1, y1);
  ctx.lineTo(x2, y2);
  ctx.stroke();
}

/** 上档键：小写态描边箭头；单次大写实心；大写锁定实心 + 底下一横（三家通行的三态画法） */
export function drawShift(ctx: CanvasRenderingContext2D, cx: number, centerY: number, scale: number,
  filled: boolean, locked: boolean, color: number): void {
  const s = ICON_VP * scale;
  // 锁定态多一横，整体上移一点保持视觉居中
  const cy = centerY - (locked ? 2.5 * scale : 0);
  const x = (u: number): number => cx + u * s;
  const y = (v: number): number => cy + v * s;
  stroke(ctx, color);
  ctx.beginPath();
  ctx.moveTo(x(0), y(-0.48));
  ctx.lineTo(x(0.48), y(0.04));
  ctx.lineTo(x(0.2), y(0.04));
  ctx.lineTo(x(0.2), y(0.42));
  ctx.lineTo(x(-0.2), y(0.42));
  ctx.lineTo(x(-0.2), y(0.04));
  ctx.lineTo(x(-0.48), y(0.04));
  ctx.closePath();
  if (filled || locked) {
    ctx.fill();
  }
  ctx.stroke();
  if (locked) {
    line(ctx, x(-0.2), y(0.62), x(0.2), y(0.62));
  }
}

/** 退格标签形外框（左尖） */
function backspaceOutline(ctx: CanvasRenderingContext2D, x: (u: number) => number, y: (v: number) => number): void {
  ctx.beginPath();
  ctx.moveTo(x(-0.62), y(0));
  ctx.lineTo(x(-0.3), y(-0.36));
  ctx.lineTo(x(0.58), y(-0.36));
  ctx.lineTo(x(0.58), y(0.36));
  ctx.lineTo(x(-0.3), y(0.36));
  ctx.closePath();
  ctx.stroke();
}

/** 退格键：左尖的标签形外框，里面一个 × */
export function drawBackspace(ctx: CanvasRenderingContext2D, cx: number, cy: number, scale: number,
  color: number): void {
  const s = ICON_VP * scale;
  const x = (u: number): number => cx + u * s;
  const y = (v: number): number => cy + v * s;
  stroke(ctx, color);
  backspaceOutline(ctx, x, y);
  const d = 0.13;
  line(ctx, x(0.14 - d), y(-d), x(0.14 + d), y(d));
  line(ctx, x(0.14 - d), y(d), x(0.14 + d), y(-d));
}

/** 删光标前全部：退格标签外框，里面「|←」（箭头撞向一竖，意为一路删到开头） */
export function drawDeleteBefore(ctx: CanvasRenderingContext2D, cx: number, cy: number, scale: number,
  color: number): void {
  const s = ICON_VP * scale;
  const x = (u: number): number => cx + u * s;
  const y = (v: number): number => cy + v * s;
  stroke(ctx, color);
  backspaceOutline(ctx, x, y);
  line(ctx, x(-0.14), y(-0.15), x(-0.14), y(0.15));
  line(ctx, x(-0.04), y(0), x(0.4), y(0));
  line(ctx, x(-0.04), y(0), x(0.08), y(-0.11));
  line(ctx, x(-0.04), y(0), x(0.08), y(0.11));
}

/** 清空整个输入框：垃圾桶（盖 + 提手 + 桶身两道竖纹） */
export function drawTrash(ctx: CanvasRenderingContext2D, cx: number, cy: number, scale: number, color: number): void {
  const s = ICON_VP * scale;
  const x = (u: number): number => cx + u * s;
  const y = (v: number): number => cy + v * s;
  stroke(ctx, color);
  line(ctx, x(-0.4), y(-0.28), x(0.4), y(-0.28));
  ctx.beginPath();
  ctx.moveTo(x(-0.12), y(-0.28));
  ctx.lineTo(x(-0.12), y(-0.42));
  ctx.lineTo(x(0.12), y(-0.42));
  ctx.lineTo(x(0.12), y(-0.28));
  ctx.stroke();
  ctx.beginPath();
  ctx.moveTo(x(-0.3), y(-0.28));
  ctx.lineTo(x(-0.24), y(0.44));
  ctx.lineTo(x(0.24), y(0.44));
  ctx.lineTo(x(0.3), y(-0.28));
  ctx.stroke();
  line(ctx, x(-0.09), y(-0.12), x(-0.09), y(0.28));
  line(ctx, x(0.09), y(-0.12), x(0.09), y(0.28));
}

// ── 面板图标（SVG 图标集，安卓 GlyphPainter） ─────────────────────────

/** SVG 形状 → Path2D（viewBox 单位；绘制时整体缩放） */
function buildPaths(icon: SvgIcon): Path2D[] | null {
  const out: Path2D[] = [];
  for (const shape of icon.shapes) {
    const p = shapePath(shape);
    if (p !== null) {
      out.push(p);
    }
  }
  return out.length > 0 ? out : null;
}

function shapePath(shape: SvgShape): Path2D | null {
  try {
    switch (shape.kind) {
      case SvgShapeKind.PATH_DATA:
        return new Path2D((shape as SvgPathData).d);
      case SvgShapeKind.CIRCLE: {
        const c = shape as SvgCircle;
        const p = new Path2D();
        p.arc(c.cx, c.cy, c.r, 0, Math.PI * 2);
        return p;
      }
      case SvgShapeKind.ELLIPSE: {
        const e = shape as SvgEllipse;
        const p = new Path2D();
        p.ellipse(e.cx, e.cy, e.rx, e.ry, 0, 0, Math.PI * 2);
        return p;
      }
      case SvgShapeKind.LINE: {
        const l = shape as SvgLine;
        const p = new Path2D();
        p.moveTo(l.x1, l.y1);
        p.lineTo(l.x2, l.y2);
        return p;
      }
      case SvgShapeKind.POLY: {
        const pl = shape as SvgPoly;
        const p = new Path2D();
        p.moveTo(pl.points[0], pl.points[1]);
        for (let i = 2; i + 1 < pl.points.length; i += 2) {
          p.lineTo(pl.points[i], pl.points[i + 1]);
        }
        if (pl.closed) {
          p.closePath();
        }
        return p;
      }
      default: {
        const r = shape as SvgRect;
        const p = new Path2D();
        if (r.rx > 0 || r.ry > 0) {
          const rr = Math.min(r.rx > 0 ? r.rx : r.ry, r.w / 2, r.h / 2);
          p.moveTo(r.x + rr, r.y);
          p.lineTo(r.x + r.w - rr, r.y);
          p.arcTo(r.x + r.w, r.y, r.x + r.w, r.y + rr, rr);
          p.lineTo(r.x + r.w, r.y + r.h - rr);
          p.arcTo(r.x + r.w, r.y + r.h, r.x + r.w - rr, r.y + r.h, rr);
          p.lineTo(r.x + rr, r.y + r.h);
          p.arcTo(r.x, r.y + r.h, r.x, r.y + r.h - rr, rr);
          p.lineTo(r.x, r.y + rr);
          p.arcTo(r.x, r.y, r.x + rr, r.y, rr);
          p.closePath();
        } else {
          p.rect(r.x, r.y, r.w, r.h);
        }
        return p;
      }
    }
  } catch (e) {
    return null;
  }
}

/** 覆盖目录访问：键盘里暂只用内置图标（用户覆盖目录由服务接线时补） */
class NoOverlayFs implements IconOverlayFs {
  listEntries(dir: string): IconDirEntry[] | null {
    return null;
  }

  isFile(path: string): boolean {
    return false;
  }

  readText(path: string): string {
    return '';
  }
}

let iconSet: IconSetCore<Path2D[]> | null = null;

/** 键盘用的图标集：内置 rawfile data/icons/<名>.svg */
export function keyboardIconSet(rm: resourceManager.ResourceManager): IconSetCore<Path2D[]> {
  if (iconSet === null) {
    iconSet = new IconSetCore<Path2D[]>(new NoOverlayFs(), buildPaths, (name: string): string | null => {
      try {
        const bytes = rm.getRawFileContentSync(`data/icons/${name}.svg`);
        return new util.TextDecoder('utf-8').decodeToString(bytes);
      } catch (e) {
        return null;
      }
    });
  }
  return iconSet;
}

/**
 * 以 (cx, cy) 为中心、边长 size 画 glyph。线宽跟随 SVG 声明的 stroke-width，随整体等比缩放，
 * 所以任何一套图标换进来，线粗与外框的比例都保持图标集自己的设计。
 */
export function drawGlyph(ctx: CanvasRenderingContext2D, set: IconSetCore<Path2D[]>, glyph: Glyph,
  cx: number, cy: number, size: number, tint: number): void {
  const loaded: LoadedIcon<Path2D[]> | null = set.get(glyphIconName(glyph));
  if (loaded === null) {
    return;
  }
  const scale = size / loaded.icon.viewBox;
  ctx.save();
  ctx.translate(cx - size / 2, cy - size / 2);
  ctx.scale(scale, scale);
  ctx.strokeStyle = cssColor(tint);
  ctx.fillStyle = cssColor(tint);
  ctx.lineWidth = loaded.icon.strokeWidth;
  ctx.lineCap = 'round';
  ctx.lineJoin = 'round';
  if (glyphFilled(glyph)) {
    for (const p of loaded.built) {
      ctx.fill(p);
    }
  }
  for (const p of loaded.built) {
    ctx.stroke(p);
  }
  ctx.restore();
}
