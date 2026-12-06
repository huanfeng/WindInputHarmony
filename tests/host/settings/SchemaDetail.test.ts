// 移植自安卓 app/src/test/.../settings/SchemaDetailTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import {
  AUX_SOURCE_LABELS, InstalledSchemaInfo, KEY_AUX_FILES, KEY_SHUANGPIN_LAYOUT, SchemaSettingGroup,
  SchemaSettingItem, SchemaSettingKind, SchemaSettingsInfo, SchemaWrite, choiceEntries, engineTypeLabel,
  infoSummary, sourceLabel, writeFor,
} from '../../../entry/src/main/ets/settings/SchemaDetailSection';

function item(key: string, o: {
  kind?: SchemaSettingKind; value?: string; default?: string; overridden?: boolean;
  group?: SchemaSettingGroup; options?: string[];
} = {}): SchemaSettingItem {
  return new SchemaSettingItem(key, o.group ?? SchemaSettingGroup.CODE_TABLE, o.kind ?? SchemaSettingKind.BOOL,
    o.value ?? 'true', o.default ?? 'true', o.overridden ?? false, o.options ?? []);
}

describe('SchemaDetail', () => {
  it('choosingTheDefaultValueResets', () => {
    const top = item('engine.codetable.top_code_commit', { value: 'false', default: 'true', overridden: true });
    expect(writeFor(top, 'true')).toEqual(SchemaWrite.reset(top.key));
    expect(writeFor(item(top.key, { value: 'true', default: 'true', overridden: false }), 'false'))
      .toEqual(SchemaWrite.set(top.key, 'false'));
    const punct = item('punct.mode', {
      kind: SchemaSettingKind.CHOICE, value: 'follow', default: 'english', group: SchemaSettingGroup.BEHAVIOR,
    });
    // 英文方案文件写了 english：选「跟随全局」是改动
    expect(writeFor(punct, 'follow')).toEqual(SchemaWrite.set('punct.mode', 'follow'));
  });

  it('auxSourceChoiceShowsFriendlyNamesAndResetsToDefault', () => {
    const src = item(KEY_AUX_FILES, {
      kind: SchemaSettingKind.CHOICE, value: 'aux_code/ZRM-wanxiang.txt', default: 'aux_code/flypy_full.txt',
      group: SchemaSettingGroup.AUX_CODE, overridden: true,
      options: ['aux_code/flypy_full.txt', 'aux_code/ZRM-wanxiang.txt', 'schema:stroke', 'aux_code/x.txt'],
    });
    const e = choiceEntries(src, AUX_SOURCE_LABELS);
    expect(e.values).toEqual(src.options);
    expect(e.names).toEqual(['小鹤形码', '自然码形码', '笔画（码表方案）', 'aux_code/x.txt']);
    expect(writeFor(src, 'aux_code/flypy_full.txt')).toEqual(SchemaWrite.reset(KEY_AUX_FILES));
    expect(writeFor(src, 'schema:stroke')).toEqual(SchemaWrite.set(KEY_AUX_FILES, 'schema:stroke'));
  });

  it('infoSummaryJoinsFactsThenDescription', () => {
    const s = new SchemaSettingsInfo('wubi86', '五笔', 'codetable', '1.0', '内置', '五笔86版输入方案', []);
    const builtin = new InstalledSchemaInfo('wubi86', '五笔', true, false, false, true);
    expect(infoSummary(s, builtin)).toBe('码表 · 应用自带 · 版本 1.0 · 作者 内置\n五笔86版输入方案');
    expect(infoSummary(new SchemaSettingsInfo('wubi86', '五笔', 'codetable', '', '', '', []), null)).toBe('码表');
  });

  it('labels', () => {
    expect(engineTypeLabel('shuangpin')).toBe('双拼');
    expect(engineTypeLabel('codetable')).toBe('码表');
    expect(sourceLabel(false, true)).toBe('应用自带');
    expect(sourceLabel(true, true)).toBe('用户导入（覆盖了自带版本）');
    expect(sourceLabel(true, false)).toBe('用户导入');
  });

  it('choiceEntriesAppendsUnknownValueInsteadOfShowingFirst', () => {
    const labels = new Map([['0', '关闭'], ['2', '二码'], ['3', '三码']]);
    const known = item('engine.codetable.auto_commit_min_len', { kind: SchemaSettingKind.INT, value: '2' });
    const k = choiceEntries(known, labels);
    expect(k.values).toEqual(['0', '2', '3']);
    expect(k.names).toEqual(['关闭', '二码', '三码']);
    const odd = item('engine.codetable.auto_commit_min_len', { kind: SchemaSettingKind.INT, value: '6' });
    const o = choiceEntries(odd, labels);
    expect(o.values.indexOf('6')).toBe(3);
    expect(o.names[3]).toBe('6（自定义）');
    const gone = item(KEY_SHUANGPIN_LAYOUT, {
      kind: SchemaSettingKind.CHOICE, value: 'old', options: ['xiaohe', 'ziranma'],
    });
    expect(choiceEntries(gone, new Map()).values).toEqual(['xiaohe', 'ziranma', 'old']);
  });
});
