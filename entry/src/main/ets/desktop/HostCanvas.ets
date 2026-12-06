// 电脑形态候选窗的宿主画布：DesktopCandidateRenderer（Rust，wind-scene）排版、绘制时回调这里量宽、画字。
// 与主题编辑器 wind-scene-wasm/js/text.js 同一语义，用 OffscreenCanvas（单位 px，与 Rust 的设备像素一致）。
//
// 注意：进程里还没有界面时 measureText 会挂住（见 bar/TextMeasurer.ets），只在候选窗面板建出来之后用。
import { LengthMetricsUnit } from '@kit.ArkUI';
import type { HostGlyphs } from 'libwind_harmony.so';

/** 画字位图单边上限（同 text.js） */
const MAX_SIDE = 16384;
/** 画布面积超过它，用完缩回 1×1 */
const KEEP_AREA = 1 << 22;

interface FontMetrics {
  m: TextMetrics;
  asc: number;
  desc: number;
}

/**
 * Rust 拼的 CSS 简写 `700 16px "字族", 兜底…` → ArkUI 画布认的 `normal 700 16px sans-serif`。
 * 字族一律用系统无衬线（鸿蒙黑体）：ArkUI 不认带引号的字族栈，电脑版默认的微软雅黑这里也没有。
 */
export function arkFont(css: string): string {
  const m = /^(\d+)\s+([\d.]+)px\b/.exec(css.trim());
  if (m === null) {
    return css;
  }
  return `normal ${m[1]} ${m[2]}px sans-serif`;
}

export class HostCanvas {
  private canvas: OffscreenCanvas | null = null;
  private ctx: OffscreenCanvasRenderingContext2D | null = null;

  private context(w: number, h: number): OffscreenCanvasRenderingContext2D {
    if (this.canvas === null || this.ctx === null) {
      this.canvas = new OffscreenCanvas(Math.max(1, w), Math.max(1, h), LengthMetricsUnit.PX);
      this.ctx = this.canvas.getContext('2d') as OffscreenCanvasRenderingContext2D;
    }
    const c = this.canvas;
    if (c.width < w || c.height < h) {
      c.width = Math.max(c.width, w);
      c.height = Math.max(c.height, h);
    }
    return this.ctx;
  }

  private metrics(text: string, font: string): FontMetrics {
    const g = this.context(1, 1);
    g.font = arkFont(font);
    const m = g.measureText(text);
    const asc = m.fontBoundingBoxAscent;
    const desc = m.fontBoundingBoxDescent;
    if (!Number.isFinite(m.width) || !Number.isFinite(asc) || !Number.isFinite(desc)) {
      throw new Error('measureText 缺 fontBoundingBox');
    }
    return { m: m, asc: asc, desc: desc };
  }

  /** [宽, 行高]；行高 = fontBoundingBoxAscent + fontBoundingBoxDescent */
  measure(text: string, font: string): number[] {
    const r = this.metrics(text, font);
    return [r.m.width, r.asc + r.desc];
  }

  /** 用不透明灰度 ink 画一行文字，只栅格化文字盒局部横坐标 [x0, x1) 那段 */
  draw(text: string, font: string, x0: number, x1: number, ink: number): HostGlyphs {
    const r = this.metrics(text, font);
    const m = r.m;
    const lineH = r.asc + r.desc;
    const left = Math.ceil(Math.max(0, m.actualBoundingBoxLeft || 0)) + 1;
    const right = Math.ceil(Math.max(m.width, m.actualBoundingBoxRight || 0)) + 1;
    const top = Math.ceil(Math.max(0, (m.actualBoundingBoxAscent || 0) - r.asc)) + 1;
    const bottom = Math.ceil(Math.max(lineH, r.asc + (m.actualBoundingBoxDescent || 0))) + 1;
    const a = Math.max(x0, -left);
    const b = Math.min(x1, right);
    const w = Math.ceil(b - a);
    const h = top + bottom;
    if (!Number.isFinite(w) || !Number.isFinite(h) || w > MAX_SIDE || h > MAX_SIDE) {
      throw new Error(`画字尺寸越界：${w}×${h}`);
    }
    if (w <= 0) {
      return { x: 0, y: 0, w: 0, h: 0, pixels: new Uint8ClampedArray(0) };
    }
    const c = this.context(w, h);
    c.clearRect(0, 0, w, h);
    c.font = arkFont(font);
    c.textBaseline = 'alphabetic';
    c.fillStyle = `rgb(${ink}, ${ink}, ${ink})`;
    c.fillText(text, -a, top + r.asc);
    const pixels = c.getImageData(0, 0, w, h).data;
    const cv = this.canvas as OffscreenCanvas;
    if (cv.width * cv.height > KEEP_AREA) {
      this.canvas = null;
      this.ctx = null;
    }
    return { x: a, y: -top, w: w, h: h, pixels: pixels };
  }
}
