// 候选长按提示卡 / 操作菜单的模型（对应安卓 keyboard/CandidateMenuPopup 被服务调用的方法）。
//
// 面板里不能建子窗（见 docs/architecture.md §3），卡片画在面板窗口内的覆盖层上
// （CandidatePopupLayer），点卡外只收起、不落到键上。菜单项与文案来自核心，这里只管画；
// 「复制」由宿主处理（onCopy / 菜单项 action == 'copy'）。
import type { CandidateMenuItemInfo, CandidateTooltipInfo } from 'libwind_harmony.so';
import { buildTooltipRows, canShowTooltip, TooltipRow } from './PopupLogic';
import { ZiGenFonts } from './ZiGenFonts';

/** 菜单里的一格（安卓 core.CandidateMenuEntry；current = 当前项，强调色底 + 粗字，方案选择卡片用） */
export class PopupMenuItem {
  label: string;
  action: string;
  enabled: boolean;
  current: boolean;

  constructor(label: string, action: string, enabled: boolean, current: boolean = false) {
    this.label = label;
    this.action = action;
    this.enabled = enabled;
    this.current = current;
  }

  /** 核心给的菜单项（核心没有 current 概念） */
  static fromCore(info: CandidateMenuItemInfo): PopupMenuItem {
    return new PopupMenuItem(info.label, info.action, info.enabled, false);
  }
}

export enum PopupMode {
  NONE = 0,
  TOOLTIP = 1,
  MENU = 2,
}

@Observed
export class CandidatePopupModel {
  mode: PopupMode = PopupMode.NONE;
  title: string = '';
  rows: TooltipRow[] = [];
  items: PopupMenuItem[] = [];
  /** 提示卡右上的「更多操作 ›」是否给 */
  hasMore: boolean = false;

  /** 这张提示卡里字根用的字体注册名；空串 = 没有字根或字体不可用 */
  ziFamily: string = '';
  readonly ziFonts: ZiGenFonts = new ZiGenFonts();

  /** 卡片 / 菜单收起时回调（含点外面、点项后）；被新卡片顶掉不算收起（仍在显示） */
  onDismissed: (() => void) | null = null;
  private copyCb: (() => void) | null = null;
  private moreCb: (() => void) | null = null;
  private pickCb: ((item: PopupMenuItem) => void) | null = null;

  get isShowing(): boolean {
    return this.mode !== PopupMode.NONE;
  }

  /**
   * 候选长按的第一步：提示卡——候选、各段提示（编码 / 读音 / 释义…，与电脑版悬停气泡同一份模板），
   * 标题行右侧「复制」与「更多操作 ›」。点「更多操作」时宿主应换成 show() 那张菜单。
   * 没有任何提示段就不弹（宿主应直接给菜单）。onMore 为 null 不放「更多操作」。
   * chaiziFont 是当前方案的字根字体文件，没配传 null（用随包的）。
   */
  showTooltip(title: string, sections: CandidateTooltipInfo[], chaiziFont: string | null, onCopy: () => void,
    onMore: (() => void) | null): void {
    this.replaceBegin();
    if (!canShowTooltip(sections)) {
      this.finishDismiss();
      return;
    }
    this.title = title;
    const rows = buildTooltipRows(sections);
    this.ziFamily = this.ziFonts.familyFor(rows, chaiziFont);
    this.rows = rows;
    this.items = [];
    this.copyCb = onCopy;
    this.moreCb = onMore;
    this.pickCb = null;
    this.hasMore = onMore !== null;
    this.mode = PopupMode.TOOLTIP;
  }

  /**
   * 操作菜单（4 列网格）：标题是那个候选；长按中英键的方案卡片也用它。
   * dismissOnOutside 对应安卓「点 IME 窗口以外是否收起」：鸿蒙面板窗口以外收不到触摸，
   * 这个参数不起作用（卡内点空白一律只收起），保留是为了与安卓调用对齐。
   */
  show(title: string, items: PopupMenuItem[], dismissOnOutside: boolean, onPick: (item: PopupMenuItem) => void): void {
    this.replaceBegin();
    if (items.length === 0) {
      this.finishDismiss();
      return;
    }
    this.title = title;
    this.rows = [];
    this.items = items;
    this.copyCb = null;
    this.moreCb = null;
    this.pickCb = onPick;
    this.hasMore = false;
    this.mode = PopupMode.MENU;
  }

  /** 收起；没在显示时是空操作 */
  dismiss(): void {
    if (this.mode === PopupMode.NONE) {
      return;
    }
    this.finishDismiss();
  }

  // ── 视图转发的点击 ──

  /** 点卡外 */
  onShadeTap(): void {
    this.dismiss();
  }

  /** 点「复制」：先收卡再复制（同安卓） */
  onCopyTap(): void {
    const cb = this.copyCb;
    this.dismiss();
    if (cb !== null) {
      cb();
    }
  }

  /** 点「更多操作 ›」：不自己收起，宿主会 show() 换成菜单 */
  onMoreTap(): void {
    const cb = this.moreCb;
    if (cb !== null) {
      cb();
    }
  }

  /** 点菜单里一格（不可用的不会走到这里）：先收起再执行 */
  onItemTap(item: PopupMenuItem): void {
    const cb = this.pickCb;
    this.dismiss();
    if (cb !== null) {
      cb(item);
    }
  }

  /** 新卡片要顶掉旧的：先清掉旧回调，不触发 onDismissed（卡片仍在显示，联想暂停等状态保持） */
  private replaceBegin(): void {
    this.copyCb = null;
    this.moreCb = null;
    this.pickCb = null;
  }

  private finishDismiss(): void {
    const wasShowing = this.mode !== PopupMode.NONE;
    this.mode = PopupMode.NONE;
    this.rows = [];
    this.items = [];
    this.copyCb = null;
    this.moreCb = null;
    this.pickCb = null;
    if (wasShowing && this.onDismissed !== null) {
      this.onDismissed();
    }
  }
}
