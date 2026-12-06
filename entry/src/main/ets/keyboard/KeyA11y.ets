// 读屏描述文本与虚拟节点几何（移植自安卓 keyboard/KeyboardView.kt 的 a11yLabel / populateSideNode 与
// CandidateBarView.kt 的 onPopulateNodeForVirtualView）。纯逻辑，视图只负责把结果挂成虚拟节点。
import { KeyActionKind } from './KeyboardLayout';

/** 影响 ⇧ 键读法的状态 */
export class KeyA11yState {
  splitMode: boolean;
  shiftLocked: boolean;
  shifted: boolean;

  constructor(splitMode: boolean, shiftLocked: boolean, shifted: boolean) {
    this.splitMode = splitMode;
    this.shiftLocked = shiftLocked;
    this.shifted = shifted;
  }
}

/**
 * 读屏念的键名：功能键说它做什么，字符键念键面上的那个字。
 * value 是 KeyAction.value（九宫格编码键的字符），label 是布局里的键面，displayLabel 是模型算出的当前键面。
 */
export function keyA11yLabel(kind: KeyActionKind, value: string, label: string, displayLabel: string,
  st: KeyA11yState): string {
  switch (kind) {
    case KeyActionKind.SHIFT:
      if (st.splitMode) {
        return '分词';
      }
      if (st.shiftLocked) {
        return '大写锁定';
      }
      return st.shifted ? '上档，已开' : '上档';
    case KeyActionKind.BACKSPACE:
      return '删除';
    case KeyActionKind.SPACE:
      return '空格';
    case KeyActionKind.SWITCH_LANG:
      return '中英切换';
    case KeyActionKind.EMOJI:
      return '表情';
    case KeyActionKind.SYMBOL_PAGE:
      return '符号';
    case KeyActionKind.NUMBER_PAD:
      return '数字键盘';
    case KeyActionKind.CLEAR_INPUT:
      return '重输';
    case KeyActionKind.KEYPAD:
      return value === '\'' ? '分词' : `${value} ${label}`;
    default:
      return displayLabel;
  }
}

/** 左列第 i 格的读法：符号念「左列·符号」，末尾的齿轮格念「自定义」；不存在的格返回 null */
export function sideA11yLabel(i: number, items: string[], customizeOn: boolean): string | null {
  if (i >= 0 && i < items.length) {
    return `左列·${items[i]}`;
  }
  if (customizeOn && i === items.length) {
    return '自定义';
  }
  return null;
}

/** 候选的读法：有编码注释时念「词，编码 x」 */
export function candidateA11yLabel(text: string, comment: string): string {
  return comment.length === 0 ? text : `${text}，编码 ${comment}`;
}

/** 虚拟节点的包围盒（视图坐标，vp） */
export class A11yBox {
  x: number;
  y: number;
  width: number;
  height: number;

  constructor(x: number, y: number, width: number, height: number) {
    this.x = x;
    this.y = y;
    this.width = width;
    this.height = height;
  }
}

/**
 * 候选的节点盒：内容坐标 → 视图坐标，夹进视口（部分露出的只报看得见的那段）；
 * 完全在视口外返回 null（安卓 getVisibleVirtualViews 的过滤条件）。宽度至少 1。
 */
export function candidateA11yBox(left: number, right: number, scrollX: number, viewWidth: number,
  viewHeight: number): A11yBox | null {
  if (!(right > scrollX && left < scrollX + viewWidth)) {
    return null;
  }
  const l = Math.trunc(Math.max(left - scrollX, 0));
  const r = Math.trunc(Math.min(right - scrollX, viewWidth));
  return new A11yBox(l, 0, Math.max(r, l + 1) - l, viewHeight);
}

/** 左列某格的节点盒：滚到一半露出的格按露出的部分报，不越出左列；完全滚出去返回 null */
export function sideA11yBox(cellLeft: number, cellTop: number, cellRight: number, cellBottom: number,
  sideTop: number, sideBottom: number): A11yBox | null {
  const top = Math.max(cellTop, sideTop);
  const bottom = Math.min(cellBottom, sideBottom);
  if (!(bottom > top)) {
    return null;
  }
  return new A11yBox(cellLeft, top, cellRight - cellLeft, bottom - top);
}
