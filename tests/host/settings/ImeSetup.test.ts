// 移植自安卓 app/src/test/.../settings/ImeSetupTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { ImeSetup, imeSetupOf, imeSettingsUri, switchOpensSettings } from '../../../entry/src/main/ets/settings/SettingsActivity';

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

  // 鸿蒙 PC：系统设置没有 input_method_settings 页（只落到设置首页），启用与默认输入法都在「键盘」页
  it('desktopJumpsToKeyboardPage', () => {
    expect(imeSettingsUri(true)).toBe('pc_keyboard');
    expect(imeSettingsUri(false)).toBe('input_method_settings');
  });

  // 鸿蒙 PC 的系统选择框是调试用的样子（只列包名缩写），切换改去「键盘」页的默认输入法
  it('desktopSwitchGoesToSettings', () => {
    expect(switchOpensSettings(true)).toBe(true);
    expect(switchOpensSettings(false)).toBe(false);
  });
});
