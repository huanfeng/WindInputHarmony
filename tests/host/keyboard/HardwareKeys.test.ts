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
