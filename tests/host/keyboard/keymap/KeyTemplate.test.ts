// 移植自安卓 app/src/test/.../keyboard/keymap/KeyTemplateTest.kt（用例一一对应）；
// 另补 timestamp / 补零 / 星期的边界用例（安卓侧未测）。
import { describe, expect, it } from 'vitest';
import { KeyTemplate, LocalDateTime } from '../../../../entry/src/main/ets/keyboard/keymap/KeyTemplate';

const t = LocalDateTime.of(2026, 11, 4, 9, 5, 7);

describe('KeyTemplate', () => {
  it('placeholdersExpand', () => {
    expect(KeyTemplate.render('{date}', t)).toBe('2026-11-04');
    expect(KeyTemplate.render('{date_cn}', t)).toBe('2026年11月4日');
    expect(KeyTemplate.render('{time}', t)).toBe('09:05');
    expect(KeyTemplate.render('{time_s}', t)).toBe('09:05:07');
    expect(KeyTemplate.render('{datetime}', t)).toBe('2026-11-04 09:05');
    expect(KeyTemplate.render('{month}/{day_2}', t)).toBe('11/04');
    expect(KeyTemplate.render('{month_2}/{day_2}', t)).toBe('11/04');
  });

  it('weekdayIsChinese', () => {
    expect(KeyTemplate.render('{weekday}', t)).toBe('星期三'); // 2026-11-04 周三
    expect(KeyTemplate.render('{weekday}', LocalDateTime.of(2026, 11, 24, 0, 0))).toBe('星期二');
  });

  it('literalTextAndUnknownPlaceholdersAreKept', () => {
    expect(KeyTemplate.render('今天是{date}。', t)).toBe('今天是2026-11-04。');
    expect(KeyTemplate.render('{nope}', t)).toBe('{nope}');
    expect(KeyTemplate.render('无占位符', t)).toBe('无占位符');
  });

  it('labelUsesChineseNameForSinglePlaceholder', () => {
    expect(KeyTemplate.label('{date}')).toBe('日期');
    expect(KeyTemplate.label('{time}')).toBe('时间');
    expect(KeyTemplate.label('{datetime}')).toBe('日期时间');
    expect(KeyTemplate.label('短文本')).toBe('短文本');
    expect(KeyTemplate.label('很长的模板文字内容')).toBe('很长的模…');
    expect(KeyTemplate.label('abcdefg')).toBe('abcd…');
  });

  it('weekdayCoversWholeWeekIncludingSunday', () => {
    const names = [1, 2, 3, 4, 5, 6, 7].map((d) => KeyTemplate.render('{weekday}', LocalDateTime.of(2026, 11, d)));
    // 2026-11-01 是周日
    expect(names).toEqual(['星期日', '星期一', '星期二', '星期三', '星期四', '星期五', '星期六']);
  });

  it('unpaddedFieldsAndEdgePlaceholders', () => {
    expect(KeyTemplate.render('{year}{month}{day}{hour}{minute}', t)).toBe('20261149' + '5');
    expect(KeyTemplate.render('{{date}}', t)).toBe('{2026-11-04}');
    expect(KeyTemplate.render('{}{ date }{Date}', t)).toBe('{}{ date }{Date}');
    expect(KeyTemplate.label('{date}x')).toBe('{dat…');
  });

  it('timestampUsesLocalTimeZone', () => {
    const local = new Date(2026, 10, 4, 9, 5, 7);
    expect(KeyTemplate.render('{timestamp}', t)).toBe(String(Math.floor(local.getTime() / 1000)));
    expect(KeyTemplate.render('{timestamp}', LocalDateTime.fromDate(local))).toBe(String(Math.floor(local.getTime() / 1000)));
  });
});
