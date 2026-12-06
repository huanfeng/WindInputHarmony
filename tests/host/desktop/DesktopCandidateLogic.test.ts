// 电脑形态候选窗的纯逻辑（鸿蒙独有，无安卓对应）。
import { describe, expect, it } from 'vitest';
import {
  CursorRect, DesktopFrame, DesktopLook, HitBox, menuLayout, PAGE_NEXT_TAG, PageCandidates, hasContent, hitAt, placeWindow,
  renderOpts,
} from '../../../entry/src/main/ets/desktop/DesktopCandidateLogic';

describe('placeWindow', () => {
  it('默认在光标下方、贴光标左缘', () => {
    const p = placeWindow(new CursorRect(100, 200, 30), 300, 80, 1920, 1080);
    expect(p).toEqual({ x: 100, y: 204, above: false });
  });

  it('下方放不下翻到上方', () => {
    const p = placeWindow(new CursorRect(100, 1050, 30), 300, 80, 1920, 1080);
    expect(p.above).toBe(true);
    expect(p.y).toBe(1050 - 30 - 4 - 80);
  });

  it('上下都放不下：贴屏幕底', () => {
    const p = placeWindow(new CursorRect(0, 60, 30), 300, 1070, 1920, 1080);
    expect(p).toEqual({ x: 0, y: 10, above: false });
  });

  it('超出右缘左移，不越过左缘', () => {
    expect(placeWindow(new CursorRect(1800, 200, 30), 300, 80, 1920, 1080).x).toBe(1620);
    expect(placeWindow(new CursorRect(10, 200, 30), 3000, 80, 1920, 1080).x).toBe(0);
  });
});

describe('renderOpts', () => {
  it('候选与注释一一对应，注释缺的补空', () => {
    const f = new DesktopFrame();
    f.preedit = 'nihao';
    f.caret = 5;
    f.selected = 1;
    f.page = 2;
    f.totalPages = 3;
    const look = new DesktopLook();
    look.vertical = true;
    look.scale = 2;
    const o = renderOpts(f, new PageCandidates(['你好', '拟好'], ['nh']), look, true);
    expect(o.candidates.map((c) => [c.text, c.comment])).toEqual([['你好', 'nh'], ['拟好', '']]);
    expect([o.preedit, o.caret, o.selected, o.page, o.total_pages]).toEqual(['nihao', 5, 1, 2, 3]);
    expect([o.vertical, o.scale, o.above]).toEqual([true, 2, true]);
  });

  it('参数 JSON 用 Rust 侧的蛇形字段名', () => {
    const json = JSON.parse(JSON.stringify(renderOpts(new DesktopFrame(), new PageCandidates([], []),
      new DesktopLook(), false))) as Record<string, unknown>;
    expect(Object.keys(json)).toContain('total_pages');
    expect(Object.keys(json)).toContain('mode_label');
    expect(json['exact']).toBe(true);
  });
});

describe('hasContent', () => {
  it('有编码或有候选才画', () => {
    const f = new DesktopFrame();
    expect(hasContent(f, new PageCandidates([], []))).toBe(false);
    expect(hasContent(f, new PageCandidates(['的'], []))).toBe(true);
    f.preedit = 'a';
    expect(hasContent(f, new PageCandidates([], []))).toBe(true);
  });
});

describe('hitAt', () => {
  const hits = [
    new HitBox(0, 10, 50, 40, 30),
    new HitBox(1, 50, 50, 40, 30),
    new HitBox(PAGE_NEXT_TAG, 200, 50, 20, 30),
  ];

  it('落在哪块回哪块的 tag', () => {
    expect(hitAt(hits, 20, 60)).toBe(0);
    expect(hitAt(hits, 89, 79)).toBe(1);
    expect(hitAt(hits, 210, 60)).toBe(PAGE_NEXT_TAG);
  });

  it('块外（编码栏、空白处、右下边界）回 -1', () => {
    expect(hitAt(hits, 20, 10)).toBe(-1);
    expect(hitAt(hits, 150, 60)).toBe(-1);
    expect(hitAt(hits, 90, 60)).toBe(-1);
  });
});

describe('renderOpts 悬停', () => {
  it('只把候选的悬停交给渲染，翻页器不传（渲染参数只收候选序号）', () => {
    const f = new DesktopFrame();
    const page = new PageCandidates(['a', 'b'], []);
    expect(renderOpts(f, page, new DesktopLook(), false, 1).hover).toBe(1);
    expect(renderOpts(f, page, new DesktopLook(), false, PAGE_NEXT_TAG).hover).toBe(-1);
    expect(renderOpts(f, page, new DesktopLook(), false).hover).toBe(-1);
  });
});

describe('menuLayout', () => {
  // 候选窗 300×80 在屏幕 (100, 200)；所点候选在位图里 (40, 40, 50, 30)；菜单 160×120；屏幕 1920×1080
  const item = new HitBox(1, 40, 40, 50, 30);

  it('默认贴在所点候选下方、左缘对齐；面板扩成两者的并集', () => {
    const m = menuLayout(100, 200, 300, 80, item, 160, 120, 1920, 1080);
    expect(m).toEqual({ panelX: 100, panelY: 200, panelW: 300, panelH: 190, bitmapX: 0, bitmapY: 0,
      menuX: 40, menuY: 70 });
  });

  it('下方放不下翻到候选上方：面板往上扩，位图在面板里下移', () => {
    const m = menuLayout(100, 950, 300, 80, item, 160, 120, 1920, 1080);
    expect(m.menuY).toBe(0);
    expect(m.panelY).toBe(950 + 40 - 120);
    expect(m.bitmapY).toBe(120 - 40);
    expect(m.panelH).toBe(m.bitmapY + 80);
  });

  it('右边超出屏幕往左挪，面板往左扩', () => {
    const m = menuLayout(1800, 200, 100, 80, item, 160, 120, 1920, 1080);
    expect(m.panelX + m.menuX + 160).toBe(1920);
    expect(m.panelX + m.bitmapX).toBe(1800);
    expect(m.panelW).toBe(1920 - m.panelX);
  });
});
