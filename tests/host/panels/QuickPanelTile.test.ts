// 移植自安卓 app/src/test/.../panels/QuickPanelTileTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { s2tTileVisible } from '../../../entry/src/main/ets/panels/QuickPanelTile';

describe('QuickPanelTile', () => {
  it('引擎状态未到时不摆简繁格', () => {
    expect(s2tTileVisible(null)).toBe(false);
  });

  it('简繁关着不摆', () => {
    expect(s2tTileVisible(false)).toBe(false);
  });

  it('简繁开着才摆', () => {
    expect(s2tTileVisible(true)).toBe(true);
  });
});
