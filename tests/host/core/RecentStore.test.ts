// 无安卓对应单测：按 core/RecentStore.kt 的行为（容量 40、去重置首、\u0001 分隔、无痕暂停）。
import { describe, expect, it } from 'vitest';
import { RecentPrefs, RecentStore, decodePrefsText, encodePrefsText } from '../../../entry/src/main/ets/core/RecentStore';

class MemPrefs implements RecentPrefs {
  map: Map<string, string> = new Map();

  getString(key: string): string | null {
    const v = this.map.get(key);
    return v === undefined ? null : v;
  }

  putString(key: string, value: string): void {
    this.map.set(key, value);
  }
}

describe('RecentStore', () => {
  it('空库是空列表', () => {
    expect(new RecentStore(new MemPrefs()).list()).toEqual([]);
  });

  it('最近的在前，重复的去重后置首', () => {
    const s = new RecentStore(new MemPrefs());
    s.record('a');
    s.record('b');
    s.record('c');
    s.record('a');
    expect(s.list()).toEqual(['a', 'c', 'b']);
  });

  it('容量 40，超出丢最旧的', () => {
    const s = new RecentStore(new MemPrefs());
    for (let i = 0; i < 45; i++) {
      s.record('e' + i);
    }
    const l = s.list();
    expect(l.length).toBe(40);
    expect(l[0]).toBe('e44');
    expect(l[39]).toBe('e5');
  });

  it('自定义容量', () => {
    const s = new RecentStore(new MemPrefs(), 2);
    s.record('a');
    s.record('b');
    s.record('c');
    expect(s.list()).toEqual(['c', 'b']);
  });

  it('用 \\u0001 分隔存进 items 键；空串条目读出时丢掉', () => {
    const p = new MemPrefs();
    const s = new RecentStore(p);
    s.record('😀');
    s.record('，');
    expect(p.map.get('items')).toBe('，\u0001😀');
    p.map.set('items', 'x\u0001\u0001y\u0001');
    expect(s.list()).toEqual(['x', 'y']);
  });

  it('无痕暂停记录，恢复后继续', () => {
    const s = new RecentStore(new MemPrefs());
    s.record('a');
    s.paused = true;
    s.record('b');
    expect(s.list()).toEqual(['a']);
    s.paused = false;
    s.record('b');
    expect(s.list()).toEqual(['b', 'a']);
  });

  it('多字符条目（如「……」）原样保存', () => {
    const s = new RecentStore(new MemPrefs());
    s.record('……');
    expect(s.list()).toEqual(['……']);
  });
});

// 鸿蒙 preferences 存不住控制字符（重启后读回为空），落盘前转义
describe('encodePrefsText / decodePrefsText', () => {
  it('分隔符转成可见文本，往返不变', () => {
    const raw = ['，', '。', '😀'].join(RecentStore.SEPARATOR);
    const stored = encodePrefsText(raw);
    expect(stored).not.toContain(RecentStore.SEPARATOR);
    expect(decodePrefsText(stored)).toBe(raw);
  });

  it('旧格式（未转义的原文）按原文读', () => {
    expect(decodePrefsText('。')).toBe('。');
    expect(decodePrefsText('"坏')).toBe('"坏');
  });

  it('原文本身带引号也能往返', () => {
    expect(decodePrefsText(encodePrefsText('"'))).toBe('"');
  });
});
