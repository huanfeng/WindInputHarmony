// Punct 在安卓侧没有独立的 XTest.kt（只经布局渲染间接覆盖）；这里补两条直接断言，
// 防止移植时漏抄映射表。期望值取自 Punct.kt 的 CHINESE_DISPLAY。
import { describe, expect, it } from 'vitest';
import { Punct } from '../../../entry/src/main/ets/keyboard/Punct';

describe('Punct', () => {
  it('chinese mode shows Chinese forms, unknown chars unchanged', () => {
    const src = ',.?!:;()<>[]{}\\~^$`_"\'';
    const want = '，。？！：；（）《》「」『』、～…￥·—“‘';
    expect(Array.from(src).map((c) => Punct.display(c, true)).join('')).toBe(want);
    expect(Punct.display('a', true)).toBe('a');
    expect(Punct.display('@', true)).toBe('@');
  });

  it('english mode keeps ASCII', () => {
    expect(Punct.display(',', false)).toBe(',');
    expect(Punct.display('"', false)).toBe('"');
  });
});
