// 移植自安卓 app/src/test/.../keyboard/TouchCodeCharTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { KeyActionKind } from '../../../entry/src/main/ets/keyboard/KeyboardLayout';
import { touchCodeChar } from '../../../entry/src/main/ets/keyboard/TouchCode';

/** 哪些键带落点交给邻键纠错：26 键小写字母、九宫格数字键；分词键与别的键不带。 */
describe('TouchCode', () => {
  it('lettersAndKeypadDigits', () => {
    expect(touchCodeChar(KeyActionKind.TEXT, 'g')).toBe('g');
    expect(touchCodeChar(KeyActionKind.KEYPAD, '5')).toBe('5');
  });

  it('othersAreIgnored', () => {
    expect(touchCodeChar(KeyActionKind.TEXT, 'G')).toBeNull();
    expect(touchCodeChar(KeyActionKind.TEXT, '，')).toBeNull();
    expect(touchCodeChar(KeyActionKind.KEYPAD, "'")).toBeNull();
    expect(touchCodeChar(KeyActionKind.KEYPAD, '1')).toBeNull();
    expect(touchCodeChar(KeyActionKind.SPACE, '')).toBeNull();
  });
});
