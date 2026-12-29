import { describe, expect, it } from 'vitest';
import { javaStringHashCode } from '../../../entry/src/main/ets/service/JavaHash';

describe('javaStringHashCode', () => {
  it('与 Java String.hashCode 一致', () => {
    // 期望值按 Java 规范用 Python 独立算出（31 进制、32 位回绕）
    expect(javaStringHashCode('')).toBe(0);
    expect(javaStringHashCode('wind-schema:pinyin')).toBe(1795522717);
    expect(javaStringHashCode('wind-schema:english')).toBe(-1209682436);
  });
});
