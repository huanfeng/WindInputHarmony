// 无安卓对应单测：按 QuickPanelWindow.rebuildTiles / tileHeightPx / previewCell 的格子清单与版面算术。
import { describe, expect, it } from 'vitest';
import { QuickPanelLogic, QuickTile, QuickTileInput, QuickTileKind } from '../../../entry/src/main/ets/panels/QuickPanelLogic';
import { PanelMetrics } from '../../../entry/src/main/ets/panels/PanelMetrics';
import { ToolbarItem } from '../../../entry/src/main/ets/keyboard/ToolbarItem';

function labels(input: QuickTileInput): string[] {
  return QuickPanelLogic.buildTiles(input).map((t: QuickTile): string => t.label);
}

describe('QuickPanelLogic.buildTiles', () => {
  it('默认：开关在前、入口在后，设置固定最后一格（11 格）', () => {
    expect(labels(new QuickTileInput())).toEqual([
      '中文标点', '全角', '无痕', '快捷输入', '键盘', '表情', '剪贴板', '文本编辑', '切换输入法', '单手', '设置',
    ]);
  });

  it('全开：简繁、临时拼音、语音都摆出来（14 格）', () => {
    const i = new QuickTileInput();
    i.s2tShown = true;
    i.tempPinyinAvailable = true;
    i.voiceAvailable = true;
    expect(labels(i)).toEqual([
      '中文标点', '全角', '简入繁出', '无痕', '临时拼音', '快捷输入', '键盘', '表情', '剪贴板', '文本编辑',
      '语音输入', '切换输入法', '单手', '设置',
    ]);
  });

  it('引擎状态没推送：标点亮、全角灭、简繁格不摆', () => {
    const t = QuickPanelLogic.buildTiles(new QuickTileInput());
    expect(t[0].selected).toBe(true);
    expect(t[1].selected).toBe(false);
    expect(t.some((x: QuickTile): boolean => x.kind === QuickTileKind.S2T)).toBe(false);
  });

  it('引擎状态到了：照推送显示', () => {
    const i = new QuickTileInput();
    i.chinesePunct = false;
    i.fullWidth = true;
    i.s2tShown = true;
    i.s2tEnabled = true;
    const t = QuickPanelLogic.buildTiles(i);
    expect(t[0].selected).toBe(false);
    expect(t[1].selected).toBe(true);
    expect(t[2].selected).toBe(true);
  });

  it('无痕：手动开 → 选中；输入框强制 → 「无痕·本框」且恒选中', () => {
    const i = new QuickTileInput();
    expect(QuickPanelLogic.buildTiles(i)[2].selected).toBe(false);
    i.incognito = true;
    expect(QuickPanelLogic.buildTiles(i)[2].selected).toBe(true);
    const f = new QuickTileInput();
    f.incognitoForced = true;
    const tile = QuickPanelLogic.buildTiles(f)[2];
    expect(tile.label).toBe('无痕·本框');
    expect(tile.selected).toBe(true);
  });

  it('单手有选中态；入口类格子 selected 为 null', () => {
    const i = new QuickTileInput();
    i.oneHand = true;
    const t = QuickPanelLogic.buildTiles(i);
    expect(t.find((x: QuickTile): boolean => x.kind === QuickTileKind.ONE_HAND)?.selected).toBe(true);
    expect(t.find((x: QuickTile): boolean => x.kind === QuickTileKind.KEYBOARD)?.selected).toBeNull();
  });

  it('中文标点 / 全角 / 简繁不能常驻工具栏，其余都对应一个 ToolbarItem', () => {
    const i = new QuickTileInput();
    i.s2tShown = true;
    i.tempPinyinAvailable = true;
    i.voiceAvailable = true;
    for (const t of QuickPanelLogic.buildTiles(i)) {
      const isSwitch = t.kind === QuickTileKind.PUNCT || t.kind === QuickTileKind.WIDTH || t.kind === QuickTileKind.S2T;
      expect(t.pin === null).toBe(isSwitch);
    }
    const kb = QuickPanelLogic.buildTiles(i).find((x: QuickTile): boolean => x.kind === QuickTileKind.KEYBOARD);
    expect(kb?.pin).toBe(ToolbarItem.KEYBOARD);
  });

  it('字符图标的格子没有矢量图标', () => {
    const t = QuickPanelLogic.buildTiles(new QuickTileInput());
    expect(t[0].char).toBe('，');
    expect(t[0].glyph).toBeNull();
    expect(t[2].glyph).not.toBeNull();
  });
});

describe('QuickPanelLogic 编辑工具栏文案', () => {
  it('提示与读屏描述逐字', () => {
    expect(QuickPanelLogic.EDIT_HINT).toBe('按住拖动调顺序，点 ⊖ 移除，点 ＋ 加入');
    expect(QuickPanelLogic.fullHint(ToolbarItem.MAX_PINS)).toBe('工具栏最多 5 个，先移除一个');
    expect(QuickPanelLogic.gridBadgeMark(true)).toBe('✓');
    expect(QuickPanelLogic.gridBadgeMark(false)).toBe('+');
    expect(QuickPanelLogic.gridBadgeDesc(true, '表情')).toBe('已加入 表情');
    expect(QuickPanelLogic.gridBadgeDesc(false, '表情')).toBe('加入 表情');
    expect(QuickPanelLogic.previewBadgeDesc('表情')).toBe('移除 表情');
    expect(QuickPanelLogic.previewCellDesc('表情')).toBe('工具栏·表情');
  });

  it('预览槽：5 槽等宽、每槽右留 6，槽距 = 槽宽 + 6', () => {
    // 行宽 366：槽宽 (366 - 30) / 5 = 67.2
    expect(QuickPanelLogic.previewSlotWidth(366, 5)).toBeCloseTo(67.2);
    expect(QuickPanelLogic.previewPitch(366, 5)).toBeCloseTo(73.2);
  });

  it('行数向上取整', () => {
    expect(QuickPanelLogic.rowsOf(11, 4)).toBe(3);
    expect(QuickPanelLogic.rowsOf(12, 4)).toBe(3);
    expect(QuickPanelLogic.rowsOf(14, 4)).toBe(4);
  });
});

describe('PanelMetrics', () => {
  it('面板总高 = 条区 57 + 键盘 4 行 240', () => {
    expect(PanelMetrics.barHeight()).toBe(57);
    expect(PanelMetrics.keyboardHeight()).toBe(240);
    expect(PanelMetrics.panelHeight()).toBe(297);
  });

  it('格子高度：3 行放得下就封顶 64', () => {
    expect(PanelMetrics.quickTileHeight(3, false)).toBe(64);
  });

  it('4 行按一屏放下压低：(240 - 16) / 4 - 6 = 50', () => {
    expect(PanelMetrics.quickTileHeight(4, false)).toBe(50);
  });

  it('行再多压到下限 40 就不再压（宁可滚动）', () => {
    expect(PanelMetrics.quickTileHeight(8, false)).toBe(40);
  });

  it('编辑工具栏：预留提示行与预览行，下限抬到 54', () => {
    expect(PanelMetrics.quickTileHeight(3, true)).toBe(54);
    expect(PanelMetrics.quickTileHeight(4, true)).toBe(54);
  });

  it('0 行按 1 行算', () => {
    expect(PanelMetrics.quickTileHeight(0, false)).toBe(64);
  });
});
