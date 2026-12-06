import { describe, expect, it } from 'vitest';
import {
  asTable, tomlBool, tomlNumber, tomlPath, tomlString, tomlStringArray, tomlTable, tomlTableArray,
} from '../../../entry/src/main/ets/common/Toml';
import { parseToml } from '../_support/toml';

describe('Toml 读取', () => {
  const t = parseToml(`
version = 1
name = "x"
ok = true
list = ["a", 1, "b"]
[ui.android]
theme = "dark"
[[rows]]
keys = "qwe"
[[rows]]
keys = "asd"
`);

  it('标量按类型取，类型不符给 null', () => {
    expect(tomlNumber(t, 'version')).toBe(1);
    expect(tomlString(t, 'name')).toBe('x');
    expect(tomlBool(t, 'ok')).toBe(true);
    expect(tomlString(t, 'version')).toBeNull();
    expect(tomlString(t, 'missing')).toBeNull();
  });

  it('字符串数组跳过非字符串项', () => {
    expect(tomlStringArray(t, 'list')).toEqual(['a', 'b']);
  });

  it('子表、表数组、点分路径', () => {
    expect(tomlString(tomlTable(t, 'ui')!, 'android')).toBeNull();
    expect(tomlPath(t, 'ui.android.theme')).toBe('dark');
    expect(tomlPath(t, 'ui.nope.theme')).toBeNull();
    expect(tomlTableArray(t, 'rows')!.map((r) => tomlString(r, 'keys'))).toEqual(['qwe', 'asd']);
  });

  it('数组不当表', () => {
    expect(asTable(['a'])).toBeNull();
    expect(asTable(null)).toBeNull();
  });
});
