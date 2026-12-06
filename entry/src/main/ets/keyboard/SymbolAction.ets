// 上滑 / 长按气泡符号 → 动作（同安卓 keyboard/KeyboardView.kt 的 symbolActionFor，被 SymbolActionTest 覆盖）。
//
// ASCII 走引擎；非 ASCII 字面字符引擎翻不出 VK，直接上屏。
// 中文标点关闭时，字面的全角引号退回半角 `"`（与同一排 h 键经引擎出半角保持对称）。
import { KeyAction } from './KeyboardLayout';

export function symbolActionFor(c: string, chinesePunct: boolean): KeyAction {
  if (c.charCodeAt(0) < 0x80) {
    return KeyAction.text(c);
  }
  if (c === '”' || c === '“') {
    return chinesePunct ? KeyAction.commit(c) : KeyAction.text('"');
  }
  return KeyAction.commit(c);
}
