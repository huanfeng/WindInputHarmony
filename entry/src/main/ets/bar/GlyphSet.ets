// 面板图标集（UI 层，移植自安卓 keyboard/IconSet.kt 的平台部分）：
// 语义名 → SVG（rawfile/data/icons/<名>.svg，经 SvgIcon 解析）→ Canvas 的 Path2D。
// 查找与缓存逻辑在 keyboard/IconSet.ets 的 IconSetCore；这里只提供「读内置资源」与「建路径」。
import { util } from '@kit.ArkTS';
import { resourceManager } from '@kit.LocalizationKit';
import { IconDirEntry, IconOverlayFs, IconSetCore, LoadedIcon } from '../keyboard/IconSet';
import {
  SvgCircle, SvgEllipse, SvgIcon, SvgLine, SvgPathData, SvgPoly, SvgRect, SvgShape, SvgShapeKind,
} from '../keyboard/SvgIcon';
import { Glyph, glyphFilled, glyphIconName } from '../keyboard/PanelGlyph';
import { argbToCss } from './BarText';
import { parsePathData, PathCmd } from './SvgPathData';

/** 没有覆盖目录时的空文件系统（用户自定义图标目录由服务接线时换成真的，见 GlyphSet.init） */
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

const KAPPA: number = 0.5522847498;

/** 圆角矩形（rx / ry 可不同）：四角用贝塞尔近似椭圆弧；Path2D.roundRect 要 API 20，这里不依赖 */
function roundRectPath(p: Path2D, x: number, y: number, w: number, h: number, rxIn: number, ryIn: number): void {
  const rx = Math.min(rxIn, w / 2);
  const ry = Math.min(ryIn, h / 2);
  const kx = rx * KAPPA;
  const ky = ry * KAPPA;
  p.moveTo(x + rx, y);
  p.lineTo(x + w - rx, y);
  p.bezierCurveTo(x + w - rx + kx, y, x + w, y + ry - ky, x + w, y + ry);
  p.lineTo(x + w, y + h - ry);
  p.bezierCurveTo(x + w, y + h - ry + ky, x + w - rx + kx, y + h, x + w - rx, y + h);
  p.lineTo(x + rx, y + h);
  p.bezierCurveTo(x + rx - kx, y + h, x, y + h - ry + ky, x, y + h - ry);
  p.lineTo(x, y + ry);
  p.bezierCurveTo(x, y + ry - ky, x + rx - kx, y, x + rx, y);
  p.closePath();
}

function shapeToPath(shape: SvgShape): Path2D | null {
  switch (shape.kind) {
    case SvgShapeKind.PATH_DATA:
    {
      const p = new Path2D();
      for (const c of parsePathData((shape as SvgPathData).d)) {
        if (c.op === 'M') {
          p.moveTo(c.v[0], c.v[1]);
        } else if (c.op === 'L') {
          p.lineTo(c.v[0], c.v[1]);
        } else if (c.op === 'C') {
          p.bezierCurveTo(c.v[0], c.v[1], c.v[2], c.v[3], c.v[4], c.v[5]);
        } else {
          p.closePath();
        }
      }
      return p;
    }
    case SvgShapeKind.CIRCLE: {
      const c = shape as SvgCircle;
      const p = new Path2D();
      p.moveTo(c.cx + c.r, c.cy);
      p.arc(c.cx, c.cy, c.r, 0, Math.PI * 2);
      return p;
    }
    case SvgShapeKind.ELLIPSE: {
      const e = shape as SvgEllipse;
      const p = new Path2D();
      p.moveTo(e.cx + e.rx, e.cy);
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
      const poly = shape as SvgPoly;
      const p = new Path2D();
      p.moveTo(poly.points[0], poly.points[1]);
      for (let i = 2; i + 1 < poly.points.length; i += 2) {
        p.lineTo(poly.points[i], poly.points[i + 1]);
      }
      if (poly.closed) {
        p.closePath();
      }
      return p;
    }
    case SvgShapeKind.RECT: {
      const r = shape as SvgRect;
      const p = new Path2D();
      if (r.rx > 0 || r.ry > 0) {
        roundRectPath(p, r.x, r.y, r.w, r.h, r.rx, r.ry);
      } else {
        p.rect(r.x, r.y, r.w, r.h);
      }
      return p;
    }
    default:
      return null;
  }
}

function buildPaths(icon: SvgIcon): Path2D[] | null {
  const out: Path2D[] = [];
  for (const s of icon.shapes) {
    try {
      const p = shapeToPath(s);
      if (p !== null) {
        out.push(p);
      }
    } catch (e) {
      // 单个形状建不出就跳过，其余照画
    }
  }
  return out.length === 0 ? null : out;
}

export class GlyphSet {
  private static rm: resourceManager.ResourceManager | null = null;
  private static core: IconSetCore<Path2D[]> | null = null;

  /** 第一次有视图出现时登记资源管理器（读内置 rawfile 图标要用） */
  static attach(rm: resourceManager.ResourceManager): void {
    if (GlyphSet.rm === null) {
      GlyphSet.rm = rm;
    }
  }

  /**
   * 换覆盖目录 / 覆盖文件系统（用户自定义图标放 <用户根>/mobile/icons/）并清缓存；
   * 服务启动与换主题时调。不调则只用内置图标。
   */
  static init(overlayDirs: string[], fs: IconOverlayFs): void {
    GlyphSet.core = new IconSetCore<Path2D[]>(fs, buildPaths, GlyphSet.readBundled, overlayDirs);
  }

  private static readBundled(name: string): string | null {
    const rm = GlyphSet.rm;
    if (rm === null) {
      return null;
    }
    try {
      const bytes = rm.getRawFileContentSync(`data/icons/${name}.svg`);
      return util.TextDecoder.create('utf-8').decodeToString(bytes);
    } catch (e) {
      return null;
    }
  }

  private static ensure(): IconSetCore<Path2D[]> {
    if (GlyphSet.core === null) {
      GlyphSet.core = new IconSetCore<Path2D[]>(new NoOverlayFs(), buildPaths, GlyphSet.readBundled, []);
    }
    return GlyphSet.core;
  }

  static get(name: string): LoadedIcon<Path2D[]> | null {
    return GlyphSet.ensure().get(name);
  }

  /**
   * 以 (cx, cy) 为中心、边长 size（vp）画 glyph（安卓 GlyphPainter.draw）：线宽跟随 SVG 声明的
   * stroke-width，随整体等比缩放，所以任何一套图标换进来，线粗与外框的比例都保持图标集自己的设计。
   */
  static draw(ctx: CanvasRenderingContext2D, glyph: Glyph, cx: number, cy: number, size: number,
    tint: number, alpha: number = 1): boolean {
    const loaded = GlyphSet.get(glyphIconName(glyph));
    if (loaded === null) {
      return false;
    }
    const css = argbToCss(tint, alpha);
    const scale = size / loaded.icon.viewBox;
    ctx.save();
    ctx.translate(cx - size / 2, cy - size / 2);
    ctx.scale(scale, scale);
    ctx.lineWidth = loaded.icon.strokeWidth;
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';
    ctx.strokeStyle = css;
    ctx.fillStyle = css;
    if (glyphFilled(glyph)) {
      for (const p of loaded.built) {
        ctx.fill(p);
      }
    }
    for (const p of loaded.built) {
      ctx.stroke(p);
    }
    ctx.restore();
    return true;
  }
}
