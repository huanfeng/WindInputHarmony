// 移植自安卓 app/src/test/.../settings/QuickSourcesTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import {
  QUICK_CATALOG, QuickRow, quickDragTarget, quickMembers, quickMove, quickRows, quickSummary, quickToggle,
} from '../../../entry/src/main/ets/settings/QuickSources';

// 核心 default_mix_modes() 的出厂成员序（手抄真值，与 CATALOG 声明序对账）
const factory = [
  'quick_input.calc', 'quick_input.number', 'quick_input.date', 'quick_input.repeat',
  '$primary_pinyin', 'english',
];

const ids = (rows: QuickRow[]) => rows.map((r) => r.source.id);
const on = (rows: QuickRow[]) => rows.filter((r) => r.enabled).map((r) => r.source.id);
const minus = (list: string[], x: string) => list.filter((v) => v !== x);

describe('QuickSources', () => {
  // 声明序前六个就是出厂成员序：补位次序与核心一致
  it('catalogStartsWithFactoryOrder', () => {
    expect(QUICK_CATALOG.slice(0, 6).map((s) => s.id)).toEqual(factory);
    expect(QUICK_CATALOG.length).toBe(8);
  });

  // 出厂：前六个开，历史与生僻字关、排在末尾
  it('factoryRows', () => {
    const rows = quickRows(factory);
    expect(ids(rows)).toEqual(QUICK_CATALOG.map((s) => s.id));
    expect(on(rows)).toEqual(factory);
  });

  // 行序以配置为准；缺席的按声明序补位到第一个声明序更大的已有来源之前
  it('rowsFollowConfigOrderAndSlotMissing', () => {
    const current = ['english', 'quick_input.calc', '$rare_char'];
    const rows = quickRows(current);
    expect(on(rows)).toEqual(current);
    expect(ids(rows)).toEqual([
      // 同电脑版 managed_order：数字插在第一个声明序比它大的已有来源（英文）之前，依此类推
      'quick_input.number', 'quick_input.date', 'quick_input.repeat', '$primary_pinyin',
      'english', 'quick_input.calc', 'quick_input.history', '$rare_char',
    ]);
  });

  // 没动任何东西时写回是恒等变换（含界面不认识的成员）
  it('untouchedWriteBackIsIdentity', () => {
    const current = ['wubi86', 'quick_input.calc', 'english', 'my_schema'];
    expect(quickMembers(current, quickRows(current))).toEqual(current);
  });

  // 关掉一个来源：从 members 里去掉，别的不动
  it('toggleOffRemovesMember', () => {
    const rows = quickRows(factory);
    const i = ids(rows).indexOf('english');
    expect(quickMembers(factory, quickToggle(rows, i, false))).toEqual(minus(factory, 'english'));
  });

  // 打开出厂不启用的来源：按行序插进去
  it('toggleOnAddsAtRowPosition', () => {
    const rows = quickRows(factory);
    const i = ids(rows).indexOf('$rare_char');
    expect(quickMembers(factory, quickToggle(rows, i, true))).toEqual([...factory, '$rare_char']);
  });

  // 拖动换序：members 跟着换；关着的行挪动不影响 members
  it('moveReorders', () => {
    const rows = quickRows(factory);
    const moved = quickMove(rows, ids(rows).indexOf('english'), 0);
    expect(quickMembers(factory, moved)).toEqual(['english', ...minus(factory, 'english')]);
    const offMoved = quickMove(rows, ids(rows).indexOf('$rare_char'), 0);
    expect(quickMembers(factory, offMoved)).toEqual(factory);
  });

  // 不认识的成员按锚点留在原处，不冲到末尾
  it('foreignMembersKeepAnchor', () => {
    const current = ['quick_input.calc', 'wubi86', 'english'];
    const rows = quickRows(current);
    const moved = quickMove(rows, ids(rows).indexOf('english'), 0);
    expect(quickMembers(current, moved)).toEqual(['english', 'wubi86', 'quick_input.calc']);
    // 受管来源全关：外来成员仍在
    let allOff = rows;
    for (let i = 0; i < rows.length; i++) {
      allOff = quickToggle(allOff, i, false);
    }
    expect(quickMembers(current, allOff)).toEqual(['wubi86']);
  });

  it('summaryListsEnabledByPriority', () => {
    expect(quickSummary([])).toBe('全部关闭');
    expect(quickSummary(['english', 'quick_input.calc'])).toBe('英文 · 计算');
    expect(quickSummary(factory)).toBe('计算 · 数字 / 金额 · 日期 / 年月 · 重复上次上屏 等 6 项');
  });

  // 行高不一：越过相邻行的一半才换，偏移扣掉换过的行高
  it('dragTargetUsesNeighbourHeights', () => {
    const h = [100, 200, 100, 100];
    const t = (from: number, off: number) => {
      const r = quickDragTarget(from, off, h);
      return [r.index, r.offset];
    };
    expect(t(0, 90)).toEqual([0, 90]);
    expect(t(0, 101)).toEqual([1, -99]);
    expect(t(0, 300)).toEqual([2, 0]);
    expect(t(0, 1000 - 550)).toEqual([3, 50]);
    expect(t(2, -280)).toEqual([0, 20]);
    expect(t(3, 500)).toEqual([3, 500]);
  });
});
