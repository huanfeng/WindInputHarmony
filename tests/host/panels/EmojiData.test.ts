// 无安卓对应单测：表情数据与安卓 EmojiData.kt 一致（8 类，各类条数、首项、无空串）。
import { describe, expect, it } from 'vitest';
import { EmojiData } from '../../../entry/src/main/ets/panels/EmojiData';

describe('EmojiData', () => {
  it('8 个分类，条数与安卓一致', () => {
    expect(EmojiData.categories.map((c) => c.items.length)).toEqual([100, 60, 88, 100, 81, 100, 100, 100]);
  });

  it('分类标签依次是 😀 👋 🐱 🍔 ⚽ 🚗 💡 ❤️', () => {
    expect(EmojiData.categories.map((c) => c.label)).toEqual(['😀', '👋', '🐱', '🍔', '⚽', '🚗', '💡', '❤️']);
  });

  it('没有空条目，首项符合预期', () => {
    for (const c of EmojiData.categories) {
      expect(c.items.every((s) => s.length > 0)).toBe(true);
    }
    expect(EmojiData.categories[0].items[0]).toBe('😀');
    expect(EmojiData.categories[7].items[0]).toBe('❤️');
  });
});
