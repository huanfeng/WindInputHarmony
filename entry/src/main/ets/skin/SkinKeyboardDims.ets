// 键盘尺寸（dp）的纯计算部分——安卓 keyboard/KeyboardLayout.kt 里的 object KeyboardDimens。
//
// 【临时本地类型】KeyboardDimens 属键盘区，本区只为移植 GeometryAdjustTest / SkinRuntimeGoldenTest
// 中依赖它的用例而逐字复刻其纯计算（取整规则、钳制规则）。键盘区落地同名模块后，换成它的 import，
// 删除本文件。数值按 Kotlin Float 收窄（f32）。
import { f32 } from './KotlinFloat';
import { SkinGeometry } from './SkinRuntime';

export class KeyboardDimensMin {
  rowHeightDp: number = 60;
  /** 当前生效的几何（皮肤 + 用户调节），由 Service 在构造输入视图前注入 */
  geometry: SkinGeometry = new SkinGeometry();

  static readonly PAD_TOP_DP: number = 0;
  static readonly SWIPE_ACTIVATE_DP: number = 16;
  static readonly SWIPE_THRESHOLD_DP: number = 40;
  static readonly CURSOR_STEP_DP: number = 12;
  /** 键帽高度的下限（dp）：再矮就没法点了 */
  static readonly MIN_KEY_HEIGHT_DP: number = 36;

  barPreeditDp: number = 19;
  barMainRowDp: number = 38;

  get keyGapDp(): number {
    return this.geometry.keyGapHalfDp;
  }

  get edgePadDp(): number {
    return this.geometry.edgePadDp;
  }

  get keyRadiusDp(): number {
    return this.geometry.keyRadiusDp;
  }

  get keyHeightDp(): number {
    return this.geometry.keyHeightDp;
  }

  /** 一行的像素高度（先取整，再乘行数） */
  rowHeightPx(density: number): number {
    return Math.trunc(f32(this.rowHeightDp * density));
  }

  keyboardHeightPx(density: number, rows: number): number {
    return Math.trunc(f32(f32(KeyboardDimensMin.PAD_TOP_DP * density) + this.rowHeightPx(density) * rows));
  }

  /** 键与键纵向间隙的一半（px）；规则见安卓 KeyboardDimens.keyGapVPx */
  keyGapVPx(density: number): number {
    const min = f32(2 * density);
    if (!this.geometry.rowGapFixed) {
      return f32(Math.max(f32(this.rowHeightPx(density) - f32(this.keyHeightDp * density)), min) / 2);
    }
    const max = Math.max(f32(this.rowHeightPx(density) - f32(KeyboardDimensMin.MIN_KEY_HEIGHT_DP * density)), min);
    return f32(Math.min(max, Math.max(min, f32(this.geometry.rowGapDp * density))) / 2);
  }

  /** 键帽圆角（px），钳到键帽半高以内 */
  keyRadiusPx(density: number): number {
    const keyHeight = f32(this.rowHeightPx(density) - f32(2 * this.keyGapVPx(density)));
    return Math.min(f32(keyHeight / 2), Math.max(0, f32(this.keyRadiusDp * density)));
  }

  barHeightPx(density: number): number {
    return Math.trunc(f32(f32(this.barPreeditDp + this.barMainRowDp) * density));
  }
}
