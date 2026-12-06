// 移植自安卓 app/src/test/.../settings/ImeSetupTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { ImeSetup, imeSetupOf } from '../../../entry/src/main/ets/settings/SettingsActivity';

describe('ImeSetup', () => {
  it('stepFollowsEnableThenSwitch', () => {
    expect(imeSetupOf(false, false)).toBe(ImeSetup.ENABLE);
    expect(imeSetupOf(true, false)).toBe(ImeSetup.SWITCH);
    expect(imeSetupOf(true, true)).toBe(ImeSetup.READY);
  });

  // 已是当前输入法却查不到启用（个别系统）：照样算装好，不能让用户去启用一个已在用的输入法
  it('currentWinsOverEnabledQuery', () => {
    expect(imeSetupOf(false, true)).toBe(ImeSetup.READY);
  });
});
