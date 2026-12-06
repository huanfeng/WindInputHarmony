// 电脑形态候选窗的纯逻辑（鸿蒙独有，无安卓对应）。
import { describe, expect, it } from 'vitest';
import {
  CursorRect, DesktopFrame, DesktopLook, PageCandidates, hasContent, placeWindow, renderOpts,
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
