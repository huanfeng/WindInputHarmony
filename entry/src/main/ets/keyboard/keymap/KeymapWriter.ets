// 把「自定义键位」页的编辑结果写成 keymap.toml 格式（移植自安卓 KeymapWriter.kt，与 KeymapParser 互逆）。纯函数。
//
// 直接拼 TOML 文本（与安卓输出逐字一致，调用方原样写文件）。只输出差异：没有任何覆盖的键不出现。
// 输出稳定（层、键位、手势按固定次序），便于同步与比对。

import { GESTURES, Gesture, GestureMap, GestureOverride, KeyGestureMap, KeyOutput, KeyOutputKind, LayerMap }
  from './Keymap';
import { LAYERS } from './KeymapParser';

const HEADER: string = '# 由「设置 → 键盘 → 自定义键位」生成，页面会整份重写它；\n' +
  '# 想手写 / 保留自己的注释，请改 keymap.toml（它的优先级更高，不会被页面改动）。\n';

/** 键位 id 里只有字母 / 数字 / `_` / `-` 才能裸写（Kotlin isLetterOrDigit：Unicode 字母与十进制数字） */
const BARE_KEY: RegExp = /^[\p{L}\p{Nd}_-]+$/u;

/** TOML 基本字符串转义（控制字符、引号、反斜杠） */
export function quote(s: string): string {
  let sb = '"';
  for (let i = 0; i < s.length; i++) {
    const c = s.charAt(i);
    const code = s.charCodeAt(i);
    if (c === '"') {
      sb += '\\"';
    } else if (c === '\\') {
      sb += '\\\\';
    } else if (c === '\n') {
      sb += '\\n';
    } else if (c === '\t') {
      sb += '\\t';
    } else if (c === '\r') {
      sb += '\\r';
    } else if (code < 0x20) {
      sb += '\\u' + code.toString(16).padStart(4, '0');
    } else {
      sb += c;
    }
  }
  return sb + '"';
}

function output(o: KeyOutput): string {
  switch (o.kind) {
    case KeyOutputKind.CHAR:
      return `{ char = ${quote(o.value)} }`;
    case KeyOutputKind.TEXT:
      return `{ text = ${quote(o.value)} }`;
    case KeyOutputKind.TEMPLATE:
      return `{ template = ${quote(o.value)} }`;
    case KeyOutputKind.PHRASE:
      return `{ phrase = ${quote(o.value)} }`;
    default:
      return `{ func = ${quote(o.value)} }`;
  }
}

function bareOrQuoted(id: string): string {
  return id.length !== 0 && BARE_KEY.test(id) ? id : quote(id);
}

function gestureLine(g: Gesture, ov: GestureOverride): string | null {
  if (g === Gesture.TAP) {
    return null;
  }
  if (g === Gesture.LONG_PRESS) {
    return 'long_press = [' + ov.bubble.map((b: KeyOutput): string => output(b)).join(', ') + ']';
  }
  return ov.output === null ? null : `${g as string} = ${output(ov.output)}`;
}

export class KeymapWriter {
  static quote(s: string): string {
    return quote(s);
  }

  static write(layers: LayerMap): string {
    let sb = HEADER + 'version = 1\n';
    const layerIds = LAYERS.slice().sort();
    for (const layer of layerIds) {
      const keys: KeyGestureMap | undefined = layers.get(layer);
      if (keys === undefined) {
        continue;
      }
      const keyIds: string[] = [];
      for (const k of keys.keys()) {
        keyIds.push(k);
      }
      keyIds.sort();
      for (const keyId of keyIds) {
        const gestures: GestureMap = keys.get(keyId) as GestureMap;
        const lines: string[] = [];
        for (const g of GESTURES) {
          const ov = gestures.get(g);
          if (ov === undefined) {
            continue;
          }
          const line = gestureLine(g, ov);
          if (line !== null) {
            lines.push(line);
          }
        }
        if (lines.length === 0) {
          continue;
        }
        sb += `\n[layer.${layer}.key.${bareOrQuoted(keyId)}]\n`;
        for (const l of lines) {
          sb += l + '\n';
        }
      }
    }
    return sb;
  }
}
