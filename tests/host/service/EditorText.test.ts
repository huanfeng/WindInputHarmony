// service/EditorText 的单测。安卓侧这些计算内联在 WindInputImeService（moveCaret、deleteSurroundingTextInCodePoints、
// TextUtils.getCapsMode），没有独立单测；这里按安卓实现的语义逐条补。
import { describe, expect, it } from 'vitest';
import {
  anchorAfterDelete, CapsMode, CaretMove, capsAtCursor, caretTarget, isCompositionPlaceholder, sentenceStartAt,
  utf16LengthOfLastCodePoints,
} from '../../../entry/src/main/ets/service/EditorText';

describe('utf16LengthOfLastCodePoints', () => {
  it('BMP 字符一个码点一个码元', () => {
    expect(utf16LengthOfLastCodePoints('你好', 1)).toBe(1);
    expect(utf16LengthOfLastCodePoints('你好', 2)).toBe(2);
  });

  it('增补平面字符一个码点两个码元', () => {
    expect(utf16LengthOfLastCodePoints('a😀', 1)).toBe(2);
    expect(utf16LengthOfLastCodePoints('a😀', 2)).toBe(3);
  });

  it('光标前文不够时按要求的数补足', () => {
    expect(utf16LengthOfLastCodePoints('', 3)).toBe(3);
    expect(utf16LengthOfLastCodePoints('a', 3)).toBe(3);
  });
});

describe('isCompositionPlaceholder', () => {
  it('空格 / ZWSP / U+2800 是占位', () => {
    expect(isCompositionPlaceholder(' ')).toBe(true);
    expect(isCompositionPlaceholder('​')).toBe(true);
    expect(isCompositionPlaceholder('⠀ ')).toBe(true);
  });

  it('有正文就不是', () => {
    expect(isCompositionPlaceholder('a ')).toBe(false);
  });
});

describe('caretTarget', () => {
  const text = 'ab\ncdef\ng';

  it('左右各走一个字，跨代理对', () => {
    expect(caretTarget('a😀b', 3, CaretMove.LEFT)).toBe(1);
    expect(caretTarget('a😀b', 1, CaretMove.RIGHT)).toBe(3);
    expect(caretTarget('ab', 0, CaretMove.LEFT)).toBe(0);
    expect(caretTarget('ab', 2, CaretMove.RIGHT)).toBe(2);
  });

  it('行首行尾', () => {
    expect(caretTarget(text, 5, CaretMove.HOME)).toBe(3);
    expect(caretTarget(text, 5, CaretMove.END)).toBe(7);
  });

  it('上下保持列号，目标行短就停在行尾', () => {
    expect(caretTarget(text, 6, CaretMove.UP)).toBe(2);
    expect(caretTarget(text, 1, CaretMove.DOWN)).toBe(4);
    expect(caretTarget(text, 6, CaretMove.DOWN)).toBe(9);
  });

  it('首行再上到开头，末行再下到结尾', () => {
    expect(caretTarget(text, 1, CaretMove.UP)).toBe(0);
    expect(caretTarget(text, 8, CaretMove.DOWN)).toBe(9);
  });
});

describe('sentenceStartAt', () => {
  it('段首是句首', () => {
    expect(sentenceStartAt('')).toBe(true);
    expect(sentenceStartAt('abc\n')).toBe(true);
    expect(sentenceStartAt('  ')).toBe(true);
  });

  it('句末标点加空白是句首', () => {
    expect(sentenceStartAt('Hi. ')).toBe(true);
    expect(sentenceStartAt('Ok?"  ')).toBe(true);
  });

  it('句末标点后没有空白不是', () => {
    expect(sentenceStartAt('Hi.')).toBe(false);
  });

  it('词中间不是', () => {
    expect(sentenceStartAt('Hello ')).toBe(false);
  });

  it('带点的缩写不算句末', () => {
    expect(sentenceStartAt('e.g. ')).toBe(false);
  });
});

describe('capsAtCursor', () => {
  it('没声明大写就不大写', () => {
    expect(capsAtCursor(CapsMode.NONE, '')).toBe(false);
  });

  it('按句首', () => {
    expect(capsAtCursor(CapsMode.SENTENCES, 'Hi. ')).toBe(true);
    expect(capsAtCursor(CapsMode.SENTENCES, 'Hi ')).toBe(false);
  });

  it('按词首', () => {
    expect(capsAtCursor(CapsMode.WORDS, 'Hi ')).toBe(true);
    expect(capsAtCursor(CapsMode.WORDS, 'Hi')).toBe(false);
  });

  it('全大写恒为真', () => {
    expect(capsAtCursor(CapsMode.CHARACTERS, 'abc')).toBe(true);
  });
});

describe('anchorAfterDelete', () => {
  it('删光标前：恢复点 = 删前光标往前退删掉的长度（123|45 删光标前 → 0）', () => {
    expect(anchorAfterDelete(3, 3)).toBe(0);
  });

  it('扩选删：恢复点 = 选区起点（不再退）', () => {
    expect(anchorAfterDelete(3, 0)).toBe(3);
  });

  it('先删选区再删光标前：按选区起点往前退', () => {
    // 12[34]5：删选区后光标在 2，再删光标前「12」→ 0
    expect(anchorAfterDelete(2, 2)).toBe(0);
  });

  it('光标前文读多了也不会出负数', () => {
    expect(anchorAfterDelete(1, 5)).toBe(0);
  });
});
