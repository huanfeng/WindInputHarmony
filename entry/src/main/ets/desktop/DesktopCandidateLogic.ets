// 电脑形态候选窗的纯逻辑（host 上可测）：何时用候选窗、渲染参数怎么拼、窗口放哪。
import { CandidateOpt, CandidateRenderOpts } from './CandidateRenderOpts';

/** deviceInfo.deviceType 里电脑形态的取值（鸿蒙 PC 与二合一都报它） */
export const DESKTOP_DEVICE_TYPE = '2in1';

/** 候选窗与光标之间的间隙（px） */
export const CURSOR_GAP_PX = 4;

/** 光标位置（px）：x = 光标左缘，bottom = 光标底边，height = 光标高 */
export class CursorRect {
  x: number;
  bottom: number;
  height: number;

  constructor(x: number, bottom: number, height: number) {
    this.x = x;
    this.bottom = bottom;
    this.height = height;
  }

  get top(): number {
    return this.bottom - this.height;
  }
}

/** 窗口位置：左上角（px），above = 放在光标上方（渲染要用上方专属布局） */
export class WindowPlace {
  x: number;
  y: number;
  above: boolean;

  constructor(x: number, y: number, above: boolean) {
    this.x = x;
    this.y = y;
    this.above = above;
  }
}

/**
 * 同电脑版：默认放光标下方，下方放不下且上方放得下就翻到上方；横向贴着光标左缘，超出屏幕右缘时左移，
 * 不越过左缘。
 */
export function placeWindow(cursor: CursorRect, w: number, h: number, screenW: number, screenH: number): WindowPlace {
  let y = cursor.bottom + CURSOR_GAP_PX;
  let above = false;
  if (y + h > screenH) {
    const up = cursor.top - CURSOR_GAP_PX - h;
    if (up >= 0) {
      y = up;
      above = true;
    } else {
      y = Math.max(0, screenH - h);
    }
  }
  const x = Math.max(0, Math.min(cursor.x, screenW - w));
  return new WindowPlace(Math.round(x), Math.round(y), above);
}

/** 翻页器的命中 tag（同电脑版 wind_ui_types::HOVER_PAGE_PREV / NEXT） */
export const PAGE_PREV_TAG = 100000;
export const PAGE_NEXT_TAG = 100001;

/** 一块命中矩形（px，候选窗位图坐标）：tag = 候选页内序号，或翻页 tag */
export class HitBox {
  tag: number;
  x: number;
  y: number;
  w: number;
  h: number;

  constructor(tag: number, x: number, y: number, w: number, h: number) {
    this.tag = tag;
    this.x = x;
    this.y = y;
    this.w = w;
    this.h = h;
  }
}

/** 点 (x, y)（px）落在哪块：回 tag，都不在回 -1。矩形左上闭、右下开 */
export function hitAt(hits: HitBox[], x: number, y: number): number {
  for (const b of hits) {
    if (x >= b.x && x < b.x + b.w && y >= b.y && y < b.y + b.h) {
      return b.tag;
    }
  }
  return -1;
}

/**
 * 右键菜单的摆放（px）。面板不能开子窗口，菜单只能画在候选窗面板里：面板临时扩成「位图 ∪ 菜单」，
 * 位图与菜单在面板里各自偏移。菜单默认贴所点候选下方、左缘对齐；下方出屏翻到候选上方，右边出屏往左挪。
 */
export class MenuPlace {
  panelX: number = 0;
  panelY: number = 0;
  panelW: number = 0;
  panelH: number = 0;
  bitmapX: number = 0;
  bitmapY: number = 0;
  menuX: number = 0;
  menuY: number = 0;
}

export function menuLayout(winX: number, winY: number, winW: number, winH: number, item: HitBox,
  menuW: number, menuH: number, screenW: number, screenH: number): MenuPlace {
  let mx = winX + item.x;
  let my = winY + item.y + item.h;
  if (my + menuH > screenH) {
    my = Math.max(0, winY + item.y - menuH);
  }
  mx = Math.max(0, Math.min(mx, screenW - menuW));
  const x0 = Math.min(winX, mx);
  const y0 = Math.min(winY, my);
  const x1 = Math.max(winX + winW, mx + menuW);
  const y1 = Math.max(winY + winH, my + menuH);
  const p = new MenuPlace();
  p.panelX = Math.round(x0);
  p.panelY = Math.round(y0);
  p.panelW = Math.round(x1 - x0);
  p.panelH = Math.round(y1 - y0);
  p.bitmapX = Math.round(winX - x0);
  p.bitmapY = Math.round(winY - y0);
  p.menuX = Math.round(mx - x0);
  p.menuY = Math.round(my - y0);
  return p;
}

/** 一页候选（核心 pageCandidates 的投影） */
export class PageCandidates {
  items: string[];
  comments: string[];

  constructor(items: string[], comments: string[]) {
    this.items = items;
    this.comments = comments;
  }
}

/** 候选帧里画候选窗要的字段（核心推送帧的投影） */
export class DesktopFrame {
  preedit: string = '';
  /** preedit 内的字节偏移 */
  caret: number = 0;
  modeLabel: string = '';
  /** 页内选中下标 */
  selected: number = 0;
  page: number = 1;
  totalPages: number = 1;
}

/** 候选窗外观选项：电脑版同名配置（ui.candidate.* / ui.font.*） */
export class DesktopLook {
  vertical: boolean = false;
  dark: boolean = false;
  scale: number = 1;
  fontSize: number = 0;
  fontFamily: string = '';
  fontWeight: number = 0;
}

/** hover：鼠标悬停的 tag（-1 = 无）；渲染参数只收候选序号，翻页器的悬停不传 */
export function renderOpts(frame: DesktopFrame, page: PageCandidates, look: DesktopLook,
  above: boolean, hover: number = -1): CandidateRenderOpts {
  const o = new CandidateRenderOpts();
  o.hover = hover >= 0 && hover < page.items.length ? hover : -1;
  o.preedit = frame.preedit;
  o.caret = frame.caret;
  o.mode_label = frame.modeLabel;
  o.selected = frame.selected;
  o.page = frame.page;
  o.total_pages = Math.max(1, frame.totalPages);
  const cands: CandidateOpt[] = [];
  for (let i = 0; i < page.items.length; i++) {
    cands.push(new CandidateOpt(page.items[i], i < page.comments.length ? page.comments[i] : ''));
  }
  o.candidates = cands;
  o.vertical = look.vertical;
  o.dark = look.dark;
  o.scale = look.scale;
  o.font_size = look.fontSize;
  o.font_family = look.fontFamily;
  o.font_weight = look.fontWeight;
  o.above = above;
  return o;
}

/** 有东西可画：在组字（有编码）或有候选（联想） */
export function hasContent(frame: DesktopFrame, page: PageCandidates): boolean {
  return frame.preedit.length > 0 || page.items.length > 0;
}
