// 邻键纠错认哪些键、报什么键位（同安卓 keyboard/KeyboardView.kt 的 touchCodeChar / letterGeometry）。
//
// 纯逻辑模块：只依赖键盘布局的类型。
import { KeyActionKind } from './KeyboardLayout';

/** 一个编码键的位置：字符、中心与尺寸（vp，与触点同一坐标系） */
export class KeyGeom {
  ch: string;
  cx: number;
  cy: number;
  w: number;
  h: number;

  constructor(ch: string, cx: number, cy: number, w: number, h: number) {
    this.ch = ch;
    this.cx = cx;
    this.cy = cy;
    this.w = w;
    this.h = h;
  }
}

/** 邻键纠错认的编码键：26 键的小写字母、九宫格的数字键 2–9；别的键（含九宫格分词键）为 null */
export function touchCodeChar(kind: KeyActionKind, value: string): string | null {
  if (value.length !== 1) {
    return null;
  }
  if (kind === KeyActionKind.TEXT) {
    return value >= 'a' && value <= 'z' ? value : null;
  }
  if (kind === KeyActionKind.KEYPAD) {
    return value >= '2' && value <= '9' ? value : null;
  }
  return null;
}
