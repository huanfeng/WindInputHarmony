// 移植自安卓 app/src/test/.../settings/SchemeSettingsModelTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import {
  BEHAVIOR_ROWS, GROUP_AUX, KEY_AUX_ENABLED, KEY_AUX_FILES, KEY_SENTENCE, KEY_SHUANGPIN_LAYOUT, KEY_SPLIT,
  SchemaSettingGroup, SchemaSettingItem, SchemaSettingKind,
} from '../../../entry/src/main/ets/settings/SchemaDetailSection';
import {
  GROUP_SENTENCE, GROUP_SPLIT, GROUP_T9, SchemeGroup, SchemeGroupKind, groupMaster, groupPropKeys, groupResettable, schemeGroups,
} from '../../../entry/src/main/ets/settings/SchemeSettingsScreen';
import { bundledManifest } from './_data';

const manifest = () => bundledManifest();

const prop = (key: string, group: SchemaSettingGroup) =>
  new SchemaSettingItem(key, group, SchemaSettingKind.BOOL, 'true', 'true', false, []);

const behavior = [prop('punct.mode', SchemaSettingGroup.BEHAVIOR)];
const aux = prop(KEY_AUX_ENABLED, SchemaSettingGroup.AUX_CODE);

function names(type: string, props: SchemaSettingItem[] = behavior, t9 = false, dicts = false, members = false): string[] {
  return schemeGroups(type, manifest(), props, t9, dicts, members).map((g) => g.name);
}

describe('SchemeSettingsModel', () => {
  it('pinyinGroups', () => {
    expect(names('pinyin', [...behavior, aux], true, true)).toEqual(
      ['基本', '九宫格键盘', '智能组词', '词组补全', '英文候选', '调频', '自动学习', '辅助码', '扩展词库', '自定义行为']);
  });

  it('auxGroupOnlyWhenUsable', () => {
    expect(names('pinyin')).not.toContain('辅助码');
    expect(names('pinyin')).not.toContain('九宫格键盘');
    expect(schemeGroups('shuangpin', manifest(), [...behavior, aux], false, false, false)
      .find((g) => g.name === '辅助码')!.kind).toBe(SchemeGroupKind.AUX);
  });

  it('codetableGroupsIncludeSentence', () => {
    const sentence = prop(KEY_SENTENCE, SchemaSettingGroup.EXPERIMENTAL);
    expect(names('codetable', [...behavior, sentence])).toEqual(
      ['上屏', '匹配', '通配与 z 键', '调频', '自动造词', '英文候选', '整句输入（实验性）', '自定义行为']);
  });

  it('splitGroupAppearsOnlyWhenCoreOffersTheSwitch', () => {
    const sentence = prop(KEY_SENTENCE, SchemaSettingGroup.EXPERIMENTAL);
    expect(names('codetable', [...behavior, sentence])).not.toContain('切分输入（实验性）');
    const withSplit = [...behavior, sentence, prop(KEY_SPLIT, SchemaSettingGroup.EXPERIMENTAL)];
    expect(names('codetable', withSplit)).toContain('切分输入（实验性）');
    expect(groupPropKeys(new SchemeGroup(GROUP_SPLIT, SchemeGroupKind.SPLIT))).toEqual(new Set([KEY_SPLIT]));
  });

  it('sentenceGroupCarriesTuningItems', () => {
    const sentence = prop(KEY_SENTENCE, SchemaSettingGroup.EXPERIMENTAL);
    const g = schemeGroups('codetable', manifest(), [...behavior, sentence], false, false, false)
      .find((x) => x.kind === SchemeGroupKind.SENTENCE)!;
    expect(g.items.map((it) => it.key)).toEqual(
      ['schema.codetable.sentence_count', 'schema.codetable.sentence_grammar_weight']);
  });

  it('noSentenceGroupWithoutTheProp', () => {
    expect(schemeGroups('codetable', manifest(), behavior, false, false, false)
      .every((g) => !g.name.startsWith('整句'))).toBe(true);
  });

  it('mixedHasMembers', () => {
    expect(names('mixed', behavior, false, false, true)).toEqual(['基本', '拼音部分', '英文部分', '自定义行为', '成员方案']);
    const groups = schemeGroups('mixed', manifest(), behavior, false, false, true);
    expect(groups[groups.length - 1].kind).toBe(SchemeGroupKind.MEMBERS);
  });

  it('formGroupsCarryTheirItems', () => {
    const basic = schemeGroups('shuangpin', manifest(), behavior, false, false, false)[0];
    expect(basic.kind).toBe(SchemeGroupKind.FORM);
    expect(basic.items[0].key).toBe('schema.pinyin.shuangpin.allow_full_pinyin');
  });

  it('shuangpinT9GroupHasNoReadings', () => {
    const sp = schemeGroups('shuangpin', manifest(), behavior, true, false, false);
    expect(sp[1].name).toBe('九宫格键盘');
    expect(sp[1].items.length, '双拼没有读法栏').toBe(0);
    const py = schemeGroups('pinyin', manifest(), behavior, true, false, false);
    expect(py[1].items.map((it) => it.key)).toEqual(['ui.android.t9.side_readings']);
    expect(schemeGroups('pinyin', manifest(), behavior, false, false, false).map((g) => g.name),
      '不可用时没有九宫格组').not.toContain('九宫格键盘');
  });

  it('masterIsLeadingToggleOthersDependOn', () => {
    const groups = new Map(manifest().schemeGroups('pinyin').map((g) => [g.name, g.items]));
    expect(groupMaster(groups.get('调频')!)?.key).toBe('schema.pinyin.frequency.enabled');
    expect(groupMaster(groups.get('基本')!)).toBeNull();
  });

  // 标题栏「恢复默认」：分组页连带恢复画在本组的方案属性；九宫格 / 扩展词库 / 成员方案没有恢复
  it('groupResetCoversPropsDrawnOnThatGroup', () => {
    expect(groupPropKeys(new SchemeGroup(GROUP_SENTENCE, SchemeGroupKind.SENTENCE))).toEqual(new Set([KEY_SENTENCE]));
    expect(groupPropKeys(new SchemeGroup(GROUP_AUX, SchemeGroupKind.AUX))).toEqual(new Set([KEY_AUX_FILES]));
    expect(groupPropKeys(new SchemeGroup('基本', SchemeGroupKind.FORM))).toEqual(new Set([KEY_SHUANGPIN_LAYOUT]));
    expect(groupPropKeys(new SchemeGroup('调频', SchemeGroupKind.FORM))).toEqual(new Set());
    expect(groupPropKeys(new SchemeGroup('自定义行为', SchemeGroupKind.BEHAVIOR))).toEqual(new Set(BEHAVIOR_ROWS.keys()));
    expect(groupResettable('调频')).toBe(true);
    expect(groupResettable(GROUP_T9)).toBe(false);
    expect(groupResettable('扩展词库')).toBe(false);
    expect(groupResettable('成员方案')).toBe(false);
  });
});
