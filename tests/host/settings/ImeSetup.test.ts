// 移植自安卓 app/src/test/.../settings/ImeSetupTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { ImeSetup, imeSetupOf, imeSettingsUri } from '../../../entry/src/main/ets/settings/SettingsActivity';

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

  // 手机是「系统 › 输入法」页；鸿蒙 PC 的启用与默认输入法都在「键盘」页
  it('desktopJumpsToKeyboardPage', () => {
    expect(imeSettingsUri(true)).toBe('pc_keyboard');
    expect(imeSettingsUri(false)).toBe('set_input');
  });
});
