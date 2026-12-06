// 条区编码行（移植自安卓 keyboard/BarView.kt 的 preeditRow）：
// 左侧方案短称（圆角强调底）、中间编码（过长保留末尾、按字体行高收字号）、右侧页码。
// 高度固定（竖屏 19、横屏 16），字号按 vp 而非 fp：系统字体放大时 fp 字号会被行高裁掉。
import { Palette } from '../keyboard/Palette';
import { argbToCss, preeditFontSize, truncateStart } from './BarText';
import { fillRoundRect } from './CanvasShapes';
import { FontLine, TextMeasurer } from './TextMeasurer';

const MODE_TEXT_SIZE: number = 11;
const PAGER_TEXT_SIZE: number = 11;
const PREEDIT_BASE_SIZE: number = 16;

@Component
export struct PreeditRow {
  @Prop @Watch('redraw') preedit: string = '';
  @Prop @Watch('redraw') modeLabel: string = '';
  @Prop @Watch('redraw') pageText: string = '';
  @Prop @Watch('redraw') barBackground: number = 0;
  @Prop @Watch('redraw') accent: number = 0;
  @Prop @Watch('redraw') onAccent: number = 0;
  @Prop @Watch('redraw') preeditColor: number = 0;
  @Prop @Watch('redraw') hintColor: number = 0;
  /** 行高（vp），横屏收矮 */
  rowHeight: number = 19;
  private areaW: number = 0;
  private areaH: number = 0;
  private ready: boolean = false;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);

  /** 文字垂直居中的基线（安卓 TextView gravity=center_vertical：字形的 ascent+descent 居中） */
  private baseline(line: FontLine): number {
    return this.areaH / 2 + (line.ascent - line.descent) / 2;
  }

  redraw(): void {
    if (!this.ready || this.areaW <= 0 || this.areaH <= 0) {
      return;
    }
    const ctx = this.ctx;
    ctx.fillStyle = argbToCss(this.barBackground);
    ctx.fillRect(0, 0, this.areaW, this.areaH);
    ctx.textBaseline = 'alphabetic';
    ctx.textAlign = 'left';
    let x = 10; // 行左内边距
    // 方案短称：圆角底，横屏（行高 < 20）收矮到 13，否则 15，左右各 4 的内边距
    if (this.modeLabel.length > 0) {
      const compact = this.rowHeight < 20;
      const h = compact ? 13 : 15;
      const tw = TextMeasurer.measure(this.modeLabel, MODE_TEXT_SIZE);
      const w = tw + 8;
      fillRoundRect(ctx, x, (this.areaH - h) / 2, w, h, 3, argbToCss(this.accent));
      ctx.font = TextMeasurer.fontOf(MODE_TEXT_SIZE);
      ctx.fillStyle = argbToCss(this.onAccent);
      ctx.fillText(this.modeLabel, x + 4, this.baseline(TextMeasurer.line(MODE_TEXT_SIZE)));
      x += w;
    }
    // 页码：宽度恒含左 6 右 12 的内边距（没有页码时也占着，与安卓一致）
    const pagerW = TextMeasurer.measure(this.pageText, PAGER_TEXT_SIZE) + 18;
    const preeditLeft = x + 6;
    const preeditMaxW = Math.max(this.areaW - pagerW - x - 12, 0);
    // 行高由设备字体决定：按字体实际 ascent+descent 收字号，让整行字形（含下伸）落在行内
    const base16 = TextMeasurer.line(PREEDIT_BASE_SIZE);
    const size = preeditFontSize((base16.ascent + base16.descent) / PREEDIT_BASE_SIZE, this.rowHeight);
    const text = truncateStart(this.preedit, preeditMaxW,
      (s: string): number => TextMeasurer.measure(s, size));
    ctx.font = TextMeasurer.fontOf(size);
    ctx.fillStyle = argbToCss(this.preeditColor);
    ctx.fillText(text, preeditLeft, this.baseline(TextMeasurer.line(size)));
    if (this.pageText.length > 0) {
      ctx.font = TextMeasurer.fontOf(PAGER_TEXT_SIZE);
      ctx.fillStyle = argbToCss(this.hintColor);
      ctx.fillText(this.pageText, this.areaW - pagerW + 6, this.baseline(TextMeasurer.line(PAGER_TEXT_SIZE)));
    }
  }

  build() {
    Canvas(this.ctx)
      .width('100%')
      .height(this.rowHeight)
      .hitTestBehavior(HitTestMode.None)
      .onReady(() => {
        this.ready = true;
        this.redraw();
      })
      .onAreaChange((oldValue: Area, newValue: Area) => {
        this.areaW = Number(newValue.width);
        this.areaH = Number(newValue.height);
        this.redraw();
      })
  }
}
