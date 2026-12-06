// 把用户键位覆盖（KeymapParseResult）合并进布局（移植自安卓 KeymapMerge.kt）。纯函数。
//
// 合并后仍是 `KeyDef[][]`，视图与 LayoutTweaks 不用改接口；
// **没有覆盖时原样返回同一个对象**——不写 keymap.toml 的用户看到的键盘与此前逐项一致。
// 认不出的键位 id 跳过并告警（沿用「认不出就放过」）。
//
// 阶段 1 的取舍：
// - 单字符的上滑（`char` / 一个字的 `text`）直接写回 KeyDef.swipeUp，走原有的气泡、角标与引擎路径；
//   多字符文本与功能动作落在 KeyDef.upOut；下滑只有 KeyDef.downOut。
// - 长按气泡是「每字符一项」的字符串，所以气泡项只收单字符；多字符项跳过并告警。
// - 未实现的 `func`（目前只有 history）跳过并告警；`template` / `phrase` 在阶段 2 已支持。
// - 退格键有自己的手势机，覆盖一律不收。

import { KeyAction, KeyActionKind, KeyboardLayer, KeyDef } from '../KeyboardLayout';
import { GestureMap, Gesture, GestureOverride, KeyOutput, KeyOutputKind, KeymapParseResult } from './Keymap';
import { KeyTemplate } from './KeyTemplate';

/** 阶段 1 已实现的功能动作；白名单里其余名字（history）等阶段 2 */
export const IMPLEMENTED_FUNCS: string[] = [
  'select_all', 'cut', 'copy', 'paste', 'undo', 'redo', 'para_start', 'para_end', 'clipboard', 'symbol_page',
  'punct_toggle', 'one_hand', 'candidate_2', 'candidate_3',
];

/** Char / 单个字符的 Text → 字符，其余 null */
function singleChar(o: KeyOutput): string | null {
  if (o.kind === KeyOutputKind.CHAR) {
    return o.value;
  }
  if (o.kind === KeyOutputKind.TEXT && o.value.length === 1) {
    return o.value;
  }
  return null;
}

/** 多字符 Text、Template、Phrase 与已实现的 Func 可用；未实现的 Func 告警跳过 */
function supported(where: string, gesture: string, o: KeyOutput, warn: (msg: string) => void): boolean {
  switch (o.kind) {
    case KeyOutputKind.TEXT:
    case KeyOutputKind.TEMPLATE:
    case KeyOutputKind.PHRASE:
      return true;
    case KeyOutputKind.FUNC:
      if (IMPLEMENTED_FUNCS.indexOf(o.value) >= 0) {
        return true;
      }
      warn(`${where}.${gesture}：功能 ${o.value} 暂未实现，已跳过`);
      return false;
    default:
      warn(`${where}.${gesture}：该输出类型不支持，已跳过`);
      return false;
  }
}

function mergeKey(layer: string, key: KeyDef, g: GestureMap, warn: (msg: string) => void): KeyDef {
  if (key.action.kind === KeyActionKind.BACKSPACE) {
    warn(`layer.${layer}.${key.id}：退格键有自己的手势，覆盖已跳过`);
    return key;
  }
  let out = key;
  const where = `layer.${layer}.${key.id}`;
  const up = g.get(Gesture.SWIPE_UP);
  if (up !== undefined && up.output !== null) {
    const o = up.output;
    const c = singleChar(o);
    if (c !== null) {
      const n = out.copy();
      n.swipeUp = c;
      n.enSwipeUp = null;
      n.upOut = null;
      // 非字母键的上滑字符兼作长按气泡（charKey 的约定）；覆盖后一并换掉，免得角标与气泡不一致
      if (g.get(Gesture.LONG_PRESS) === undefined && key.swipeUp !== null && key.longPress === key.swipeUp) {
        n.longPress = c;
      }
      out = n;
    } else if (supported(where, 'swipe_up', o, warn)) {
      const n = out.copy();
      n.swipeUp = null;
      n.enSwipeUp = null;
      n.upOut = o;
      out = n;
    }
  }
  const down = g.get(Gesture.SWIPE_DOWN);
  if (down !== undefined && down.output !== null) {
    const o = down.output;
    if (singleChar(o) !== null || supported(where, 'swipe_down', o, warn)) {
      out = out.copy().withDownOut(o);
    }
  }
  const lp = g.get(Gesture.LONG_PRESS);
  if (lp !== undefined) {
    let chars = '';
    for (const item of lp.bubble) {
      const c = singleChar(item);
      if (c !== null) {
        chars += c;
      } else {
        warn(`${where}.long_press：气泡项只支持单个字符，已跳过 ${item.toString()}`);
      }
    }
    if (chars.length !== 0 || lp.bubble.length === 0) {
      out = out.copy().withLongPress(chars, 0);
    }
  }
  if (g.has(Gesture.TAP)) {
    warn(`${where}：阶段 1 不支持改点按，已跳过`);
  }
  return out;
}

export class KeymapMerge {
  static readonly IMPLEMENTED_FUNCS: string[] = IMPLEMENTED_FUNCS;

  /** 功能动作在键帽角标上显示的短名 */
  static funcLabel(name: string): string {
    switch (name) {
      case 'select_all':
        return '全选';
      case 'cut':
        return '剪切';
      case 'copy':
        return '复制';
      case 'paste':
        return '粘贴';
      case 'undo':
        return '撤销';
      case 'redo':
        return '重做';
      case 'para_start':
        return '行首';
      case 'para_end':
        return '行末';
      case 'clipboard':
        return '剪贴板';
      case 'symbol_page':
        return '符号';
      case 'punct_toggle':
        return '标点';
      case 'one_hand':
        return '单手';
      case 'candidate_2':
        return '次选';
      case 'candidate_3':
        return '三选';
      case 'history':
        return '历史';
      default:
        return name;
    }
  }

  static layerId(layer: KeyboardLayer): string {
    switch (layer) {
      case KeyboardLayer.LETTERS:
        return 'letters';
      case KeyboardLayer.SYMBOLS:
        return 'symbols';
      default:
        return 'number';
    }
  }

  static apply(rows: KeyDef[][], layer: KeyboardLayer, result: KeymapParseResult,
    warn?: (msg: string) => void): KeyDef[][] {
    const w: (msg: string) => void = warn === undefined ? (_m: string): void => {} : warn;
    const id = KeymapMerge.layerId(layer);
    const overrides = result.layers.get(id);
    if (overrides === undefined) {
      return rows;
    }
    const used = new Set<string>();
    const merged: KeyDef[][] = rows.map((row: KeyDef[]): KeyDef[] => row.map((key: KeyDef): KeyDef => {
      const g = overrides.get(key.id);
      if (g === undefined || key.id.length === 0 || key.action.kind === KeyActionKind.SPACER) {
        return key;
      }
      used.add(key.id);
      return mergeKey(id, key, g, w);
    }));
    for (const k of overrides.keys()) {
      if (!used.has(k)) {
        w(`layer.${id} 里的键位 ${k} 在当前布局找不到，已跳过`);
      }
    }
    return merged;
  }

  /** 角标上显示的短名：文本原样、功能 / 模板 / 短语取各自的名字 */
  static outputLabel(o: KeyOutput): string | null {
    switch (o.kind) {
      case KeyOutputKind.CHAR:
      case KeyOutputKind.TEXT:
        return o.value;
      case KeyOutputKind.FUNC:
        return KeymapMerge.funcLabel(o.value);
      case KeyOutputKind.TEMPLATE:
        return KeyTemplate.label(o.value);
      default:
        return o.value;
    }
  }

  /**
   * R7（开关打开时由 Service 调用）：空格 / 中英切换键的上滑本来是空槽，在预编辑时拿来选候选——
   * space 空格上滑选第二候选，lang 中英键上滑选第三候选，两个开关各管各的。
   * **只填空槽**：用户在 keymap.toml 里绑过的、或本来就有上滑字符的键不碰；没有编码时 Service 侧什么也不做。
   */
  static fillCandidateSwipes(rows: KeyDef[][], space: boolean, lang: boolean): KeyDef[][] {
    return rows.map((row: KeyDef[]): KeyDef[] => row.map((k: KeyDef): KeyDef => {
      let func: string | null = null;
      if (space && k.action.equals(KeyAction.SPACE)) {
        func = 'candidate_2';
      } else if (lang && k.action.equals(KeyAction.SWITCH_LANG)) {
        func = 'candidate_3';
      }
      if (func !== null && k.upOut === null && k.swipeUp === null) {
        return k.copy().withUpOut(KeyOutput.func(func));
      }
      return k;
    }));
  }
}
