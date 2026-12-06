// 移植自安卓 app/src/test/.../skin/SkinParserTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { parseSkinText } from '../../../entry/src/main/ets/skin/SkinParser';
import { SkinRuntime } from '../../../entry/src/main/ets/skin/SkinRuntime';
import { parseToml } from '../_support/toml';

const d = SkinRuntime.DEFAULT;
const parse = (text: string) => parseSkinText(text, parseToml);

describe('SkinParser', () => {
  it('emptyFileIsDefaultSkin', () => {
    expect(parse('').skin).toBe(d);
  });

  it('brokenTomlFallsBackToDefaultWithWarning', () => {
    const r = parse('version = = =\n[colors');
    expect(r.skin).toBe(d);
    expect(r.warnings.length).toBeGreaterThan(0);
    expect(r.warnings[0]).toContain('无法解析');
  });

  it('newerVersionIsIgnoredWholesale', () => {
    const r = parse('version = 99\n[colors]\ntext = "#FF0000"\n');
    expect(r.skin).toBe(d);
    expect(r.warnings.some((w) => w.includes('版本'))).toBe(true);
    expect(r.tooNew).toBe(true);
  });

  it('missingVersionIsTreatedAsOne', () => {
    const r = parse('[colors]\naccent = "#112233"\n');
    expect(r.skin.light.accent).toBe(0xFF112233);
  });

  it('rrggbbIsOpaque', () => {
    const r = parse('version = 1\n[colors]\naccent = "#112233"\n');
    expect(r.skin.light.accent).toBe(0xFF112233);
    expect(r.skin.dark.accent).toBe(0xFF112233);
  });

  // AA 在末尾：#RRGGBBAA → ARGB。0x1A2F6FEB 是现有 accentSoft 的 ARGB 写法
  it('rrggbbaaHasAlphaLast', () => {
    const r = parse('[colors]\naccentSoft = "#2F6FEB1A"\n');
    expect(r.skin.light.accentSoft).toBe(0x1A2F6FEB);
  });

  it('lightDarkTableSetsEachMode', () => {
    const r = parse('[colors]\ntext = { light = "#010203", dark = "#040506" }\n');
    expect(r.skin.light.text).toBe(0xFF010203);
    expect(r.skin.dark.text).toBe(0xFF040506);
  });

  it('lightDarkTableWithOneSideKeepsDefaultForTheOther', () => {
    const r = parse('[colors]\ntext = { light = "#010203" }\n');
    expect(r.skin.light.text).toBe(0xFF010203);
    expect(r.skin.dark.text).toBe(d.dark.text);
  });

  it('referenceResolvesPerMode', () => {
    const r = parse('[colors]\naccent = { light = "#0000FF", dark = "#00FF00" }\nonAccent = "${accent}"\n');
    expect(r.skin.light.onAccent).toBe(0xFF0000FF);
    expect(r.skin.dark.onAccent).toBe(0xFF00FF00);
  });

  it('referenceToUnsetSlotTakesItsDefault', () => {
    const r = parse('[colors]\nicon = "${hint}"\n');
    expect(r.skin.light.icon).toBe(d.light.hint);
  });

  it('referenceCycleDoesNotCrashAndFallsBackToDefaults', () => {
    const r = parse('[colors]\nkey = "${keySpecial}"\nkeySpecial = "${key}"\n');
    expect(r.skin.light.key).toBe(d.light.key);
    expect(r.skin.light.keySpecial).toBe(d.light.keySpecial);
    expect(r.warnings.some((w) => w.includes('环'))).toBe(true);
  });

  it('selfReferenceIsACycleToo', () => {
    const r = parse('[colors]\ntext = "${text}"\n');
    expect(r.skin.light.text).toBe(d.light.text);
    expect(r.warnings.some((w) => w.includes('环'))).toBe(true);
  });

  it('referenceToUnknownSlotFallsBack', () => {
    const r = parse('[colors]\ntext = "${nope}"\n');
    expect(r.skin.light.text).toBe(d.light.text);
    expect(r.warnings.length).toBeGreaterThan(0);
  });

  it('badColorStringFallsBackAndOthersStillApply', () => {
    const r = parse('[colors]\ntext = "red"\naccent = "#ABCDEF"\n');
    expect(r.skin.light.text).toBe(d.light.text);
    expect(r.skin.light.accent).toBe(0xFFABCDEF);
    expect(r.warnings.length).toBeGreaterThan(0);
  });

  it('unknownSlotsAndSectionsAreIgnored', () => {
    const r = parse('future = 1\n[colors]\nkeyText = "#123456"\n[mystery]\nx = 2\n');
    expect(r.skin.light.text).toBe(d.light.text);
    expect(r.warnings.length).toBe(0);
  });

  it('wrongTypedValuesDoNotCrash', () => {
    const r = parse('version = "one"\n[colors]\ntext = 5\naccent = [1, 2]\n[geometry]\nkey_radius = "big"\n');
    expect(r.skin.light.text).toBe(d.light.text);
    expect(r.skin.geometry.keyRadiusDp).toBe(d.geometry.keyRadiusDp);
  });

  it('geometryIsClampedNotRejected', () => {
    const r = parse('[geometry]\nkey_height = 10\nkey_radius = 500\nkey_gap_h = 0.5\n');
    expect(r.skin.geometry.keyHeightDp).toBe(40); // 键帽高钳到 40
    expect(r.skin.geometry.keyRadiusDp).toBe(20); // 圆角钳到键高一半
    expect(r.skin.geometry.keyGapHalfDp).toBeCloseTo(1, 6); // 键间隙钳到 2（对外值），内部存一半
    expect(r.warnings.length).toBeGreaterThan(0);
  });

  it('geometryDefaultsKeepUnsetValues', () => {
    const r = parse('[geometry]\nkey_radius = 12\n');
    expect(r.skin.geometry.keyRadiusDp).toBe(12);
    expect(r.skin.geometry.keyHeightDp).toBe(d.geometry.keyHeightDp);
  });

  // 以下是安卓没有的补充：钳制告警文案要与 Kotlin Float.toString 一致（整数值带 .0）
  it('clampWarningTextMatchesKotlinFloatFormatting', () => {
    const r = parse('[geometry]\nkey_height = 10\n');
    expect(r.warnings).toEqual(['geometry.key_height = 10.0 越界，已钳制为 40.0']);
  });
});
