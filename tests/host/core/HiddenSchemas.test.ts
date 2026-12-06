// 移植自安卓 app/src/test/.../core/HiddenSchemasTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { HiddenSchemas } from '../../../entry/src/main/ets/core/HiddenSchemas';
import { SchemaEntry } from '../../../entry/src/main/ets/core/SchemaEntry';

describe('HiddenSchemas', () => {
  const entry = (id: string, active: boolean = false) => new SchemaEntry(0, id, id, '', active);

  it('解析与格式化互逆且忽略空白', () => {
    expect(HiddenSchemas.parse(' a, b ,,')).toEqual(new Set(['a', 'b']));
    expect(HiddenSchemas.format(new Set(['b', 'a']))).toBe('a,b');
    expect(HiddenSchemas.parse('')).toEqual(new Set());
  });

  it('隐藏的不进切换列表但正在用的保留', () => {
    const list = [entry('pinyin'), entry('wubi86', true), entry('x')];
    expect(HiddenSchemas.visible(list, new Set(['pinyin', 'wubi86'])).map((s) => s.id)).toEqual(['wubi86', 'x']);
  });

  it('拖动后的可见顺序并回完整顺序', () => {
    expect(HiddenSchemas.mergeVisibleOrder(['a', 'b', 'c'], new Set(), ['c', 'a', 'b'])).toEqual(['c', 'a', 'b']);
  });

  it('隐藏的方案留在原位', () => {
    expect(HiddenSchemas.mergeVisibleOrder(['a', 'h', 'c'], new Set(['h']), ['c', 'a'])).toEqual(['c', 'h', 'a']);
  });

  it('数量或成员对不上时原样返回', () => {
    const o = ['a', 'b', 'c'];
    expect(HiddenSchemas.mergeVisibleOrder(o, new Set(), ['a', 'b'])).toEqual(o);
    expect(HiddenSchemas.mergeVisibleOrder(o, new Set(), ['a', 'b', 'x'])).toEqual(o);
  });
});
