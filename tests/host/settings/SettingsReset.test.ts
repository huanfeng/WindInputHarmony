// 移植自安卓 app/src/test/.../settings/SettingsResetTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { parseToml } from '../_support/toml';
import { MemTextFile } from '../_support/memfile';
import { UserConfig } from '../../../entry/src/main/ets/core/UserConfig';
import { flattenConfig } from '../../../entry/src/main/ets/settings/ConfigSnapshot';
import {
  isKeyboardKey, keepsEngineKey, renderToml, resetEngine, resetKeyboard,
} from '../../../entry/src/main/ets/settings/SettingsReset';

function fileWith(text: string): MemTextFile {
  const f = new MemTextFile();
  f.writeText(text);
  return f;
}

describe('SettingsReset', () => {
  it('keyboardTierIsUiAndroidOnly', () => {
    expect(isKeyboardKey('ui.android.row_height_portrait')).toBe(true);
    expect(isKeyboardKey('ui.android.toolbar_pins')).toBe(true);
    expect(isKeyboardKey('ui.candidate.font_size')).toBe(false);
    expect(isKeyboardKey('ui.androidx')).toBe(false);
  });

  // 迁移锚点与共享的方案 / 扩展数据留下（同步后不能让电脑端跟着丢）；其余引擎覆盖都清掉
  it('engineTierKeepsSharedSchemaDataAndVersion', () => {
    const kept = [
      'version', 'schema.active', 'schema.available', 'schema.primary_codetable',
      'schema.pinyin.fuzzy_pairs', 'schema.quick_input.members', 'extensions.enabled',
    ];
    for (const k of kept) {
      expect(keepsEngineKey(k), k).toBe(true);
    }
    for (const k of ['input.fuzzy.enabled', 'input.emoji.enabled', 'mobile.grammar.enabled', 'debug.log_level', 'ui.candidate.font_size']) {
      expect(keepsEngineKey(k), k).toBe(false);
    }
    expect(keepsEngineKey('schemax.a'), '前缀要带点，schemax 不是方案').toBe(false);
  });

  it('resetEngineRewritesFileWithKeptKeysOnly', () => {
    const f = fileWith(`version = 7
[schema]
active = "wubi86"
available = ["wubi86", "english"]
[schema.pinyin.fuzzy]
enabled = true
[input.emoji]
enabled = true
[input.fuzzy]
enabled = true`);
    // 清掉的是纯设置（input.*），方案基线 schema.pinyin.fuzzy.enabled 留下
    expect(resetEngine(f, parseToml)).toBe(2);
    const after = parseToml(f.readText());
    const flat = flattenConfig(after);
    expect(new Set(flat.keys())).toEqual(new Set(['version', 'schema.active', 'schema.available', 'schema.pinyin.fuzzy.enabled']));
    expect(flat.get('version')).toBe(7);
    expect(flat.get('schema.active')).toBe('wubi86');
    expect(flat.get('schema.available')).toEqual(['wubi86', 'english']);
  });

  it('resetEngineLeavesCleanOrMissingFileAlone', () => {
    const f = fileWith('[schema]\nactive = "pinyin"\n');
    const before = f.readText();
    expect(resetEngine(f, parseToml)).toBe(0);
    expect(f.readText()).toBe(before);
    expect(resetEngine(new MemTextFile(), parseToml)).toBe(0);
  });

  it('resetEngineRefusesBrokenFile', () => {
    const f = fileWith('[schema\nactive = ');
    expect(() => resetEngine(f, parseToml)).toThrow();
  });

  it('resetKeyboardDropsOnlyUiAndroid', () => {
    const f = new MemTextFile();
    const cfg = new UserConfig(f, parseToml);
    cfg.put('ui.android.vibrate', false);
    cfg.put('ui.android.row_height_portrait', 50);
    cfg.put('other.flag', true);
    expect(resetKeyboard(cfg)).toBe(2);
    expect(new UserConfig(f, parseToml).readAll()).toEqual(new Map([['other.flag', true]]));
  });

  it('renderTomlPutsRootKeysFirst', () => {
    const text = renderToml(new Map<string, Object>([['schema.active', 'a"b'], ['version', 3]]));
    expect(text).toBe('version = 3\n\n[schema]\nactive = "a\\"b"\n');
  });
});
