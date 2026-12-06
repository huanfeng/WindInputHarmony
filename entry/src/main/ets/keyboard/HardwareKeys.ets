// 物理键盘按键 → 软键同款的 KeyAction（同安卓 keyboard/HardwareKeys.kt），之后与软键走同一条路进引擎。
//
// 字符键不按键码查表，而是用系统按当前键盘布局算好的字符：非美式布局、Shift 后的符号都由系统解析，
// 这里只需把字符交给核心。带 Ctrl / Alt / Meta 的组合键一律不接（null）：那是应用快捷键，
// 输入法吃掉就坏了宿主的行为。
//
// 平台部分留给 UI 层：鸿蒙 KeyCode → HardwareSpecialKey、按键事件里解析出的字符、
// 修饰键（Ctrl/Alt/Meta 任一按下 → blockingMeta）都由调用方换算好再传入。
import { KeyAction } from './KeyboardLayout';

/** 不靠字符识别的三类编辑键（安卓里是 KEYCODE_SPACE / ENTER·NUMPAD_ENTER / DEL） */
export enum HardwareSpecialKey {
  NONE,
  SPACE,
  ENTER,
  BACKSPACE,
}

export class HardwareMapped {
  action: KeyAction;
  /** 只对字母有意义：Shift+字母在中文方案下走宿主直输大写（与软键 ⇧ 同语义） */
  shifted: boolean;

  constructor(action: KeyAction, shifted: boolean) {
    this.action = action;
    this.shifted = shifted;
  }
}

/** 美式布局 Shift+0…9 */
const US_SHIFTED_DIGITS = ')!@#$%^&*(';
/** 主键区标点键码：, . ` - = [ ] \\ ; ' / */
const US_PUNCT_CODES: number[] = [2043, 2044, 2056, 2057, 2058, 2059, 2060, 2061, 2062, 2063, 2064];
const US_PUNCT_PLAIN = ',.`-=[]\\;\'/';
const US_PUNCT_SHIFTED = '<>~_+{}|:"?';

export class HardwareKeys {
  /**
   * @param special 编辑键种类，不是编辑键传 NONE
   * @param unicodeChar 系统按当前布局与修饰键算出的字符码，0 表示不是字符键
   * @param blockingMeta Ctrl / Alt / Meta 任一按下
   * @returns null = 输入法不接，交回系统默认处理
   */
  static map(special: HardwareSpecialKey, unicodeChar: number, blockingMeta: boolean): HardwareMapped | null {
    if (blockingMeta) {
      return null;
    }
    if (special === HardwareSpecialKey.SPACE) {
      return new HardwareMapped(KeyAction.SPACE, false);
    }
    if (special === HardwareSpecialKey.ENTER) {
      return new HardwareMapped(KeyAction.ENTER, false);
    }
    if (special === HardwareSpecialKey.BACKSPACE) {
      return new HardwareMapped(KeyAction.BACKSPACE, false);
    }
    if (unicodeChar <= 0 || unicodeChar > 0x7E) {
      return null;
    }
    const c = String.fromCharCode(unicodeChar);
    if (unicodeChar >= 0x61 && unicodeChar <= 0x7A) {
      return new HardwareMapped(KeyAction.text(c), false);
    }
    if (unicodeChar >= 0x41 && unicodeChar <= 0x5A) {
      return new HardwareMapped(KeyAction.text(c.toLowerCase()), true);
    }
    if (unicodeChar > 0x20) {
      return new HardwareMapped(KeyAction.text(c), false);
    }
    return null;
  }

  /**
   * 事件里没带字符（unicodeChar = 0）时按美式布局从键码推字符码。
   * 安卓 KeyEvent 总能经 KeyCharacterMap 取到字符；鸿蒙实测 uitest 注入的按键（以及部分外接键盘）
   * unicodeChar 为 0，不推的话字母键一律交回宿主直输，进不了引擎。
   * 只认字母、数字与主键区标点（键码见 @ohos.multimodalInput.keyCode）；其余返回 0。
   */
  static usLayoutChar(keyCode: number, shift: boolean, capsLock: boolean): number {
    if (keyCode >= 2017 && keyCode <= 2042) {
      const upper = shift !== capsLock;
      return (upper ? 0x41 : 0x61) + keyCode - 2017;
    }
    if (keyCode >= 2000 && keyCode <= 2009) {
      const digit = keyCode - 2000;
      return shift ? US_SHIFTED_DIGITS.charCodeAt(digit) : 0x30 + digit;
    }
    for (let i = 0; i < US_PUNCT_CODES.length; i++) {
      if (US_PUNCT_CODES[i] === keyCode) {
        return (shift ? US_PUNCT_SHIFTED : US_PUNCT_PLAIN).charCodeAt(i);
      }
    }
    return 0;
  }
}
