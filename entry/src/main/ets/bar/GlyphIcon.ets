// 线性矢量图标控件（移植自安卓 keyboard/PanelIcon.kt）：Canvas 画 SVG 图标，可着色、可点、可带圆底托。
//
// 取代 emoji 文本图标：emoji 各机型长相不一、颜色写死、与键盘配色格格不入。
// 图标本身来自 GlyphSet（rawfile/data/icons/*.svg），这里只管尺寸、着色与按下态。
import { Glyph, glyphLabel } from '../keyboard/PanelGlyph';
import { argbToCss } from './BarText';
import { BarHaptics } from './BarHaptics';
import { GlyphSet } from './GlyphSet';

@Component
export struct GlyphIcon {
  @Prop @Watch('redraw') glyph: Glyph = Glyph.GRID;
  /** 图标色（0xAARRGGBB） */
  @Prop @Watch('redraw') tint: number = 0xFF000000;
  /** 图标框的绝对边长（vp）；0 = 按控件短边乘 iconScale。空闲工具栏用它：各图标同一个框、同一线宽 */
  @Prop @Watch('redraw') boxVp: number = 0;
  /** 图标边长占控件短边的比例；留白让触摸区大于视觉尺寸 */
  @Prop @Watch('redraw') iconScale: number = 0.5;
  /** 圆形底托直径（vp），0 = 不画 */
  @Prop @Watch('redraw') chipVp: number = 0;
  @Prop @Watch('redraw') chipColor: number = 0;
  @Prop @Watch('redraw') chipPressedColor: number = 0;
  /** 只作装饰（放在可点的格子里，点击归外层）：不拦触摸、不单独报读屏节点 */
  decorative: boolean = false;
  /** 读屏说法；空 = 按图标取默认说法 */
  label: string = '';
  onTap: () => void = (): void => {
  };
  @State @Watch('redraw') pressed: boolean = false;
  private areaW: number = 0;
  private areaH: number = 0;
  private ready: boolean = false;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);

  aboutToAppear(): void {
    const host = this.getUIContext().getHostContext();
    if (host !== undefined) {
      GlyphSet.attach(host.resourceManager);
    }
  }

  redraw(): void {
    if (!this.ready || this.areaW <= 0 || this.areaH <= 0) {
      return;
    }
    const ctx = this.ctx;
    ctx.clearRect(0, 0, this.areaW, this.areaH);
    if (this.chipVp > 0) {
      ctx.beginPath();
      ctx.arc(this.areaW / 2, this.areaH / 2, this.chipVp / 2, 0, Math.PI * 2);
      ctx.fillStyle = argbToCss(this.pressed ? this.chipPressedColor : this.chipColor);
      ctx.fill();
    }
    const size = this.boxVp > 0 ? this.boxVp : Math.min(this.areaW, this.areaH) * this.iconScale;
    GlyphSet.draw(ctx, this.glyph, this.areaW / 2, this.areaH / 2, size, this.tint, this.pressed ? 140 / 255 : 1);
  }

  build() {
    // 尺寸由调用处给（格宽 × 条高）
    Canvas(this.ctx)
      .backgroundColor(Color.Transparent)
      .hitTestBehavior(this.decorative ? HitTestMode.None : HitTestMode.Default)
      .accessibilityLevel(this.decorative ? 'no' : 'auto')
      .accessibilityText(this.label.length > 0 ? this.label : (glyphLabel(this.glyph) ?? ''))
      .onReady(() => {
        this.ready = true;
        this.redraw();
      })
      .onAreaChange((oldValue: Area, newValue: Area) => {
        this.areaW = Number(newValue.width);
        this.areaH = Number(newValue.height);
        this.redraw();
      })
      .onTouch((event: TouchEvent) => {
        if (this.decorative) {
          return;
        }
        if (event.type === TouchType.Down) {
          this.pressed = true;
          BarHaptics.tap();
        } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
          this.pressed = false;
        }
      })
      .onClick(() => {
        if (!this.decorative) {
          this.onTap();
        }
      })
  }
}
