// 文字量宽 / 字体度量（UI 层）：用离屏 Canvas 的 measureText，与候选条 Canvas 里 fillText 同一套排版，
// 量出的宽度才与画出来的字对得上（候选注释紧跟在字后，靠的就是这个）。
//
// 单位 vp。字号按 vp 传入（fp 字号由调用方乘 fontScale）；字体用系统默认无衬线。
//
// 进程里还没有界面时（面板没建出来，例如鸿蒙电脑的输入法「基础模式」）离屏画布的 measureText 会一直挂住、
// 卡死主线程：界面页加载后由它调 uiReady() 放行，之前一律粗估且不进缓存。

const FONT_FAMILY: string = 'sans-serif';

export class FontLine {
  /** 基线以上（正） */
  readonly ascent: number;
  /** 基线以下（正） */
  readonly descent: number;

  constructor(ascent: number, descent: number) {
    this.ascent = ascent;
    this.descent = descent;
  }
}

export class TextMeasurer {
  private static ctx: OffscreenCanvasRenderingContext2D | null = null;
  private static failed: boolean = false;
  private static lastFont: string = '';
  private static cache: Map<string, number> = new Map<string, number>();
  private static ready: boolean = false;

  /** 界面页（软键盘面板）已加载：之后才能用离屏画布量宽 */
  static uiReady(): void {
    TextMeasurer.ready = true;
  }

  static fontOf(sizeVp: number, bold: boolean = false): string {
    return `${bold ? 'bold ' : ''}${sizeVp}vp ${FONT_FAMILY}`;
  }

  private static context(): OffscreenCanvasRenderingContext2D | null {
    if (!TextMeasurer.ready) {
      return null;
    }
    if (TextMeasurer.ctx === null && !TextMeasurer.failed) {
      try {
        const canvas = new OffscreenCanvas(8, 8);
        TextMeasurer.ctx = canvas.getContext('2d') as OffscreenCanvasRenderingContext2D;
      } catch (e) {
        // 拿不到离屏画布时退回粗估（全角字按一个字号宽、半角按半个），不让条区整个不可用
        TextMeasurer.failed = true;
      }
    }
    return TextMeasurer.ctx;
  }

  static measure(text: string, sizeVp: number): number {
    if (text.length === 0) {
      return 0;
    }
    const key = `${sizeVp}|${text}`;
    const hit = TextMeasurer.cache.get(key);
    if (hit !== undefined) {
      return hit;
    }
    let w = 0;
    const ctx = TextMeasurer.context();
    if (ctx !== null) {
      const font = TextMeasurer.fontOf(sizeVp);
      if (font !== TextMeasurer.lastFont) {
        ctx.font = font;
        TextMeasurer.lastFont = font;
      }
      w = ctx.measureText(text).width;
    } else {
      for (const ch of Array.from(text)) {
        w += (ch.codePointAt(0) as number) < 0x2E80 ? sizeVp * 0.55 : sizeVp;
      }
      // 界面未就绪时的粗估不缓存：就绪后要换成实测
      if (!TextMeasurer.ready) {
        return w;
      }
    }
    if (TextMeasurer.cache.size > 4000) {
      TextMeasurer.cache.clear();
    }
    TextMeasurer.cache.set(key, w);
    return w;
  }

  /** 字体行度量（安卓 Paint.ascent / descent 取反后的正值）；量不到按 Roboto 的比例估 */
  static line(sizeVp: number): FontLine {
    const ctx = TextMeasurer.context();
    if (ctx !== null) {
      ctx.font = TextMeasurer.fontOf(sizeVp);
      TextMeasurer.lastFont = ctx.font;
      const m = ctx.measureText('国Hgjpq');
      const a = m.fontBoundingBoxAscent;
      const d = m.fontBoundingBoxDescent;
      if (a > 0 && d >= 0) {
        return new FontLine(a, d);
      }
    }
    return new FontLine(sizeVp * 0.93, sizeVp * 0.24);
  }
}
