// 移植自安卓 app/src/test/.../skin/GeometryAdjustTest.kt（用例一一对应）
//
// KeyboardDimens 属键盘区，这里用 SkinKeyboardDims.ets 的 KeyboardDimensMin（同算法的本地最小复刻）。
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { KeyboardDimensMin } from '../../../entry/src/main/ets/skin/SkinKeyboardDims';
import { GeometryAdjust, SkinPrefs, readSkinPrefs, writeSkinPrefs } from '../../../entry/src/main/ets/skin/SkinPrefs';
import { SkinGeometry } from '../../../entry/src/main/ets/skin/SkinRuntime';
import { SkinStore } from '../../../entry/src/main/ets/skin/SkinStore';
import { NodeSkinFs } from '../_support/skinFs';
import { parseToml } from '../_support/toml';

const f32 = Math.fround;

describe('GeometryAdjust', () => {
  let tmp = '';
  beforeEach(() => {
    tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'geo-'));
  });
  afterEach(() => {
    fs.rmSync(tmp, { recursive: true, force: true });
  });

  it('emptyAdjustReturnsSameGeometry', () => {
    const g = new SkinGeometry();
    expect(new GeometryAdjust().applyTo(g)).toBe(g);
  });

  it('adjustOverridesOnlyTouchedFields', () => {
    const g = new GeometryAdjust(7, null, null, 1.1).applyTo(new SkinGeometry());
    expect(g.keyGapHalfDp).toBe(3.5);
    expect(g.labelScale).toBe(f32(1.1));
    expect(g.keyRadiusDp).toBe(8);
    expect(g.rowGapFixed).toBe(false);
    expect(new GeometryAdjust(null, 6, null, null).applyTo(new SkinGeometry()).rowGapFixed).toBe(true);
  });

  it('outOfRangeValuesAreClamped', () => {
    const a = new GeometryAdjust(99, -3, 500, 0.1).clamped();
    expect(a.keyGapHDp).toBe(10);
    expect(a.rowGapDp).toBe(2);
    expect(a.keyRadiusDp).toBe(20);
    expect(a.labelScale).toBe(f32(0.8));
  });

  // ── KeyboardDimens：默认值逐项等于旧常量；调行间距不改整体高度 ──

  it('defaultKeyGapVMatchesLegacyDerivation', () => {
    const dims = new KeyboardDimensMin();
    dims.geometry = new SkinGeometry();
    for (const row of [40, 44, 50, 60, 72]) {
      dims.rowHeightDp = row;
      for (const d of [1, 2.625, 3]) {
        const legacy = Math.max(f32(dims.rowHeightPx(d) - f32(51 * d)), 2 * d) / 2;
        expect(dims.keyGapVPx(d), `row=${row} d=${d}`).toBe(f32(legacy));
      }
    }
    expect(dims.keyGapDp).toBe(f32(2.7));
    expect(dims.keyRadiusDp).toBe(8);
  });

  it('fixedRowGapKeepsRowHeightAndShrinksKey', () => {
    const dims = new KeyboardDimensMin();
    dims.rowHeightDp = 60;
    dims.geometry = new GeometryAdjust(null, 14, null, null).applyTo(new SkinGeometry());
    const d = 2;
    const gapHalf = dims.keyGapVPx(d);
    expect(gapHalf).toBe(14 * d / 2);
    // 键帽高 = 行高 − 间隙；行高（整体高度）不受影响
    expect(dims.rowHeightPx(d) - 2 * gapHalf).toBe(60 * d - 14 * d);
    expect(Math.abs(dims.keyboardHeightPx(d, 4) - 60 * 4 * d)).toBeLessThanOrEqual(1);
  });

  it('fixedRowGapNeverMakesKeyShorterThanMinimum', () => {
    const dims = new KeyboardDimensMin();
    dims.rowHeightDp = 44;
    dims.geometry = new GeometryAdjust(null, 16, null, null).applyTo(new SkinGeometry());
    const d = 2;
    const keyH = dims.rowHeightPx(d) - 2 * dims.keyGapVPx(d);
    expect(keyH).toBeGreaterThanOrEqual(KeyboardDimensMin.MIN_KEY_HEIGHT_DP * d - 0.01);
    dims.geometry = new GeometryAdjust(null, 2, null, null).applyTo(new SkinGeometry());
    expect(dims.keyGapVPx(d)).toBe(2 * d / 2);
  });

  it('keyRadiusIsClampedToHalfKeyHeight', () => {
    const dims = new KeyboardDimensMin();
    dims.rowHeightDp = 60;
    dims.geometry = new GeometryAdjust(null, null, 20, null).applyTo(new SkinGeometry());
    const d = 2;
    const keyH = dims.rowHeightPx(d) - 2 * dims.keyGapVPx(d);
    expect(dims.keyRadiusPx(d)).toBeLessThanOrEqual(keyH / 2);
    dims.geometry = new SkinGeometry();
    expect(dims.keyRadiusPx(d)).toBe(8 * d);
  });

  // ── skin_prefs.toml ──

  it('prefsRoundTripKeepsActiveAndGeometry', () => {
    const text = writeSkinPrefs(new SkinPrefs('mint', new GeometryAdjust(6, 7, 12, 1.1)));
    const p = readSkinPrefs(parseToml(text));
    expect(p.active).toBe('mint');
    expect(p.adjust).toEqual(new GeometryAdjust(6, 7, 12, 1.1));
  });

  it('settingActiveDoesNotLoseGeometryAndViceVersa', () => {
    const f = `${tmp}/skin_prefs.toml`;
    fs.writeFileSync(f, '');
    fs.mkdirSync(`${tmp}/b`);
    fs.mkdirSync(`${tmp}/u`);
    const store = new SkinStore(new NodeSkinFs(), parseToml, `${tmp}/b`, `${tmp}/u`, f);
    store.setGeometryAdjust(new GeometryAdjust(null, null, 3, null));
    store.setActive('default');
    expect(store.geometryAdjust().keyRadiusDp).toBe(3);
    store.setGeometryAdjust(new GeometryAdjust());
    expect(store.activeId()).toBe('default');
    expect(fs.readFileSync(f, 'utf8')).not.toContain('[geometry]');
  });

  it('brokenPrefsFallBackToDefaults', () => {
    // active = [[[ 是语法错：调用方传 null（文件不存在 / 无法解析同一条路径）
    expect(readSkinPrefs(null)).toEqual(new SkinPrefs());
    const p = readSkinPrefs(parseToml('active = "x"\n[geometry]\nkey_gap_h = 999\nrow_gap = "abc"\n'));
    expect(p.adjust.keyGapHDp).toBe(10);
    expect(p.adjust.rowGapDp).toBe(null);
  });

  // 安卓没有的补充：写出的文本与安卓逐字一致（%.2f，Locale.ROOT）
  it('writtenTomlTextMatchesAndroidFormat', () => {
    expect(writeSkinPrefs(new SkinPrefs())).toBe('version = 1\nactive = "default"\n');
    expect(writeSkinPrefs(new SkinPrefs('mint', new GeometryAdjust(6, 7, 12, 1.1))))
      .toBe('version = 1\nactive = "mint"\n[geometry]\nkey_gap_h = 6.00\nrow_gap = 7.00\nkey_radius = 12.00\nlabel_scale = 1.10\n');
  });
});
