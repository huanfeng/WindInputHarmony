// 移植自安卓 app/src/test/.../keyboard/ToolbarPinEditTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { ToolbarItem } from '../../../entry/src/main/ets/keyboard/ToolbarItem';
import { ToolbarPinEdit } from '../../../entry/src/main/ets/keyboard/ToolbarPinEdit';

const { CLIPBOARD, EMOJI, SETTINGS, TEXT_EDIT } = ToolbarItem;

describe('ToolbarPinEdit', () => {
  const three = [EMOJI, CLIPBOARD, TEXT_EDIT];

  it('removeDropsOnlyThatItemAndKeepsOrder', () => {
    expect(ToolbarPinEdit.remove(three, CLIPBOARD)).toEqual([EMOJI, TEXT_EDIT]);
  });

  it('removeOfAbsentItemIsNoChange', () => {
    expect(ToolbarPinEdit.remove(three, SETTINGS)).toEqual(three);
  });

  it('addAppendsToTheEnd', () => {
    expect(ToolbarPinEdit.add(three, SETTINGS)).toEqual([EMOJI, CLIPBOARD, TEXT_EDIT, SETTINGS]);
  });

  it('addOfPinnedItemIsNoChange', () => {
    expect(ToolbarPinEdit.add(three, EMOJI)).toEqual(three);
  });

  it('addWhenFullIsRefused', () => {
    const full = ToolbarItem.entries.slice(0, ToolbarItem.MAX_PINS);
    const extra = ToolbarItem.entries[ToolbarItem.MAX_PINS];
    expect(ToolbarPinEdit.add(full, extra)).toBeNull();
  });

  it('moveForwardShiftsTheOthersBack', () => {
    expect(ToolbarPinEdit.move(three, 0, 2)).toEqual([CLIPBOARD, TEXT_EDIT, EMOJI]);
  });

  it('moveBackwardShiftsTheOthersForward', () => {
    expect(ToolbarPinEdit.move(three, 2, 0)).toEqual([TEXT_EDIT, EMOJI, CLIPBOARD]);
  });

  it('dropIndexIsTheSlotUnderTheCenter', () => {
    // 槽位间距 100：中心 250 落在第 2 格（0 起）
    expect(ToolbarPinEdit.dropIndex(250, 100, 3)).toBe(2);
  });

  it('dropIndexClampsToTheLastPinNotTheEmptySlots', () => {
    // 3 个常驻、5 个槽：拖到第 4 格的空位上，也只能落到最后一个常驻的位置
    expect(ToolbarPinEdit.dropIndex(420, 100, 3)).toBe(2);
  });

  it('dropIndexClampsAtTheLeftEdge', () => {
    expect(ToolbarPinEdit.dropIndex(-30, 100, 3)).toBe(0);
  });

  it('othersBetweenFromAndToStepTowardTheGap', () => {
    const range = [0, 1, 2];
    // 0 拖到 2：原 1、2 各左移一格，被拖项本身不算
    expect(range.map((i) => ToolbarPinEdit.shiftOf(i, 0, 2))).toEqual([0, -1, -1]);
    // 2 拖到 0：原 0、1 各右移一格
    expect(range.map((i) => ToolbarPinEdit.shiftOf(i, 2, 0))).toEqual([1, 1, 0]);
  });

  it('nothingShiftsWhenDroppedInPlace', () => {
    expect([0, 1, 2].map((i) => ToolbarPinEdit.shiftOf(i, 1, 1))).toEqual([0, 0, 0]);
  });
});
