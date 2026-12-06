// 移植自安卓 app/src/test/.../keyboard/T9LongPressTest.kt（用例一一对应）
// 九宫格编码键的长按气泡：左大写、中数字（初始选中）、右小写，同全键盘字母键
import { describe, expect, it } from 'vitest';
import { KeyboardLayouts, KeyDef } from '../../../entry/src/main/ets/keyboard/KeyboardLayout';

describe('T9LongPress', () => {
  const key = (label: string): KeyDef => KeyboardLayouts.t9.flat().find((k) => k.label === label) as KeyDef;

  it('three letter key puts digit in the middle', () => {
    const k = key('ABC');
    expect(k.popupChars(false)).toBe('ABC2abc');
    expect(k.popupChars(false)[k.popupInitialIndex(false)]).toBe('2');
  });

  it('four letter keys also start on the digit', () => {
    for (const [label, digit] of [['PQRS', '7'], ['WXYZ', '9']]) {
      const k = key(label);
      expect(k.popupChars(false)).toBe(label + digit + label.toLowerCase());
      expect(k.popupChars(false)[k.popupInitialIndex(false)]).toBe(digit);
    }
  });

  it('separator key bubble is just the digit', () => {
    const k = key('分词');
    expect(k.popupChars(false)).toBe('1');
    expect(k.popupInitialIndex(false)).toBe(0);
  });
});
