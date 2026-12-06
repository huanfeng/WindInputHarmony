// 方案分区界面层的文案与换位算法（对应安卓 SchemeImport / SchemeCopyDialog / SchemeSettingsScreen /
// SchemeListUi 里的内联逻辑；安卓没有对应单测，这里新增）
import { describe, expect, it } from 'vitest';
import { CopyFailure, CopyResult } from '../../../entry/src/main/ets/settings/SchemeCopy';
import {
  brief, copyResultText, deleteResultText, dragStep, groupSummary, importDoneText, removalConfirmText, removalSummary,
} from '../../../entry/src/main/ets/settings/SchemeUiText';
import { SchemeGroup, SchemeGroupKind } from '../../../entry/src/main/ets/settings/SchemeSettingsScreen';
import { KEY_SENTENCE, SchemaSettingGroup, SchemaSettingItem, SchemaSettingKind } from '../../../entry/src/main/ets/settings/SchemaDetailSection';
import { SettingItem, SettingSource } from '../../../entry/src/main/ets/settings/SettingsManifest';

function toggle(key: string, title: string, dep: string | null = null): SettingItem {
  const it = new SettingItem('schema', '基本', key, SettingSource.ENGINE, 'toggle', title, null, null);
  it.enabledWhen = dep;
  return it;
}

describe('SchemeUiText', () => {
  it('copyResultShowsOkAndFailures', () => {
    expect(copyResultText(new CopyResult(['双拼', '五笔'], []))).toBe('已复制到 双拼、五笔');
    expect(copyResultText(new CopyResult([], [new CopyFailure('五笔', '坏文件')]))).toBe('五笔 失败：坏文件');
    expect(copyResultText(new CopyResult(['双拼'], [new CopyFailure('五笔', 'x'), new CopyFailure('仓颉', 'y')])))
      .toBe('已复制到 双拼\n五笔 失败：x；仓颉 失败：y');
  });

  it('briefCutsAfterThree', () => {
    expect(brief(['a', 'b', 'c'])).toBe('a、b、c');
    expect(brief(['a', 'b', 'c', 'd'])).toBe('a、b、c 等');
  });

  it('deleteResultText', () => {
    expect(deleteResultText('x', false, [], 0, 0)).toContain('仍被其它方案使用');
    expect(deleteResultText('x', false, ['x'], 0, 0)).toBe('已删除');
    expect(deleteResultText('x', true, ['x'], 2, 1))
      .toBe('已恢复自带版本，同时恢复了 2 个被遮住的自带文件；1 个共享文件因被其它方案使用而保留');
  });

  it('removalTexts', () => {
    expect(removalSummary(true, false, 'A')).toBe('正在处理其它方案操作，请稍候');
    expect(removalSummary(false, true, 'A')).toContain('回到自带版本');
    expect(removalSummary(false, false, 'A')).toBe('删除「A」及它的词库文件');
    expect(removalConfirmText(false, 'A')).toContain('不能撤销');
    expect(removalConfirmText(true, 'A')).toContain('随同步删除');
  });

  it('importDoneText', () => {
    expect(importDoneText(3, 0)).toBe('已写入 3 个文件');
    expect(importDoneText(3, 2)).toBe('已写入 3 个文件，跳过 2 个已存在的');
  });

  it('groupSummaryRules', () => {
    const items = [toggle('a', '调频'), toggle('b', '半衰期', 'a')];
    const form = { bool: (it: SettingItem) => it.key === 'a' } as never;
    expect(groupSummary(new SchemeGroup('调频', SchemeGroupKind.FORM, items), form, false, 'N', [], []))
      .toBe('已开启');
    const plain = [toggle('x', '甲'), toggle('y', '乙'), toggle('z', '丙'), toggle('w', '丁')];
    expect(groupSummary(new SchemeGroup('基本', SchemeGroupKind.FORM, plain), form, false, 'N', [], []))
      .toBe('甲 · 乙 · 丙');
    expect(groupSummary(new SchemeGroup('九宫格键盘', SchemeGroupKind.T9), form, true, 'N', [], []))
      .toBe('已开启：键盘列表里有「N · 九宫格」');
    expect(groupSummary(new SchemeGroup('九宫格键盘', SchemeGroupKind.T9), form, false, 'N', [], [])).toBe('未开启');
    const sentence = new SchemaSettingItem(KEY_SENTENCE, SchemaSettingGroup.EXPERIMENTAL, SchemaSettingKind.BOOL,
      'true', 'false', true, []);
    expect(groupSummary(new SchemeGroup('整句', SchemeGroupKind.SENTENCE), form, false, 'N', [sentence], []))
      .toBe('已开启');
    expect(groupSummary(new SchemeGroup('成员方案', SchemeGroupKind.MEMBERS), form, false, 'N', [], ['五笔', '拼音']))
      .toBe('五笔 · 拼音');
  });

  it('dragStepSwapsWhenPastHalfNeighbour', () => {
    const h = new Map([['a', 100], ['b', 100], ['c', 100]]);
    const all = (): boolean => true;
    // 偏移不到半行：不动
    expect(dragStep(['a', 'b', 'c'], 'a', 40, h, all).order).toEqual(['a', 'b', 'c']);
    // 超过半行：与下一行换位，偏移折算 -100
    const r = dragStep(['a', 'b', 'c'], 'a', 60, h, all);
    expect(r.order).toEqual(['b', 'a', 'c']);
    expect(r.offset).toBe(-40);
    // 向上
    const u = dragStep(['a', 'b', 'c'], 'c', -70, h, all);
    expect(u.order).toEqual(['a', 'c', 'b']);
    expect(u.offset).toBe(30);
  });

  it('dragStepStopsAtEdgesAndLockedRows', () => {
    const h = new Map([['a', 100], ['b', 100]]);
    expect(dragStep(['a', 'b'], 'a', -80, h, () => true).order).toEqual(['a', 'b']);
    expect(dragStep(['a', 'b'], 'b', 80, h, () => true).order).toEqual(['a', 'b']);
    // 邻行不可拖（停用的方案）
    expect(dragStep(['a', 'b'], 'a', 80, h, (id: string) => id === 'a').order).toEqual(['a', 'b']);
  });
});
