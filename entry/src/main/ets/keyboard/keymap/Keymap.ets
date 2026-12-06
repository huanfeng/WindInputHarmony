// 键位覆盖的数据模型（移植自安卓 keyboard/keymap/Keymap.kt）。

/** 键位手势。左右滑不做（非主流，与空格移光标冲突） */
export enum Gesture {
  TAP = 'tap',
  SWIPE_UP = 'swipe_up',
  SWIPE_DOWN = 'swipe_down',
  LONG_PRESS = 'long_press',
}

/** 与安卓 Gesture.entries 同序（写出 keymap.toml 时按此序） */
export const GESTURES: Gesture[] = [Gesture.TAP, Gesture.SWIPE_UP, Gesture.SWIPE_DOWN, Gesture.LONG_PRESS];

export function gestureFromToml(name: string): Gesture | null {
  for (const g of GESTURES) {
    if (g === name) {
      return g;
    }
  }
  return null;
}

export enum KeyOutputKind {
  /** 单字符，经引擎（中英形态随模式） */
  CHAR = 'Char',
  /** 原样上屏，不经引擎 */
  TEXT = 'Text',
  /** 上屏时现算的模板，如 `{date}` */
  TEMPLATE = 'Template',
  /** 引用短语库条目 */
  PHRASE = 'Phrase',
  /** 功能动作，名字在 KeymapParser.FUNC_WHITELIST 内 */
  FUNC = 'Func',
}

/**
 * 手势触发后「做什么」。安卓是 sealed interface 五个 data class，这里合成一个带 kind 的 class，
 * value 依次是：字符 / 文本 / 模板 / 短语 id / 功能名。
 */
export class KeyOutput {
  readonly kind: KeyOutputKind;
  readonly value: string;

  private constructor(kind: KeyOutputKind, value: string) {
    this.kind = kind;
    this.value = value;
  }

  static ch(c: string): KeyOutput {
    return new KeyOutput(KeyOutputKind.CHAR, c);
  }

  static text(text: string): KeyOutput {
    return new KeyOutput(KeyOutputKind.TEXT, text);
  }

  static template(template: string): KeyOutput {
    return new KeyOutput(KeyOutputKind.TEMPLATE, template);
  }

  static phrase(id: string): KeyOutput {
    return new KeyOutput(KeyOutputKind.PHRASE, id);
  }

  static func(name: string): KeyOutput {
    return new KeyOutput(KeyOutputKind.FUNC, name);
  }

  equals(o: KeyOutput | null): boolean {
    return o !== null && o.kind === this.kind && o.value === this.value;
  }

  /** 与 Kotlin data class 的 toString 同形：告警文案里会拼进它 */
  toString(): string {
    switch (this.kind) {
      case KeyOutputKind.CHAR:
        return `Char(c=${this.value})`;
      case KeyOutputKind.TEXT:
        return `Text(text=${this.value})`;
      case KeyOutputKind.TEMPLATE:
        return `Template(template=${this.value})`;
      case KeyOutputKind.PHRASE:
        return `Phrase(id=${this.value})`;
      default:
        return `Func(name=${this.value})`;
    }
  }
}

/** 一个手势的覆盖：[output] 是点按 / 上滑 / 下滑的输出；长按用 [bubble]（气泡项，顺序即位置） */
export class GestureOverride {
  readonly output: KeyOutput | null;
  readonly bubble: KeyOutput[];

  constructor(output: KeyOutput | null = null, bubble: KeyOutput[] = []) {
    this.output = output;
    this.bubble = bubble;
  }
}

export type GestureMap = Map<Gesture, GestureOverride>;
/** 键位 id → 手势 → 覆盖 */
export type KeyGestureMap = Map<string, GestureMap>;
/** 层 id（letters / symbols / number）→ 键位 */
export type LayerMap = Map<string, KeyGestureMap>;

/**
 * 解析结果。
 *
 * tooNew：文件 `version` 高于本版本支持 → 整份忽略（layers 为空），**不覆盖、不删除**文件，
 *   设置页据此提示「配置来自更新版本」。
 * warnings：被跳过的项（拼错字段、未知手势、未知 func…），不让整份失效。
 */
export class KeymapParseResult {
  readonly version: number;
  readonly tooNew: boolean;
  readonly layers: LayerMap;
  readonly warnings: string[];

  constructor(version: number, tooNew: boolean, layers: LayerMap, warnings: string[]) {
    this.version = version;
    this.tooNew = tooNew;
    this.layers = layers;
    this.warnings = warnings;
  }

  /** 空结果（每次新建，免得调用方改了共享实例；比较时按值） */
  static empty(): KeymapParseResult {
    return new KeymapParseResult(1, false, new Map<string, KeyGestureMap>(), []);
  }

  withWarnings(warnings: string[]): KeymapParseResult {
    return new KeymapParseResult(this.version, this.tooNew, this.layers, warnings);
  }

  overrideFor(layer: string, keyId: string, gesture: Gesture): GestureOverride | null {
    const l = this.layers.get(layer);
    if (l === undefined) {
      return null;
    }
    const k = l.get(keyId);
    if (k === undefined) {
      return null;
    }
    const g = k.get(gesture);
    return g === undefined ? null : g;
  }

  /**
   * 用 over 逐手势覆盖本结果（本结果是底，如预设；over 是用户的 keymap.toml）。
   * 版本与 tooNew 取 over 的：预设是随包出厂的，只有用户文件可能来自更新版本。
   */
  overlaid(over: KeymapParseResult): KeymapParseResult {
    if (over.layers.size === 0) {
      return new KeymapParseResult(over.version, over.tooNew, this.layers, this.warnings.concat(over.warnings));
    }
    if (this.layers.size === 0) {
      return over;
    }
    const merged: LayerMap = new Map<string, KeyGestureMap>();
    const layerIds: string[] = [];
    for (const id of this.layers.keys()) {
      layerIds.push(id);
    }
    for (const id of over.layers.keys()) {
      if (!this.layers.has(id)) {
        layerIds.push(id);
      }
    }
    for (const layer of layerIds) {
      const keys: KeyGestureMap = new Map<string, GestureMap>();
      const a = this.layers.get(layer);
      const b = over.layers.get(layer);
      const ids: string[] = [];
      if (a !== undefined) {
        for (const k of a.keys()) {
          ids.push(k);
        }
      }
      if (b !== undefined) {
        for (const k of b.keys()) {
          if (a === undefined || !a.has(k)) {
            ids.push(k);
          }
        }
      }
      for (const k of ids) {
        const gm: GestureMap = new Map<Gesture, GestureOverride>();
        const ga = a === undefined ? undefined : a.get(k);
        const gb = b === undefined ? undefined : b.get(k);
        if (ga !== undefined) {
          ga.forEach((v: GestureOverride, g: Gesture) => {
            gm.set(g, v);
          });
        }
        if (gb !== undefined) {
          gb.forEach((v: GestureOverride, g: Gesture) => {
            gm.set(g, v);
          });
        }
        keys.set(k, gm);
      }
      merged.set(layer, keys);
    }
    return new KeymapParseResult(over.version, over.tooNew, merged, this.warnings.concat(over.warnings));
  }
}
