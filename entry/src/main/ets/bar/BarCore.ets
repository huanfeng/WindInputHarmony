// 条区三态的状态机（纯逻辑，移植自安卓 keyboard/BarView.kt 里与控件无关的那部分）。
//
// 条区主行三态优先级：候选 > 剪贴板建议 > 工具栏。「候选态」判据是「有候选或有编码」
// （生僻码、打错码零候选时编码行也要让人看到），准备词库时例外（提示写在工具栏中间，候选态会把它藏住）。
// BarModel（@Observed）持有一个 BarCore，每次操作后把派生状态同步给界面。

export enum BarPane {
  TOOLBAR = 0,
  CANDIDATES = 1,
  CLIP_SUGGESTION = 2,
}

/** 剪贴板建议条自动消失的时长 */
export const SUGGESTION_TIMEOUT_MS: number = 30000;

/** 设置项 ui.android.clip_suggestion_seconds → 停留毫秒（安卓 BarView.suggestionSeconds）；非正数按默认 */
export function suggestionTimeoutMs(seconds: number): number {
  return seconds > 0 ? seconds * 1000 : SUGGESTION_TIMEOUT_MS;
}

export const PREPARING_TEXT: string = '词库准备中…';
export const INCOGNITO_TEXT: string = '无痕';

export class BarCore {
  state: BarPane = BarPane.TOOLBAR;
  hasCandidates: boolean = false;
  /** 核心构造期 / 切方案现编词库时的提示 */
  preparing: boolean = false;
  /** 候选已在下方面板铺开 */
  expanded: boolean = false;
  incognito: boolean = false;
  /** 当前编码（展开态下候选行让位给工具栏，编码改在工具栏中间显示） */
  currentPreedit: string = '';

  /**
   * 条区该停在候选态吗：有候选，或者有编码。所有「回候选态还是回工具栏」的判断都用它，
   * 别再单看 hasCandidates。准备词库时例外。
   */
  wantsCandidateRow(): boolean {
    return !this.preparing && (this.hasCandidates || this.currentPreedit.length > 0);
  }

  /** 候选帧到达（编码与是否有候选）；展开态下主行归工具栏管，只更新 hasCandidates */
  onFrame(hasCandidates: boolean, preedit: string): void {
    this.hasCandidates = hasCandidates;
    this.currentPreedit = preedit;
    if (preedit.length > 0) {
      this.preparing = false;
    }
    if (this.expanded) {
      return;
    }
    if (this.wantsCandidateRow()) {
      this.state = BarPane.CANDIDATES;
    } else if (this.state === BarPane.CANDIDATES) {
      this.state = BarPane.TOOLBAR;
    }
  }

  setExpanded(expanded: boolean): void {
    this.expanded = expanded;
    if (expanded) {
      this.state = BarPane.TOOLBAR;
    } else {
      this.state = this.wantsCandidateRow() ? BarPane.CANDIDATES : BarPane.TOOLBAR;
    }
  }

  setPreparing(preparing: boolean): void {
    this.preparing = preparing;
    // 准备中的提示在工具栏上：联想候选还挂着时也得让出来
    if (!this.expanded && this.state !== BarPane.CLIP_SUGGESTION) {
      this.state = this.wantsCandidateRow() ? BarPane.CANDIDATES : BarPane.TOOLBAR;
    }
  }

  /** 剪贴板建议：候选优先级更高，仅空闲时展示；返回是否真的展示了 */
  showSuggestion(): boolean {
    if (this.wantsCandidateRow()) {
      return false;
    }
    this.state = BarPane.CLIP_SUGGESTION;
    return true;
  }

  hideSuggestion(): void {
    if (this.state === BarPane.CLIP_SUGGESTION) {
      this.state = this.wantsCandidateRow() ? BarPane.CANDIDATES : BarPane.TOOLBAR;
    }
  }

  /** 工具栏中间那一格写什么：准备词库 > 展开态的编码 > 无痕；三者共用一格免得互相挤 */
  centerNoteText(): string {
    if (this.preparing) {
      return PREPARING_TEXT;
    }
    if (this.expanded && this.currentPreedit.length > 0) {
      return this.currentPreedit;
    }
    if (this.incognito) {
      return INCOGNITO_TEXT;
    }
    return '';
  }

  /** 无痕图标只在写「无痕」且不是准备中时出现（同安卓逐字判断） */
  centerNoteShowsIcon(): boolean {
    return this.centerNoteText() === INCOGNITO_TEXT && !this.preparing;
  }

  /** 编码行右侧页码：开关开、有编码、总页大于 1 才写 */
  static pagerText(showPageNo: boolean, preedit: string, page: number, totalPages: number): string {
    return showPageNo && preedit.length > 0 && totalPages > 1 ? `${page}/${totalPages}` : '';
  }

  /** 方案短称只在有编码且短称非空时显示 */
  static modeLabelVisible(modeLabel: string, preedit: string): boolean {
    return modeLabel.length > 0 && preedit.length > 0;
  }
}
