// 移植自安卓 app/src/test/.../keyboard/ToolbarItemTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { ToolbarItem } from '../../../entry/src/main/ets/keyboard/ToolbarItem';

describe('ToolbarItem', () => {
  it('defaultPinsAreKeyboardEmojiClipboardAndTextEdit', () => {
    expect(ToolbarItem.parse(ToolbarItem.DEFAULT_PINS)).toEqual(
      [ToolbarItem.KEYBOARD, ToolbarItem.EMOJI, ToolbarItem.CLIPBOARD, ToolbarItem.TEXT_EDIT]);
  });

  it('parseSkipsUnknownAndDuplicateIds', () => {
    expect(ToolbarItem.parse('emoji, nope,clipboard,emoji')).toEqual([ToolbarItem.EMOJI, ToolbarItem.CLIPBOARD]);
  });

  it('parseCapsAtMaxPins', () => {
    const all = ToolbarItem.format(ToolbarItem.entries);
    expect(ToolbarItem.parse(all).length).toBe(ToolbarItem.MAX_PINS);
  });

  it('emptyConfigMeansNoPins', () => {
    expect(ToolbarItem.parse('')).toEqual([]);
  });
});
