// `<userRoot>/mobile/keymap.toml`（用户键位覆盖，只存差异）的读取器（移植自安卓 KeymapParser.kt）。
//
// 平台差异：TOML 文本不在 ArkTS 里解析。parse 吃已解析的 TomlTable；需要「语法错误整份忽略」
// 语义的调用方用 parseText / load，它们经注入的 parseToml（绑定层 tomlToJson + JSON.parse）取表，
// 解析抛错就按语法错误处理。安卓里 tomlj 的语法错误文案换成运行时错误文本，条数一致（一条）。
//
// 容错原则（与「解析失败回退」同一哲学，但粒度更细）：
// - 文件不存在 / 空文件：无覆盖；
// - 缺 `version`：按 1；
// - `version` 高于 SUPPORTED_VERSION：整份忽略并置 tooNew（不改文件）；
// - TOML 语法错误：整份读不出来，无覆盖并给一条警告（无法部分解析）；
// - 拼错字段 / 未知手势 / 未知 func / 输出写法不对：只跳过那一项，记警告，其余照常生效。

import { TomlTable, asTable, tomlGet, tomlHas, tomlKeys } from '../../common/Toml';
import { DataFile, TomlParser } from '../LayoutRepository';
import { strictString, strictTable } from '../TomlStrict';
import {
  GESTURES, Gesture, GestureMap, GestureOverride, KeyGestureMap, KeyOutput, KeymapParseResult, LayerMap,
  gestureFromToml,
} from './Keymap';

export const SUPPORTED_VERSION: number = 1;
const INT_MAX: number = 2147483647;

/** 层 id 与布局文件名一致 */
export const LAYERS: string[] = ['letters', 'symbols', 'number'];

/**
 * 功能动作白名单：不开放任意代码。认不出的名字一律跳过。
 */
export const FUNC_WHITELIST: string[] = [
  'punct_toggle', 'one_hand', 'undo', 'redo', 'symbol_page', 'clipboard',
  'select_all', 'cut', 'copy', 'paste', 'history', 'para_start', 'para_end', 'candidate_2', 'candidate_3',
];

const OUTPUT_FIELDS: string[] = ['char', 'text', 'template', 'phrase', 'func'];

/** 键位表的小节名；`bottom` 是 `key` 的别名（底行逗号 / 句号 / 空格等也是普通键位 id） */
const KEY_SECTIONS: string[] = ['key', 'bottom'];

function baseName(path: string): string {
  const i = path.lastIndexOf('/');
  return i < 0 ? path : path.substring(i + 1);
}

export class KeymapParser {
  static readonly SUPPORTED_VERSION: number = SUPPORTED_VERSION;
  static readonly LAYERS: string[] = LAYERS;
  static readonly FUNC_WHITELIST: string[] = FUNC_WHITELIST;

  static load(file: DataFile, parseToml: TomlParser): KeymapParseResult {
    if (!file.isFile()) {
      return KeymapParseResult.empty();
    }
    try {
      return KeymapParser.parseText(file.readText(), parseToml);
    } catch (e) {
      return KeymapParseResult.empty().withWarnings([`读取 ${baseName(file.path)} 失败：${e}`]);
    }
  }

  /** 文本入口：TOML 语法错误整份忽略并给一条警告，不抛 */
  static parseText(text: string, parseToml: TomlParser): KeymapParseResult {
    let doc: TomlTable;
    try {
      doc = parseToml(text);
    } catch (e) {
      return new KeymapParseResult(1, false, new Map<string, KeyGestureMap>(),
        [`keymap.toml 语法错误，整份忽略：${e}`]);
    }
    return KeymapParser.parse(doc);
  }

  static parse(doc: TomlTable): KeymapParseResult {
    const warnings: string[] = [];

    const version = readVersion(doc, warnings);
    if (version > SUPPORTED_VERSION) {
      return new KeymapParseResult(version, true, new Map<string, KeyGestureMap>(),
        [`keymap.toml 的 version=${version} 高于本版本支持的 ${SUPPORTED_VERSION}，已忽略`]);
    }

    for (const key of tomlKeys(doc)) {
      if (key !== 'version' && key !== 'layer') {
        warnings.push(`未知顶层字段 ${key}，已跳过`);
      }
    }

    const layers: LayerMap = new Map<string, KeyGestureMap>();
    const layerTable = strictTable(doc, 'layer');
    if (layerTable !== null) {
      for (const layerId of tomlKeys(layerTable)) {
        const table = strictTable(layerTable, layerId);
        if (LAYERS.indexOf(layerId) < 0 || table === null) {
          warnings.push(`未知键盘层 layer.${layerId}，已跳过`);
          continue;
        }
        const parsed = parseLayer(layerId, table, warnings);
        if (parsed.size !== 0) {
          layers.set(layerId, parsed);
        }
      }
    }
    return new KeymapParseResult(version, false, layers, warnings);
  }
}

function readVersion(doc: TomlTable, warnings: string[]): number {
  if (!tomlHas(doc, 'version')) {
    return 1;
  }
  const v = tomlGet(doc, 'version');
  // 安卓是 `as? Long`：只收整数；浮点、字符串都算「不是正整数」
  if (typeof v !== 'number' || !Number.isInteger(v as number) || (v as number) < 1 || (v as number) > INT_MAX) {
    warnings.push('version 不是正整数，按 1 处理');
    return 1;
  }
  return v as number;
}

function parseLayer(layerId: string, layer: TomlTable, warnings: string[]): KeyGestureMap {
  const out: KeyGestureMap = new Map<string, GestureMap>();
  for (const section of tomlKeys(layer)) {
    const keys = strictTable(layer, section);
    if (KEY_SECTIONS.indexOf(section) < 0 || keys === null) {
      warnings.push(`layer.${layerId}.${section} 不认识（应为 key / bottom），已跳过`);
      continue;
    }
    for (const keyId of tomlKeys(keys)) {
      const gestures = strictTable(keys, keyId);
      if (gestures === null) {
        warnings.push(`layer.${layerId}.${section}.${keyId} 应是一张表，已跳过`);
        continue;
      }
      const parsed = parseGestures(`layer.${layerId}.${section}.${keyId}`, gestures, warnings);
      if (parsed.size !== 0) {
        let into = out.get(keyId);
        if (into === undefined) {
          into = new Map<Gesture, GestureOverride>();
          out.set(keyId, into);
        }
        const target: GestureMap = into;
        parsed.forEach((v: GestureOverride, g: Gesture) => {
          target.set(g, v);
        });
      }
    }
  }
  return out;
}

function parseGestures(path: string, t: TomlTable, warnings: string[]): GestureMap {
  const out: GestureMap = new Map<Gesture, GestureOverride>();
  for (const name of tomlKeys(t)) {
    const gesture = gestureFromToml(name);
    if (gesture === null) {
      warnings.push(`${path}.${name} 不是已知手势（${GESTURES.map((g: Gesture): string => g as string).join(', ')}），已跳过`);
      continue;
    }
    const raw = tomlGet(t, name);
    let ov: GestureOverride | null;
    if (gesture === Gesture.LONG_PRESS) {
      ov = parseBubble(`${path}.${name}`, raw, warnings);
    } else {
      const o = parseOutput(`${path}.${name}`, raw, warnings);
      ov = o === null ? null : new GestureOverride(o);
    }
    if (ov !== null) {
      out.set(gesture, ov);
    }
  }
  return out;
}

/** 长按：输出数组（每项字符串 = Text，或带 char/text/… 的表）；空数组 = 无气泡，也算有效覆盖 */
function parseBubble(path: string, v: Object | null, warnings: string[]): GestureOverride | null {
  if (v === null || !Array.isArray(v)) {
    warnings.push(`${path} 应是数组，已跳过`);
    return null;
  }
  const arr = v as Object[];
  const items: KeyOutput[] = [];
  for (let i = 0; i < arr.length; i++) {
    const o = parseOutput(`${path}[${i}]`, arr[i], warnings);
    if (o !== null) {
      items.push(o);
    }
  }
  return new GestureOverride(null, items);
}

function parseOutput(path: string, v: Object | null, warnings: string[]): KeyOutput | null {
  if (typeof v === 'string') {
    const s = v as string;
    if (s.length === 0) {
      warnings.push(`${path} 不能是空字符串，已跳过`);
      return null;
    }
    return KeyOutput.text(s);
  }
  const table = asTable(v);
  if (table === null) {
    warnings.push(`${path} 应是 { text = "…" } 这样的表，已跳过`);
    return null;
  }
  const fields = tomlKeys(table);
  const unknown = fields.filter((f: string): boolean => OUTPUT_FIELDS.indexOf(f) < 0);
  if (unknown.length !== 0) {
    warnings.push(`${path} 含未知字段 ${unknown.join(', ')}，已跳过`);
    return null;
  }
  if (fields.length !== 1) {
    warnings.push(`${path} 需要且只能有一个输出字段（${OUTPUT_FIELDS.join(', ')}），已跳过`);
    return null;
  }
  const field = fields[0];
  const s = strictString(table, field);
  if (s === null || s.length === 0) {
    warnings.push(`${path}.${field} 应是非空字符串，已跳过`);
    return null;
  }
  switch (field) {
    case 'char':
      if (s.length === 1) {
        return KeyOutput.ch(s);
      }
      warnings.push(`${path}.char 必须是单个字符，已跳过`);
      return null;
    case 'text':
      return KeyOutput.text(s);
    case 'template':
      return KeyOutput.template(s);
    case 'phrase':
      return KeyOutput.phrase(s);
    default:
      if (FUNC_WHITELIST.indexOf(s) >= 0) {
        return KeyOutput.func(s);
      }
      warnings.push(`${path}.func 的 "${s}" 不在白名单内，已跳过`);
      return null;
  }
}
