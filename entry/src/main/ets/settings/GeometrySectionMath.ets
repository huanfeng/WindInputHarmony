// 外观 →「键盘几何」页的纯计算（移植自安卓 settings/GeometrySection.kt 的 defaultRowGap /
// previewKeyRect / snapFloat）。滑块、预览 Canvas 的绘制留给 UI 层（鸿蒙的 GeometrySection.ets 组件）。
import { FloatRange, GeometryAdjust } from '../skin/SkinPrefs';
import { SkinGeometry } from '../skin/SkinRuntime';
import { f32 } from '../skin/KotlinFloat';

/** 键帽高度的下限（dp），同键盘区 KeyboardDimens.MIN_KEY_HEIGHT_DP */
const MIN_KEY_HEIGHT_DP: number = 36;

/** 预览用的（键帽高，间隙），单位 dp */
export class PreviewKeyRect {
  readonly keyHeight: number;
  readonly gap: number;

  constructor(keyHeight: number, gap: number) {
    this.keyHeight = keyHeight;
    this.gap = gap;
  }
}

/** 没固定行间距时的实际值：行高 − 键帽高，至少 2dp（与 KeyboardDimens.keyGapVPx 同一条规则） */
export function defaultRowGap(rowHeightDp: number, base: SkinGeometry): number {
  return Math.max(f32(rowHeightDp - base.keyHeightDp), 2);
}

/**
 * 预览用的键帽高与间隙（dp）。与键盘的取值规则一致：行间距被固定时间隙 = 它（夹在 [2, 行高 − 36]），
 * 键帽高 = 行高 − 间隙；没固定时沿用「行高 − 键帽高」。
 */
export function previewKeyRect(rowHeightDp: number, adjust: GeometryAdjust, base: SkinGeometry): PreviewKeyRect {
  const rowGap = adjust.rowGapDp;
  const gap = rowGap !== null ?
    Math.min(Math.max(2, f32(rowHeightDp - MIN_KEY_HEIGHT_DP)), Math.max(2, rowGap)) :
    defaultRowGap(rowHeightDp, base);
  return new PreviewKeyRect(f32(rowHeightDp - gap), gap);
}

/** 滑块值吸附到步长网格（从下限起算）并钳进范围 */
export function snapFloat(raw: number, range: FloatRange, step: number): number {
  const snapped = f32(range.start + f32(Math.round(f32(f32(raw - range.start) / step)) * step));
  return range.coerceIn(snapped);
}
