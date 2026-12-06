import { describe, expect, it } from 'vitest';
import { parsePathData } from '../../../entry/src/main/ets/bar/SvgPathData';
import * as fs from 'node:fs';

const ops = (d: string): string => parsePathData(d).map((c) => c.op).join('');

describe('parsePathData', () => {
  it('relativeAndImplicitLineTo', () => {
    const c = parsePathData('m1 2 3 4h5v-1z');
    expect(c.map((x) => [x.op, ...x.v])).toEqual([['M', 1, 2], ['L', 4, 6], ['L', 9, 6], ['L', 9, 5], ['Z']]);
  });
  it('compactNumbers', () => {
    const c = parsePathData('M.5.5L-1-1');
    expect(c[0].v).toEqual([0.5, 0.5]);
    expect(c[1].v).toEqual([-1, -1]);
  });
  it('smoothCubicReflects', () => {
    const c = parsePathData('M0 0C1 1 2 1 3 0S5 -1 6 0');
    expect(c[2].v.slice(0, 2)).toEqual([4, -1 + 0 + 0 - 0 + 1 - 1 + 0]);
  });
  it('arcEndsAtTargetAndSplits', () => {
    const c = parsePathData('M0 0a5 5 0 0 1 10 0');
    expect(c.length).toBe(3); // M + 两段 90°
    const e = c[c.length - 1].v;
    expect(e[4]).toBeCloseTo(10, 6);
    expect(e[5]).toBeCloseTo(0, 6);
  });
  it('arcFlagsGluedToNumbers', () => {
    expect(ops('M0 0a2 2 0 0110 0')).toBe('MCCC'.slice(0, 1) + 'CC');
  });
  it('allBundledIconsParse', () => {
    const dir = new URL('../../../entry/src/main/resources/rawfile/data/icons/', import.meta.url);
    for (const f of fs.readdirSync(dir)) {
      if (!f.endsWith('.svg')) continue;
      const text = fs.readFileSync(new URL(f, dir), 'utf8');
      for (const m of text.matchAll(/<path[^>]* d="([^"]*)"/g)) {
        expect(() => parsePathData(m[1]), f).not.toThrow();
      }
    }
  });
  it('badDataThrows', () => {
    expect(() => parsePathData('1 2')).toThrow();
  });
});
