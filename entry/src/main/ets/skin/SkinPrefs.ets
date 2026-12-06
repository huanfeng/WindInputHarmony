// skin_prefs.toml 的内容与读写（移植自安卓 skin/SkinPrefs.kt，纯逻辑）。
//
// 读：安卓读文件 + tomlj 解析；这里入参是已解析的 TomlTable，文件不存在 / 语法错一律传 null，
// 任何问题都退回默认，不抛。写：整份重生成（只含已知字段），产出 TOML 文本，与安卓逐字一致。
import { TomlTable, asTable, tomlGet } from '../common/Toml';
import { f32 } from './KotlinFloat';
import { SkinGeometry } from './SkinRuntime';

/** 皮肤 id 的合法写法：字母数字开头，后接字母数字 _ . -，总长 ≤ 64 */
const ID_OK: RegExp = /^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$/;

export const SKIN_DEFAULT_ID: string = 'default';
export const SKIN_DEFAULT_NAME: string = '清风·蓝（默认）';

export function isValidSkinId(id: string): boolean {
  return ID_OK.test(id);
}

export class FloatRange {
  readonly start: number;
  readonly endInclusive: number;

  constructor(start: number, endInclusive: number) {
    this.start = start;
    this.endInclusive = endInclusive;
  }

  coerceIn(v: number): number {
    return Math.min(this.endInclusive, Math.max(this.start, v));
  }
}

/**
 * 用户在「外观」里调的几何旋钮（键间距、行间距、圆角、字号）。每项 null = 没动过，沿用皮肤 / 出厂值。
 * 全是 dp / 倍率，不依赖屏幕尺寸，所以可以随 skin_prefs.toml 一起同步；越界值钳制，不报错。
 */
export class GeometryAdjust {
  /** 两键横向间隙（整数口径，= skin.toml 的 key_gap_h） */
  readonly keyGapHDp: number | null;
  /** 上下两行之间的间隙；设了它，键帽高 = 行高 − 间隙（整体高度不变） */
  readonly rowGapDp: number | null;
  readonly keyRadiusDp: number | null;
  /** 键面字号倍率（主字与角标） */
  readonly labelScale: number | null;

  static readonly KEY_GAP_H: FloatRange = new FloatRange(2, 10);
  static readonly ROW_GAP: FloatRange = new FloatRange(2, 16);
  static readonly KEY_RADIUS: FloatRange = new FloatRange(0, 20);
  static readonly LABEL_SCALE: FloatRange = new FloatRange(f32(0.8), f32(1.3));

  constructor(keyGapHDp: number | null = null, rowGapDp: number | null = null,
    keyRadiusDp: number | null = null, labelScale: number | null = null) {
    this.keyGapHDp = keyGapHDp === null ? null : f32(keyGapHDp);
    this.rowGapDp = rowGapDp === null ? null : f32(rowGapDp);
    this.keyRadiusDp = keyRadiusDp === null ? null : f32(keyRadiusDp);
    this.labelScale = labelScale === null ? null : f32(labelScale);
  }

  get isEmpty(): boolean {
    return this.keyGapHDp === null && this.rowGapDp === null && this.keyRadiusDp === null &&
      this.labelScale === null;
  }

  clamped(): GeometryAdjust {
    return new GeometryAdjust(
      this.keyGapHDp === null ? null : GeometryAdjust.KEY_GAP_H.coerceIn(this.keyGapHDp),
      this.rowGapDp === null ? null : GeometryAdjust.ROW_GAP.coerceIn(this.rowGapDp),
      this.keyRadiusDp === null ? null : GeometryAdjust.KEY_RADIUS.coerceIn(this.keyRadiusDp),
      this.labelScale === null ? null : GeometryAdjust.LABEL_SCALE.coerceIn(this.labelScale));
  }

  /** 叠在皮肤几何上；没动过任何一项就原样返回同一个对象（出厂外观不变） */
  applyTo(base: SkinGeometry): SkinGeometry {
    if (this.isEmpty) {
      return base;
    }
    const a = this.clamped();
    const g = base.copy();
    if (a.keyGapHDp !== null) {
      g.keyGapHalfDp = f32(a.keyGapHDp / 2);
    }
    if (a.rowGapDp !== null) {
      g.rowGapDp = a.rowGapDp;
    }
    g.rowGapFixed = a.rowGapDp !== null || base.rowGapFixed;
    if (a.keyRadiusDp !== null) {
      g.keyRadiusDp = a.keyRadiusDp;
    }
    if (a.labelScale !== null) {
      g.labelScale = a.labelScale;
    }
    return g;
  }

  /** 与另一份逐项相等（data class 的 equals） */
  equals(o: GeometryAdjust): boolean {
    return this.keyGapHDp === o.keyGapHDp && this.rowGapDp === o.rowGapDp &&
      this.keyRadiusDp === o.keyRadiusDp && this.labelScale === o.labelScale;
  }
}

/** skin_prefs.toml 的内容：选中的皮肤 + 几何调节 */
export class SkinPrefs {
  readonly active: string;
  readonly adjust: GeometryAdjust;

  constructor(active: string = SKIN_DEFAULT_ID, adjust: GeometryAdjust = new GeometryAdjust()) {
    this.active = active;
    this.adjust = adjust;
  }

  withActive(active: string): SkinPrefs {
    return new SkinPrefs(active, this.adjust);
  }

  withAdjust(adjust: GeometryAdjust): SkinPrefs {
    return new SkinPrefs(this.active, adjust);
  }

  equals(o: SkinPrefs): boolean {
    return this.active === o.active && this.adjust.equals(o.adjust);
  }
}

/** geometry 段里读一个数（Long / Double 都算数字）；不是数字或非有限值返回 null */
function geometryNumber(g: TomlTable | null, key: string): number | null {
  if (g === null) {
    return null;
  }
  const v = tomlGet(g, key);
  if (typeof v !== 'number') {
    return null;
  }
  const f = f32(v as number);
  return Number.isFinite(f) ? f : null;
}

/**
 * 读：doc 为 null（文件不存在 / TOML 语法错）或任何字段类型不对，都退回默认，不抛。
 * （安卓 getString / getTable 遇到类型不对会抛，被外层 catch 吞掉，整份退回默认——这里等价。）
 */
export function readSkinPrefs(doc: TomlTable | null): SkinPrefs {
  if (doc === null) {
    return new SkinPrefs();
  }
  const rawActive = tomlGet(doc, 'active');
  if (rawActive !== null && typeof rawActive !== 'string') {
    return new SkinPrefs();
  }
  const rawGeometry = tomlGet(doc, 'geometry');
  let g: TomlTable | null = null;
  if (rawGeometry !== null) {
    g = asTable(rawGeometry);
    if (g === null) {
      return new SkinPrefs();
    }
  }
  const active = rawActive as string | null;
  const id = active !== null && (active === SKIN_DEFAULT_ID || ID_OK.test(active)) ? active : null;
  return new SkinPrefs(
    id !== null ? id : SKIN_DEFAULT_ID,
    new GeometryAdjust(
      geometryNumber(g, 'key_gap_h'), geometryNumber(g, 'row_gap'),
      geometryNumber(g, 'key_radius'), geometryNumber(g, 'label_scale')).clamped());
}

/** String.format(Locale.ROOT, "%.2f", v) */
function fmt2(v: number): string {
  return v.toFixed(2);
}

/** 写：整份重生成的 TOML 文本（与安卓 SkinPrefsFile.write 逐字一致） */
export function writeSkinPrefs(prefs: SkinPrefs): string {
  const a = prefs.adjust.clamped();
  let sb = `version = 1\nactive = "${prefs.active}"\n`;
  if (!a.isEmpty) {
    sb += '[geometry]\n';
    if (a.keyGapHDp !== null) {
      sb += `key_gap_h = ${fmt2(a.keyGapHDp)}\n`;
    }
    if (a.rowGapDp !== null) {
      sb += `row_gap = ${fmt2(a.rowGapDp)}\n`;
    }
    if (a.keyRadiusDp !== null) {
      sb += `key_radius = ${fmt2(a.keyRadiusDp)}\n`;
    }
    if (a.labelScale !== null) {
      sb += `label_scale = ${fmt2(a.labelScale)}\n`;
    }
  }
  return sb;
}
