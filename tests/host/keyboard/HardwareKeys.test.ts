// 移植自安卓 app/src/test/.../keyboard/HardwareKeysTest.kt（用例一一对应）
// 安卓用 KeyEvent 键码 / META 位；这里按 HardwareKeys.map 的入参形态换算：
// 编辑键种类（SPACE / ENTER·NUMPAD_ENTER / DEL → HardwareSpecialKey）、字符码、Ctrl/Alt/Meta 是否按下。
import { describe, expect, it } from 'vitest';
import { HardwareKeys, HardwareMapped, HardwareSpecialKey as Special } from '../../../entry/src/main/ets/keyboard/HardwareKeys';
import { KeyAction } from '../../../entry/src/main/ets/keyboard/KeyboardLayout';

describe('HardwareKeys', () => {
  const NONE = Special.NONE;

  it('lowercaseLetterIsPlainText', () => {
    expect(HardwareKeys.map(NONE, 'a'.charCodeAt(0), false))
      .toEqual(new HardwareMapped(KeyAction.text('a'), false));
  });

  it('shiftedLetterBecomesLowercaseWithShift', () => {
    // META_SHIFT_ON 不在拦截集里：Shift 已体现在系统算出的字符 'A' 上
    expect(HardwareKeys.map(NONE, 'A'.charCodeAt(0), false))
      .toEqual(new HardwareMapped(KeyAction.text('a'), true));
  });

  it('shiftedSymbolKeepsTheResolvedChar', () => {
    expect(HardwareKeys.map(NONE, '!'.charCodeAt(0), false))
      .toEqual(new HardwareMapped(KeyAction.text('!'), false));
  });

  it('editingKeysMapToTheirActions', () => {
    expect(HardwareKeys.map(Special.SPACE, ' '.charCodeAt(0), false)?.action).toEqual(KeyAction.SPACE);
    expect(HardwareKeys.map(Special.ENTER, 0, false)?.action).toEqual(KeyAction.ENTER);
    // NUMPAD_ENTER 与 ENTER 同为 Special.ENTER（键码到种类的换算在 UI 层）
    expect(HardwareKeys.map(Special.ENTER, 0, false)?.action).toEqual(KeyAction.ENTER);
    expect(HardwareKeys.map(Special.BACKSPACE, 0, false)?.action).toEqual(KeyAction.BACKSPACE);
  });

  it('shortcutsAreLeftToTheApp', () => {
    expect(HardwareKeys.map(NONE, 'c'.charCodeAt(0), true)).toBeNull();
    expect(HardwareKeys.map(NONE, '\t'.charCodeAt(0), true)).toBeNull();
    expect(HardwareKeys.map(Special.SPACE, ' '.charCodeAt(0), true)).toBeNull();
  });

  it('nonCharacterAndNonAsciiKeysAreIgnored', () => {
    expect(HardwareKeys.map(NONE, 0, false)).toBeNull();
    expect(HardwareKeys.map(NONE, '\t'.charCodeAt(0), false)).toBeNull();
    expect(HardwareKeys.map(NONE, 'é'.charCodeAt(0), false)).toBeNull();
  });
});

// 鸿蒙补充：事件不带字符（unicodeChar = 0，uitest 注入实测）时按美式布局从键码推字符
describe('HardwareKeys.usLayoutChar', () => {
  const ch = (code: number, shift = false, caps = false): string =>
    String.fromCharCode(HardwareKeys.usLayoutChar(code, shift, caps));

  it('字母：小写，Shift / CapsLock 大写，两者同按回小写', () => {
    expect(ch(2017)).toBe('a');
    expect(ch(2042)).toBe('z');
    expect(ch(2018, true)).toBe('B');
    expect(ch(2018, false, true)).toBe('B');
    expect(ch(2018, true, true)).toBe('b');
  });

  it('数字与 Shift 符号', () => {
    expect(ch(2000)).toBe('0');
    expect(ch(2009)).toBe('9');
    expect(ch(2001, true)).toBe('!');
    expect(ch(2000, true)).toBe(')');
  });

  it('主键区标点', () => {
    expect(ch(2043)).toBe(',');
    expect(ch(2044, true)).toBe('>');
    expect(ch(2061)).toBe('\\');
    expect(ch(2063)).toBe('\'');
    expect(ch(2063, true)).toBe('"');
    expect(ch(2064, true)).toBe('?');
  });

  it('其它键（方向、功能键）不推', () => {
    expect(HardwareKeys.usLayoutChar(2014, false, false)).toBe(0);
    expect(HardwareKeys.usLayoutChar(2047, false, false)).toBe(0);
  });
});
