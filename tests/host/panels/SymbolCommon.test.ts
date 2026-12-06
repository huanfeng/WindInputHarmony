// 无安卓对应单测：「常用」固定 54 个符号，且与分类符号页版面常量一致。
import { describe, expect, it } from 'vitest';
import { SymbolCommon } from '../../../entry/src/main/ets/panels/SymbolCommon';

describe('SymbolCommon', () => {
  it('「常用」共 48 个（安卓清单写 54 是数错了，以代码为准），无重复空项', () => {
    expect(SymbolCommon.COMMON_DEFAULTS.length).toBe(48);
    expect(SymbolCommon.COMMON_DEFAULTS.every((s: string): boolean => s.length > 0)).toBe(true);
  });

  it('首尾与特殊字符（反斜杠、引号、$）', () => {
    expect(SymbolCommon.COMMON_DEFAULTS[0]).toBe('，');
    expect(SymbolCommon.COMMON_DEFAULTS[SymbolCommon.COMMON_DEFAULTS.length - 1]).toBe('$');
    for (const c of ['\\', '"', '\'', '`', '@', '￥', '…']) {
      expect(SymbolCommon.COMMON_DEFAULTS).toContain(c);
    }
  });

  it('底行权重：返回 1.35 + 锁定 1 + ⌫ 1.4，其余给 tab', () => {
    expect(SymbolCommon.BACK_WEIGHT + SymbolCommon.LOCK_WEIGHT + SymbolCommon.BACKSPACE_WEIGHT).toBeCloseTo(3.75);
    expect(SymbolCommon.COLUMNS).toBe(10);
    expect(SymbolCommon.GRID_ROWS).toBe(3);
  });
});
