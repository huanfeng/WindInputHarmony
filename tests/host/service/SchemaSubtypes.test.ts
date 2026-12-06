// 移植自安卓 app/src/test/.../service/SchemaSubtypesTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { SchemaSubtypes, javaStringHashCode } from '../../../entry/src/main/ets/service/SchemaSubtypes';

describe('SchemaSubtypes', () => {
  it('extraValueRoundTrips', () => {
    for (const id of ['pinyin', 'wubi86', 'wubi86_pinyin', 'english']) {
      expect(SchemaSubtypes.schemaOf(SchemaSubtypes.extraValue(id))).toBe(id);
    }
  });

  /** 兜底子类型（method.xml）没有 extraValue；别的键混在一起也认得出 */
  it('schemaOfToleratesMissingAndMixedExtras', () => {
    expect(SchemaSubtypes.schemaOf(null)).toBeNull();
    expect(SchemaSubtypes.schemaOf('')).toBeNull();
    expect(SchemaSubtypes.schemaOf('schema=')).toBeNull();
    expect(SchemaSubtypes.schemaOf('AsciiCapable,schema=pinyin')).toBe('pinyin');
  });

  /** 系统按子类型 id 记住用户的选择：必须跨版本稳定（String.hashCode 由语言规范定死），且各方案互不相同、不为 0 */
  it('subtypeIdIsStableAndDistinct', () => {
    // 期望值按 Java String.hashCode 规范用 Python 独立算出（31 进制、32 位回绕），
    // 不是「用同一实现算一遍」
    expect(SchemaSubtypes.subtypeId('pinyin')).toBe(1795522717);
    expect(SchemaSubtypes.subtypeId('wubi86')).toBe(2006634583);
    expect(SchemaSubtypes.subtypeId('english')).toBe(-1209682436);
    expect(javaStringHashCode('')).toBe(0);
    const ids = ['pinyin', 'wubi86', 'shuangpin', 'english', 'wubi86_pinyin'].map((i) => SchemaSubtypes.subtypeId(i));
    expect(new Set(ids).size).toBe(ids.length);
    ids.forEach((i) => expect(i).not.toBe(0));
  });
});
