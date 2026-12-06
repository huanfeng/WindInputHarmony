// 软键盘键区（移植自安卓 keyboard/KeyboardView.kt 的绘制与触摸接线）：Canvas 画键，onTouch 按手指 id 转给模型。
//
// 状态与手势全在 KeyboardModel（纯逻辑 KeyboardLogic）里；气泡不在这里画——面板内不能建子窗，
// 气泡由同一模型驱动的 KeyboardPopupLayer 画在铺满整块面板的覆盖层上。
//
// 用法：KeyboardView({ model: m })，m 由服务持有（往上的 Listener 设在 m.listener）。
import { KeyActionKind, KeyboardLayer } from './KeyboardLayout';
import { KeyBounds } from './KeyboardLogic';
import { KeyboardModel } from './KeyboardModel';
import { RectF } from './KeyPopupState';
import { TouchPoint } from './KeyboardLogic';
import { KeyboardDimens } from './KeyboardLayout';
import { Palette } from './Palette';
import { cssColor, drawBackspace, drawGlyph, drawShift, keyboardIconSet } from './KeyIcons';
import { Glyph } from './PanelGlyph';
import { KeyA11yState, keyA11yLabel, sideA11yBox, sideA11yLabel, A11yBox } from './KeyA11y';

/** 读屏虚拟节点：一个键或左列一格（安卓 ExploreByTouchHelper 的虚拟视图） */
@Observed
export class A11yNode {
  /** 键：keyBounds 下标；左列格：格下标 */
  index: number;
  isSide: boolean;
  label: string;
  box: A11yBox;

  constructor(index: number, isSide: boolean, label: string, box: A11yBox) {
    this.index = index;
    this.isSide = isSide;
    this.label = label;
    this.box = box;
  }

  /** 内容签名：ForEach 据此判断节点是否需要重建 */
  get sig(): string {
    return `${this.isSide ? 's' : 'k'}${this.index}|${this.label}|${this.box.x},${this.box.y},${this.box.width},${this.box.height}`;
  }
}

/** 圆角矩形路径（ArkUI Canvas 的 roundRect 要 API 20） */
export function roundRectPath(ctx: CanvasRenderingContext2D, l: number, t: number, r: number, b: number,
  radius: number): void {
  const rr = Math.max(0, Math.min(radius, (r - l) / 2, (b - t) / 2));
  ctx.beginPath();
  ctx.moveTo(l + rr, t);
  ctx.lineTo(r - rr, t);
  ctx.arcTo(r, t, r, t + rr, rr);
  ctx.lineTo(r, b - rr);
  ctx.arcTo(r, b, r - rr, b, rr);
  ctx.lineTo(l + rr, b);
  ctx.arcTo(l, b, l, b - rr, rr);
  ctx.lineTo(l, t + rr);
  ctx.arcTo(l, t, l + rr, t, rr);
  ctx.closePath();
}

export function fillRoundRect(ctx: CanvasRenderingContext2D, l: number, t: number, r: number, b: number,
  radius: number, color: number): void {
  roundRectPath(ctx, l, t, r, b, radius);
  ctx.fillStyle = cssColor(color);
  ctx.fill();
}

/** 字形包围盒的水平中心相对起笔点的偏移（安卓 getTextBounds().exactCenterX()） */
function glyphCenterX(m: TextMetrics): number {
  if (m.actualBoundingBoxLeft === 0 && m.actualBoundingBoxRight === 0) {
    return m.width / 2;
  }
  return (m.actualBoundingBoxRight - m.actualBoundingBoxLeft) / 2;
}

/** 按字体 ascent / descent 竖向居中的基线（安卓 centerY − (ascent + descent) / 2） */
function centeredBaseline(m: TextMetrics, cy: number): number {
  return cy + (m.fontBoundingBoxAscent - m.fontBoundingBoxDescent) / 2;
}

export function setFont(ctx: CanvasRenderingContext2D, sizeVp: number, bold: boolean = false): void {
  ctx.font = `${bold ? 'bold' : 'normal'} ${sizeVp}vp sans-serif`;
}

/**
 * 水平按**字形包围盒**居中、竖向按 ascent/descent 居中：全角标点「，」「。」的字形挤在字模左下角，
 * 按前进宽度居中会明显偏左；竖向按包围盒居中会让 q 与 a 的基线上下乱跳。
 */
export function drawCentered(ctx: CanvasRenderingContext2D, text: string, cx: number, cy: number, sizeVp: number,
  color: number, bold: boolean = false): void {
  setFont(ctx, sizeVp, bold);
  ctx.textAlign = 'left';
  ctx.textBaseline = 'alphabetic';
  ctx.fillStyle = cssColor(color);
  const m = ctx.measureText(text);
  ctx.fillText(text, cx - glyphCenterX(m), centeredBaseline(m, cy));
}

@Component
export struct KeyboardView {
  /** 服务持有的模型；不是状态变量——重绘走模型的回调 */
  model: KeyboardModel = new KeyboardModel();
  @State private heightVp: number = KeyboardDimens.keyboardHeightPx(1, 4);
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private ready: boolean = false;
  private drawQueued: boolean = false;
  /** 当前按着的手指 id（区分第一指 / 后续手指、最后一指抬起） */
  private activeIds: number[] = [];
  private redrawFn: () => void = (): void => this.requestDraw();
  /** 读屏虚拟节点（键与左列格）；内容变了才换数组，免得每次按键高亮都重建节点树 */
  @State private a11yNodes: A11yNode[] = [];
  private a11ySig: string = '';
  private a11yTimer: number = -1;

  aboutToAppear(): void {
    this.model.addRedraw(this.redrawFn);
    this.heightVp = this.model.heightVp;
    this.refreshA11y();
  }

  aboutToDisappear(): void {
    if (this.a11yTimer >= 0) {
      clearTimeout(this.a11yTimer);
      this.a11yTimer = -1;
    }
    this.model.removeRedraw(this.redrawFn);
    this.model.detach();
  }

  /** 同一轮事件里的多次标脏合成一次绘制（安卓 invalidate 也是合帧的） */
  private requestDraw(): void {
    if (this.heightVp !== this.model.heightVp) {
      this.heightVp = this.model.heightVp;
    }
    this.scheduleA11y();
    if (this.drawQueued) {
      return;
    }
    this.drawQueued = true;
    Promise.resolve().then((): void => {
      this.drawQueued = false;
      this.draw();
    });
  }

  build() {
    Canvas(this.ctx)
      .width('100%')
      .height(this.heightVp)
      .onReady((): void => {
        this.ready = true;
        this.draw();
      })
      .onAreaChange((oldValue: Area, newValue: Area): void => {
        this.model.setKeyboardArea(newValue.globalPosition.x as number, newValue.globalPosition.y as number,
          newValue.width as number);
      })
      .onTouch((e: TouchEvent): void => this.onTouchEvent(e))
      .accessibilityVirtualNode(this.a11yTree())
  }

  // ── 无障碍（安卓 KeyboardView 的 ExploreByTouchHelper） ───────────────
  // 键是 Canvas 画的，系统看不见：每个键、左列每格报成一个虚拟节点（读屏念键名、双击即按），
  // dumpLayout 也因此能按文字找到键。双击走 model.a11yClickKey / clickSide，与手指点按同一条路；
  // 普通触摸仍由 Canvas 的 onTouch 处理，虚拟节点不参与命中。

  @Builder
  private a11yTree() {
    Stack() {
      ForEach(this.a11yNodes, (n: A11yNode): void => {
        Text(n.label)
          .width(n.box.width)
          .height(n.box.height)
          .position({ x: n.box.x, y: n.box.y })
          .accessibilityText(n.label)
          .onClick((): void => {
            if (n.isSide) {
              this.model.clickSide(n.index);
            } else {
              this.model.a11yClickKey(n.index);
            }
          })
      }, (n: A11yNode): string => n.sig)
    }
    .width('100%')
    .height(this.heightVp)
  }

  /** 合并短时间内的多次重算：按压 / 左列惯性滚动期间每帧都会重绘，节点没必要每帧重建 */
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
    const m = this.model;
    const st = new KeyA11yState(m.splitMode, m.isShiftLocked, m.isShifted);
    const nodes: A11yNode[] = [];
    let sig = '';
    for (let i = 0; i < m.keyBounds.length; i++) {
      const kb = m.keyBounds[i];
      const label = keyA11yLabel(kb.key.action.kind, kb.key.action.value, kb.key.label, m.displayLabel(kb.key), st);
      const r = kb.rect;
      const n = new A11yNode(i, false, label, new A11yBox(r.left, r.top, r.width, r.height));
      nodes.push(n);
      sig += n.sig + ';';
    }
    const side = m.sideRect;
    if (side !== null) {
      const items = m.sideItems;
      for (let i = 0; i < m.sideCount; i++) {
        const label = sideA11yLabel(i, items, m.sideCustomizeOn);
        const c = m.sideCell(side, i);
        const box = sideA11yBox(c.left, c.top, c.right, c.bottom, side.top, side.bottom);
        if (label === null || box === null) {
          continue;
        }
        const n = new A11yNode(i, true, label, box);
        nodes.push(n);
        sig += n.sig + ';';
      }
    }
    if (sig !== this.a11ySig) {
      this.a11ySig = sig;
      this.a11yNodes = nodes;
    }
  }

  private changedOf(e: TouchEvent): TouchObject[] {
    if (e.changedTouches !== undefined && e.changedTouches.length > 0) {
      return e.changedTouches;
    }
    return e.touches.filter((t: TouchObject): boolean => t.type === e.type);
  }

  private onTouchEvent(e: TouchEvent): void {
    e.stopPropagation();
    switch (e.type) {
      case TouchType.Down:
        for (const t of this.changedOf(e)) {
          if (this.activeIds.indexOf(t.id) >= 0) {
            continue;
          }
          if (this.activeIds.length === 0) {
            this.activeIds.push(t.id);
            this.model.onDown(t.id, t.x, t.y);
          } else {
            this.activeIds.push(t.id);
            this.model.onPointerDown(t.id, t.x, t.y);
          }
        }
        break;
      case TouchType.Move: {
        const pts: TouchPoint[] = [];
        for (const t of e.touches) {
          pts.push(new TouchPoint(t.id, t.x, t.y));
        }
        this.model.onMove(pts);
        break;
      }
      case TouchType.Up:
        for (const t of this.changedOf(e)) {
          const i = this.activeIds.indexOf(t.id);
          if (i < 0) {
            continue;
          }
          this.activeIds.splice(i, 1);
          if (this.activeIds.length === 0) {
            this.model.onUp(t.id);
          } else {
            this.model.onPointerUp(t.id);
          }
        }
        break;
      case TouchType.Cancel:
        this.activeIds = [];
        this.model.onCancel();
        break;
      default:
        break;
    }
  }

  // ── 绘制（安卓 onDraw） ─────────────────────────────────────────

  private draw(): void {
    if (!this.ready) {
      return;
    }
    const ctx = this.ctx;
    const m = this.model;
    const p = m.palette;
    const w = m.width;
    ctx.clearRect(0, 0, w, this.heightVp);
    ctx.fillStyle = cssColor(p.background);
    ctx.fillRect(0, 0, w, this.heightVp);
    this.drawSide(ctx, p);
    m.noteFrameDrawn();
    const radius = KeyboardDimens.keyRadiusPx(1);
    const scale = m.labelScale;
    for (const kb of m.keyBounds) {
      this.drawKey(ctx, p, kb, radius, scale);
    }
  }

  private drawKey(ctx: CanvasRenderingContext2D, p: Palette, kb: KeyBounds, radius: number, scale: number): void {
    const m = this.model;
    const key = kb.key;
    const rect = kb.rect;
    let fill = p.key;
    if (key === m.highlightKey) {
      fill = p.keyPressed;
    } else if (key.isAccent) {
      fill = p.keyAccent;
    } else if (key.action.kind === KeyActionKind.SHIFT && (m.isShifted || m.isShiftLocked)) {
      fill = p.keyPressed;
    } else if (key.isSpecial) {
      fill = p.keySpecial;
    }
    // 立体键：投影先画（键面压在它上面），描边最后画；两个槽位缺省 0 = 都不画
    if (p.keyShadow !== 0) {
      fillRoundRect(ctx, rect.left, rect.top + 1, rect.right, rect.bottom + 1, radius, p.keyShadow);
    }
    fillRoundRect(ctx, rect.left, rect.top, rect.right, rect.bottom, radius, fill);
    if (p.keyBorder !== 0) {
      roundRectPath(ctx, rect.left, rect.top, rect.right, rect.bottom, radius);
      ctx.strokeStyle = cssColor(p.keyBorder);
      ctx.lineWidth = 1;
      ctx.stroke();
    }
    const textColor = key.isAccent ? p.onAccent : (key.isSpecial ? p.keySpecialText : p.keyText);
    if (key.action.kind === KeyActionKind.SWITCH_LANG) {
      this.drawLangKey(ctx, p, rect, textColor, scale);
      return;
    }
    // 数字键盘的空格只是一个小功能键，写「空格」；方案名留给字母层和 123 层的长空格
    if (key.action.kind === KeyActionKind.SPACE && m.spaceLabel.length > 0 && m.currentLayer !== KeyboardLayer.NUMBER) {
      drawCentered(ctx, m.spaceLabel, rect.centerX, rect.centerY, 12 * scale, p.keyHint);
      return;
    }
    // ⇧ / ⌫ 画矢量：字体里这两个符号笔画细、各家字体字形不一，和字母键面放一起很突兀
    if (key.action.kind === KeyActionKind.SHIFT && !m.splitMode) {
      drawShift(ctx, rect.centerX, rect.centerY, 1, m.isShifted, m.isShiftLocked, textColor);
      return;
    }
    if (key.action.kind === KeyActionKind.BACKSPACE) {
      drawBackspace(ctx, rect.centerX, rect.centerY, 1, textColor);
      return;
    }
    const label = m.displayLabel(key);
    const size = m.labelSize(label);
    const isLetter = m.isLetterKey(key);
    const hint = m.upHintOf(key);
    const downHint = m.downHintOf(key);
    // 有角标的字母键：主字下移一点，给顶上居中的角标让出位置（豆包的排法）
    const shiftDown = hint !== null && isLetter ? 4 : 0;
    setFont(ctx, size);
    ctx.textAlign = 'left';
    ctx.textBaseline = 'alphabetic';
    ctx.fillStyle = cssColor(textColor);
    const tm = ctx.measureText(label);
    ctx.fillText(label, rect.centerX - glyphCenterX(tm), centeredBaseline(tm, rect.centerY) + shiftDown);
    // 副字符角标（按当前模式显示中英形态）：字母键在顶上居中，其余键在右上角；字母键的角标受开关控制
    setFont(ctx, 11 * scale);
    ctx.fillStyle = cssColor(p.keyHint);
    if (downHint !== null) {
      ctx.textAlign = 'center';
      ctx.fillText(downHint, rect.centerX, rect.bottom - 5);
    }
    if (hint !== null) {
      if (isLetter) {
        ctx.textAlign = 'center';
        ctx.fillText(hint, rect.centerX, rect.top + 12);
      } else {
        ctx.textAlign = 'right';
        ctx.fillText(hint, rect.right - 5, rect.top + 13);
      }
    }
    ctx.textAlign = 'left';
  }

  /**
   * 中英键：键面同时写「中」「英」，左上大字、右下小字，**当前模式那个字**在前面用正文色，
   * 另一个用提示色。用户一眼看出现在在哪，也知道点了会去哪。
   */
  private drawLangKey(ctx: CanvasRenderingContext2D, p: Palette, rect: RectF, textColor: number, scale: number): void {
    const english = this.model.englishMode;
    const major = english ? '英' : '中';
    const minor = english ? '中' : '英';
    ctx.textAlign = 'left';
    ctx.textBaseline = 'alphabetic';
    setFont(ctx, 17);
    ctx.fillStyle = cssColor(textColor);
    ctx.fillText(major, rect.left + rect.width * 0.18, rect.top + rect.height * 0.50);
    setFont(ctx, 11 * scale);
    ctx.fillStyle = cssColor(p.keyHint);
    ctx.fillText(minor, rect.left + rect.width * 0.52, rect.top + rect.height * 0.80);
  }

  /**
   * 左列符号：一整条功能键底色，里面一格一个符号、格间细分隔线，超出部分上下滚动；
   * 最底下可带一格「自定义」（齿轮）。按下的格画成与按键同圆角的浮起块（按键按下色）。
   */
  private drawSide(ctx: CanvasRenderingContext2D, p: Palette): void {
    const m = this.model;
    const rect = m.sideRect;
    const count = m.sideCount;
    if (rect === null || count === 0) {
      return;
    }
    const radius = KeyboardDimens.keyRadiusPx(1);
    fillRoundRect(ctx, rect.left, rect.top, rect.right, rect.bottom, radius, p.keySpecial);
    ctx.save();
    ctx.beginPath();
    ctx.rect(rect.left, rect.top, rect.width, rect.height);
    ctx.clip();
    const lineInset = rect.width * 0.2;
    const inset = 3;
    const items = m.sideItems;
    const hl = m.sideHighlight;
    for (let i = 0; i < count; i++) {
      const cell = m.sideCell(rect, i);
      if (cell.bottom < rect.top || cell.top > rect.bottom) {
        continue;
      }
      if (i > 0 && i !== hl && i - 1 !== hl) {
        ctx.fillStyle = cssColor(p.separator);
        ctx.fillRect(cell.left + lineInset, cell.top - 0.5, cell.width - 2 * lineInset, 1);
      }
      if (i === hl) {
        fillRoundRect(ctx, cell.left + inset, cell.top + inset, cell.right - inset, cell.bottom - inset, radius,
          p.keyPressed);
      }
      if (i < items.length) {
        const sym = items[i];
        // 读法可能长到 6 个字母（zhuang），放不下就按列宽缩字号
        let size = 18;
        setFont(ctx, size);
        const room = cell.width - 4 * inset;
        const tw = ctx.measureText(sym).width;
        if (tw > room && tw > 0) {
          size = size * room / tw;
        }
        drawCentered(ctx, sym, cell.centerX, cell.centerY, size, p.text);
      } else {
        drawGlyph(ctx, keyboardIconSet(getContext(this).resourceManager), Glyph.SETTINGS, cell.centerX, cell.centerY,
          20, p.icon);
      }
    }
    ctx.restore();
  }
}
