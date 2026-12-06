// 候选条 Canvas（移植自安卓 keyboard/CandidateBarView.kt 的 onDraw / onTouchEvent）：
// 横向候选，首项圆角底块、分隔线、注释小字（0.6×）、分段提示色；拖动 + 惯性、点选、长按、续取。
// 数据、布局与触摸判据在 CandidateStrip（纯逻辑），帧循环与计时在 CandidateBarModel，这里只画与转发触摸。
import { CandidateBarModel } from './CandidateBarModel';
import { CandidateStrip } from './CandidateStrip';
import { CandidateText, TextSegment } from '../keyboard/CandidateText';
import { Palette } from '../keyboard/Palette';
import { argbToCss } from './BarText';
import { fillRoundRect } from './CanvasShapes';
import { FontLine, TextMeasurer } from './TextMeasurer';
import { A11yBox, candidateA11yBox, candidateA11yLabel } from '../keyboard/KeyA11y';

/** 读屏虚拟节点：视口里看得见的一个候选（安卓 CandidateBarView 的 ExploreByTouchHelper 节点） */
@Observed
class CandidateA11yNode {
  index: number;
  label: string;
  box: A11yBox;

  constructor(index: number, label: string, box: A11yBox) {
    this.index = index;
    this.label = label;
    this.box = box;
  }

  get sig(): string {
    return `${this.index}|${this.label}|${this.box.x},${this.box.width},${this.box.height}`;
  }
}

@Component
export struct CandidateStripView {
  model: CandidateBarModel = new CandidateBarModel();
  private ready: boolean = false;
  private areaW: number = 0;
  private areaH: number = 0;
  private pointerId: number = -1;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  /** 读屏虚拟节点；内容或滚动位置变了才换数组 */
  @State private a11yNodes: CandidateA11yNode[] = [];
  private a11ySig: string = '';
  private a11yTimer: number = -1;

  aboutToAppear(): void {
    // 系统字体缩放：fp = vp / fontScale，从 px→vp 与 px→fp 的比值取，不依赖任何 Context 类型
    const ui = this.getUIContext();
    const fp = ui.px2fp(100);
    this.model.fontScale = fp > 0 ? ui.px2vp(100) / fp : 1;
    this.model.redraw = (): void => this.draw();
  }

  aboutToDisappear(): void {
    if (this.a11yTimer >= 0) {
      clearTimeout(this.a11yTimer);
      this.a11yTimer = -1;
    }
    // 视图被摘下（配色变了重建输入视图）：待触发的长按不能再弹到新条上；模型的数据仍在，新视图接着画
    this.model.strip.onCancel();
    this.model.redraw = null;
  }

  private draw(): void {
    this.scheduleA11y();
    if (!this.ready || this.areaW <= 0 || this.areaH <= 0) {
      return;
    }
    const m = this.model;
    const s: CandidateStrip = m.strip;
    const p: Palette = m.palette;
    const ctx = this.ctx;
    const w = this.areaW;
    const h = this.areaH;
    const fs = m.fontScale;
    const size = s.textSize * fs;
    const cSize = s.commentSize() * fs;
    ctx.fillStyle = argbToCss(p.barBackground);
    ctx.fillRect(0, 0, w, h);
    ctx.textBaseline = 'alphabetic';
    ctx.textAlign = 'left';
    const line: FontLine = TextMeasurer.line(size);
    const y = h / 2 + (line.ascent - line.descent) / 2;
    const range: number[] = s.visibleRange();
    ctx.save();
    ctx.translate(-s.scrollX, 0);
    const padV = (h - CandidateStrip.PILL_HEIGHT) / 2;
    for (let i = range[0]; i >= 0 && i <= range[1]; i++) {
      const b = s.bounds[i];
      // 首选底块与按下底块：圆角，不用整格矩形
      if (i === 0 || i === s.pressedIndex) {
        const x0 = b.left + CandidateStrip.PILL_INSET_H;
        const pw = b.right - b.left - CandidateStrip.PILL_INSET_H * 2;
        if (i === 0) {
          fillRoundRect(ctx, x0, padV, pw, CandidateStrip.PILL_HEIGHT, CandidateStrip.PILL_RADIUS, argbToCss(p.key));
        }
        if (i === s.pressedIndex) {
          fillRoundRect(ctx, x0, padV, pw, CandidateStrip.PILL_HEIGHT, CandidateStrip.PILL_RADIUS,
            argbToCss(p.accentSoft));
        }
      }
      // 首选右边那条线贴着底块，不画
      if (i > 1 && m.showDividers) {
        ctx.beginPath();
        ctx.moveTo(b.left, h * 0.28);
        ctx.lineTo(b.left, h * 0.72);
        ctx.lineWidth = 1 / m.density; // 发丝线：一个物理像素
        ctx.strokeStyle = argbToCss(p.separator);
        ctx.stroke();
      }
      const x0 = b.left + CandidateStrip.ITEM_PADDING_H;
      const normalColor = argbToCss(i === 0 ? p.candidateSelected : p.candidateText);
      const hintColor = argbToCss(CandidateText.hintColor(p));
      ctx.font = TextMeasurer.fontOf(size);
      const segs: TextSegment[] | null = s.segmentsAt(i);
      if (segs === null || segs.length === 0) {
        ctx.fillStyle = normalColor;
        ctx.fillText(s.items[i], x0, y);
      } else {
        // 逐段落笔，提示段换色；与 bodyWidth 同一种量法，注释位置才对得上
        let x = x0;
        for (const seg of segs) {
          ctx.fillStyle = CandidateText.isHint(seg) ? hintColor : normalColor;
          ctx.fillText(seg.text, x, y);
          x += TextMeasurer.measure(seg.text, size);
        }
      }
      const comment = s.commentAt(i);
      if (comment.length > 0) {
        // 与候选字同一条基线：小字落在字脚，读起来是「字 + 下标式编码」
        ctx.font = TextMeasurer.fontOf(cSize);
        ctx.fillStyle = argbToCss(p.candidateComment);
        ctx.fillText(comment, x0 + s.bodyWidth(i) + CandidateStrip.COMMENT_GAP, y);
      }
    }
    ctx.restore();
  }

  /** 从 touches 里取跟踪中那根手指的坐标 */
  private find(list: Array<TouchObject>): TouchObject | null {
    for (const t of list) {
      if (t.id === this.pointerId) {
        return t;
      }
    }
    return null;
  }

  // ── 无障碍 ──────────────────────────────────────────────────────
  // 候选是画出来的：视口里看得见的每个候选报成一个虚拟节点（读屏念「词，编码 x」），
  // 双击即选词、长按出提示卡，与手指操作同一条路（经 model.listener 上报）。dumpLayout 也因此读得到候选栏。

  @Builder
  private a11yTree() {
    Stack() {
      ForEach(this.a11yNodes, (n: CandidateA11yNode): void => {
        Text(n.label)
          .width(n.box.width)
          .height(n.box.height)
          .position({ x: n.box.x, y: n.box.y })
          .accessibilityText(n.label)
          .onClick((): void => {
            const l = this.model.listener;
            if (l !== null) {
              l.onCandidateSelected(n.index);
            }
          })
          // 读屏的「长按」动作映射到节点的长按手势（ArkUI 没有单独的无障碍长按回调）
          .gesture(LongPressGesture().onAction((): void => {
            const l = this.model.listener;
            if (l !== null) {
              l.onCandidateLongPressed(n.index);
            }
          }))
      }, (n: CandidateA11yNode): string => n.sig)
    }
    .width('100%')
    .height('100%')
  }

  /** 合并短时间内的多次重算：拖动 / 惯性滑行每帧都会重绘 */
  private scheduleA11y(): void {
    if (this.a11yTimer >= 0) {
      return;
    }
    this.a11yTimer = setTimeout((): void => {
      this.a11yTimer = -1;
      this.refreshA11y();
    }, 120);
  }

  private refreshA11y(): void {
    const s: CandidateStrip = this.model.strip;
    const nodes: CandidateA11yNode[] = [];
    let sig = '';
    for (let i = 0; i < s.bounds.length && i < s.items.length; i++) {
      const b = s.bounds[i];
      const box = candidateA11yBox(b.left, b.right, s.scrollX, this.areaW, this.areaH);
      if (box === null) {
        continue;
      }
      const n = new CandidateA11yNode(i, candidateA11yLabel(s.items[i], s.commentAt(i)), box);
      nodes.push(n);
      sig += n.sig + ';';
    }
    if (sig !== this.a11ySig) {
      this.a11ySig = sig;
      this.a11yNodes = nodes;
    }
  }

  build() {
    Canvas(this.ctx)
      .width('100%')
      .height('100%')
      .onReady(() => {
        this.ready = true;
        this.draw();
      })
      .onAreaChange((oldValue: Area, newValue: Area) => {
        this.areaW = Number(newValue.width);
        this.areaH = Number(newValue.height);
        this.model.strip.setSize(this.areaW, this.areaH);
        this.draw();
      })
      .accessibilityVirtualNode(this.a11yTree())
      .onTouch((event: TouchEvent) => {
        const t = Date.now();
        if (event.type === TouchType.Down) {
          // 只跟第一根手指（安卓 ACTION_DOWN）；多出来的指头不理
          if (this.pointerId < 0 && event.changedTouches.length > 0) {
            this.pointerId = event.changedTouches[0].id;
            this.model.touchDown(event.changedTouches[0].x, event.changedTouches[0].y, t);
          }
        } else if (event.type === TouchType.Move) {
          const tp = this.find(event.touches);
          if (tp !== null) {
            this.model.touchMove(tp.x, tp.y, t);
          }
        } else if (event.type === TouchType.Up) {
          const tp = this.find(event.changedTouches);
          if (tp !== null) {
            this.pointerId = -1;
            this.model.touchUp(tp.x, tp.y, t);
          }
        } else if (event.type === TouchType.Cancel) {
          this.pointerId = -1;
          this.model.touchCancel();
        }
      })
  }
}
