// 候选长按卡片的纯逻辑（移植自安卓 keyboard/CandidateMenuPopup.kt 里与控件无关的部分）。
import type { CandidateTooltipInfo } from 'libwind_harmony.so';

/** 提示卡正文里的一行：段名行（非 inline 的段标题）或内容行 */
export class TooltipRow {
  readonly head: boolean;
  readonly text: string;

  constructor(head: boolean, text: string) {
    this.head = head;
    this.text = text;
  }
}

export const MENU_COLUMNS: number = 4;

/**
 * 各段提示 → 行：有标题的非 inline 段先给一行段名；inline 段把「标题：」写在首行前
 * （电脑版悬停气泡同一份模板）。
 */
export function buildTooltipRows(sections: CandidateTooltipInfo[]): TooltipRow[] {
  const rows: TooltipRow[] = [];
  for (const sec of sections) {
    const head: string | null = sec.title !== undefined && sec.title !== null && sec.title.length > 0 ?
      sec.title : null;
    if (head !== null && !sec.inline) {
      rows.push(new TooltipRow(true, head));
    }
    for (let i = 0; i < sec.lines.length; i++) {
      const line = sec.lines[i];
      rows.push(new TooltipRow(false, head !== null && sec.inline && i === 0 ? `${head}：${line}` : line));
    }
  }
  return rows;
}

/** 平铺的项按列数切成行（网格用 Column + Row 摆，最后一行不足的由占位补齐） */
export function chunk<T>(items: T[], columns: number): T[][] {
  const out: T[][] = [];
  for (let i = 0; i < items.length; i += columns) {
    out.push(items.slice(i, i + columns));
  }
  return out;
}

/**
 * 菜单正文（网格）的最大高度：卡片放在条区之下，条目多时网格会比可用高度还高，
 * 没有滚动就把最后一行挤出屏幕。keyboardAreaHeight = 条区之下到面板底的高度；
 * 上限留出标题行和上下边距（64），下限 120。
 */
export function menuMaxBody(keyboardAreaHeight: number): number {
  return Math.max(keyboardAreaHeight - 64, 120);
}

/** 提示正文的最大高度：键盘区的 55%，下限 80；按钮行始终看得到 */
export function tooltipMaxBody(keyboardAreaHeight: number): number {
  return Math.max(Math.trunc(keyboardAreaHeight * 0.55), 80);
}

/** 提示卡能不能弹：没有任何提示段就不弹（Android showTooltip 同判据）；菜单没有项不弹 */
export function canShowTooltip(sections: CandidateTooltipInfo[]): boolean {
  return sections.length > 0;
}
