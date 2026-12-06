// 移植自安卓 app/src/test/.../keyboard/SvgIconParserTest.kt（用例一一对应）
import * as fs from 'node:fs';
import * as path from 'node:path';
import { describe, expect, it } from 'vitest';
import {
  SvgCircle, SvgLine, SvgPathData, SvgPoly, SvgRect, parseSvgIcon
} from '../../../entry/src/main/ets/keyboard/SvgIcon';
import { ALL_GLYPHS, glyphIconName } from '../../../entry/src/main/ets/keyboard/PanelGlyph';

const smile = `<!-- @license lucide-static v0.468.0 - ISC -->
<svg class="lucide lucide-smile" xmlns="http://www.w3.org/2000/svg" width="24" height="24"
  viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
  <circle cx="12" cy="12" r="10" />
  <path d="M8 14s1.5 2 4 2 4-2 4-2" />
  <line x1="9" x2="9.01" y1="9" y2="9" />
</svg>`;

describe('SvgIconParser', () => {
  it('parses viewBox, stroke width and shapes in order', () => {
    const icon = parseSvgIcon(smile)!;
    expect(icon.viewBox).toBe(24);
    expect(icon.strokeWidth).toBe(2);
    expect(icon.shapes.length).toBe(3);
    expect((icon.shapes[0] as SvgCircle).r).toBe(10);
    expect((icon.shapes[1] as SvgPathData).d).toBe('M8 14s1.5 2 4 2 4-2 4-2');
    expect((icon.shapes[2] as SvgLine).x2).toBe(Math.fround(9.01));
  });

  it('rect radius falls back to the other axis', () => {
    const icon = parseSvgIcon('<svg viewBox="0 0 24 24"><rect width="7" height="7" x="3" y="3" rx="1" /></svg>')!;
    expect(icon.shapes.length).toBe(1);
    const r = icon.shapes[0] as SvgRect;
    expect(r.rx).toBe(1);
    expect(r.ry, '只写 rx 时 ry 取同值（SVG 规则）').toBe(1);
  });

  it('polygon closes and polyline stays open', () => {
    const icon = parseSvgIcon(
      '<svg viewBox="0 0 24 24"><polyline points="22 12 18 12 15 21"/><polygon points="1 1 5 1 5 5"/></svg>')!;
    expect((icon.shapes[0] as SvgPoly).closed).toBe(false);
    expect((icon.shapes[1] as SvgPoly).closed).toBe(true);
    expect((icon.shapes[0] as SvgPoly).points.length).toBe(6);
  });

  it('non square viewBox uses the larger side and custom stroke width is kept', () => {
    const icon = parseSvgIcon('<svg viewBox="0 0 16 20" stroke-width="1.5"><path d="M0 0L16 20"/></svg>')!;
    expect(icon.viewBox).toBe(20);
    expect(icon.strokeWidth).toBe(1.5);
  });

  it('garbage and shapeless files are rejected instead of crashing', () => {
    expect(parseSvgIcon('')).toBeNull();
    expect(parseSvgIcon('not svg at all')).toBeNull();
    expect(parseSvgIcon('<path d="M0 0L1 1"/>'), '没有 <svg> 根').toBeNull();
    expect(parseSvgIcon('<svg viewBox="0 0 24 24"></svg>'), '没有任何可画元素').toBeNull();
    expect(parseSvgIcon('<svg><circle cx="1" cy="1" r="0"/></svg>'), 'r=0 的圆不算').toBeNull();
  });

  // 随包的每一个图标都得解析得出来，且每个 Glyph 都有对应文件——少一个就是键盘上少一个图标
  it('every glyph has a bundled parsable icon', () => {
    const dir = path.resolve(__dirname, '../../../entry/src/main/resources/rawfile/data/icons');
    for (const g of ALL_GLYPHS) {
      const f = path.join(dir, `${glyphIconName(g)}.svg`);
      expect(fs.existsSync(f), `缺图标文件 ${path.basename(f)}`).toBe(true);
      const icon = parseSvgIcon(fs.readFileSync(f, 'utf8'));
      expect(icon, `${path.basename(f)} 解析不了`).not.toBeNull();
      expect(icon!.viewBox, `${path.basename(f)} 须是 24 网格`).toBe(24);
    }
  });
});
