// 字根字体的选择与注册；提示卡取哪一份
import { describe, expect, it } from 'vitest';
import { ZIGEN_FAMILY, ZiGenFonts } from '../../../entry/src/main/ets/bar/ZiGenFonts';
import { buildTooltipRows } from '../../../entry/src/main/ets/bar/PopupLogic';

function recorder(bad: string | null = null) {
  const calls: Array<[string, string | null]> = [];
  return {
    calls,
    register: (family: string, path: string | null): void => {
      calls.push([family, path]);
      if (path !== null && path === bad) throw new Error('坏字体');
    },
  };
}

describe('ZiGenFonts', () => {
  it('方案没配用随包的；换字体换注册名，切回来用原来的名字且不重复注册', () => {
    const r = recorder();
    const f = new ZiGenFonts();
    f.attach(r.register);
    expect(f.family(null)).toBe(ZIGEN_FAMILY);
    expect(f.family('')).toBe(ZIGEN_FAMILY);
    const a = f.family('/d/a.ttf');
    const b = f.family('/d/b.ttf');
    expect(new Set([ZIGEN_FAMILY, a, b]).size).toBe(3);
    expect(f.family('/d/a.ttf')).toBe(a);
    expect(r.calls).toEqual([[ZIGEN_FAMILY, null], [a, '/d/a.ttf'], [b, '/d/b.ttf']]);
  });

  it('界面重建后重新注册，用过的名字不给别的文件', () => {
    const f1 = new ZiGenFonts();
    f1.attach(recorder().register);
    const x = f1.family('/d/x.ttf');
    const r = recorder();
    const f2 = new ZiGenFonts();
    f2.attach(r.register);
    expect(f2.family('/d/y.ttf')).not.toBe(x);
    expect(f2.family('/d/x.ttf')).toBe(x);
    expect(r.calls.length).toBe(2);
  });

  it('注册失败：不顶替别的字体，也只试一次', () => {
    const r = recorder('/d/bad.ttf');
    const f = new ZiGenFonts();
    f.attach(r.register);
    expect(f.family('/d/bad.ttf')).toBe('');
    expect(f.family('/d/bad.ttf')).toBe('');
    expect(r.calls.length).toBe(1);
  });
});

describe('提示卡', () => {
  it('有字根才取字体，跟着当前方案走', () => {
    const r = recorder();
    const f = new ZiGenFonts();
    f.attach(r.register);
    const show = (line: string, font: string | null): string =>
      f.familyFor(buildTooltipRows([{ title: '拆字', inline: true, lines: [line] }]), font);
    expect(show('普通文字', '/d/p.ttf')).toBe('');
    expect(r.calls).toEqual([]);
    const p = show('\uE001\uE002', '/d/p.ttf');
    expect(p).not.toBe('');
    expect(show('\uE001\uE002', '/d/q.ttf')).not.toBe(p);
    expect(show('\uE001\uE002', null)).toBe(ZIGEN_FAMILY);
  });
});
