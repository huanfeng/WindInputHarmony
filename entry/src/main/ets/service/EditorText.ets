// 输入法服务里与平台无关的文本计算（从安卓 service/WindInputImeService.kt 抽出，纯逻辑，host 可测）：
//
// - 码点 ↔ UTF-16 码元换算：核心按字符（码点）计数，鸿蒙 InputClient 的删除单位是 UTF-16 码元；
// - 文本编辑面板的方向键 / 行首行尾落点（安卓 moveCaret 的 newFocus 计算）；
// - 句首自动大写的判定（安卓 InputConnection.getCursorCapsMode → TextUtils.getCapsMode 的句子分支）；
// - 核心的占位组合判定（安卓 isCompositionPlaceholder）。

/** `text` 末尾 `count` 个码点占多少 UTF-16 码元；光标前文不够时按核心给的数补足（由宿主截断） */
export function utf16LengthOfLastCodePoints(text: string, count: number): number {
  let units = 0;
  let i = text.length;
  let n = 0;
  while (i > 0 && n < count) {
    const lo = text.charCodeAt(i - 1);
    if (lo >= 0xDC00 && lo <= 0xDFFF && i >= 2) {
      const hi = text.charCodeAt(i - 2);
      if (hi >= 0xD800 && hi <= 0xDBFF) {
        i -= 2;
        units += 2;
        n++;
        continue;
      }
    }
    i -= 1;
    units += 1;
    n++;
  }
  return n < count ? units + (count - n) : units;
}

/** 核心的占位组合：只由空格 / ZWSP / U+2800 组成（安卓 isCompositionPlaceholder） */
export function isCompositionPlaceholder(text: string): boolean {
  for (let i = 0; i < text.length; i++) {
    const c = text.charAt(i);
    if (c !== ' ' && c !== '​' && c !== '⠀') {
      return false;
    }
  }
  return true;
}

/** 文本编辑面板的光标动作（与 ViewContracts.EditAction 的方向部分同序） */
export enum CaretMove {
  UP = 0,
  DOWN = 1,
  LEFT = 2,
  RIGHT = 3,
  HOME = 4,
  END = 5,
}

function isLowSurrogate(code: number): boolean {
  return code >= 0xDC00 && code <= 0xDFFF;
}

function lineStart(text: string, pos: number): number {
  return pos <= 0 ? 0 : text.lastIndexOf('\n', pos - 1) + 1;
}

function lineEnd(text: string, pos: number): number {
  const i = text.indexOf('\n', pos);
  return i < 0 ? text.length : i;
}

/**
 * 焦点 `focus` 按 `move` 移动后的新位置（同安卓 moveCaret 的 newFocus）：左右跨代理对一次走一个字，
 * 上下保持行内列号（目标行更短就停在行尾），行首行尾按 `\n` 分行。
 */
export function caretTarget(text: string, focus: number, move: CaretMove): number {
  const len = text.length;
  switch (move) {
    case CaretMove.LEFT: {
      let p = Math.max(focus - 1, 0);
      if (p > 0 && isLowSurrogate(text.charCodeAt(p))) {
        p--;
      }
      return p;
    }
    case CaretMove.RIGHT: {
      let p = Math.min(focus + 1, len);
      if (p < len && isLowSurrogate(text.charCodeAt(p))) {
        p++;
      }
      return p;
    }
    case CaretMove.HOME:
      return lineStart(text, focus);
    case CaretMove.END:
      return lineEnd(text, focus);
    case CaretMove.UP: {
      const ls = lineStart(text, focus);
      if (ls === 0) {
        return 0;
      }
      const prevEnd = ls - 1;
      const prevStart = lineStart(text, prevEnd);
      return Math.min(prevStart + (focus - ls), prevEnd);
    }
    case CaretMove.DOWN: {
      const le = lineEnd(text, focus);
      if (le >= len) {
        return len;
      }
      const nextStart = le + 1;
      return Math.min(nextStart + (focus - lineStart(text, focus)), lineEnd(text, nextStart));
    }
    default:
      return focus;
  }
}

function isOpenPunct(c: string): boolean {
  return c === '"' || c === '\'' || '([{「『【《〈（“‘'.indexOf(c) >= 0;
}

function isClosePunct(c: string): boolean {
  return c === '"' || c === '\'' || ')]}」』】》〉）”’'.indexOf(c) >= 0;
}

function isLetter(c: string): boolean {
  return /\p{L}/u.test(c);
}

/**
 * 光标处是不是句首（安卓 TextUtils.getCapsMode 的 CAP_MODE_SENTENCES 分支，`before` = 光标前文）：
 * 段首（可带空白与开引号）是；前面是 `.?!`（可带闭引号）再跟空白也是，但 `e.g.` 这种词内带点的缩写不算。
 */
export function sentenceStartAt(before: string): boolean {
  let i = before.length;
  while (i > 0 && isOpenPunct(before.charAt(i - 1))) {
    i--;
  }
  let j = i;
  while (j > 0 && (before.charAt(j - 1) === ' ' || before.charAt(j - 1) === '\t')) {
    j--;
  }
  if (j === 0 || before.charAt(j - 1) === '\n') {
    return true;
  }
  // 不是段首时，句末标点之后必须有空白
  if (i === j) {
    return false;
  }
  while (j > 0 && isClosePunct(before.charAt(j - 1))) {
    j--;
  }
  if (j === 0) {
    return false;
  }
  const c = before.charAt(j - 1);
  if (c !== '.' && c !== '?' && c !== '!') {
    return false;
  }
  if (c === '.') {
    for (let k = j - 2; k >= 0; k--) {
      const ck = before.charAt(k);
      if (ck === '.') {
        return false;
      }
      if (!isLetter(ck)) {
        break;
      }
    }
  }
  return true;
}

/** 鸿蒙 EditorAttribute.capitalizeMode（API 20）的取值，与 inputMethodEngine.CapitalizeMode 同序 */
export enum CapsMode {
  NONE = 0,
  SENTENCES = 1,
  WORDS = 2,
  CHARACTERS = 3,
}

/** 光标处要不要单次大写（安卓 getCursorCapsMode != 0）：按输入框声明的大写方式判 */
export function capsAtCursor(mode: CapsMode, before: string): boolean {
  switch (mode) {
    case CapsMode.CHARACTERS:
      return true;
    case CapsMode.WORDS: {
      if (before.length === 0) {
        return true;
      }
      const c = before.charAt(before.length - 1);
      return c === ' ' || c === '\t' || c === '\n' || sentenceStartAt(before);
    }
    case CapsMode.SENTENCES:
      return sentenceStartAt(before);
    default:
      return false;
  }
}

/**
 * 扩选删 / 删光标前 / 清空之后的恢复点（DeleteUndo.record 的 anchor）：删前选区起点往前退掉
 * 删去的光标前文长度。安卓删完再读选区即可；鸿蒙删完立刻读光标（getTextIndexAtCursor）
 * 往往还是删前的位置，按它记恢复点，等删除自己的光标回报一到记录就被当成「光标离开」作废，
 * 所以改按删前的选区推算。
 */
export function anchorAfterDelete(selStart: number, deletedBeforeLen: number): number {
  return Math.max(selStart - deletedBeforeLen, 0);
}
