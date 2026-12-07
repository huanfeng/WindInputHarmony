// 电脑形态工具栏的纯逻辑（鸿蒙独有，对应电脑版 wind_ui_types::ToolbarItem / ui.toolbar.items）。
import { describe, expect, it } from 'vitest';
import {
  TOOLBAR_SUPPORTED, ToolbarStatus, toolbarCells, toolbarAnchorOf, toolbarClamp, toolbarItems, toolbarPlace,
} from '../../../entry/src/main/ets/desktop/DesktopToolbarLogic';

describe('toolbarItems', () => {
  it('留空 = 全部显示（同电脑版 DEFAULT_TOOLBAR_ITEMS 的语义），只留本端支持的', () => {
    expect(toolbarItems([])).toEqual(TOOLBAR_SUPPORTED);
    expect(TOOLBAR_SUPPORTED).not.toContain('t2s');
  });

  it('按配置顺序，- 前缀的不显示，本端不支持的（t2s、custom:*）跳过', () => {
    expect(toolbarItems(['settings', '-s2t', 'mode', 't2s', 'custom:0', 'punct'])).toEqual(
      ['settings', 'mode', 'punct']);
  });

  it('全带 - 前缀：回落成全部显示（同电脑版协调器）', () => {
    expect(toolbarItems(['-mode', '-punct'])).toEqual(TOOLBAR_SUPPORTED);
  });
});

describe('toolbarCells', () => {
  const st = new ToolbarStatus();
  st.chineseMode = true;
  st.iconLabel = '拼';
  st.chinesePunct = true;
  st.fullWidth = false;
  st.s2tEnabled = true;

  it('各格的字与高亮跟状态走', () => {
    const cells = toolbarCells(['mode', 'punct', 'full_width', 's2t'], st, false);
    expect(cells.map((c) => c.label)).toEqual(['拼', '。，', '半', '繁']);
    expect(cells.map((c) => c.active)).toEqual([true, true, false, true]);
  });

  it('英文模式：模式格显「英」不高亮，标点格按英文显', () => {
    const en = new ToolbarStatus();
    en.chineseMode = false;
    const cells = toolbarCells(['mode', 'punct', 's2t'], en, false);
    expect(cells.map((c) => c.label)).toEqual(['英', '.,', '简']);
    expect(cells[0].active).toBe(false);
  });

  it('英文方案（chineseMode 仍真、但按拉丁字母直出）：模式格取方案标签、不高亮，标点按英文', () => {
    const en = new ToolbarStatus();
    en.chineseMode = true;
    en.latinInput = true;
    en.iconLabel = '英';
    en.chinesePunct = true;
    const cells = toolbarCells(['mode', 'punct'], en, false);
    expect(cells.map((c) => c.label)).toEqual(['英', '.,']);
    expect(cells.map((c) => c.active)).toEqual([false, false]);
  });

  it('软键盘格开着时高亮；设置格是图标', () => {
    const cells = toolbarCells(['soft_keyboard', 'settings'], st, true);
    expect(cells[0].active).toBe(true);
    expect(cells[0].icon).toBe('keyboard');
    expect(cells[1].icon).toBe('settings');
  });
});

describe('toolbarPlace', () => {
  it('默认贴可用区右下角（同小艺：右缘贴屏、底边贴任务栏）', () => {
    expect(toolbarPlace(null, 200, 60, 1920, 1080, 100, 2)).toEqual({ x: 1920 - 200, y: 1080 - 100 - 60 });
  });

  it('拖过的按离右下角的距离（vp）放：换分辨率、格数变宽后仍挨着同一个角', () => {
    const a = { right: 50, bottom: 20 };
    expect(toolbarPlace(a, 200, 60, 1920, 1080, 100, 2)).toEqual({ x: 1920 - 200 - 100, y: 1080 - 100 - 60 - 40 });
    expect(toolbarPlace(a, 260, 60, 3120, 2080, 125, 2)).toEqual({ x: 3120 - 260 - 100, y: 2080 - 125 - 60 - 40 });
  });

  it('钳在可用区内：不出屏、不压任务栏', () => {
    expect(toolbarPlace({ right: -500, bottom: -500 }, 200, 60, 1920, 1080, 100, 1)).toEqual(
      { x: 1920 - 200, y: 1080 - 100 - 60 });
    expect(toolbarPlace({ right: 5000, bottom: 5000 }, 200, 60, 1920, 1080, 100, 1)).toEqual({ x: 0, y: 0 });
    expect(toolbarClamp({ x: -30, y: 1070 }, 200, 60, 1920, 1080, 100)).toEqual({ x: 0, y: 1080 - 100 - 60 });
  });

  it('松手位置换算回离右下角的距离（vp），与 toolbarPlace 互逆', () => {
    const a = toolbarAnchorOf({ x: 1500, y: 700 }, 200, 60, 1920, 1080, 100, 2);
    expect(a).toEqual({ right: 110, bottom: 110 });
    expect(toolbarPlace(a, 200, 60, 1920, 1080, 100, 2)).toEqual({ x: 1500, y: 700 });
  });
});
