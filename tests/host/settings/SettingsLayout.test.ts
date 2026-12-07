// 移植自安卓 app/src/test/.../settings/SettingsLayoutTest.kt（用例一一对应；末三个是鸿蒙独有）
import { describe, expect, it } from 'vitest';
import { HIDDEN_SEGMENT, SettingPage } from '../../../entry/src/main/ets/settings/SettingsManifest';
import {
  collapseOnNarrow, defaultPage, displayPage, isLargeDeviceType, navWidth, routeDepth, showBack, splitLayout,
} from '../../../entry/src/main/ets/settings/SettingsLayout';
import { bundledManifest } from './_data';

describe('SettingsLayout', () => {
  it('phoneNeverSplits', () => {
    expect(splitLayout(false, 900)).toBe(false);
  });

  it('largeDeviceSplitsAt600', () => {
    expect(splitLayout(true, 599)).toBe(false);
    expect(splitLayout(true, 600)).toBe(true);
  });

  it('navWidthWidensAt1000', () => {
    expect(navWidth(999)).toBe(300);
    expect(navWidth(1000)).toBe(340);
  });

  it('defaultPageSkipsHidden', () => {
    const pages = [
      new SettingPage('scheme_form', '方案设置', HIDDEN_SEGMENT, null, false),
      new SettingPage('schema', '方案', 'shared', null, false),
      new SettingPage('input', '输入', 'shared', null, false),
    ];
    expect(defaultPage(pages)).toBe('schema');
  });

  it('defaultPageOfRealManifestIsSchema', () => {
    expect(defaultPage(bundledManifest().pages)).toBe('schema');
  });

  it('displayPageFillsHomeOnlyWhenSplit', () => {
    expect(displayPage(true, null, 'schema')).toBe('schema');
    expect(displayPage(false, null, 'schema')).toBeNull();
    expect(displayPage(true, 'dict', 'schema')).toBe('dict');
  });

  it('showBackHidesAtSplitRoot', () => {
    expect(showBack(true, 1)).toBe(false);
    expect(showBack(true, 2)).toBe(true);
    expect(showBack(false, 1)).toBe(true);
    expect(showBack(false, 0)).toBe(false);
  });

  it('largeDeviceTypes', () => {
    expect(isLargeDeviceType('tablet')).toBe(true);
    expect(isLargeDeviceType('2in1')).toBe(true);
    expect(isLargeDeviceType('phone')).toBe(false);
    expect(isLargeDeviceType('')).toBe(false);
  });

  it('collapseOnNarrowOnlyForUntouchedAutoRoot', () => {
    expect(collapseOnNarrow(1, true)).toBe(true);
    expect(collapseOnNarrow(1, false)).toBe(false);
    expect(collapseOnNarrow(2, true)).toBe(false);
    expect(collapseOnNarrow(0, false)).toBe(false);
  });

  it('routeDepthCountsLevels', () => {
    expect(routeDepth(null, null)).toBe(1);
    expect(routeDepth('x', null)).toBe(2);
    expect(routeDepth('x', 'y')).toBe(3);
  });
});
