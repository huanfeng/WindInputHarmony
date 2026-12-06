// 移植自安卓 app/src/test/.../keyboard/T9AvailabilityTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { T9Availability } from '../../../entry/src/main/ets/keyboard/T9Availability';

describe('T9Availability', () => {
  it('defaultsByType', () => {
    expect(T9Availability.enabled(null, null, 'pinyin', 'pinyin')).toBe(true);          // 没设过：全拼开
    expect(T9Availability.enabled(null, null, 'shuangpin', 'shuangpin')).toBe(false);   // 没设过：双拼关
    expect(T9Availability.enabled(null, null, 'x', null)).toBe(false);                  // 类型未知（核心没给）按关
  });

  it('explicitChoiceWins', () => {
    expect(T9Availability.enabled(null, 'pinyin', 'pinyin', 'pinyin')).toBe(false);
    expect(T9Availability.enabled('shuangpin', null, 'shuangpin', 'shuangpin')).toBe(true);
  });

  /** 拨过别的方案之后，新导入的全拼方案仍按类型默认开（规格 §5） */
  it('laterImportedPinyinStillDefaultsOn', () => {
    const t = T9Availability.toggled(null, null, 'pinyin', false);
    expect(T9Availability.enabled(t.on, t.off, 'my_pinyin', 'pinyin')).toBe(true);
    expect(T9Availability.enabled(t.on, t.off, 'pinyin', 'pinyin')).toBe(false);
  });

  it('toggleMovesBetweenLists', () => {
    const t1 = T9Availability.toggled('a', 'b', 'b', true);
    expect(t1.on).toBe('a,b');
    expect(t1.off).toBe('');
    const t2 = T9Availability.toggled(t1.on, t1.off, 'a', false);
    expect(t2.on).toBe('b');
    expect(t2.off).toBe('a');
  });

  /**
   * 键盘侧「撤销九宫格记录」只认用户明确的选择或已知类型的默认：核心忙时类型读不到（null），
   * 不能当成「关了」把刚选的九宫格撤掉
   */
  it('unknownTypeIsNotDisabled', () => {
    expect(T9Availability.disabled(null, null, 'pinyin', null)).toBe(false);
    expect(T9Availability.disabled(null, 'pinyin', 'pinyin', null)).toBe(true);
    expect(T9Availability.disabled(null, null, 'shuangpin', 'shuangpin')).toBe(true);   // 双拼没开过 = 默认关
    expect(T9Availability.disabled('shuangpin', null, 'shuangpin', null)).toBe(false);
  });
});
