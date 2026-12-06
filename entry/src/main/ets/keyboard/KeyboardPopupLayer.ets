// 键盘气泡覆盖层：按键预览、长按字符气泡、功能键竖排菜单、上滑副字符气泡、退格双选项 / 恢复气泡
// （移植自安卓 keyboard/KeyPopupManager.kt 与 BackspaceGesture.kt 的 BubbleView 的绘制部分）。
//
// 安卓这些都是 PopupWindow，能画到键盘窗口上沿以外；鸿蒙面板内不能建子窗（docs/architecture.md §3），
// 改为本组件：一块铺满整块面板（顶部透明余量 + 条区 + 键区）的 Canvas，叠在最上层、不接触摸
// （HitTestMode.None，触摸穿给下面的条区与键区）。气泡状态在与 KeyboardView 共享的 KeyboardModel 里，
// 坐标是键区坐标，这里按两组件的相对位置（model.overlayDx / overlayDy）平移后画。
//
// 用法：Stack { Column { 余量; 条区; KeyboardView({ model: m }) }; KeyboardPopupLayer({ model: m }) }
// 注意：调用处给本组件设了尺寸等属性时 ArkUI 会包一层节点，它缺省（HitTestMode.Default）会挡住下面的
// 兄弟节点（实测键区收不到触摸），所以调用处必须再加 .hitTestBehavior(HitTestMode.None)。
import { BackspaceBubble } from './BackspaceGestureMachine';
import { BackspaceBubbleState } from './BackspaceGesture';
import { KeyboardModel } from './KeyboardModel';
import {
  BS_CELL_VP, BS_INSET_VP, BS_RADIUS_VP, BS_RESTORE_LABEL, BS_RESTORE_TEXT_FP, BUBBLE_INSET_VP, BUBBLE_RADIUS_VP,
  BubbleBox, KeyPopupState, MENU_PAD_VP, MENU_TEXT_FP, POPUP_ITEM_H_VP, POPUP_TEXT_FP, PREVIEW_TEXT_FP, PopupKind,
  SWIPE_TEXT_ARMED_FP, SWIPE_TEXT_FP,
} from './KeyPopupState';
import { Palette } from './Palette';
import { cssColor, drawDeleteBefore, drawTrash } from './KeyIcons';
import { drawCentered, fillRoundRect, roundRectPath, setFont } from './KeyboardView';

/** 气泡底：圆角 14、1vp 描边（安卓 bubbleBackground） */
function bubbleBackground(ctx: CanvasRenderingContext2D, b: BubbleBox, dx: number, dy: number, fill: number,
  border: number, radius: number): void {
  fillRoundRect(ctx, b.x + dx, b.y + dy, b.x + dx + b.w, b.y + dy + b.h, radius, fill);
  roundRectPath(ctx, b.x + dx + 0.5, b.y + dy + 0.5, b.x + dx + b.w - 0.5, b.y + dy + b.h - 0.5, radius);
  ctx.strokeStyle = cssColor(border);
  ctx.lineWidth = 1;
  ctx.stroke();
}

/** 画按键气泡（预览 / 字符气泡 / 竖排菜单 / 上滑气泡）；dx、dy 为键区在画布里的位置 */
export function drawKeyPopups(ctx: CanvasRenderingContext2D, s: KeyPopupState, p: Palette, dx: number,
  dy: number): void {
  const pv = s.preview;
  if (pv !== null) {
    bubbleBackground(ctx, pv.box, dx, dy, p.popupBackground, p.popupBorder, BUBBLE_RADIUS_VP);
    drawCentered(ctx, pv.label, pv.box.x + dx + pv.box.w / 2, pv.box.y + dy + pv.box.h / 2, PREVIEW_TEXT_FP,
      p.popupText);
  }
  const selRadius = BUBBLE_RADIUS_VP - BUBBLE_INSET_VP;
  if (s.kind === PopupKind.CHARS) {
    bubbleBackground(ctx, s.box, dx, dy, p.popupBackground, p.popupBorder, BUBBLE_RADIUS_VP);
    const top = s.box.y + dy + BUBBLE_INSET_VP;
    for (let i = 0; i < s.items.length; i++) {
      const left = s.box.x + dx + BUBBLE_INSET_VP + i * s.itemWidth;
      const selected = i === s.selectedIndex;
      if (selected) {
        fillRoundRect(ctx, left, top, left + s.itemWidth, top + POPUP_ITEM_H_VP, selRadius, p.popupSelected);
      }
      drawCentered(ctx, s.items[i], left + s.itemWidth / 2, top + POPUP_ITEM_H_VP / 2, POPUP_TEXT_FP,
        selected ? p.accentText : p.popupText);
    }
  } else if (s.kind === PopupKind.MENU) {
    bubbleBackground(ctx, s.box, dx, dy, p.popupBackground, p.popupBorder, BUBBLE_RADIUS_VP);
    const left = s.box.x + dx + BUBBLE_INSET_VP;
    const right = s.box.x + dx + s.box.w - BUBBLE_INSET_VP;
    for (let i = 0; i < s.items.length; i++) {
      const top = s.menuTop + dy + i * s.menuRowH;
      const selected = i === s.selectedIndex;
      if (selected) {
        fillRoundRect(ctx, left, top, right, top + s.menuRowH, selRadius, p.popupSelected);
      }
      // 单行、左对齐、竖向居中；放不下的截掉（安卓 maxLines = 1）
      ctx.save();
      ctx.beginPath();
      ctx.rect(left, top, right - left, s.menuRowH);
      ctx.clip();
      setFont(ctx, MENU_TEXT_FP);
      ctx.textAlign = 'left';
      ctx.textBaseline = 'alphabetic';
      ctx.fillStyle = cssColor(selected ? p.accentText : p.popupText);
      const m = ctx.measureText(s.items[i]);
      const baseline = top + s.menuRowH / 2 + (m.fontBoundingBoxAscent - m.fontBoundingBoxDescent) / 2;
      ctx.fillText(s.items[i], left + MENU_PAD_VP, baseline);
      ctx.restore();
    }
  }
  const sw = s.swipe;
  if (sw !== null) {
    bubbleBackground(ctx, sw.box, dx, dy, p.popupBackground, p.popupBorder, BUBBLE_RADIUS_VP);
    drawCentered(ctx, sw.label, sw.box.x + dx + sw.box.w / 2, sw.box.y + dy + sw.box.h / 2,
      sw.armed ? SWIPE_TEXT_ARMED_FP : SWIPE_TEXT_FP, sw.armed ? p.accentText : p.popupText, sw.armed);
  }
}

/**
 * 退格双选项 / 恢复气泡：固定宽高、只画矢量图标，选中项放大变强调色也不会换行 / 溢出。
 * 左格 = 清空（垃圾桶），右格 = 删光标前（|← 退格标签）。下滑恢复时同一块气泡改画「↶ 恢复」整格，
 * 过阈值铺强调底色、文字变强调色。配色同安卓 BackspaceGesture.Style.fromPalette。
 * 面板里的退格键（表情 / 符号 / 编辑面板）在各自的覆盖层上也调它。
 */
export function drawBackspaceBubble(ctx: CanvasRenderingContext2D, b: BackspaceBubbleState, p: Palette, dx: number,
  dy: number): void {
  if (!b.visible) {
    return;
  }
  const box = b.box;
  bubbleBackground(ctx, box, dx, dy, p.key, p.border, BS_RADIUS_VP);
  const x0 = box.x + dx;
  const y0 = box.y + dy;
  const r = BS_RADIUS_VP - BS_INSET_VP;
  if (b.restoring) {
    const armed = b.choice === BackspaceBubble.RESTORE_ARMED;
    if (armed) {
      fillRoundRect(ctx, x0 + BS_INSET_VP, y0 + BS_INSET_VP, x0 + box.w - BS_INSET_VP, y0 + box.h - BS_INSET_VP, r,
        p.accentSoft);
    }
    drawCentered(ctx, BS_RESTORE_LABEL, x0 + box.w / 2, y0 + box.h / 2, BS_RESTORE_TEXT_FP,
      armed ? p.accentText : p.text, armed);
    return;
  }
  const cy = y0 + box.h / 2;
  const alls: boolean[] = [true, false];
  for (const all of alls) {
    const selected = b.choice === (all ? BackspaceBubble.ALL : BackspaceBubble.BEFORE);
    const left = x0 + BS_INSET_VP + (all ? 0 : BS_CELL_VP);
    const cx = left + BS_CELL_VP / 2;
    if (selected) {
      fillRoundRect(ctx, left, y0 + BS_INSET_VP, left + BS_CELL_VP, y0 + box.h - BS_INSET_VP, r, p.accentSoft);
    }
    const color = selected ? p.accentText : p.text;
    const scale = selected ? 1.25 : 1;
    if (all) {
      drawTrash(ctx, cx, cy, scale, color);
    } else {
      drawDeleteBefore(ctx, cx, cy, scale, color);
    }
  }
}

@Component
export struct KeyboardPopupLayer {
  model: KeyboardModel = new KeyboardModel();
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private ready: boolean = false;
  private drawQueued: boolean = false;
  private w: number = 0;
  private h: number = 0;
  private redrawFn: () => void = (): void => this.requestDraw();

  aboutToAppear(): void {
    this.model.addRedraw(this.redrawFn);
  }

  aboutToDisappear(): void {
    this.model.removeRedraw(this.redrawFn);
  }

  private requestDraw(): void {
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
      .height('100%')
      .hitTestBehavior(HitTestMode.None)
      .onReady((): void => {
        this.ready = true;
        this.draw();
      })
      .onAreaChange((oldValue: Area, newValue: Area): void => {
        this.w = newValue.width as number;
        this.h = newValue.height as number;
        this.model.setOverlayArea(newValue.globalPosition.x as number, newValue.globalPosition.y as number);
      })
  }

  private draw(): void {
    if (!this.ready) {
      return;
    }
    const ctx = this.ctx;
    const m = this.model;
    ctx.clearRect(0, 0, this.w, this.h);
    drawKeyPopups(ctx, m.popup, m.palette, m.overlayDx, m.overlayDy);
    drawBackspaceBubble(ctx, m.backspaceGesture.bubble, m.palette, m.overlayDx, m.overlayDy);
  }
}
