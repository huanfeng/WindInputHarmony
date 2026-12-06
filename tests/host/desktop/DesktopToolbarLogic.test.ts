// 电脑形态工具栏的纯逻辑（鸿蒙独有，对应电脑版 wind_ui_types::ToolbarItem / ui.toolbar.items）。
import { describe, expect, it } from 'vitest';
import {
  TOOLBAR_SUPPORTED, ToolbarStatus, toolbarCells, toolbarItems, toolbarPlace,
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
  it('默认贴屏幕右下、让出底部任务栏', () => {
    const p = toolbarPlace(null, 200, 60, 1920, 1080, 100);
    expect(p).toEqual({ x: 1920 - 200 - 16, y: 1080 - 100 - 60 - 16 });
  });

  it('拖过的位置原样用，但钳在屏内', () => {
    expect(toolbarPlace({ x: 50, y: 40 }, 200, 60, 1920, 1080, 100)).toEqual({ x: 50, y: 40 });
    expect(toolbarPlace({ x: 1900, y: -5 }, 200, 60, 1920, 1080, 100)).toEqual({ x: 1720, y: 0 });
  });
});
