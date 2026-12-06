// 移植自安卓 app/src/test/.../skin/SkinSlotsTest.kt（用例一一对应）
//
// 阶段 1 新增槽位：回退链、显式覆盖、引用，以及「每个槽位都有人用」的覆盖率检查。
import { describe, expect, it } from 'vitest';
import { contrastRatio, contrastWarnings } from '../../../entry/src/main/ets/skin/SkinContrast';
import { parseSkinText } from '../../../entry/src/main/ets/skin/SkinParser';
import { SkinRuntime } from '../../../entry/src/main/ets/skin/SkinRuntime';
import { parseToml } from '../_support/toml';

const d = SkinRuntime.DEFAULT.light;
const parse = (text: string) => parseSkinText(text, parseToml);

describe('SkinSlots', () => {
  it('unsetNewSlotsDeriveFromTheirFallbackSlots', () => {
    // 只改 text / hint / accent：派生槽位跟着变，不用逐个写
    const r = parse('[colors]\ntext = "#112233"\nhint = "#445566"\naccent = "#778899"\n');
    const p = r.skin.light;
    expect(p.keyText).toBe(0xFF112233);
    expect(p.candidateText).toBe(0xFF112233);
    expect(p.popupText).toBe(0xFF112233);
    expect(p.keyHint).toBe(0xFF445566);
    expect(p.candidateComment).toBe(0xFF445566);
    expect(p.keyAccent).toBe(0xFF778899);
    expect(p.panelBackground).toBe(d.surface);
  });

  it('explicitNewSlotWinsOverFallback', () => {
    const r = parse('[colors]\ntext = "#112233"\nkeyText = { light = "#AABBCC", dark = "#DDEEFF" }\n');
    expect(r.skin.light.keyText).toBe(0xFFAABBCC);
    expect(r.skin.dark.keyText).toBe(0xFFDDEEFF);
    expect(r.skin.light.candidateText).toBe(0xFF112233);
  });

  it('referenceToNewSlotAndToUnsetNewSlot', () => {
    const r = parse('[colors]\ntext = "#112233"\npopupText = "${keyText}"\n');
    expect(r.skin.light.popupText).toBe(0xFF112233);
    expect(r.warnings.length).toBe(0);
  });

  it('borderShadowScrimAreOffByDefault', () => {
    const p = parse('[colors]\ntext = "#112233"\n').skin.light;
    expect(p.keyBorder).toBe(0);
    expect(p.keyShadow).toBe(0);
    expect(p.scrim).toBe(0);
    const q = parse('[colors]\nkeyBorder = "#11223380"\n').skin.light;
    expect(q.keyBorder).toBe(0x80112233);
  });

  it('defaultPaletteNewSlotsEqualTheirBaseSlots', () => {
    expect(d.keyText).toBe(d.text);
    expect(d.keySpecialText).toBe(d.text);
    expect(d.keyHint).toBe(d.hint);
    expect(d.keyAccent).toBe(d.accent);
    expect(d.barBackground).toBe(d.background);
    expect(d.candidateSelected).toBe(d.accentText);
    expect(d.popupBackground).toBe(d.key);
    expect(d.popupBorder).toBe(d.border);
    expect(d.popupSelected).toBe(d.accentSoft);
    expect(d.panelBackground).toBe(d.surface);
  });

  // 防「加了槽位没人用」：安卓靠扫描 Kotlin 主源码里 `.槽位` 的引用。鸿蒙的调用点（UI 层）尚未移植，
  // 且该检查读的是平台源码树，无从在 host 复刻；UI 层落地后在鸿蒙源码上补同样的扫描。
  it.skip('everyPaletteSlotIsReadSomewhere', () => {});

  it('contrastRatioMatchesKnownValues', () => {
    expect(Math.abs(contrastRatio(0xFF000000, 0xFFFFFFFF) - 21.0)).toBeLessThan(0.01);
    expect(Math.abs(contrastRatio(0xFF777777, 0xFF777777) - 1.0)).toBeLessThan(0.001);
    // 半透明前景先合成：50% 黑压白 ≈ 灰 #808080（4.0:1）
    expect(Math.abs(contrastRatio(0x80000000, 0xFFFFFFFF) - 3.95)).toBeLessThan(0.1);
  });

  it('defaultSkinHasNoContrastWarnings', () => {
    expect(contrastWarnings(SkinRuntime.DEFAULT.light, '浅')).toEqual([]);
    expect(contrastWarnings(SkinRuntime.DEFAULT.dark, '深')).toEqual([]);
  });

  it('lowContrastIsWarnedNotBlocked', () => {
    const r = parse('[colors]\nkey = "#FFFFFF"\ntext = "#EEEEEE"\n');
    expect(r.skin).not.toBe(SkinRuntime.DEFAULT);
    expect(contrastWarnings(r.skin.light, '浅').length).toBeGreaterThan(0);
  });

  // 安卓没有的补充：告警文案格式
  it('contrastWarningTextFormat', () => {
    const r = parse('[colors]\nkey = "#FFFFFF"\ntext = "#EEEEEE"\n');
    const w = contrastWarnings(r.skin.light, '浅');
    expect(w[0]).toMatch(/^浅：键面文字 对比度 1\.\d:1，低于 3\.0:1，可能难以辨认$/);
  });
});
