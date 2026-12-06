// 面板的尺寸换算（移植自安卓 panels/PanelScaffold.kt 与 QuickPanelWindow.tileHeightPx，纯逻辑）。
//
// 安卓按 px 算（density 换算后取整）；鸿蒙布局用 vp，所以这里一律按 density = 1 求值，
// 结果就是 vp 数（取整规则与安卓同一份：行高先取整再乘行数，见 KeyboardDimens）。
import { KeyboardDimens } from '../keyboard/KeyboardLayout';

export class PanelMetrics {
  /** 面板内容区占键盘的行数（面板总高 = 条区 + 键盘 4 行） */
  static readonly KEYBOARD_ROWS: number = 4;

  /** 顶栏左上角返回钮宽度 */
  static readonly BACK_WIDTH: number = 52;
  /** 顶栏标题字号（fp） */
  static readonly TITLE_SIZE: number = 15;
  /** 顶栏文字按钮字号（fp）与左右内边距 */
  static readonly BUTTON_SIZE: number = 14;
  static readonly BUTTON_PAD: number = 14;
  /** 顶栏退格钮最小宽度 */
  static readonly BACKSPACE_MIN_WIDTH: number = 52;

  /** 条区高度：顶栏高度等于它 */
  static barHeight(): number {
    return KeyboardDimens.barHeightPx(1);
  }

  /** 键盘四行的高度：保留条区的窗口（符号页、展开候选）用这个高度 */
  static keyboardHeight(): number {
    return KeyboardDimens.keyboardHeightPx(1, PanelMetrics.KEYBOARD_ROWS);
  }

  /** 面板整体高度 = 条区 + 键盘四行，与让位前的整体高度相同，切换面板时输入法窗口高度不变 */
  static panelHeight(): number {
    return PanelMetrics.barHeight() + PanelMetrics.keyboardHeight();
  }

  // ── 快捷面板格子 ──
  static readonly QUICK_COLUMNS: number = 4;
  static readonly QUICK_TILE_HEIGHT: number = 64;
  static readonly QUICK_MIN_TILE_HEIGHT: number = 40;
  static readonly QUICK_EDIT_MIN_TILE_HEIGHT: number = 54;
  /** 编辑工具栏时顶部「工具栏预览」行的高度 */
  static readonly QUICK_PREVIEW_ROW: number = 50;
  /** 编辑工具栏时提示行占的高度（安卓 tileHeightPx 里的 28） */
  static readonly QUICK_HINT_ROW: number = 28;

  /**
   * 格子高度：所有行在键盘区里一屏放下（此前固定 64，第三行被底边裁掉一大半，而滚动条是隐藏的，
   * 用户不知道还能滑）。上限 64，下限 40——再矮图标与字就叠了，那时宁可滚动。
   * 编辑工具栏时多了提示行和预览行，一屏放不下就滚，不再往下压：压到 40 标签会被裁，下限抬到 54。
   * 结果取整（Kotlin toInt 截断）。
   */
  static quickTileHeight(rows: number, editing: boolean): number {
    // 上下内边距；编辑工具栏时再多出提示行和预览行
    const reserved = 8 + 8 + (editing ? PanelMetrics.QUICK_PREVIEW_ROW + 8 + PanelMetrics.QUICK_HINT_ROW : 0);
    const perRow = (PanelMetrics.keyboardHeight() - reserved) / Math.max(rows, 1) - 6;
    const min = editing ? PanelMetrics.QUICK_EDIT_MIN_TILE_HEIGHT : PanelMetrics.QUICK_MIN_TILE_HEIGHT;
    return Math.trunc(Math.min(PanelMetrics.QUICK_TILE_HEIGHT, Math.max(min, perRow)));
  }

  // ── 键盘选择 ──
  static readonly SELECT_COLUMNS: number = 4;
  static readonly SELECT_TILE_HEIGHT: number = 76;

  // ── 展开候选 ──
  static readonly EXPANDED_COLUMNS: number = 4;
  /** 有读法栏时候选网格让出一列 */
  static readonly EXPANDED_COLUMNS_WITH_READINGS: number = 3;
  /** 读法栏占面板宽度的比例 */
  static readonly READING_COLUMN_RATIO: number = 0.22;
  /** 距底部还剩几行就预约续取：留出余量，滚到底之前就到货 */
  static readonly PREFETCH_ROWS: number = 3;
  static readonly EXPANDED_CELL_HEIGHT: number = 46;
  static readonly READING_ROW_HEIGHT: number = 46;

  // ── 表情 ──
  static readonly EMOJI_COLUMNS: number = 8;
  static readonly EMOJI_CELL_HEIGHT: number = 44;
  static readonly EMOJI_TAB_HEIGHT: number = 36;
  static readonly EMOJI_RECENT_MIN_WIDTH: number = 44;
}
