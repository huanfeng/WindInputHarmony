// 移植自安卓 app/src/test/.../settings/RawConfigValueTest.kt（用例一一对应）
// 页面「恢复默认」把出厂快照里的值原样写回：摊平后的类型要按注册表类型转对
import { describe, expect, it } from 'vitest';
import { ConfigValue, rawConfigValue } from '../../../entry/src/main/ets/settings/ItemValues';

describe('RawConfigValue', () => {
  it('scalarsFollowRegistryType', () => {
    expect(rawConfigValue('bool', true)).toEqual(ConfigValue.bool(true));
    expect(rawConfigValue('int', 3)).toEqual(ConfigValue.int(3));
    expect(rawConfigValue('float', 30)).toEqual(ConfigValue.float(30.0));
    expect(rawConfigValue('float', 0.5)).toEqual(ConfigValue.float(0.5));
    expect(rawConfigValue('enum', 'auto')).toEqual(ConfigValue.str('auto'));
  });

  it('listsStayLists', () => {
    expect(rawConfigValue('str_list', ['semicolon', 'quote'])).toEqual(ConfigValue.strList(['semicolon', 'quote']));
    expect(rawConfigValue('str_list', [])).toEqual(ConfigValue.strList([]));
  });
});
