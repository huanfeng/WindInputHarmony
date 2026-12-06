// 「自定义键位」页的编辑模型：界面状态与 GestureOverride 之间的换算（移植自安卓
// settings/KeymapEditModel.kt）。纯函数；页面本身只管摆控件。
//
// 类型一律用键盘区的正式导出（keyboard/KeyboardLayout 的 KeyDef / KeyAction、keyboard/keymap/Keymap 的
// Gesture / GestureOverride / KeyOutput、KeymapMerge 的功能白名单），不再留本地最小副本。
import { KeyActionKind, KeyDef } from '../keyboard/KeyboardLayout';
import { Gesture, GestureOverride, KeyGestureMap, KeyOutput, KeyOutputKind, LayerMap } from '../keyboard/keymap/Keymap';
import { KeymapWriter } from '../keyboard/keymap/KeymapWriter';

/** 单键编辑页里一行的「类型」 */
export enum EditKind {
  NONE,
  TEXT,
  TEMPLATE,
  PHRASE,
  FUNC,
}

export function editKindLabel(k: EditKind): string {
  if (k === EditKind.NONE) {
    return '不改';
  }
  if (k === EditKind.TEXT) {
    return '字符 / 文本';
  }
  if (k === EditKind.TEMPLATE) {
    return '日期时间';
  }
  if (k === EditKind.PHRASE) {
    return '短语';
  }
  return '功能';
}

/** 功能下拉的可选项（= 已实现的白名单，按常用次序） */
export const FUNC_CHOICES: string[] = [
  'select_all', 'cut', 'copy', 'paste', 'undo', 'redo', 'para_start', 'para_end',
  'clipboard', 'symbol_page', 'punct_toggle', 'one_hand', 'candidate_2', 'candidate_3',
];
// 安卓在初始化时 check(FUNC_CHOICES ⊆ KeymapMerge.IMPLEMENTED_FUNCS)；这里由单测 funcChoicesAreAllImplementedAndLabelled 核对。

/** 模板的常用写法（输入框里也可以自己拼，如 `今天是{date_cn}`） */
export const TEMPLATE_CHOICES: string[] = ['{date}', '{date_cn}', '{time}', '{datetime}', '{weekday}'];

/** 常用符号快捷条：手机上不用手敲中文标点 */
export const QUICK_SYMBOLS: string = '《》〔〕「」『』·—…（）、';

/** 能编辑的键：字符键与空格 / 中英等功能键；退格有自己的手势机，占位空白不是键 */
export function keyEditable(key: KeyDef): boolean {
  return key.id.length > 0 && key.action.kind !== KeyActionKind.SPACER && key.action.kind !== KeyActionKind.BACKSPACE;
}

export function kindOf(o: KeyOutput | null): EditKind {
  if (o === null) {
    return EditKind.NONE;
  }
  if (o.kind === KeyOutputKind.CHAR || o.kind === KeyOutputKind.TEXT) {
    return EditKind.TEXT;
  }
  if (o.kind === KeyOutputKind.TEMPLATE) {
    return EditKind.TEMPLATE;
  }
  if (o.kind === KeyOutputKind.PHRASE) {
    return EditKind.PHRASE;
  }
  return EditKind.FUNC;
}

export function inputOf(o: KeyOutput | null): string {
  return o === null ? '' : o.value;
}

/** 类型 + 输入 → 输出；空输入、不在白名单的功能名都得 null（= 这一行不覆盖） */
export function outputOf(kind: EditKind, input: string): KeyOutput | null {
  if (kind === EditKind.NONE || input.length === 0) {
    return null;
  }
  if (kind === EditKind.TEXT) {
    return KeyOutput.text(input);
  }
  if (kind === EditKind.TEMPLATE) {
    return KeyOutput.template(input);
  }
  if (kind === EditKind.PHRASE) {
    return KeyOutput.phrase(input);
  }
  return FUNC_CHOICES.includes(input) ? KeyOutput.func(input) : null;
}

/** Kotlin Char.isWhitespace：Unicode 空白与空格类字符，加上 U+001C..001F 分隔符（JS 的 \s 多一个 BOM，去掉） */
function isWhitespaceChar(ch: string): boolean {
  return ch !== '﻿' && /[\s\u001c-\u001f]/.test(ch);
}

function isSurrogateCode(code: number): boolean {
  return code >= 0xD800 && code <= 0xDFFF;
}

/** 长按气泡：输入框里每个字符一项（气泡就是按字符排的）；空白去掉、代理项去掉、重复只留一个 */
export function bubbleFromString(s: string): KeyOutput[] {
  const seen = new Set<string>();
  const out: KeyOutput[] = [];
  for (let i = 0; i < s.length; i++) {
    const ch = s.charAt(i);
    if (isWhitespaceChar(ch) || isSurrogateCode(s.charCodeAt(i)) || seen.has(ch)) {
      continue;
    }
    seen.add(ch);
    out.push(KeyOutput.text(ch));
  }
  return out;
}

export function bubbleToString(items: KeyOutput[]): string {
  return items.map((it: KeyOutput) => inputOf(it)).join('');
}

/** 一键下的手势覆盖：手势 → 覆盖 */
export type GestureEdits = Map<string, Map<Gesture, GestureOverride>>;

/** 改一键一个手势；ov 为 null 即恢复默认（去掉这条覆盖），键下没有手势了整键去掉 */
export function withGesture(edits: GestureEdits, keyId: string, gesture: Gesture, ov: GestureOverride | null): GestureEdits {
  const g = new Map<Gesture, GestureOverride>();
  const cur = edits.get(keyId);
  if (cur !== undefined) {
    cur.forEach((v: GestureOverride, k: Gesture) => {
      g.set(k, v);
    });
  }
  if (ov === null) {
    g.delete(gesture);
  } else {
    g.set(gesture, ov);
  }
  const out: GestureEdits = new Map<string, Map<Gesture, GestureOverride>>();
  edits.forEach((v: Map<Gesture, GestureOverride>, k: string) => {
    out.set(k, v);
  });
  if (g.size === 0) {
    out.delete(keyId);
  } else {
    out.set(keyId, g);
  }
  return out;
}

/** 页面编辑的层：本阶段只做字母层（数字 / 符号页的键位另议） */
export const EDIT_LAYER: string = 'letters';

/** 设置页写的覆盖文件（与手写的 keymap.toml 分开，叠加时手写的优先） */
export const KEYMAP_EDITOR_FILE: string = 'keymap_editor.toml';

/** 解析结果里字母层的覆盖 → 编辑状态（没有 = 空表） */
export function editsOfLayers(layers: LayerMap): GestureEdits {
  const out: GestureEdits = new Map<string, Map<Gesture, GestureOverride>>();
  const l: KeyGestureMap | undefined = layers.get(EDIT_LAYER);
  if (l !== undefined) {
    l.forEach((v: Map<Gesture, GestureOverride>, k: string) => {
      out.set(k, v);
    });
  }
  return out;
}

/**
 * 编辑状态 → keymap_editor.toml 的整份文本；没有任何覆盖返回 null（= 删文件，回到零开销）。
 * 安卓 persist 里「写 tmp 再 rename」的原子性由 file.write 的原子写承担。
 */
export function editorFileText(edits: GestureEdits): string | null {
  if (edits.size === 0) {
    return null;
  }
  const layers: LayerMap = new Map<string, KeyGestureMap>();
  layers.set(EDIT_LAYER, edits);
  return KeymapWriter.write(layers);
}

/** 键盘布局页「自定义键位」入口的副标题 */
export function keymapEntrySummary(count: number): string {
  return count === 0 ? '点选键盘上的键，改它的上滑 / 下滑 / 长按' : `已自定义 ${count} 个键`;
}

export const KEYMAP_NOTE_HAND_WRITTEN: string = 'keymap.toml 里手写了这一项，优先于本页的设置';
export const KEYMAP_HINT_NO_SELECTION: string = '点上面键盘里的一个键开始。圆点表示这个键已自定义；退格键有自己的手势，不能改。';

/** 「全部恢复默认」确认框的正文 */
export function keymapResetAllText(count: number): string {
  return `本页自定义的 ${count} 个键都回到出厂 / 预设。手写的 keymap.toml 不受影响。`;
}
