// 皮肤的运行时形态（移植自安卓 skin/SkinRuntime.kt）：不可变，视图只读它。
//
// 颜色已经全部解成 0xAARRGGBB（无符号 number）、几何全部解成 dp；解析（SkinParser）发生在构造之前。
// 内置默认皮肤 DEFAULT 的色值与几何逐项照抄安卓（SkinRuntimeGoldenTest 钉死）。
import { Palette } from '../keyboard/Palette';
import { f32 } from './KotlinFloat';

/**
 * 几何，全部 dp。缺省值 = 今天的常量，所以不写 [geometry] 的皮肤外观与现在逐像素一致。
 *
 * 键间隙内部存「一半」，对外（skin.toml 的 key_gap_h）写整数，加载时除以 2。行高不属于皮肤
 * （是用户按手型调的偏好，留在 ui.android.*）；rowGapDp + keyHeightDp 只在用户没动过行高时作缺省。
 * 数值按 Kotlin Float 收窄（f32）。
 */
export class SkinGeometry {
  keyGapHalfDp: number = f32(2.7);
  edgePadDp: number = f32(3.4);
  keyRadiusDp: number = 8;
  keyHeightDp: number = 51;
  /** 上下两行之间的间隙；取代「行高 − 键帽高」的隐式推导 */
  rowGapDp: number = 9;
  padTopDp: number = 0;
  swipeActivateDp: number = 16;
  swipeThresholdDp: number = 40;
  cursorStepDp: number = 12;
  barPreeditDp: number = 19;
  barMainRowDp: number = 38;
  /** 键面字号倍率（主字、角标）；用户在外观里调，皮肤文件不写它 */
  labelScale: number = 1;
  /** 行间距由用户固定：true 时键纵向间隙 = rowGapDp，false 时沿用旧推导（行高 − keyHeightDp） */
  rowGapFixed: boolean = false;

  /** 两键横向间隙（整数口径，= skin.toml 的 key_gap_h） */
  get keyGapHDp(): number {
    return f32(this.keyGapHalfDp * 2);
  }

  /** 皮肤给出的缺省行高 = 键帽高 + 行间距（60 = 51 + 9） */
  get defaultRowHeightDp(): number {
    return f32(this.keyHeightDp + this.rowGapDp);
  }

  /** 等价于 Kotlin data class 的 copy()：先拷一份，再改需要改的字段 */
  copy(): SkinGeometry {
    const g = new SkinGeometry();
    g.keyGapHalfDp = this.keyGapHalfDp;
    g.edgePadDp = this.edgePadDp;
    g.keyRadiusDp = this.keyRadiusDp;
    g.keyHeightDp = this.keyHeightDp;
    g.rowGapDp = this.rowGapDp;
    g.padTopDp = this.padTopDp;
    g.swipeActivateDp = this.swipeActivateDp;
    g.swipeThresholdDp = this.swipeThresholdDp;
    g.cursorStepDp = this.cursorStepDp;
    g.barPreeditDp = this.barPreeditDp;
    g.barMainRowDp = this.barMainRowDp;
    g.labelScale = this.labelScale;
    g.rowGapFixed = this.rowGapFixed;
    return g;
  }

  equals(o: SkinGeometry): boolean {
    return this.keyGapHalfDp === o.keyGapHalfDp && this.edgePadDp === o.edgePadDp &&
      this.keyRadiusDp === o.keyRadiusDp && this.keyHeightDp === o.keyHeightDp &&
      this.rowGapDp === o.rowGapDp && this.padTopDp === o.padTopDp &&
      this.swipeActivateDp === o.swipeActivateDp && this.swipeThresholdDp === o.swipeThresholdDp &&
      this.cursorStepDp === o.cursorStepDp && this.barPreeditDp === o.barPreeditDp &&
      this.barMainRowDp === o.barMainRowDp && this.labelScale === o.labelScale &&
      this.rowGapFixed === o.rowGapFixed;
  }
}

/** 内置默认皮肤的浅 / 深两套：蓝色只出现在 accent / accentSoft / accentText 三个角色里 */
function defaultLight(): Palette {
  return Palette.withDefaults(
    0xFFE0E3E9, // background
    0xFFE9ECF1, // surface
    0xFFFFFFFF, // key
    0xFFC9CFD9, // keySpecial
    0xFFBAC2CF, // keyPressed
    0xFF1A1D24, // text
    0xFF8A91A0, // hint
    0xFF2F6FEB, // accent
    0xFFFFFFFF, // onAccent
    0x1A2F6FEB, // accentSoft
    0xFF2563EB, // accentText
    0xFF5A6072, // preedit
    0xFFCBD0D9, // separator
    0xFF4A5163, // icon
    0xFFE2E5EB, // border
  );
}

function defaultDark(): Palette {
  return Palette.withDefaults(
    0xFF12151C, // background
    0xFF1B1F2A, // surface
    0xFF2E3442, // key
    0xFF232833, // keySpecial
    0xFF444C5E, // keyPressed
    0xFFF2F3F7, // text
    0xFF8F97A8, // hint
    0xFF3A74E2, // accent
    0xFFFFFFFF, // onAccent
    0x3360A5FA, // accentSoft
    0xFF7AB0FF, // accentText
    0xFF9AA3B4, // preedit
    0xFF2A3040, // separator
    0xFFB4BBC9, // icon
    0xFF3A4152, // border
  );
}

export class SkinRuntime {
  readonly light: Palette;
  readonly dark: Palette;
  readonly geometry: SkinGeometry;

  constructor(light: Palette, dark: Palette, geometry: SkinGeometry) {
    this.light = light;
    this.dark = dark;
    this.geometry = geometry;
  }

  palette(night: boolean): Palette {
    return night ? this.dark : this.light;
  }

  /** 出厂默认皮肤（全局唯一实例：调用方靠引用相等判断「是不是默认」） */
  static readonly DEFAULT: SkinRuntime = new SkinRuntime(defaultLight(), defaultDark(), new SkinGeometry());

  /** 当前生效的皮肤；由皮肤选择写入，初始为 DEFAULT */
  static active: SkinRuntime = SkinRuntime.DEFAULT;
}
