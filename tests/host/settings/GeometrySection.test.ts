// 移植自安卓 app/src/test/.../settings/GeometrySectionTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import {
  PreviewKeyRect, previewKeyRect, snapFloat
} from '../../../entry/src/main/ets/settings/GeometrySectionMath';
import { FloatRange, GeometryAdjust } from '../../../entry/src/main/ets/skin/SkinPrefs';
import { SkinGeometry } from '../../../entry/src/main/ets/skin/SkinRuntime';

const pair = (r: PreviewKeyRect): number[] => [r.keyHeight, r.gap];

describe('GeometrySection', () => {
  it('snapFloatSnapsToGridAndClamps', () => {
    expect(Math.abs(snapFloat(5.43, new FloatRange(2, 10), 0.2) - 5.4)).toBeLessThan(0.001);
    expect(snapFloat(99, new FloatRange(2, 10), 0.2)).toBe(10);
    expect(snapFloat(-5, new FloatRange(2, 10), 0.2)).toBe(2);
  });

  it('previewMatchesDefaultAndFixedRowGap', () => {
    const base = new SkinGeometry();
    // 默认：60 行高 → 键帽 51 + 间隙 9；横屏 44 → 间隙卡在 2
    expect(pair(previewKeyRect(60, new GeometryAdjust(), base))).toEqual([51, 9]);
    expect(pair(previewKeyRect(44, new GeometryAdjust(), base))).toEqual([42, 2]);
    // 固定行间距：键帽高 = 行高 − 间隙，且不低于 36
    expect(pair(previewKeyRect(60, new GeometryAdjust(null, 14, null, null), base))).toEqual([46, 14]);
    expect(pair(previewKeyRect(44, new GeometryAdjust(null, 16, null, null), base))).toEqual([36, 8]);
  });
});
