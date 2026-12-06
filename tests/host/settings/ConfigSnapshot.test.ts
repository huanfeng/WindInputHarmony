// 移植自安卓 app/src/test/.../settings/ConfigSnapshotTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { parseToml } from '../_support/toml';
import { flattenConfig } from '../../../entry/src/main/ets/settings/ConfigSnapshot';

describe('ConfigSnapshot', () => {
  it('nestedSectionsBecomeDottedKeys', () => {
    const flat = flattenConfig(parseToml(`
[input.association]
kind = "smart"
max_count = 9
space_commits = true

[schema.pinyin.fuzzy]
zh_z = false
`));
    expect(flat.get('input.association.kind')).toBe('smart');
    expect(flat.get('input.association.max_count')).toBe(9);
    expect(flat.get('input.association.space_commits')).toBe(true);
    expect(flat.get('schema.pinyin.fuzzy.zh_z')).toBe(false);
  });

  it('inlineTablesAndArraysFlatten', () => {
    const flat = flattenConfig(parseToml(`
[ui]
theme = { name = "default", style = "system" }
[input.temp_pinyin]
trigger_keys = ["backtick", "semicolon"]
`));
    expect(flat.get('ui.theme.style')).toBe('system');
    expect(flat.get('input.temp_pinyin.trigger_keys')).toEqual(['backtick', 'semicolon']);
  });
});
