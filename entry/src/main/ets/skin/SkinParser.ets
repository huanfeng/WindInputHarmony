// skin.toml 读取器（移植自安卓 skin/SkinParser.kt）。
//
// 原则：任何输入都不崩、不抛。解析不了的整份回退 SkinRuntime.DEFAULT；能解析的部分里，
// 坏的单项回退该项缺省并写进 warnings，不让一个拼错的槽位拖垮整份皮肤。
//
// 与安卓的差别（平台边界）：安卓在此调 tomlj 解析文本；鸿蒙的入参是已解析的 TomlTable
// （调用方先经绑定层 tomlToJson 转换）。TOML 语法错误由调用方捕获，用 skinParseFailed(message)
// 取得与安卓一致的「整份回退默认 + 无法解析告警」结果；parseSkinText 把这一套包好。
//
// - 版本号高于 SKIN_SUPPORTED_VERSION：整份忽略（tooNew）。缺失按 1。
// - 颜色："#RRGGBB"、"#RRGGBBAA"（AA 在末尾，与 ARGB 相反，这里统一转成 0xAARRGGBB）、
//   { light, dark }（缺哪边那边用缺省）、"${slot}" 引用（按当前深浅色解）。
//   引用成环 / 指向不存在的槽位 / 颜色写法不对 → 该槽位回退缺省。
// - 未知槽位、未知段、未知几何键：忽略，不告警。
// - 几何：越界值钳制并告警，不拒绝整份皮肤。
import { TomlTable, asTable, tomlGet, tomlHas, tomlString } from '../common/Toml';
import { Palette } from '../keyboard/Palette';
import { FLOAT_MAX_VALUE, f32, floatToString } from './KotlinFloat';
import { SkinGeometry, SkinRuntime } from './SkinRuntime';

export const SKIN_SUPPORTED_VERSION: number = 1;

export class SkinParseResult {
  readonly skin: SkinRuntime;
  readonly warnings: string[];
  /** 皮肤版本高于本版本支持的，整份被忽略 */
  readonly tooNew: boolean;
  /** [meta] name，设置页列表显示；没写为 null */
  readonly name: string | null;

  constructor(skin: SkinRuntime, warnings: string[], tooNew: boolean = false, name: string | null = null) {
    this.skin = skin;
    this.warnings = warnings;
    this.tooNew = tooNew;
    this.name = name;
  }
}

/** 现有 15 个槽位（与 Palette 前 15 个字段一一对应）：缺省取内置默认皮肤 */
const BASE_SLOTS: string[] = [
  'background', 'surface', 'key', 'keySpecial', 'keyPressed', 'text', 'hint', 'accent',
  'onAccent', 'accentSoft', 'accentText', 'preedit', 'separator', 'icon', 'border',
];

/** 阶段 1 新增槽位 → 缺省回退到的槽位（保持安卓 mapOf 的插入顺序） */
const FALLBACK_KEYS: string[] = [
  'keyText', 'keySpecialText', 'keyHint', 'keyAccent', 'barBackground', 'candidateText',
  'candidateSelected', 'candidateComment', 'popupBackground', 'popupBorder', 'popupText',
  'popupSelected', 'panelBackground',
];
const FALLBACK_TARGETS: string[] = [
  'text', 'text', 'hint', 'accent', 'background', 'text',
  'accentText', 'hint', 'key', 'border', 'text',
  'accentSoft', 'surface',
];
/** 无回退的（描边 / 投影 / 遮罩）缺省 = 0（不画） */
const NO_FALLBACK: string[] = ['keyBorder', 'keyShadow', 'scrim'];

const SLOTS: string[] = BASE_SLOTS.concat(FALLBACK_KEYS).concat(NO_FALLBACK);

const HEX: RegExp = /^#([0-9a-fA-F]{6})([0-9a-fA-F]{2})?$/;
const REF: RegExp = /^\$\{([^}]*)\}$/;

const MIN_KEY_HEIGHT_DP: number = 40;
const MIN_GAP_DP: number = 2;

function fallbackOf(slot: string): string | null {
  const i = FALLBACK_KEYS.indexOf(slot);
  return i < 0 ? null : FALLBACK_TARGETS[i];
}

/** 整份无法解析（TOML 语法错）：回退默认 + 一条告警，文案同安卓 */
export function skinParseFailed(message: string): SkinParseResult {
  return new SkinParseResult(SkinRuntime.DEFAULT, [`skin.toml 无法解析：${message}`]);
}

/** 文本入口：parseToml 由调用方注入（绑定层 tomlToJson + JSON.parse），语法错时应抛 Error */
export function parseSkinText(text: string, parseToml: (text: string) => TomlTable): SkinParseResult {
  let table: TomlTable;
  try {
    table = parseToml(text);
  } catch (e) {
    return skinParseFailed((e as Error).message);
  }
  return parseSkin(table);
}

export function parseSkin(toml: TomlTable): SkinParseResult {
  const d = SkinRuntime.DEFAULT;
  const warnings: string[] = [];

  let version = 1;
  const v = tomlGet(toml, 'version');
  if (v !== null) {
    if (typeof v === 'number' && Number.isInteger(v)) {
      version = v as number;
    } else {
      warnings.push('version 不是整数，按 1 处理');
    }
  }
  if (version > SKIN_SUPPORTED_VERSION) {
    return new SkinParseResult(
      d, [`皮肤版本 ${version} 高于本版本支持的 ${SKIN_SUPPORTED_VERSION}，已忽略`], true);
  }

  const colors = asTable(tomlGet(toml, 'colors'));
  const light = buildPalette(colors, false, d.light, warnings);
  const dark = buildPalette(colors, true, d.dark, warnings);
  const geometry = buildGeometry(asTable(tomlGet(toml, 'geometry')), d.geometry, warnings);

  const unchanged = light.equals(d.light) && dark.equals(d.dark) && geometry.equals(d.geometry);
  // 安卓 getString 遇到非字符串会抛（未捕获）；这里按「没写」处理，见回报
  const meta = asTable(tomlGet(toml, 'meta'));
  const rawName = meta === null ? null : tomlString(meta, 'name');
  const name = rawName !== null && rawName.trim().length > 0 ? rawName : null;
  return new SkinParseResult(unchanged ? d : new SkinRuntime(light, dark, geometry), warnings, false, name);
}

// ── 颜色 ─────────────────────────────────────────────────────

function buildPalette(colors: TomlTable | null, night: boolean, base: Palette, warnings: string[]): Palette {
  if (colors === null) {
    return base;
  }
  const baseBySlot = slotsOf(base);
  const out = new Map<string, number>();
  for (const slot of SLOTS) {
    const r = resolveSlot(slot, colors, night, [], warnings);
    out.set(slot, r !== null ? r : fallbackValue(slot, out, baseBySlot));
  }
  const p = fromSlots(out);
  // 与默认逐项相同就复用默认实例：Service 靠引用判断配色有没有变
  return p.equals(base) ? base : p;
}

/** @return null = 这个槽位没写 / 写得不对 / 在环上，调用方取缺省 */
function resolveSlot(slot: string, colors: TomlTable, night: boolean, visiting: string[],
  warnings: string[]): number | null {
  const raw = tomlGet(colors, slot);
  if (raw === null) {
    return null;
  }
  if (visiting.indexOf(slot) >= 0) {
    warnings.push(`颜色引用成环：${visiting.join(' → ')} → ${slot}`);
    return null;
  }
  visiting.push(slot);
  try {
    let s: string;
    if (typeof raw === 'string') {
      s = raw as string;
    } else {
      const t = asTable(raw);
      if (t === null) {
        warnings.push(`colors.${slot} 不是颜色写法，已忽略`);
        return null;
      }
      const side = tomlGet(t, night ? 'dark' : 'light');
      if (typeof side !== 'string') {
        return null;
      }
      s = side as string;
    }
    const m = REF.exec(s);
    if (m !== null) {
      const ref = m[1];
      if (SLOTS.indexOf(ref) < 0) {
        warnings.push(`colors.${slot} 引用了不存在的槽位 \${${ref}}`);
        return null;
      }
      // 被引用的槽位没写时取它的缺省——resolve 返回 null 在这里也得区分「没写」与「成环」
      return !tomlHas(colors, ref) ? defaultOf(ref, night, colors, visiting, warnings) :
        resolveSlot(ref, colors, night, visiting, warnings);
    }
    const c = parseSkinColor(s);
    if (c === null) {
      warnings.push(`colors.${slot} 的值 "${s}" 不是 #RRGGBB / #RRGGBBAA`);
    }
    return c;
  } finally {
    visiting.splice(visiting.indexOf(slot), 1);
  }
}

/** 没写（或写坏）的槽位取什么：现有槽位取内置默认；新增槽位取回退槽位已求出的值，无回退的取 0 */
function fallbackValue(slot: string, resolved: Map<string, number>, base: Map<string, number>): number {
  if (BASE_SLOTS.indexOf(slot) >= 0) {
    return base.get(slot) as number;
  }
  const fb = fallbackOf(slot);
  if (fb === null) {
    return 0;
  }
  const r = resolved.get(fb);
  if (r !== undefined) {
    return r;
  }
  const b = base.get(fb);
  return b !== undefined ? b : 0;
}

/** 被引用而没写的槽位：沿同一条回退链取值（回退槽位自己写了就用它写的） */
function defaultOf(slot: string, night: boolean, colors: TomlTable, visiting: string[],
  warnings: string[]): number {
  const base = slotsOf(SkinRuntime.DEFAULT.palette(night));
  if (BASE_SLOTS.indexOf(slot) >= 0) {
    return base.get(slot) as number;
  }
  const fb = fallbackOf(slot);
  if (fb === null) {
    return 0;
  }
  if (!tomlHas(colors, fb)) {
    return defaultOf(fb, night, colors, visiting, warnings);
  }
  const r = resolveSlot(fb, colors, night, visiting, warnings);
  return r !== null ? r : defaultOf(fb, night, colors, [], warnings);
}

/** `#RRGGBB` → 不透明；`#RRGGBBAA` → AA 在末尾，转成 0xAARRGGBB（无符号） */
export function parseSkinColor(s: string): number | null {
  const m = HEX.exec(s.trim());
  if (m === null) {
    return null;
  }
  const rgb = parseInt(m[1], 16);
  const a = m[2] !== undefined && m[2].length > 0 ? parseInt(m[2], 16) : 0xFF;
  return ((a << 24) | rgb) >>> 0;
}

function slotsOf(p: Palette): Map<string, number> {
  const m = new Map<string, number>();
  m.set('background', p.background);
  m.set('surface', p.surface);
  m.set('key', p.key);
  m.set('keySpecial', p.keySpecial);
  m.set('keyPressed', p.keyPressed);
  m.set('text', p.text);
  m.set('hint', p.hint);
  m.set('accent', p.accent);
  m.set('onAccent', p.onAccent);
  m.set('accentSoft', p.accentSoft);
  m.set('accentText', p.accentText);
  m.set('preedit', p.preedit);
  m.set('separator', p.separator);
  m.set('icon', p.icon);
  m.set('border', p.border);
  m.set('keyText', p.keyText);
  m.set('keySpecialText', p.keySpecialText);
  m.set('keyHint', p.keyHint);
  m.set('keyAccent', p.keyAccent);
  m.set('keyBorder', p.keyBorder);
  m.set('keyShadow', p.keyShadow);
  m.set('barBackground', p.barBackground);
  m.set('candidateText', p.candidateText);
  m.set('candidateSelected', p.candidateSelected);
  m.set('candidateComment', p.candidateComment);
  m.set('popupBackground', p.popupBackground);
  m.set('popupBorder', p.popupBorder);
  m.set('popupText', p.popupText);
  m.set('popupSelected', p.popupSelected);
  m.set('panelBackground', p.panelBackground);
  m.set('scrim', p.scrim);
  return m;
}

function fromSlots(m: Map<string, number>): Palette {
  const g = (k: string): number => m.get(k) as number;
  return new Palette(
    g('background'), g('surface'), g('key'), g('keySpecial'), g('keyPressed'), g('text'),
    g('hint'), g('accent'), g('onAccent'), g('accentSoft'), g('accentText'), g('preedit'),
    g('separator'), g('icon'), g('border'), g('keyText'), g('keySpecialText'), g('keyHint'),
    g('keyAccent'), g('keyBorder'), g('keyShadow'), g('barBackground'), g('candidateText'),
    g('candidateSelected'), g('candidateComment'), g('popupBackground'), g('popupBorder'),
    g('popupText'), g('popupSelected'), g('panelBackground'), g('scrim'));
}

// ── 几何 ─────────────────────────────────────────────────────

function buildGeometry(t: TomlTable | null, base: SkinGeometry, warnings: string[]): SkinGeometry {
  if (t === null) {
    return base;
  }
  const num = (key: string): number | null => {
    const v = tomlGet(t, key);
    if (v === null) {
      return null;
    }
    if (typeof v === 'number') {
      return f32(v as number);
    }
    warnings.push(`geometry.${key} 不是数字，已忽略`);
    return null;
  };
  const clamp = (key: string, v: number, lo: number, hi: number): number => {
    const c = Math.min(hi, Math.max(lo, v));
    if (c !== v) {
      warnings.push(`geometry.${key} = ${floatToString(v)} 越界，已钳制为 ${floatToString(c)}`);
    }
    return c;
  };

  const nKeyHeight = num('key_height');
  const keyHeight = nKeyHeight !== null ? clamp('key_height', nKeyHeight, MIN_KEY_HEIGHT_DP, FLOAT_MAX_VALUE) :
    base.keyHeightDp;
  const nRadius = num('key_radius');
  const radius = nRadius !== null ? clamp('key_radius', nRadius, 0, f32(keyHeight / 2)) : base.keyRadiusDp;
  const nGapH = num('key_gap_h');
  const gapH = nGapH !== null ? f32(clamp('key_gap_h', nGapH, MIN_GAP_DP, FLOAT_MAX_VALUE) / 2) :
    base.keyGapHalfDp;
  const nRowGap = num('row_gap');
  const rowGap = nRowGap !== null ? clamp('row_gap', nRowGap, MIN_GAP_DP, FLOAT_MAX_VALUE) : base.rowGapDp;
  const nEdge = num('edge_pad');
  const edge = nEdge !== null ? clamp('edge_pad', nEdge, 0, FLOAT_MAX_VALUE) : base.edgePadDp;

  const g = base.copy();
  g.keyHeightDp = keyHeight;
  g.keyRadiusDp = radius;
  g.keyGapHalfDp = gapH;
  g.rowGapDp = rowGap;
  g.edgePadDp = edge;
  return g;
}
