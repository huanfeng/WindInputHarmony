// 面板共用的 UI 件（安卓 panels/PanelScaffold.kt、keyboard/PanelIcon.kt、KeyIcons.kt 的 UI 部分、
// BackspaceGesture.kt 的触摸接线与气泡）：
//   - PanelGlyphIcon：矢量图标（图标源是 rawfile/data/icons/*.svg，经 SvgIcon 解析、Path2D 描边）
//   - CharBadge：本身是字符的图标（「，」「Ａ」「繁」「拼」…）画成同线宽的圆角方框里放字
//   - KeyCell：键帽样式的格子（符号页与编辑面板共用）
//   - BackspaceKey：面板里的退格键，接 BackspaceGestureMachine；上滑 / 下滑气泡画在面板自身范围内
//   - PanelScaffold：顶栏（返回 + 标题 + 文字按钮 + 可选退格 + 自定义控件）+ 内容区
//
// 触觉反馈、读屏等平台能力由服务注入（PanelFeedback.tap），视图只在该响的地方调它。
import { display } from '@kit.ArkUI';
import { resourceManager } from '@kit.LocalizationKit';
import { util } from '@kit.ArkTS';
import { Glyph, glyphFilled, glyphIconName, glyphLabel } from '../keyboard/PanelGlyph';
import { Palette } from '../keyboard/Palette';
import { currentPalette } from '../keyboard/PaletteResolve';
import { KeyboardDimens } from '../keyboard/KeyboardLayout';
import { SvgIcon } from '../keyboard/SvgIcon';
import { IconDirEntry, IconOverlayFs, IconSetCore, LoadedIcon } from '../keyboard/IconSet';
import {
  BackspaceBubble, BackspaceConfig, BackspaceGestureListener, BackspaceGestureMachine, BackspaceTimer,
} from '../keyboard/BackspaceGestureMachine';
import { iconPathData, roundedRectPathData } from './SvgPathData';
import { PanelMetrics } from './PanelMetrics';

/** 按键反馈（振动 / 键音）的挂钩：服务启动时换成真实现，视图点按时调 */
export class PanelFeedback {
  static tap: () => void = (): void => {};
}

/** 0xAARRGGBB（无符号 number）→ canvas 用的 rgba() 串，可再乘一个透明度 */
export function rgba(color: number, alphaMul: number = 1): string {
  const a = Math.floor(color / 0x1000000) & 0xFF;
  const r = (color >> 16) & 0xFF;
  const g = (color >> 8) & 0xFF;
  const b = color & 0xFF;
  return `rgba(${r},${g},${b},${(a / 255 * alphaMul).toFixed(3)})`;
}

/** 当前屏宽（vp）：面板与屏同宽，气泡夹取、符号页底行按它算 */
export function screenWidthVp(): number {
  const d = display.getDefaultDisplaySync();
  return d.width / d.densityPixels;
}

// ── 图标源 ──────────────────────────────────────────────────────

class NoOverlayFs implements IconOverlayFs {
  listEntries(_dir: string): IconDirEntry[] | null {
    return null;
  }

  isFile(_path: string): boolean {
    return false;
  }

  readText(_path: string): string {
    return '';
  }
}

/**
 * 面板用的图标集：语义名 → 一组 Path2D（每个 SVG 形状一条）。
 * 默认只读内置 rawfile/data/icons；日后主题 / 用户自定义的覆盖目录由服务换一个带覆盖目录的实例进来（use）。
 */
export class PanelIcons {
  private static core: IconSetCore<Path2D[]> | null = null;

  static use(core: IconSetCore<Path2D[]>): void {
    PanelIcons.core = core;
  }

  /** 创建一个读内置图标的图标集（resMgr 取自任意 UI 上下文） */
  static bundled(resMgr: resourceManager.ResourceManager): IconSetCore<Path2D[]> {
    return new IconSetCore<Path2D[]>(
      new NoOverlayFs(),
      (icon: SvgIcon): Path2D[] | null => {
        const out: Path2D[] = iconPathData(icon).map((d: string): Path2D => new Path2D(d));
        return out.length === 0 ? null : out;
      },
      (name: string): string | null => {
        try {
          const bytes = resMgr.getRawFileContentSync('data/icons/' + name + '.svg');
          return util.TextDecoder.create('utf-8').decodeToString(bytes);
        } catch (e) {
          return null;
        }
      });
  }

  static get(resMgr: resourceManager.ResourceManager, name: string): LoadedIcon<Path2D[]> | null {
    if (PanelIcons.core === null) {
      PanelIcons.core = PanelIcons.bundled(resMgr);
    }
    return PanelIcons.core.get(name);
  }
}

// ── 矢量图标 ────────────────────────────────────────────────────

/**
 * 矢量图标：图标框边长 boxSize（vp），线宽跟随 SVG 声明的 stroke-width、随整体等比缩放，
 * 所以任何一套图标换进来，线粗与外框的比例都保持图标集自己的设计。
 * 只作装饰（decorative）时不报读屏节点——外层格子自己有文字标签。
 */
@Component
export struct PanelGlyphIcon {
  @Prop @Watch('redraw') glyph: Glyph = Glyph.GRID;
  @Prop @Watch('redraw') tint: number = 0xFF000000;
  @Prop @Watch('redraw') boxSize: number = 24;
  /** 整体透明度（按下时 140/255） */
  @Prop @Watch('redraw') iconAlpha: number = 1;
  decorative: boolean = false;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private ready: boolean = false;

  redraw(): void {
    if (!this.ready) {
      return;
    }
    const size = this.boxSize;
    this.ctx.clearRect(0, 0, size * vp2px(1), size * vp2px(1));
    const loaded = PanelIcons.get(getContext(this).resourceManager, glyphIconName(this.glyph));
    if (loaded === null) {
      return;
    }
    // Canvas 的绘制坐标是 px，布局是 vp：先按屏幕密度放大，后面一律按 vp 画
    const dpr = vp2px(1);
    const scale = size / loaded.icon.viewBox;
    this.ctx.save();
    this.ctx.scale(scale * dpr, scale * dpr);
    // 实测 lineWidth 经变换放大后再按 vp 解释，所以要除掉密度，最终线宽 = 线宽 × 缩放（vp）
    this.ctx.lineWidth = loaded.icon.strokeWidth / dpr;
    this.ctx.lineCap = 'round';
    this.ctx.lineJoin = 'round';
    const color = rgba(this.tint, this.iconAlpha);
    this.ctx.strokeStyle = color;
    this.ctx.fillStyle = color;
    if (glyphFilled(this.glyph)) {
      for (const p of loaded.built) {
        this.ctx.fill(p);
      }
    }
    for (const p of loaded.built) {
      this.ctx.stroke(p);
    }
    this.ctx.restore();
  }

  build() {
    Canvas(this.ctx)
      .width(this.boxSize)
      .height(this.boxSize)
      .hitTestBehavior(HitTestMode.None)
      .accessibilityText(this.decorative ? '' : (glyphLabel(this.glyph) ?? ''))
      .accessibilityLevel(this.decorative ? 'no' : 'auto')
      .onReady(() => {
        this.ready = true;
        this.redraw();
      })
  }
}

/**
 * 本身是字符的图标：圆角方框（线宽 1.6、圆角 4）里放粗体字，字号为方框边长的一半。
 * 与线条风格的矢量图标并排时看着是一套。
 */
@Component
export struct CharBadge {
  @Prop text: string = '';
  @Prop color: number = 0xFF000000;
  @Prop boxSize: number = 26;

  build() {
    Text(this.text)
      .width(this.boxSize)
      .height(this.boxSize)
      .fontSize(this.boxSize * 0.5)
      .fontWeight(FontWeight.Bold)
      .fontColor(this.color)
      .textAlign(TextAlign.Center)
      .maxLines(1)
      .border({ width: 1.6, color: this.color, radius: 4 })
      .hitTestBehavior(HitTestMode.None)
  }
}

// ── 键帽格子 ────────────────────────────────────────────────────

/**
 * 键帽样式的格子：圆角键面 + 键缝 + 按下高亮，与键盘上画出来的键一致
 * （圆角、横纵键缝都取 KeyboardDimens 同一组数）。符号页与编辑面板共用。
 * 文字或矢量图标二选一（glyph 非 null 时画图标）。
 */
@Component
export struct KeyCell {
  @Prop label: string = '';
  @Prop glyph: Glyph | null = null;
  @Prop face: number = 0xFFFFFFFF;
  @Prop pressedFace: number = 0xFFBAC2CF;
  @Prop textColor: number = 0xFF000000;
  @Prop fontSize: number = 20;
  @Prop bold: boolean = false;
  @Prop desc: string = '';
  @Prop iconSize: number = 22;
  onTap: () => void = (): void => {};
  @State private pressed: boolean = false;

  build() {
    Stack() {
      Stack() {
        if (this.glyph !== null) {
          PanelGlyphIcon({ glyph: this.glyph, tint: this.textColor, boxSize: this.iconSize, decorative: true })
        } else {
          Text(this.label)
            .fontSize(this.fontSize)
            .fontColor(this.textColor)
            .fontWeight(this.bold ? FontWeight.Bold : FontWeight.Normal)
            .maxLines(1)
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.pressed ? this.pressedFace : this.face)
      .borderRadius(KeyboardDimens.keyRadiusPx(1))
    }
    .width('100%')
    .height('100%')
    .padding({
      left: KeyboardDimens.KEY_GAP_DP,
      right: KeyboardDimens.KEY_GAP_DP,
      top: KeyboardDimens.keyGapVPx(1),
      bottom: KeyboardDimens.keyGapVPx(1),
    })
    .accessibilityText(this.desc.length > 0 ? this.desc : this.label)
    .onTouch((e: TouchEvent) => {
      if (e.type === TouchType.Down) {
        this.pressed = true;
      } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
        this.pressed = false;
      }
    })
    .onClick(() => {
      PanelFeedback.tap();
      this.onTap();
    })
  }
}

// ── 退格键 ──────────────────────────────────────────────────────

const ICON_BOX: number = 20;
const BUBBLE_GAP: number = 40;
const BUBBLE_INSET: number = 3;
const BUBBLE_CELL: number = 52;
const BUBBLE_CELL_H: number = 56;
const BUBBLE_RADIUS: number = 14;
const BUBBLE_W: number = 2 * BUBBLE_CELL + 2 * BUBBLE_INSET;
const BUBBLE_H: number = BUBBLE_CELL_H + 2 * BUBBLE_INSET;
/** 右格（删光标前）圆心离气泡左缘 */
const BUBBLE_RIGHT_CENTER: number = BUBBLE_INSET + BUBBLE_CELL * 1.5;
const RESTORE_LABEL: string = '↶ 恢复';
/** 触点拖出按钮多远算「没点上」（安卓 ViewConfiguration.scaledTouchSlop，8dp） */
const TOUCH_SLOP: number = 8;

function f2(v: number): string {
  return String(Math.round(v * 1000) / 1000);
}

/** 点列 → 折线路径串（closed 则闭合）；一笔一个 Path2D 路径串：逐条 moveTo/lineTo 拼出来的 Path2D 实测只画出第一段 */
function polyD(pts: number[], closed: boolean): string {
  let d = '';
  for (let i = 0; i + 1 < pts.length; i += 2) {
    d += `${i === 0 ? 'M' : 'L'}${f2(pts[i])} ${f2(pts[i + 1])}`;
  }
  return closed ? d + 'Z' : d;
}

/** 退格标签：左尖的外框（同安卓 KeyIcons，按 20×20 基准，scale 放大） */
function tagD(cx: number, cy: number, scale: number): string {
  const s = ICON_BOX * scale;
  return polyD([cx - 0.62 * s, cy, cx - 0.3 * s, cy - 0.36 * s, cx + 0.58 * s, cy - 0.36 * s, cx + 0.58 * s,
    cy + 0.36 * s, cx - 0.3 * s, cy + 0.36 * s], true);
}

function lineD(x1: number, y1: number, x2: number, y2: number): string {
  return `M${f2(x1)} ${f2(y1)}L${f2(x2)} ${f2(y2)}`;
}

function prepareStroke(ctx: CanvasRenderingContext2D, color: string): void {
  ctx.lineWidth = 1.8 / vp2px(1);
  ctx.lineJoin = 'round';
  ctx.lineCap = 'round';
  ctx.strokeStyle = color;
}

/** 退格键图标：标签外框 + × */
function drawBackspaceIcon(ctx: CanvasRenderingContext2D, cx: number, cy: number, color: string): void {
  prepareStroke(ctx, color);
  const s = ICON_BOX;
  const d = 0.13;
  ctx.stroke(new Path2D(tagD(cx, cy, 1) +
    lineD(cx + (0.14 - d) * s, cy - d * s, cx + (0.14 + d) * s, cy + d * s) +
    lineD(cx + (0.14 - d) * s, cy + d * s, cx + (0.14 + d) * s, cy - d * s)));
}

/** 删光标前全部：退格标签外框，里面「|←」 */
function drawDeleteBefore(ctx: CanvasRenderingContext2D, cx: number, cy: number, scale: number, color: string): void {
  prepareStroke(ctx, color);
  const s = ICON_BOX * scale;
  ctx.stroke(new Path2D(tagD(cx, cy, scale) +
    lineD(cx - 0.14 * s, cy - 0.15 * s, cx - 0.14 * s, cy + 0.15 * s) +
    lineD(cx - 0.04 * s, cy, cx + 0.4 * s, cy) +
    lineD(cx - 0.04 * s, cy, cx + 0.08 * s, cy - 0.11 * s) +
    lineD(cx - 0.04 * s, cy, cx + 0.08 * s, cy + 0.11 * s)));
}

/** 清空整个输入框：垃圾桶（盖 + 提手 + 桶身两道竖纹） */
function drawTrash(ctx: CanvasRenderingContext2D, cx: number, cy: number, scale: number, color: string): void {
  prepareStroke(ctx, color);
  const s = ICON_BOX * scale;
  ctx.stroke(new Path2D(
    lineD(cx - 0.4 * s, cy - 0.28 * s, cx + 0.4 * s, cy - 0.28 * s) +
    polyD([cx - 0.12 * s, cy - 0.28 * s, cx - 0.12 * s, cy - 0.42 * s, cx + 0.12 * s, cy - 0.42 * s,
      cx + 0.12 * s, cy - 0.28 * s], false) +
    polyD([cx - 0.3 * s, cy - 0.28 * s, cx - 0.24 * s, cy + 0.44 * s, cx + 0.24 * s, cy + 0.44 * s,
      cx + 0.3 * s, cy - 0.28 * s], false) +
    lineD(cx - 0.09 * s, cy - 0.12 * s, cx - 0.09 * s, cy + 0.28 * s) +
    lineD(cx + 0.09 * s, cy - 0.12 * s, cx + 0.09 * s, cy + 0.28 * s)));
}

/**
 * 退格手势的气泡：固定宽高、只画矢量图标，选中项放大变强调色也不会换行 / 溢出（没有文字）。
 * 左格 = 清空（垃圾桶），右格 = 删光标前（|← 退格标签）。下滑恢复时同一块气泡改画「↶ 恢复」整格，
 * 过阈值铺强调底色、文字变强调色。配色取调色板：图标 text、强调 accentText、选中底 accentSoft、
 * 气泡底 key、描边 border。
 */
@Component
export struct BackspaceBubbleView {
  @Prop @Watch('redraw') choice: BackspaceBubble = BackspaceBubble.IDLE;
  palette: Palette = currentPalette();
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private ready: boolean = false;

  redraw(): void {
    if (!this.ready) {
      return;
    }
    const ctx = this.ctx;
    const p = this.palette;
    const dpr = vp2px(1);
    ctx.clearRect(0, 0, BUBBLE_W * dpr, BUBBLE_H * dpr);
    ctx.save();
    ctx.scale(dpr, dpr);
    const bg = new Path2D(roundedRectPathData(0.5, 0.5, BUBBLE_W - 1, BUBBLE_H - 1, BUBBLE_RADIUS));
    ctx.fillStyle = rgba(p.key);
    ctx.fill(bg);
    ctx.lineWidth = 1 / dpr;
    ctx.strokeStyle = rgba(p.border);
    ctx.stroke(bg);
    const innerR = BUBBLE_RADIUS - BUBBLE_INSET;
    if (this.choice === BackspaceBubble.RESTORE || this.choice === BackspaceBubble.RESTORE_ARMED) {
      const armed = this.choice === BackspaceBubble.RESTORE_ARMED;
      if (armed) {
        ctx.fillStyle = rgba(p.accentSoft);
        ctx.fill(new Path2D(roundedRectPathData(BUBBLE_INSET, BUBBLE_INSET, BUBBLE_W - 2 * BUBBLE_INSET,
          BUBBLE_H - 2 * BUBBLE_INSET, innerR)));
      }
      ctx.fillStyle = rgba(armed ? p.accentText : p.text);
      ctx.font = `${armed ? 'bold ' : ''}18vp sans-serif`;
      ctx.textAlign = 'center';
      ctx.textBaseline = 'middle';
      ctx.fillText(RESTORE_LABEL, BUBBLE_W / 2, BUBBLE_H / 2);
      ctx.restore();
      return;
    }
    const cy = BUBBLE_H / 2;
    const cells: boolean[] = [true, false];
    for (const all of cells) {
      const selected = this.choice === (all ? BackspaceBubble.ALL : BackspaceBubble.BEFORE);
      const left = BUBBLE_INSET + (all ? 0 : BUBBLE_CELL);
      const cx = left + BUBBLE_CELL / 2;
      if (selected) {
        ctx.fillStyle = rgba(p.accentSoft);
        ctx.fill(new Path2D(roundedRectPathData(left, BUBBLE_INSET, BUBBLE_CELL, BUBBLE_H - 2 * BUBBLE_INSET, innerR)));
      }
      const color = rgba(selected ? p.accentText : p.text);
      const scale = selected ? 1.25 : 1;
      if (all) {
        drawTrash(ctx, cx, cy, scale, color);
      } else {
        drawDeleteBefore(ctx, cx, cy, scale, color);
      }
    }
    ctx.restore();
  }

  build() {
    Canvas(this.ctx)
      .width(BUBBLE_W)
      .height(BUBBLE_H)
      .hitTestBehavior(HitTestMode.None)
      .onReady(() => {
        this.ready = true;
        this.redraw();
      })
  }
}

class TimeoutTimer implements BackspaceTimer {
  private id: number = -1;
  private fire: () => void;

  constructor(fire: () => void) {
    this.fire = fire;
  }

  schedule(delayMs: number): void {
    this.cancel();
    this.id = setTimeout((): void => {
      this.id = -1;
      this.fire();
    }, delayMs);
  }

  cancel(): void {
    if (this.id >= 0) {
      clearTimeout(this.id);
      this.id = -1;
    }
  }
}

/**
 * 面板里的退格键：单击、长按连删、左滑扩选、上滑弹「删光标前 | 清空」双选项气泡、下滑弹「恢复」气泡
 * （状态机在 BackspaceGestureMachine，这里只管计时、气泡、触摸接线）。
 *
 * 只跟踪按下的那一指（按 id）；该指抬起即结束手势。空闲时抬手触点已拖出按键范围（超过 8vp）
 * 按取消处理，和普通按钮一致。组件被摘下（面板切走）时取消手势并收起气泡。
 *
 * 气泡：安卓是 PopupWindow，能画到面板之外；鸿蒙面板内不能建子窗，所以画在本键的 overlay 里，
 * 受面板窗口范围限制——键在顶栏时，气泡向上伸出的部分要靠面板顶部的透明余量才露得出来。
 * 位置规则同安卓：下沿高出指尖 40，顶到窗口上沿停住；水平按窗口宽夹取；恢复气泡不跟手，停在键上方。
 *
 * face = 0 表示没有键面（顶栏里的退格钮）；否则画键帽（带键缝与按下色）。
 */
@Component
export struct BackspaceKey {
  listener: BackspaceGestureListener | null = null;
  palette: Palette = currentPalette();
  /** 图标色 */
  iconColor: number = 0xFF000000;
  /** 键面色，0 = 无键面 */
  face: number = 0;
  pressedFace: number = 0;
  /** 窗口宽（vp），气泡水平夹取用 */
  windowWidth: number = screenWidthVp();
  @State private pressed: boolean = false;
  @State private bubble: BackspaceBubble = BackspaceBubble.HIDDEN;
  @State private bubbleX: number = 0;
  @State private bubbleY: number = 0;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private ready: boolean = false;
  private machine: BackspaceGestureMachine | null = null;
  private timer: TimeoutTimer = new TimeoutTimer((): void => this.onTimer());
  private pointerId: number = -1;
  private keyW: number = 0;
  private keyH: number = 0;
  private globalX: number = 0;
  private globalY: number = 0;
  private fingerY: number = 0;

  aboutToDisappear(): void {
    this.pointerId = -1;
    this.pressed = false;
    if (this.machine !== null) {
      this.machine.cancel();
    }
    this.timer.cancel();
  }

  private bsListener(): BackspaceGestureListener {
    return this.listener !== null ? this.listener : new NoopBackspaceListener();
  }

  private onTimer(): void {
    const m = this.machine;
    if (m === null || !m.isPressed) {
      return;
    }
    PanelFeedback.tap();
    m.onTimer();
  }

  private ensureMachine(): BackspaceGestureMachine {
    if (this.machine === null) {
      // 坐标就是 vp，density 取 1：阈值（16 / 40 / 12 / 28）与安卓 dp 同值
      this.machine = new BackspaceGestureMachine(BackspaceConfig.forDensity(1), this.bsListener(), this.timer,
        (b: BackspaceBubble): void => this.onBubble(b));
    }
    return this.machine;
  }

  private restoring(b: BackspaceBubble): boolean {
    return b === BackspaceBubble.RESTORE || b === BackspaceBubble.RESTORE_ARMED;
  }

  /** 气泡状态变化：显隐 / 换内容；已显示时换选项给一下触觉 */
  private onBubble(b: BackspaceBubble): void {
    const wasShown = this.bubble !== BackspaceBubble.HIDDEN;
    this.bubble = b;
    if (b === BackspaceBubble.HIDDEN) {
      return;
    }
    this.placeBubble();
    if (wasShown && b !== BackspaceBubble.IDLE && b !== BackspaceBubble.RESTORE) {
      PanelFeedback.tap();
    }
  }

  /** 气泡相对本键左上角的位置 */
  private placeBubble(): void {
    const restoring = this.restoring(this.bubble);
    // 双选项：右格（删光标前）正对键中心，左格（清空）在它左边；恢复：整块居中对键
    let x = this.keyW / 2 - (restoring ? BUBBLE_W / 2 : BUBBLE_RIGHT_CENTER);
    const maxGlobal = Math.max(0, this.windowWidth - BUBBLE_W);
    x = Math.min(maxGlobal, Math.max(0, this.globalX + x)) - this.globalX;
    // 下沿高出指尖 40（手指约 40 高，再近就被遮住）；恢复气泡（手指往下走）不跟手，停在键上方
    let y = (restoring ? this.keyH / 2 : this.fingerY) - BUBBLE_H - BUBBLE_GAP;
    y = Math.max(-this.globalY, y);
    this.bubbleX = x;
    this.bubbleY = y;
  }

  /** 有键面时留键缝（同键盘上的键），无键面（顶栏）不留 */
  private faceMargin(): Margin {
    if (this.face === 0) {
      return { left: 0, right: 0, top: 0, bottom: 0 };
    }
    return {
      left: KeyboardDimens.KEY_GAP_DP,
      right: KeyboardDimens.KEY_GAP_DP,
      top: KeyboardDimens.keyGapVPx(1),
      bottom: KeyboardDimens.keyGapVPx(1),
    };
  }

  private release(x: number, y: number): void {
    this.pointerId = -1;
    this.pressed = false;
    const m = this.machine;
    if (m === null) {
      return;
    }
    const outside = x < -TOUCH_SLOP || y < -TOUCH_SLOP || x > this.keyW + TOUCH_SLOP || y > this.keyH + TOUCH_SLOP;
    if (outside && !m.isEngaged) {
      m.cancel();
    } else {
      m.up();
    }
  }

  private handleTouch(e: TouchEvent): void {
    e.stopPropagation();
    const changed: TouchObject = e.changedTouches[0];
    if (e.type === TouchType.Down) {
      if (this.pointerId >= 0) {
        return; // 已有一指按着，别的指不理
      }
      this.pointerId = changed.id;
      this.pressed = true;
      PanelFeedback.tap();
      this.fingerY = changed.y;
      const m = this.ensureMachine();
      this.bubble = BackspaceBubble.HIDDEN;
      m.down(changed.x, changed.y, this.bsListener().longPressDelayMs());
    } else if (e.type === TouchType.Move) {
      const m = this.machine;
      if (m === null || this.pointerId < 0) {
        return;
      }
      for (const t of e.touches) {
        if (t.id === this.pointerId) {
          this.fingerY = t.y;
          m.move(t.x, t.y);
          if (this.bubble !== BackspaceBubble.HIDDEN) {
            this.placeBubble();
          }
          break;
        }
      }
    } else if (e.type === TouchType.Up) {
      if (this.pointerId >= 0 && changed.id === this.pointerId) {
        this.release(changed.x, changed.y);
      }
    } else if (e.type === TouchType.Cancel) {
      this.pointerId = -1;
      this.pressed = false;
      if (this.machine !== null) {
        this.machine.cancel();
      }
    }
  }

  private redraw(): void {
    if (!this.ready) {
      return;
    }
    const dpr = vp2px(1);
    this.ctx.clearRect(0, 0, (ICON_BOX + 4) * dpr, (ICON_BOX + 4) * dpr);
    this.ctx.save();
    this.ctx.scale(dpr, dpr);
    drawBackspaceIcon(this.ctx, (ICON_BOX + 4) / 2, (ICON_BOX + 4) / 2, rgba(this.iconColor));
    this.ctx.restore();
  }

  @Builder
  bubbleOverlay() {
    if (this.bubble !== BackspaceBubble.HIDDEN) {
      BackspaceBubbleView({ choice: this.bubble, palette: this.palette })
    }
  }

  build() {
    Stack() {
      Stack() {
        Canvas(this.ctx)
          .width(ICON_BOX + 4)
          .height(ICON_BOX + 4)
          .hitTestBehavior(HitTestMode.None)
          .onReady(() => {
            this.ready = true;
            this.redraw();
          })
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.face === 0 ? Color.Transparent : (this.pressed ? this.pressedFace : this.face))
      .borderRadius(this.face === 0 ? 0 : KeyboardDimens.keyRadiusPx(1))
    }
    .width('100%')
    .height('100%')
    .padding(this.faceMargin())
    .zIndex(10)
    .accessibilityText('退格')
    .overlay(this.bubbleOverlay(), {
      align: Alignment.TopStart,
      offset: { x: this.bubbleX, y: this.bubbleY },
    })
    .onAreaChange((_o: Area, n: Area) => {
      this.keyW = Number(n.width);
      this.keyH = Number(n.height);
      this.globalX = Number(n.globalPosition.x);
      this.globalY = Number(n.globalPosition.y);
    })
    .onTouch((e: TouchEvent) => this.handleTouch(e))
  }
}

/** 没传监听时的占位：什么都不做（调用方应当总是传） */
class NoopBackspaceListener extends BackspaceGestureListener {
  onDelete(): void {
  }

  onSelect(_count: number): void {
  }

  onSelectionDelete(): void {
  }

  onDeleteBeforeCursor(): void {
  }

  onClearAll(): void {
  }
}

// ── 脚手架 ──────────────────────────────────────────────────────

/** 顶栏右侧的文字按钮 */
export class PanelAction {
  label: string;
  onClick: () => void;

  constructor(label: string, onClick: () => void) {
    this.label = label;
    this.onClick = onClick;
  }
}

/**
 * 面板脚手架：顶栏（左上角返回 + 标题）+ 内容区。
 *
 * 面板自带顶栏而不沿用上方的工具栏：面板打开则条区整个让位，面板自己接管那块高度，
 * 左上角就是唯一的返回入口。面板总高 = 条区高 + 键盘四行，正好等于让位前的整体高度，
 * 所以切换面板时 IME 窗口高度不变、键盘不跳。
 *
 * 顶栏：52 宽返回箭头、15fp 标题、右侧依次是文字按钮、可选退格键（接退格手势）、最右一枚可变文字的按钮（rightButton）。
 * 内容区用尾随闭包传入（所以脚手架只有 content 一个 BuilderParam）。
 */
@Component
export struct PanelScaffold {
  @Prop title: string = '';
  palette: Palette = currentPalette();
  onBack: () => void = (): void => {};
  rightActions: PanelAction[] = [];
  /** 给了则在顶栏右侧（rightActions 之后）加一枚退格键 */
  backspace: BackspaceGestureListener | null = null;
  windowWidth: number = screenWidthVp();
  @Prop panelHeight: number = PanelMetrics.panelHeight();
  @BuilderParam content: () => void = this.emptyBuilder;
  /** 顶栏最右的文字钮（要随状态改字的，如快捷面板的「编辑工具栏 / 完成」）；空串 = 不摆 */
  @Prop rightButton: string = '';
  onRightButton: () => void = (): void => {};
  @State private backPressed: boolean = false;

  @Builder
  emptyBuilder() {
  }

  build() {
    Column() {
      Row() {
        Stack() {
          PanelGlyphIcon({
            glyph: Glyph.BACK, tint: this.palette.text, boxSize: PanelMetrics.BACK_WIDTH * 0.5,
            iconAlpha: this.backPressed ? 140 / 255 : 1,
          })
        }
        .width(PanelMetrics.BACK_WIDTH)
        .height('100%')
        .accessibilityText('返回')
        .onTouch((e: TouchEvent) => {
          if (e.type === TouchType.Down) {
            this.backPressed = true;
          } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
            this.backPressed = false;
          }
        })
        .onClick(() => {
          PanelFeedback.tap();
          this.onBack();
        })

        Text(this.title)
          .fontSize(PanelMetrics.TITLE_SIZE)
          .fontColor(this.palette.text)
          .layoutWeight(1)
          .height('100%')
          .textAlign(TextAlign.Start)
          .maxLines(1)

        ForEach(this.rightActions, (a: PanelAction) => {
          Text(a.label)
            .fontSize(PanelMetrics.BUTTON_SIZE)
            .fontColor(this.palette.accent)
            .height('100%')
            .padding({ left: PanelMetrics.BUTTON_PAD, right: PanelMetrics.BUTTON_PAD })
            .onClick(() => {
              PanelFeedback.tap();
              a.onClick();
            })
        }, (a: PanelAction) => a.label)

        if (this.backspace !== null) {
          BackspaceKey({
            listener: this.backspace,
            palette: this.palette,
            iconColor: this.palette.accent,
            windowWidth: this.windowWidth,
          })
            .width(PanelMetrics.BACKSPACE_MIN_WIDTH)
            .height('100%')
        }

        if (this.rightButton.length > 0) {
          Text(this.rightButton)
            .fontSize(PanelMetrics.BUTTON_SIZE)
            .fontColor(this.palette.accent)
            .height('100%')
            .padding({ left: PanelMetrics.BUTTON_PAD, right: PanelMetrics.BUTTON_PAD })
            .onClick(() => {
              PanelFeedback.tap();
              this.onRightButton();
            })
        }
      }
      .width('100%')
      .height(PanelMetrics.barHeight())
      .alignItems(VerticalAlign.Center)
      .backgroundColor(this.palette.background)

      Column() {
        this.content()
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height(this.panelHeight)
    .backgroundColor(this.palette.background)
  }
}
