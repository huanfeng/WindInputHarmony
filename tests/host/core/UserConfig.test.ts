// 移植自安卓 app/src/test/.../core/UserConfigTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { UserConfig } from '../../../entry/src/main/ets/core/UserConfig';
import { parseToml } from '../_support/toml';
import { MemTextFile } from '../_support/memfile';

describe('UserConfig', () => {
  it('putThenGetRoundTrips', () => {
    const c = new UserConfig(new MemTextFile(), parseToml);
    c.put('ui.android.haptic_strength', 30);
    c.put('ui.android.theme', 'dark');
    expect(c.getInt('ui.android.haptic_strength', 0)).toBe(30);
    expect(c.getString('ui.android.theme', 'system')).toBe('dark');
  });

  // 同一进程里另一个实例（输入法服务 / 设置页各一个）写了，这边立刻读得到
  it('writeThroughOneInstanceIsSeenByAnother', () => {
    const f = new MemTextFile();
    const a = new UserConfig(f, parseToml);
    const b = new UserConfig(f, parseToml);
    expect(b.getBoolean('ui.android.one', false)).toBe(false);
    a.put('ui.android.one', true);
    expect(b.getBoolean('ui.android.one', false)).toBe(true);
    // 同长度的改动（30 → 31）也要看得到：不能只凭文件长度判断没变
    a.put('ui.android.n', 30);
    expect(b.getInt('ui.android.n', 0)).toBe(30);
    a.put('ui.android.n', 31);
    expect(b.getInt('ui.android.n', 0)).toBe(31);
  });

  // 值里有换行（数字键盘左列符号表按 \n 分隔）：写出的文件仍是合法 TOML，读回原样
  it('multiLineStringIsWrittenAsValidToml', () => {
    const f = new MemTextFile();
    const value = '+\n"\n\\\n,';
    new UserConfig(f, parseToml).put('ui.android.number_side_symbols', value);
    const parsed = parseToml(f.readText()); // 解析失败会抛，等价于安卓的 errors 为空
    const ui = parsed['ui'] as Record<string, Record<string, unknown>>;
    expect(ui['android']['number_side_symbols']).toBe(value);
  });

  // 进程外改了文件（测试脚本 run-as 直接写）：按修改时间 / 大小发现、重新解析
  it('externalEditIsPickedUp', () => {
    const f = new MemTextFile();
    const c = new UserConfig(f, parseToml);
    c.put('ui.android.theme', 'dark');
    expect(c.getString('ui.android.theme', '')).toBe('dark');
    f.writeText('[ui.android]\ntheme = "light"\nextra = true\n');
    f.setLastModified(f.lastModified() + 2000);
    expect(c.getString('ui.android.theme', '')).toBe('light');
    expect(c.getBoolean('ui.android.extra', false)).toBe(true);
  });

  // 以下是鸿蒙侧新增的断言：写出文本须与安卓逐字一致（头注释、节排序、转义）
  it('writesByteForByteLikeAndroid', () => {
    const f = new MemTextFile();
    const c = new UserConfig(f, parseToml);
    c.put('ui.android.theme', 'dark');
    c.put('ui.android.vibrate', false);
    c.put('ui.android.row_height_portrait', 50);
    c.put('top', 'a"b');
    expect(f.readText()).toBe(
      '# WindInput Android 用户层配置（设置页写入）\n' +
      'top = "a\\"b"\n' +
      '\n[ui.android]\n' +
      'row_height_portrait = 50\n' +
      'theme = "dark"\n' +
      'vibrate = false\n');
  });
});
