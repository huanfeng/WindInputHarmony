// 在 TOML 布局之上按设置做的两处改写（移植自安卓 keyboard/LayoutTweaks.kt，纯函数）：
// 字母层底行的逗号 / 句号 / 符号键怎么排，和九宫数字页作默认时两页之间的切换键。
//
// 不另写三份 TOML：布局文件允许用户覆盖，改写按**动作**认键，认不出（用户自定义过底行）就原样放过。

import { KeyAction, KeyActionKind, KeyboardLayer, KeyDef } from './KeyboardLayout';

/** 设置项 ui.android.bottom_row 的取值 */
export const BOTTOM_SPLIT: string = 'split';
export const BOTTOM_SYM: string = 'sym';
export const BOTTOM_MERGE: string = 'merge';

/** 设置项 ui.android.number_page 的取值 */
export const NUMBER_FULL: string = 'full';
export const NUMBER_PAD9: string = 'pad9';

/** 逗句号合一键：中文点按是逗号、英文是句点，上滑出另一个，长按给常用标点 */
function mergedPunct(weight: number): KeyDef {
  return new KeyDef(',', KeyAction.text(','), weight)
    .withSwipeUp('.')
    .withEnText('.')
    .withEnSwipeUp(',')
    .withLongPress(',.;:"\'\\?!^')
    .withId('merged_punct');
}

function indexOfAction(row: KeyDef[], kind: KeyActionKind): number {
  for (let i = 0; i < row.length; i++) {
    if (row[i].action.kind === kind) {
      return i;
    }
  }
  return -1;
}

function indexOfText(row: KeyDef[], c: string): number {
  for (let i = 0; i < row.length; i++) {
    if (row[i].action.isTextChar(c)) {
      return i;
    }
  }
  return -1;
}

/** 与安卓 `sumOf { it.widthWeight.toDouble() }.toFloat()` 同口径：双精度累加，再收成 32 位 */
function totalWeight(row: KeyDef[]): number {
  let sum = 0;
  for (const k of row) {
    sum += k.widthWeight;
  }
  return Math.fround(sum);
}

export class LayoutTweaks {
  static apply(rows: KeyDef[][], layer: KeyboardLayer, bottomRow: string, numberPage: string): KeyDef[][] {
    if (layer === KeyboardLayer.LETTERS) {
      const out: KeyDef[][] = [];
      for (let i = 0; i < rows.length; i++) {
        out.push(i === rows.length - 1 ? LayoutTweaks.bottomRow(rows[i], bottomRow) : rows[i]);
      }
      return out;
    }
    if (layer === KeyboardLayer.NUMBER) {
      if (numberPage === NUMBER_PAD9) {
        return rows.map((row: KeyDef[]): KeyDef[] => numberToggle(row));
      }
      return rows;
    }
    return rows;
  }

  /**
   * 底行：
   * - split（默认）：符号｜123｜，｜空格｜。｜中英｜换行 —— 原样
   * - sym：符号｜123｜，。｜空格｜中英｜换行 —— 逗句号并成一键
   * - merge：123｜，。｜空格｜中英｜换行 —— 符号键也并进 123（符号页从快捷面板 / 123 页进）
   */
  static bottomRow(row: KeyDef[], mode: string): KeyDef[] {
    if (mode !== BOTTOM_SYM && mode !== BOTTOM_MERGE) {
      return row;
    }
    const space = indexOfAction(row, KeyActionKind.SPACE);
    const comma = indexOfText(row, ',');
    const period = indexOfText(row, '.');
    const sym123 = indexOfAction(row, KeyActionKind.SWITCH_SYMBOLS);
    if (space < 0 || comma < 0 || period < 0 || sym123 < 0) {
      return row;
    }
    if (!(comma < space && space < period)) {
      return row;
    }

    const merged = mergedPunct(1);
    const symbolPage = indexOfAction(row, KeyActionKind.SYMBOL_PAGE);
    const dropSymbol = mode === BOTTOM_MERGE && symbolPage >= 0;
    const total = totalWeight(row);
    const out: KeyDef[] = [];
    for (let i = 0; i < row.length; i++) {
      const key = row[i];
      if (i === symbolPage && dropSymbol) {
        continue;
      } else if (i === comma) {
        out.push(merged);
      } else if (i === period) {
        continue;
      } else if (i === sym123 && dropSymbol) {
        const w = Math.fround(Math.fround(key.widthWeight + row[symbolPage].widthWeight) - Math.fround(0.35));
        out.push(key.copy().withWidth(w));
      } else {
        out.push(key);
      }
    }
    // 空格吃掉省下的宽度，整行总权重不变（与上面几行对齐）
    const rest = Math.fround(total - totalWeight(out));
    const si = indexOfAction(out, KeyActionKind.SPACE);
    out[si] = out[si].copy().withWidth(Math.fround(out[si].widthWeight + rest));
    return out;
  }
}

/**
 * 九宫页作默认时：123 页和九宫页要能互相切。九宫页左下的「符号」键换成「123」
 * （符号页仍可从字母层的「符号」键、快捷面板进），点它去 123 全键盘数字页。
 */
function numberToggle(row: KeyDef[]): KeyDef[] {
  return row.map((k: KeyDef): KeyDef => {
    if (k.action.kind === KeyActionKind.SYMBOL_PAGE) {
      return k.copy().withLabel('123').withAction(KeyAction.NUMBER_PAD);
    }
    return k;
  });
}
