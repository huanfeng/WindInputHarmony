// 移植自安卓 app/src/test/.../panels/KeyboardChoicesTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { SchemaEntry } from '../../../entry/src/main/ets/core/SchemaEntry';
import { ChoiceAction as Action, KeyboardChoices, SchemaLayoutPair } from '../../../entry/src/main/ets/panels/KeyboardChoices';

describe('KeyboardChoices', () => {
  const entry = (index: number, id: string, name: string, active: boolean = false) =>
    new SchemaEntry(index, id, name, '', active);

  const schemas = [
    entry(0, 'pinyin', '全拼'),
    entry(1, 'shuangpin', '双拼'),
    entry(2, 'wubi86', '五笔', true),
    entry(3, 'english', '清风英文'),
  ];

  /** 真实顺序：方案按文件名排序，english 排在中文方案中间 */
  const sortedByFile = [
    entry(0, 'english', '清风英文'),
    entry(1, 'pinyin', '全拼'),
    entry(2, 'wubi86', '五笔', true),
  ];

  it('knownTypesGetKeyboardLabels', () => {
    expect(KeyboardChoices.labelOf('pinyin', '全拼')).toBe('全键盘拼音');
    expect(KeyboardChoices.labelOf('shuangpin', '双拼')).toBe('双拼键盘');
    expect(KeyboardChoices.labelOf('wubi86', '五笔')).toBe('五笔键盘');
    expect(KeyboardChoices.labelOf('wubi86_pinyin', '五笔拼音')).toBe('五笔拼音键盘');
    expect(KeyboardChoices.labelOf('english', '清风英文')).toBe('清风英文');
  });

  it('unknownTypeUsesSchemaNameOrIdWhenNameEmpty', () => {
    expect(KeyboardChoices.labelOf('my_mix', '我的混输')).toBe('我的混输');
    expect(KeyboardChoices.labelOf('my_mix', '')).toBe('my_mix');
  });

  it('badgesAreOneCharacter', () => {
    expect(KeyboardChoices.badgeOf('pinyin', '全拼')).toBe('拼');
    expect(KeyboardChoices.badgeOf('shuangpin', '双拼')).toBe('双');
    expect(KeyboardChoices.badgeOf('wubi86', '五笔')).toBe('五');
    expect(KeyboardChoices.badgeOf('english', '清风英文')).toBe('英');
    expect(KeyboardChoices.badgeOf('my_mix', '我的混输')).toBe('我');
  });

  it('buildOrdersChineseSchemasThenEnglishSchemaDirectEnglishManage', () => {
    const labels = KeyboardChoices.build(schemas, true).map((c) => c.label);
    expect(labels).toEqual(['全键盘拼音', '双拼键盘', '五笔键盘', '清风英文', '英文直输', '键盘管理']);
  });

  it('englishSchemaGoesAfterChineseSchemasWhateverItsIndex', () => {
    const choices = KeyboardChoices.build(sortedByFile, true);
    expect(choices.map((c) => c.label)).toEqual(['全键盘拼音', '五笔键盘', '清风英文', '英文直输', '键盘管理']);
    expect(choices[2].action).toEqual(Action.schema(0));
  });

  it('englishSchemaAndDirectEnglishHaveDistinctBadges', () => {
    const badges = new Map<string, string | null>();
    KeyboardChoices.build(schemas, true).forEach((c) => badges.set(c.label, c.badge));
    expect(badges.get('清风英文')).toBe('英');
    expect(badges.get('英文直输')).toBe('A');
  });

  it('activeEnglishSchemaHighlightsEnglishSchemaNotDirectEnglish', () => {
    const withEnglishActive = schemas.map((s) => s.withActive(s.id === 'english'));
    const selected = KeyboardChoices.build(withEnglishActive, true).filter((c) => c.selected).map((c) => c.label);
    expect(selected).toEqual(['清风英文']);
  });

  it('chineseModeHighlightsActiveSchemaOnly', () => {
    const selected = KeyboardChoices.build(schemas, true).filter((c) => c.selected).map((c) => c.label);
    expect(selected).toEqual(['五笔键盘']);
  });

  it('englishModeHighlightsDirectEnglishOnly', () => {
    const selected = KeyboardChoices.build(schemas, false).filter((c) => c.selected).map((c) => c.label);
    expect(selected).toEqual(['英文直输']);
  });

  it('actionsCarrySchemaIndexAndSpecialEntries', () => {
    const actions = KeyboardChoices.build(schemas, true).map((c) => c.action);
    expect(actions).toEqual(
      [Action.schema(0), Action.schema(1), Action.schema(2), Action.schema(3), Action.English, Action.Manage]);
  });

  it('directEnglishShownEvenWithoutEnglishSchema', () => {
    const choices = KeyboardChoices.build([entry(0, 'wubi86', '五笔', true)], true);
    expect(choices.map((c) => c.label)).toEqual(['五笔键盘', '英文直输', '键盘管理']);
  });

  it('manageTileUsesIconNotBadge', () => {
    const c = KeyboardChoices.build(schemas, true);
    expect(c[c.length - 1].badge).toBeNull();
  });

  // ── 九宫格：键盘布局，不是方案 ──

  const t9Capable = new Set(['pinyin', 'shuangpin']);

  /** 能用九宫格的方案紧跟着多出一格九宫格，其余方案只有一格 */
  it('t9CapableSchemasGetSecondTile', () => {
    const labels = KeyboardChoices.build(schemas, true, t9Capable).map((c) => c.label);
    expect(labels).toEqual(['全键盘拼音', '九宫格拼音', '双拼键盘', '九宫格双拼', '五笔键盘', '清风英文',
      KeyboardChoices.DIRECT_ENGLISH_LABEL, KeyboardChoices.MANAGE_LABEL]);
  });

  /** 九宫格那格带布局标记，选中它 = 这个方案 + 九宫格 */
  it('t9TileCarriesLayout', () => {
    const choices = KeyboardChoices.build(schemas, true, t9Capable);
    expect(choices[1].action).toEqual(Action.schema(0, true));
    expect(choices[1].badge).toBe(KeyboardChoices.T9_BADGE);
    expect(choices[0].action).toEqual(Action.schema(0));
  });

  /** 当前方案记着用九宫格时高亮九宫格那格，否则高亮全键盘那格 */
  it('selectionFollowsRememberedLayout', () => {
    const pinyinActive = [entry(0, 'pinyin', '全拼', true), entry(1, 'wubi86', '五笔')];
    const selected = (t9: Set<string>) => KeyboardChoices
      .build(pinyinActive, true, t9Capable, t9)
      .filter((c) => c.selected).map((c) => c.label);
    expect(selected(new Set(['pinyin']))).toEqual(['九宫格拼音']);
    expect(selected(new Set())).toEqual(['全键盘拼音']);
  });

  /** 菜单（长按中英键、方案卡片）里九宫格项加后缀 */
  it('menuLabelMarksT9', () => {
    const pinyin = entry(0, 'pinyin', '全拼');
    expect(KeyboardChoices.menuLabelOf(pinyin, false)).toBe('全拼');
    expect(KeyboardChoices.menuLabelOf(pinyin, true)).toBe('全拼 · 九宫格');
    expect(KeyboardChoices.expand([pinyin], new Set(['pinyin'])))
      .toEqual([new SchemaLayoutPair(pinyin, false), new SchemaLayoutPair(pinyin, true)]);
  });
});
