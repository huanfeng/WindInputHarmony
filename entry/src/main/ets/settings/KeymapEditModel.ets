// 「自定义键位」页的编辑模型：界面状态与 GestureOverride 之间的换算（移植自安卓
// settings/KeymapEditModel.kt）。纯函数；页面本身只管摆控件。
//
// 依赖键盘区的类型（KeyDef / KeyAction / KeyOutput / Gesture / GestureOverride / KeymapMerge），
// 键盘区的模块尚未落地，这里用最小本地类型顶上，字段与取值照安卓：
// - KeyOutput 族：KeyOutputChar / Text / Template / Phrase / Func，用 kind 判别；
// - Gesture：toml 名同安卓；
// - KeyDef 只留 editable 要看的两项（id、动作种类），见 EditableKey；
// - 已实现的功能白名单 IMPLEMENTED_FUNCS 照抄 KeymapMerge.IMPLEMENTED_FUNCS。
// 键盘区落地后把这些换成它的导出即可（形状一致）。

/** 手势 */
export enum Gesture {
  TAP,
  SWIPE_UP,
  SWIPE_DOWN,
  LONG_PRESS,
}

export enum KeyOutputKind {
  CHAR,
  TEXT,
  TEMPLATE,
  PHRASE,
  FUNC,
}

/** 手势触发后「做什么」；按 kind 取 text（字符 / 文本 / 模板 / 短语 id / 功能名都放在 text 里） */
export class KeyOutput {
  kind: KeyOutputKind;
  /** CHAR 是单个字符；TEXT 是文本；TEMPLATE 是模板；PHRASE 是短语 id；FUNC 是功能名 */
  text: string;

  constructor(kind: KeyOutputKind, text: string) {
    this.kind = kind;
    this.text = text;
  }

  static char(c: string): KeyOutput {
    return new KeyOutput(KeyOutputKind.CHAR, c);
  }

  static text(s: string): KeyOutput {
    return new KeyOutput(KeyOutputKind.TEXT, s);
  }

  static template(s: string): KeyOutput {
    return new KeyOutput(KeyOutputKind.TEMPLATE, s);
  }

  static phrase(id: string): KeyOutput {
    return new KeyOutput(KeyOutputKind.PHRASE, id);
  }

  static func(name: string): KeyOutput {
    return new KeyOutput(KeyOutputKind.FUNC, name);
  }
}

export class GestureOverride {
  output: KeyOutput | null;
  bubble: KeyOutput[];

  constructor(output: KeyOutput | null = null, bubble: KeyOutput[] = []) {
    this.output = output;
    this.bubble = bubble;
  }
}

/** 键动作的种类（只区分 editable 关心的几种） */
export enum EditableKeyAction {
  TEXT,
  SPACE,
  BACKSPACE,
  SPACER,
  OTHER,
}

/** 键盘区 KeyDef 的最小替身：键位 id 与动作种类 */
export class EditableKey {
  id: string;
  action: EditableKeyAction;

  constructor(id: string, action: EditableKeyAction) {
    this.id = id;
    this.action = action;
  }
}

/** 已实现的功能动作白名单（照 KeymapMerge.IMPLEMENTED_FUNCS） */
export const IMPLEMENTED_FUNCS: Set<string> = new Set<string>([
  'select_all', 'cut', 'copy', 'paste', 'undo', 'redo', 'para_start', 'para_end', 'clipboard', 'symbol_page',
  'punct_toggle', 'one_hand', 'candidate_2', 'candidate_3',
]);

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
// 安卓在初始化时 check(FUNC_CHOICES ⊆ IMPLEMENTED_FUNCS)；这里由单测 funcChoicesAreAllImplementedAndLabelled 核对。

/** 模板的常用写法（输入框里也可以自己拼，如 `今天是{date_cn}`） */
export const TEMPLATE_CHOICES: string[] = ['{date}', '{date_cn}', '{time}', '{datetime}', '{weekday}'];

/** 常用符号快捷条：手机上不用手敲中文标点 */
export const QUICK_SYMBOLS: string = '《》〔〕「」『』·—…（）、';

/** 能编辑的键：字符键与空格 / 中英等功能键；退格有自己的手势机，占位空白不是键 */
export function keyEditable(key: EditableKey): boolean {
  return key.id.length > 0 && key.action !== EditableKeyAction.SPACER && key.action !== EditableKeyAction.BACKSPACE;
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
  return o === null ? '' : o.text;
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
