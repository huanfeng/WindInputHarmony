// 无安卓对应单测：SVG 形状 → Path2D 路径串（每个形状一条）。
import { describe, expect, it } from 'vitest';
import { parseSvgIcon } from '../../../entry/src/main/ets/keyboard/SvgIcon';
import { iconPathData } from '../../../entry/src/main/ets/panels/SvgPathData';
import { readFileSync, readdirSync } from 'node:fs';

describe('iconPathData', () => {
  it('path 原样；line / polyline / polygon / rect / circle 各出一条', () => {
    const svg = '<svg viewBox="0 0 24 24" stroke-width="2">' +
      '<path d="M3 3l4 4"/><line x1="1" y1="2" x2="3" y2="4"/>' +
      '<polyline points="1 1 2 2 3 1"/><polygon points="0 0 4 0 4 4"/>' +
      '<rect x="2" y="3" width="10" height="6"/><circle cx="5" cy="5" r="2"/></svg>';
    const d = iconPathData(parseSvgIcon(svg)!);
    expect(d.length).toBe(6);
    expect(d[0]).toBe('M3 3l4 4');
    expect(d[1]).toBe('M1 2L3 4');
    expect(d[2]).toBe('M1 1L2 2L3 1');
    expect(d[3]).toBe('M0 0L4 0L4 4Z');
    expect(d[4]).toBe('M2 3H12V9H2Z');
    expect(d[5]).toBe('M3 5A2 2 0 1 0 7 5A2 2 0 1 0 3 5Z');
  });

  it('圆角矩形走弧线，圆角钳到半边', () => {
    const svg = '<svg viewBox="0 0 24 24"><rect x="0" y="0" width="10" height="6" rx="9"/></svg>';
    const d = iconPathData(parseSvgIcon(svg)!)[0];
    expect(d.startsWith('M5 0H5A5 3 0 0 1 10 3')).toBe(true);
    expect(d.endsWith('Z')).toBe(true);
  });

  it('全部内置图标都能出路径串（至少一条，且不含 NaN）', () => {
    const dir = '../../entry/src/main/resources/rawfile/data/icons';
    const files = readdirSync(dir).filter((f) => f.endsWith('.svg'));
    expect(files.length).toBeGreaterThanOrEqual(24);
    for (const f of files) {
      const icon = parseSvgIcon(readFileSync(`${dir}/${f}`, 'utf8'));
      expect(icon, f).not.toBeNull();
      const d = iconPathData(icon!);
      expect(d.length).toBeGreaterThan(0);
      expect(d.join('').includes('NaN')).toBe(false);
    }
  });
});

import { roundedRectPathData } from '../../../entry/src/main/ets/panels/SvgPathData';

describe('roundedRectPathData', () => {
  it('圆角为 0 退化为直角矩形，过大钳到半边', () => {
    expect(roundedRectPathData(0, 0, 10, 6, 0)).toBe('M0 0H10V6H0Z');
    expect(roundedRectPathData(0, 0, 10, 6, 99)).toBe(roundedRectPathData(0, 0, 10, 6, 3));
  });
});
