// 按键气泡的状态与几何（移植自安卓 keyboard/KeyPopupManager.kt，纯逻辑）。
//
// 安卓用 PopupWindow（关裁剪）把气泡画到键盘窗口以外；鸿蒙面板内不能建子窗（docs/architecture.md §3），
// 气泡改由覆盖层组件 KeyboardPopupLayer 画在面板窗口内：面板顶部留一条透明余量，覆盖层铺满
// 「余量 + 条区 + 键区」。本模块只算「画在哪、选中哪项」，坐标一律是**键区（KeyboardView）坐标**，
// 单位 vp（安卓 dp 同值）；覆盖层按两者的相对位置平移后绘制。
//
// 与安卓的差异：
// - 安卓按窗口坐标、钳在窗口上沿（y ≥ 0）；这里钳在覆盖层上沿（minY，键区坐标里是负数）。
// - 竖排菜单「上方放不下就收行高」的空间：安卓是屏幕上沿往下 40dp 之下，这里是覆盖层上沿之下。

/** 浮点矩形（安卓 RectF） */
export class RectF {
  left: number;
  top: number;
  right: number;
  bottom: number;

  constructor(left: number, top: number, right: number, bottom: number) {
    this.left = left;
    this.top = top;
    this.right = right;
    this.bottom = bottom;
  }

  get width(): number {
    return this.right - this.left;
  }

  get height(): number {
    return this.bottom - this.top;
  }

  get centerX(): number {
    return (this.left + this.right) / 2;
  }

  get centerY(): number {
    return (this.top + this.bottom) / 2;
  }

  contains(x: number, y: number): boolean {
    return this.left < this.right && this.top < this.bottom &&
      x >= this.left && x < this.right && y >= this.top && y < this.bottom;
  }

  copy(): RectF {
    return new RectF(this.left, this.top, this.right, this.bottom);
  }
}

/** Kotlin coerceIn（区间为空时不抛，取下限：安卓那几处 max 已先与 min 取过大值） */
export function clampNum(v: number, min: number, max: number): number {
  if (max < min) {
    return min;
  }
  return v < min ? min : (v > max ? max : v);
}

/** Kotlin Float.toInt()：向零取整 */
function toInt(v: number): number {
  return Math.trunc(v);
}

/** [selectedIndex] 的「已取消」哨兵：字符气泡被手指下滑出键位 */
const CANCELLED = -1;

/** 上滑气泡下沿高出指尖多少（vp）：手指高约 40，再近就被遮住 */
export const SWIPE_BUBBLE_GAP_VP = 40;

/** 气泡内容四周的留白（vp）：选中项的圆角底画在留白里面，不顶出气泡的圆角 */
export const BUBBLE_INSET_VP = 3;

/** 气泡被屏幕夹偏时，手指移过这么远才改按真实位置选（vp） */
const POPUP_MOVE_SLOP_VP = 8;

/** 气泡外圈圆角（vp）；选中项底的圆角 = 它减去留白，两道圆弧同心 */
export const BUBBLE_RADIUS_VP = 14;

/** 气泡离键位上沿的空隙（vp） */
const ABOVE_GAP_VP = 8;

/** 按下预览气泡 */
export const PREVIEW_W_VP = 52;
export const PREVIEW_H_VP = 56;
export const PREVIEW_TEXT_FP = 26;

/** 长按字符气泡：格高、格宽上限、字号 */
export const POPUP_ITEM_H_VP = 52;
const POPUP_ITEM_W_VP = 44;
export const POPUP_TEXT_FP = 22;

/** 竖排菜单：左右内边距、最小宽、行高范围、字号 */
export const MENU_PAD_VP = 16;
const MENU_MIN_W_VP = 120;
const MENU_ROW_MIN_VP = 32;
const MENU_ROW_MAX_VP = 44;
export const MENU_TEXT_FP = 16;

/** 上滑气泡：高、最小宽、字号（未上膛 / 上膛） */
export const SWIPE_BUBBLE_H_VP = 58;
const SWIPE_BUBBLE_MIN_W_VP = 52;
export const SWIPE_TEXT_FP = 24;
export const SWIPE_TEXT_ARMED_FP = 30;

/** 退格双选项 / 恢复气泡（安卓 BackspaceGesture 的常量） */
export const BS_BUBBLE_GAP_VP = 40;
export const BS_INSET_VP = 3;
export const BS_CELL_VP = 52;
export const BS_CELL_H_VP = 56;
export const BS_RADIUS_VP = 14;
export const BS_RESTORE_TEXT_FP = 18;
export const BS_RESTORE_LABEL = '↶ 恢复';

/** 上滑选中阈值（vp），同 KeyboardDimens.SWIPE_THRESHOLD_DP */
const SWIPE_THRESHOLD_VP = 40;

/**
 * 气泡最高能伸出键区顶行上沿多少（vp）：手指在顶行最上沿按下、上滑到刚过选中阈值时，
 * 跟手的气泡（退格双选项气泡比上滑副字符气泡高 4vp）上沿所在。再往上滑气泡就贴着覆盖层上沿停住。
 * 服务据此设面板顶部的透明余量（见 popupMarginVp）。
 */
export const KEY_POPUP_EXTENT_VP: number = Math.max(
  SWIPE_THRESHOLD_VP + SWIPE_BUBBLE_GAP_VP + SWIPE_BUBBLE_H_VP,
  SWIPE_THRESHOLD_VP + BS_BUBBLE_GAP_VP + BS_CELL_H_VP + 2 * BS_INSET_VP,
);

/**
 * 面板顶部透明余量（vp）：键区上方已有条区（高 barHeightVp）可供气泡伸入，余量只补不够的部分。
 * 面板热区（portraitInputRegion）不含这条余量，避让线（portraitAvoidY）= 余量。
 */
export function popupMarginVp(barHeightVp: number): number {
  return Math.max(0, KEY_POPUP_EXTENT_VP - barHeightVp);
}

export enum PopupKind {
  NONE = 0,
  /** 长按字符气泡（横排，横移选择） */
  CHARS = 1,
  /** 功能键长按的竖排菜单 */
  MENU = 2,
}

/** 一块气泡的外框（键区坐标） */
export class BubbleBox {
  x: number;
  y: number;
  w: number;
  h: number;

  constructor(x: number, y: number, w: number, h: number) {
    this.x = x;
    this.y = y;
    this.w = w;
    this.h = h;
  }
}

export class PreviewBubble {
  box: BubbleBox;
  label: string;

  constructor(box: BubbleBox, label: string) {
    this.box = box;
    this.label = label;
  }
}

export class SwipeBubble {
  box: BubbleBox;
  label: string;
  armed: boolean = false;

  constructor(box: BubbleBox, label: string) {
    this.box = box;
    this.label = label;
  }
}

/** 测量文字宽度（vp）：字号 fp；由 UI 层注入（纯逻辑里没有字体） */
export type TextMeasurer = (text: string, sizeFp: number) => number;

/** 竖排菜单弹出时的回调：各项标签与行中线的 y（键区坐标）；安卓打 WindMenu 日志供 e2e 按文字选项 */
export type MenuShownHook = (labels: string[], centersY: number[]) => void;

export class KeyPopupState {
  /** 键区宽度（安卓 anchor.width） */
  anchorWidth: number = 0;
  /** 覆盖层上沿在键区坐标里的 y（≤ 0）：气泡最高只能到这里 */
  minY: number = 0;

  preview: PreviewBubble | null = null;
  swipe: SwipeBubble | null = null;

  kind: PopupKind = PopupKind.NONE;
  /** 字符气泡 / 菜单的外框（含留白） */
  box: BubbleBox = new BubbleBox(0, 0, 0, 0);
  items: string[] = [];
  selectedIndex: number = 0;
  /** 字符气泡每格宽 */
  itemWidth: number = 0;
  /** 菜单行高；0 = 当前是横排字符气泡 */
  menuRowH: number = 0;
  /** 菜单第一行上沿 */
  menuTop: number = 0;

  private measure: TextMeasurer;
  private menuHook: MenuShownHook | null;
  private popupLeft: number = 0;
  private popupInitial: number = 0;
  private popupAnchorX: number = 0;
  private popupClamped: boolean = false;
  private popupMoved: boolean = false;
  private popupKeyBottom: number = 0;
  private menuInitial: number = 0;

  constructor(measure: TextMeasurer, menuHook: MenuShownHook | null = null) {
    this.measure = measure;
    this.menuHook = menuHook;
  }

  get isPopupShown(): boolean {
    return this.kind !== PopupKind.NONE;
  }

  // ── 预览气泡 ─────────────────────────────────────────────────

  showPreview(keyRect: RectF, label: string): void {
    this.dismissPreview();
    this.preview = new PreviewBubble(this.positionAbove(keyRect, PREVIEW_W_VP, PREVIEW_H_VP), label);
  }

  dismissPreview(): void {
    this.preview = null;
  }

  // ── 长按选择气泡 ─────────────────────────────────────────────

  /** initial 非 0 时气泡把该项摆在键中心正上方，选中也按手指相对键中心的横移算（边缘键被挤偏也不乱跳） */
  showPopup(keyRect: RectF, chars: string[], initial: number = 0): void {
    this.dismissAll();
    if (chars.length === 0) {
      return;
    }
    const h = POPUP_ITEM_H_VP;
    const inset = BUBBLE_INSET_VP;
    // 项多（九宫格 7 / 9 键：PQRS 7 pqrs）时整条不能宽过键盘，每格收窄到放得下为止
    this.itemWidth = Math.max(1, Math.min(POPUP_ITEM_W_VP, toInt((this.anchorWidth - 2 * inset) / chars.length)));
    const w = this.itemWidth * chars.length + 2 * inset;
    const pos = this.positionAbove(keyRect, w, h + 2 * inset);
    const start = clampNum(initial, 0, chars.length - 1);
    if (start !== 0) {
      const want = toInt(keyRect.centerX - inset - this.itemWidth * (start + 0.5));
      pos.x = clampNum(want, 0, Math.max(0, this.anchorWidth - w));
      // q / p 一类边缘键：气泡被夹偏，不再对着键中心，改按各格的真实位置命中
      this.popupClamped = pos.x !== want;
    }
    this.popupLeft = pos.x + inset;
    this.popupInitial = start;
    this.popupMoved = false;
    this.popupAnchorX = keyRect.centerX;
    this.popupKeyBottom = keyRect.bottom;
    this.selectedIndex = start;
    this.items = chars;
    this.menuRowH = 0;
    this.box = pos;
    this.kind = PopupKind.CHARS;
  }

  /**
   * 长按功能键的竖排菜单（如中英键：各方案 + 切换输入法）。从键位上方往上排，左沿对齐键位，
   * 手指上移逐项选中、抬手定；初始高亮 selected（当前状态）。
   *
   * 竖排而不是横排：方案名长短不一、个数不定，横排一多就得缩字号挤成一行；中英键又在
   * 底栏靠边，横条大半伸到手指够不着的另一侧。竖排时手指只管上下，离键最近的是最后一项。
   */
  showMenu(keyRect: RectF, labels: string[], selected: number): void {
    this.dismissAll();
    if (labels.length === 0) {
      return;
    }
    const pad = MENU_PAD_VP;
    let maxText = 0;
    for (const l of labels) {
      maxText = Math.max(maxText, toInt(this.measure(l, MENU_TEXT_FP)));
    }
    const w = Math.min(Math.max(MENU_MIN_W_VP, maxText + 2 * pad), this.anchorWidth);
    const inset = BUBBLE_INSET_VP;
    // 方案多、上方放不下时行高往下收（不低于 32），条整个仍在覆盖层内
    const room = keyRect.top - this.minY - ABOVE_GAP_VP - 2 * inset;
    const rowH = toInt(clampNum(room / labels.length, MENU_ROW_MIN_VP, MENU_ROW_MAX_VP));
    const h = rowH * labels.length + 2 * inset;
    const x = clampNum(toInt(keyRect.left), 0, this.anchorWidth - w - 2 * inset);
    const y = toInt(keyRect.top - h - ABOVE_GAP_VP);
    this.menuTop = y + inset;
    this.menuRowH = rowH;
    this.items = labels;
    this.selectedIndex = clampNum(selected, 0, labels.length - 1);
    this.menuInitial = this.selectedIndex;
    this.box = new BubbleBox(x, y, w + 2 * inset, h);
    this.kind = PopupKind.MENU;
    if (this.menuHook !== null) {
      const centers: number[] = [];
      for (let i = 0; i < labels.length; i++) {
        centers.push(this.menuTop + rowH * i + rowH / 2);
      }
      this.menuHook(labels, centers);
    }
  }

  /** 手指位置（键区坐标）更新选中项：字符气泡看横向，竖排菜单看纵向 */
  updatePopupSelection(x: number, y: number): void {
    if (this.items.length === 0) {
      return;
    }
    const n = this.items.length;
    if (this.menuRowH === 0 && y > this.popupKeyBottom) {
      // 字符气泡：手指往下滑出键位即取消（与系统键盘一致），抬手不上屏也不补单击
      this.selectedIndex = CANCELLED;
    } else if (this.menuRowH > 0) {
      // 手指还在菜单下沿以下（键位上）：不算选了哪项，保持初始项——抬手即作罢。
      // 否则一按住往旁边蹭一下，就会落到离键最近的最后一项（切换输入法）上
      const bottom = this.menuTop + this.menuRowH * n;
      this.selectedIndex = y >= bottom ? this.menuInitial
        : clampNum(toInt((y - this.menuTop) / this.menuRowH), 0, n - 1);
    } else if (this.popupInitial !== 0 && this.popupClamped) {
      // 手指先离开按下点一小段才开始按真实位置选，免得刚长按出气泡、指尖微颤就跳项
      if (!this.popupMoved && Math.abs(x - this.popupAnchorX) < POPUP_MOVE_SLOP_VP) {
        this.selectedIndex = this.popupInitial;
      } else {
        this.popupMoved = true;
        this.selectedIndex = clampNum(toInt((x - this.popupLeft) / this.itemWidth), 0, n - 1);
      }
    } else if (this.popupInitial !== 0) {
      this.selectedIndex = clampNum(
        this.popupInitial + Math.floor(toInt(x - this.popupAnchorX + this.itemWidth / 2) / this.itemWidth), 0, n - 1);
    } else {
      this.selectedIndex = clampNum(toInt((x - this.popupLeft) / this.itemWidth), 0, n - 1);
    }
  }

  /** 当前选中项**下标**；未弹出返回 null。调用方按下标映回自己的字符表（气泡里显示的可能是换过形态的） */
  popupSelectedIndex(): number | null {
    return this.items.length === 0 || this.selectedIndex === CANCELLED ? null : this.selectedIndex;
  }

  dismissPopup(): void {
    this.kind = PopupKind.NONE;
    this.items = [];
    this.menuRowH = 0;
    this.popupInitial = 0;
    this.popupClamped = false;
  }

  // ── 上滑一体式气泡 ───────────────────────────────────────────

  /**
   * 上滑副字符的气泡：只放副字符，悬在**手指上方**（下沿高出指尖 SWIPE_BUBBLE_GAP_VP），
   * 滑到阈值时指尖仍在气泡下方。上滑过阈值时副字符放大变强调色（setSwipeArmed）。
   * main 只给调用方对照用，不画。
   */
  showSwipeBubble(keyRect: RectF, main: string, swipe: string, fingerY: number): void {
    this.dismissAll();
    const w = toInt(Math.max(keyRect.width, SWIPE_BUBBLE_MIN_W_VP));
    const x = clampNum(toInt(keyRect.centerX - w / 2), 0, this.anchorWidth - w);
    this.swipe = new SwipeBubble(new BubbleBox(x, this.swipeY(fingerY), w, SWIPE_BUBBLE_H_VP), swipe);
  }

  /** 手指上滑途中气泡跟着指尖走，始终悬在手指上方；顶到覆盖层上沿就停住 */
  moveSwipeBubble(fingerY: number): void {
    if (this.swipe !== null) {
      this.swipe.box.y = this.swipeY(fingerY);
    }
  }

  setSwipeArmed(armed: boolean): void {
    if (this.swipe !== null) {
      this.swipe.armed = armed;
    }
  }

  private swipeY(fingerY: number): number {
    return Math.max(this.minY, toInt(fingerY - SWIPE_BUBBLE_H_VP - SWIPE_BUBBLE_GAP_VP));
  }

  dismissAll(): void {
    this.dismissPreview();
    this.dismissPopup();
    this.swipe = null;
  }

  /** 气泡置于键位上方居中，水平钳制在键区范围内 */
  private positionAbove(keyRect: RectF, w: number, h: number): BubbleBox {
    const x = clampNum(toInt(keyRect.centerX - w / 2), 0, Math.max(0, this.anchorWidth - w));
    const y = Math.max(this.minY, toInt(keyRect.top - h - ABOVE_GAP_VP));
    return new BubbleBox(x, y, w, h);
  }
}
