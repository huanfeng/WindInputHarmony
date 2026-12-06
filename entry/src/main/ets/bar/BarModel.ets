// 条区的模型（对应安卓 keyboard/BarView 被服务调用的公开方法与属性）。
//
// 服务改模型、视图（BarView）重绘；视图往上报走 ViewContracts 的 BarViewListener / CandidateBarListener。
// 三态判定、中间格写什么等规则在纯逻辑 BarCore；这里负责把它的结果同步成 @Observed 字段，
// 并管 30s 的剪贴板建议计时。
import type { CandidateWindow } from 'libwind_harmony.so';
import { TextSegment } from '../keyboard/CandidateText';
import { KeyboardDimens } from '../keyboard/KeyboardLayout';
import { Palette } from '../keyboard/Palette';
import { currentPalette } from '../keyboard/PaletteResolve';
import { ToolbarItem } from '../keyboard/ToolbarItem';
import { BarCore, BarPane, SUGGESTION_TIMEOUT_MS } from './BarCore';
import { CandidateBarModel } from './CandidateBarModel';
import { CandidatePopupModel } from './CandidatePopupModel';

@Observed
export class BarModel {
  /** 调色板（服务按主题注入；视图只读） */
  palette: Palette = currentPalette();

  // ── 条区尺寸（vp）：编码行 + 候选行，总高恒定；取自 KeyboardDimens（横屏收矮），建模型时取一次 ──
  preeditHeight: number = KeyboardDimens.barPreeditDp;
  mainRowHeight: number = KeyboardDimens.barMainRowDp;

  // ── 主行状态 ──
  state: BarPane = BarPane.TOOLBAR;

  // ── 编码行 ──
  preedit: string = '';
  /** 方案短称（有编码且非空才显示） */
  modeLabel: string = '';
  /** 右侧「页/总页」；空串不显示 */
  pageText: string = '';
  /** 编码行右侧的「页/总页」（设置项 ui.android.candidate_page_no，默认关） */
  showPageNo: boolean = false;

  // ── 工具栏 ──
  /** 工具栏图标是否带圆形底托（设置项 ui.android.toolbar_icon_chip，默认关） */
  iconChip: boolean = false;
  pins: ToolbarItem[] = [];
  /** 中间格：准备词库 > 展开态的编码 > 无痕 */
  centerText: string = '';
  centerPreparing: boolean = false;
  centerShowsIcon: boolean = false;
  expanded: boolean = false;

  // ── 剪贴板建议 ──
  suggestionText: string = '';
  /** 自动消失的时长；默认 30s，调试页可调短 */
  suggestionTimeoutMs: number = SUGGESTION_TIMEOUT_MS;

  /** 候选条（Canvas 自绘，非 @Observed） */
  candidates: CandidateBarModel = new CandidateBarModel();
  /** 候选长按提示卡 / 菜单 */
  popup: CandidatePopupModel = new CandidatePopupModel();

  private core: BarCore = new BarCore();
  private suggestionTimer: number = -1;

  /** 条区总高（vp） */
  get totalHeight(): number {
    return this.preeditHeight + this.mainRowHeight;
  }

  setPalette(p: Palette): void {
    this.palette = p;
    this.candidates.setPalette(p);
  }

  /**
   * 候选帧到达：更新编码栏与候选栏。编码栏的显隐只看 preedit 是否为空，不看候选是否为空：
   * 有编码但零候选（生僻码、打错码）时编码栏仍要显示，否则用户看不到自己打了什么。
   */
  setCandidateFrame(items: string[], preedit: string, modeLabel: string, page: number, totalPages: number,
    comments: string[] = [], segments: TextSegment[][] = []): void {
    this.candidates.setCandidates(items, comments, segments);
    this.core.onFrame(items.length > 0, preedit);
    this.applyFrameText(preedit, modeLabel, page, totalPages);
    this.sync();
  }

  /** 帧到达，候选窗口（核心 candidates 返回）一并给：同 setCandidateFrame，items 等取自窗口 */
  setCandidateFrameFromWindow(w: CandidateWindow, preedit: string, modeLabel: string, page: number,
    totalPages: number): void {
    this.candidates.applyWindow(w);
    this.core.onFrame(w.items.length > 0, preedit);
    this.applyFrameText(preedit, modeLabel, page, totalPages);
    this.sync();
  }

  private applyFrameText(preedit: string, modeLabel: string, page: number, totalPages: number): void {
    this.preedit = preedit;
    this.modeLabel = BarCore.modeLabelVisible(modeLabel, preedit) ? modeLabel : '';
    this.pageText = BarCore.pagerText(this.showPageNo, preedit, page, totalPages);
  }

  /** 核心扩容重建后整份替换（保留滚动位置） */
  replaceCandidates(items: string[], comments: string[], segments: TextSegment[][] = []): void {
    this.candidates.replaceCandidates(items, comments, segments);
    this.core.hasCandidates = items.length > 0;
  }

  /** 续取到货：只把新的一段交给候选栏 */
  appendCandidates(more: string[], moreComments: string[] = [], moreSegments: TextSegment[][] = []): void {
    if (more.length === 0) {
      return;
    }
    this.candidates.appendCandidates(more, moreComments, moreSegments);
    this.core.hasCandidates = true;
  }

  /**
   * 候选全览面板的开合：条区随之在「候选行」与「工具栏（快捷模式）」之间切换，
   * 尾格同步在「收起键盘」与「返回」之间切换。
   */
  setExpanded(expanded: boolean): void {
    this.core.setExpanded(expanded);
    this.sync();
  }

  /** 核心尚在后台构造 / 切方案现编词库：工具栏中间写一行提示，不弹 Toast、不禁用键盘 */
  setPreparing(preparing: boolean): void {
    this.core.setPreparing(preparing);
    this.sync();
  }

  /** 学习是否暂停（手动无痕或输入框要求） */
  setIncognito(on: boolean): void {
    this.core.incognito = on;
    this.sync();
  }

  /** 设置常驻按钮（顺序即排列顺序）；快捷面板里编辑完、每次弹键盘时由服务调 */
  setPinned(items: ToolbarItem[]): void {
    this.pins = items;
  }

  /** 复制新内容后的建议条（候选优先级更高，仅空闲时展示）；到时自动消失 */
  showClipSuggestion(text: string): void {
    if (!this.core.showSuggestion()) {
      return;
    }
    this.suggestionText = text;
    this.clearSuggestionTimer();
    this.suggestionTimer = setTimeout((): void => this.hideClipSuggestion(), this.suggestionTimeoutMs);
    this.sync();
  }

  hideClipSuggestion(): void {
    this.clearSuggestionTimer();
    this.core.hideSuggestion();
    this.sync();
  }

  private clearSuggestionTimer(): void {
    if (this.suggestionTimer >= 0) {
      clearTimeout(this.suggestionTimer);
      this.suggestionTimer = -1;
    }
  }

  private sync(): void {
    this.state = this.core.state;
    this.expanded = this.core.expanded;
    this.centerText = this.core.centerNoteText();
    this.centerPreparing = this.core.preparing;
    this.centerShowsIcon = this.core.centerNoteShowsIcon();
  }

  /** 输入视图销毁：计时器、帧循环都清掉 */
  dispose(): void {
    this.clearSuggestionTimer();
    this.candidates.dispose();
  }
}
