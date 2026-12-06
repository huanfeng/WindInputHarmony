// 布局仓库与布局 TOML 解析（移植自安卓 keyboard/LayoutRepository.kt）。
//
// 解析顺序（与桌面 resolve_data_file 同语义，失败静默回退）：
//   <用户根>/mobile/layouts/{id}.toml → 随包 data/layouts/{id}.toml → 代码内置。
//
// 平台差异：
// - 安卓的 java.io.File 换成可注入的 DataFile 接口（路径 / 修改时间 / 长度 / 读文本），
//   三级路径解析本身由调用方的 resolve 函数完成；
// - 解析 TOML 文本不在 ArkTS 里做：仓库经注入的 parseToml（调用方接绑定层 tomlToJson + JSON.parse）
//   拿到 TomlTable，LayoutParser 只吃 TomlTable；
// - 安卓的 @Synchronized 在这里不需要（ArkTS 单线程模型，prewarm 若放 worker 要另行考虑）。

import { TomlTable, tomlGet } from '../common/Toml';
import {
  KEYBOARD_LAYERS, KeyAction, KeyboardLayer, KeyboardLayouts, KeyDef, isLetterChar,
} from './KeyboardLayout';
import { LayoutIds } from './LayoutIds';
import { strictArray, strictBool, strictString, strictTableAt } from './TomlStrict';

/** 一个可读的数据文件（安卓的 java.io.File 的最小抽象） */
export interface DataFile {
  readonly path: string;
  /** 文件是否存在且是普通文件 */
  isFile(): boolean;
  /** 修改时间（毫秒）；不存在为 0 */
  lastModified(): number;
  /** 字节长度；不存在为 0 */
  length(): number;
  readText(): string;
}

/** 文本 → TomlTable（运行时：绑定层 tomlToJson + JSON.parse；失败抛错） */
export type TomlParser = (text: string) => TomlTable;

function layerFileId(layer: KeyboardLayer): string {
  switch (layer) {
    case KeyboardLayer.LETTERS:
      return 'qwerty';
    case KeyboardLayer.SYMBOLS:
      return 'symbols';
    default:
      return 'number';
  }
}

/** 解析结果：文件 + 修改时间 + 长度对得上才用 */
class Parsed {
  readonly path: string | null;
  readonly modified: number;
  readonly length: number;
  readonly rows: KeyDef[][];

  constructor(path: string | null, modified: number, length: number, rows: KeyDef[][]) {
    this.path = path;
    this.modified = modified;
    this.length = length;
    this.rows = rows;
  }
}

/**
 * 布局仓库：TOML 布局文件解析 + 三级覆盖解析。
 *
 * resolve：相对路径（如 `layouts/qwerty.toml`）→ 命中的文件，找不到返回 null。
 */
export class LayoutRepository {
  private resolve: (rel: string) => DataFile | null;
  private parseToml: TomlParser;
  private log: (msg: string) => void;
  private cache: Map<string, Parsed> = new Map<string, Parsed>();

  /** 九宫格拼音布局的文件 id（不是独立的层：开了九宫格时代替字母层，见 t9Rows） */
  private static readonly T9_ID: string = 't9';

  constructor(resolve: (rel: string) => DataFile | null, parseToml: TomlParser, log?: (msg: string) => void) {
    this.resolve = resolve;
    this.parseToml = parseToml;
    this.log = log === undefined ? (_msg: string): void => {} : log;
  }

  /** 某一层的键位。解析结果按层缓存：每次调用都读盘 + 整份 TOML 解析太贵 */
  rows(layer: KeyboardLayer): KeyDef[][] {
    return this.rowsOf(layerFileId(layer), (): KeyDef[][] => KeyboardLayouts.rows(layer));
  }

  /** 九宫格拼音的键位（`layouts/t9.toml`，缺失或解析失败回落到内置） */
  t9Rows(): KeyDef[][] {
    return this.rowsOf(LayoutRepository.T9_ID, (): KeyDef[][] => KeyboardLayouts.t9);
  }

  private rowsOf(id: string, builtin: () => KeyDef[][]): KeyDef[][] {
    const file = this.resolve(`layouts/${id}.toml`);
    const path = file === null ? null : file.path;
    const modified = file === null ? 0 : file.lastModified();
    const length = file === null ? 0 : file.length();
    const hit = this.cache.get(id);
    if (hit !== undefined && hit.path === path && hit.modified === modified && hit.length === length) {
      return hit.rows;
    }
    const rows = this.load(id, file, builtin);
    this.cache.set(id, new Parsed(path, modified, length, rows));
    return rows;
  }

  /** 把三层都解析进缓存（服务启动时先调一次，首次弹键盘就不用现场解析） */
  prewarm(): void {
    for (const layer of KEYBOARD_LAYERS) {
      this.rows(layer);
    }
    this.t9Rows();
  }

  private load(id: string, file: DataFile | null, builtin: () => KeyDef[][]): KeyDef[][] {
    if (file !== null) {
      try {
        const parsed = LayoutParser.parse(this.parseToml(file.readText()), (m: string): void => {
          this.log(`layout ${id}: ${m}`);
        });
        if (parsed.length !== 0) {
          return parsed;
        }
        this.log(`layout ${id} empty, fallback to builtin`);
      } catch (e) {
        this.log(`layout ${id} parse failed, fallback to builtin: ${e}`);
      }
    }
    return builtin();
  }
}

/** Kotlin `String.firstOrNull()`：首个 UTF-16 单元，空串 null */
function firstOrNull(s: string | null): string | null {
  return s === null || s.length === 0 ? null : s.charAt(0);
}

/** Kotlin `String.first()`：空串抛错 */
function firstOrThrow(s: string): string {
  if (s.length === 0) {
    throw new Error('Char sequence is empty.');
  }
  return s.charAt(0);
}

function charAtOrNull(s: string, i: number): string | null {
  return i >= 0 && i < s.length ? s.charAt(i) : null;
}

/** 宽度类数值：TOML 里 `1` 是整数、`0.5` 是浮点，两种都收；非数字当没写 */
function numberOf(t: TomlTable, key: string): number | null {
  const v = tomlGet(t, key);
  return typeof v === 'number' ? v as number : null;
}

function idOf(t: TomlTable): string {
  const s = strictString(t, 'id');
  return s === null ? '' : s;
}

/**
 * 布局 TOML 解析，格式见随包 data/layouts/qwerty.toml 头部注释。
 * 独立成纯函数对象：不依赖平台，host 单测直接跑。入参是已解析的 TomlTable。
 */
export class LayoutParser {
  /** warn：非致命问题（如 id 重复）的日志出口；默认丢弃 */
  static parse(toml: TomlTable, warn?: (msg: string) => void): KeyDef[][] {
    const rowsArray = strictArray(toml, 'rows');
    if (rowsArray === null) {
      return [];
    }
    const rows: KeyDef[][] = [];
    for (let i = 0; i < rowsArray.length; i++) {
      rows.push(parseRow(strictTableAt(rowsArray, i)));
    }
    return LayoutIds.assign(rows, warn);
  }
}

/**
 * 字符键。字母键不挂长按：视图按「小写 / 大写」自动生成气泡（主流做法），
 * 上滑字符仍保留；非字母键的上滑字符兼作长按气泡。
 */
function charKey(c: string, swipe: string | null, width: number = 1): KeyDef {
  const k = new KeyDef(c, KeyAction.text(c), width);
  k.swipeUp = swipe;
  k.longPress = isLetterChar(c) ? '' : (swipe !== null ? swipe : '');
  return k;
}

function parseRow(row: TomlTable): KeyDef[] {
  const keys = strictString(row, 'keys');
  if (keys !== null) {
    // 位置对齐的简写副字符串：swipe 第 i 位 = 第 i 键的上滑字符
    const swipeStr = strictString(row, 'swipe');
    const swipes = swipeStr === null ? '' : swipeStr;
    const out: KeyDef[] = [];
    for (let i = 0; i < keys.length; i++) {
      out.push(charKey(keys.charAt(i), charAtOrNull(swipes, i)));
    }
    return out;
  }
  const keyArray = strictArray(row, 'key');
  if (keyArray === null) {
    throw new Error('row 缺少 keys/key 字段');
  }
  return parseKeys(keyArray);
}

function parseKeys(keys: Object[]): KeyDef[] {
  const out: KeyDef[] = [];
  for (let i = 0; i < keys.length; i++) {
    const entry = strictTableAt(keys, i);

    const spacerW = numberOf(entry, 'spacer');
    if (spacerW !== null) {
      out.push(new KeyDef('', KeyAction.SPACER, spacerW).withId(idOf(entry)));
      continue;
    }

    const widthN = numberOf(entry, 'width');
    const width = widthN === null ? 1 : widthN;
    const rowSpanN = numberOf(entry, 'row_span');
    const rowSpan = rowSpanN === null ? 1 : Math.trunc(rowSpanN);
    const accentB = strictBool(entry, 'accent');
    const accent = accentB === null ? false : accentB;
    const longPressS = strictString(entry, 'long_press');
    const longPress = longPressS === null ? '' : longPressS;
    const lpiN = numberOf(entry, 'long_press_initial');
    const longPressInitial = lpiN === null ? 0 : Math.trunc(lpiN);
    const swipeUp = firstOrNull(strictString(entry, 'swipe_up'));

    const chars = strictString(entry, 'chars');
    if (chars !== null) {
      const swipeS = strictString(entry, 'swipe');
      const swipes = swipeS === null ? '' : swipeS;
      for (let ci = 0; ci < chars.length; ci++) {
        out.push(charKey(chars.charAt(ci), charAtOrNull(swipes, ci), width));
      }
      continue;
    }

    const commit = strictString(entry, 'commit');
    if (commit !== null) {
      const labelS = strictString(entry, 'label');
      const special = strictBool(entry, 'special');
      out.push(
        new KeyDef(labelS === null ? commit : labelS, KeyAction.commit(commit), width)
          .withSpecial(special === null ? false : special)
          .withEnText(firstOrNull(strictString(entry, 'en_text')))
          .withRowSpan(rowSpan)
          .withId(idOf(entry)),
      );
      continue;
    }

    const keypad = strictString(entry, 'keypad');
    if (keypad !== null) {
      const labelS = strictString(entry, 'label');
      out.push(
        new KeyDef(labelS === null ? keypad : labelS, KeyAction.keypad(firstOrThrow(keypad)), width)
          .withSwipeUp(swipeUp)
          .withLongPress(longPress, longPressInitial)
          .withId(idOf(entry)),
      );
      continue;
    }

    const text = strictString(entry, 'text');
    if (text !== null) {
      const ch = firstOrThrow(text);
      const labelS = strictString(entry, 'label');
      out.push(
        new KeyDef(labelS === null ? text : labelS, KeyAction.text(ch), width)
          .withSwipeUp(swipeUp)
          .withLongPress(longPress, longPressInitial)
          .withEnText(firstOrNull(strictString(entry, 'en_text')))
          .withEnSwipeUp(firstOrNull(strictString(entry, 'en_swipe_up')))
          .withId(idOf(entry)),
      );
      continue;
    }

    const name = strictString(entry, 'action');
    let action: KeyAction;
    switch (name) {
      case 'shift':
        action = KeyAction.SHIFT;
        break;
      case 'backspace':
        action = KeyAction.BACKSPACE;
        break;
      case 'enter':
        action = KeyAction.ENTER;
        break;
      case 'space':
        action = KeyAction.SPACE;
        break;
      case 'switch_symbols':
        action = KeyAction.SWITCH_SYMBOLS;
        break;
      case 'switch_lang':
        action = KeyAction.SWITCH_LANG;
        break;
      case 'emoji':
        action = KeyAction.EMOJI;
        break;
      case 'symbol_page':
        action = KeyAction.SYMBOL_PAGE;
        break;
      case 'number_pad':
        action = KeyAction.NUMBER_PAD;
        break;
      case 'clear_input':
        action = KeyAction.CLEAR_INPUT;
        break;
      default:
        throw new Error(`未知 action: ${name}`);
    }
    const label = strictString(entry, 'label');
    if (label === null) {
      throw new Error('功能键缺少 label');
    }
    // 功能键缺省灰底；空格缺省画成字母键的白底（豆包 / 微信都是白空格）。`special` 显式覆盖：
    // 九宫格里的小空格是灰的功能键。
    const specialB = strictBool(entry, 'special');
    const special = specialB === null ? !action.equals(KeyAction.SPACE) : specialB;
    out.push(
      new KeyDef(label, action, width)
        .withSpecial(special)
        .withRowSpan(rowSpan)
        .withAccent(accent)
        .withId(idOf(entry)),
    );
  }
  return out;
}
