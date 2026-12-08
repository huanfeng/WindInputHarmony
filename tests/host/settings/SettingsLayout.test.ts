// 移植自安卓 app/src/test/.../settings/SettingsLayoutTest.kt（用例一一对应；末三个是鸿蒙独有）
import { describe, expect, it } from 'vitest';
import { HIDDEN_SEGMENT, SettingPage } from '../../../entry/src/main/ets/settings/SettingsManifest';
import {
  START_PAGE, collapseOnNarrow, defaultPage, displayPage, isLargeDeviceType, navWidth, routeDepth, showBack, splitLayout,
  startHighlight, startSummary,
} from '../../../entry/src/main/ets/settings/SettingsLayout';
import { ImeSetup } from '../../../entry/src/main/ets/settings/SettingsActivity';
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

  // 分栏时「开始使用」收成左栏一行，点进右栏：id 不能与清单里的一级页重名，否则被清单页遮住
  it('startPageIdNotInManifest', () => {
    expect(bundledManifest().pages.some((p: SettingPage) => p.id === START_PAGE)).toBe(false);
  });

  // 左栏那一行的摘要：没装好写下一步（强调色），装好了写在用
  it('startSummaryFollowsSetup', () => {
    expect(startSummary(ImeSetup.ENABLE)).toBe('下一步：启用清风输入法');
    expect(startSummary(ImeSetup.SWITCH)).toBe('下一步：切换到清风输入法');
    expect(startSummary(ImeSetup.READY)).toBe('已在使用 ✓ · 试一试');
    expect(startHighlight(ImeSetup.ENABLE)).toBe(true);
    expect(startHighlight(ImeSetup.SWITCH)).toBe(true);
    expect(startHighlight(ImeSetup.READY)).toBe(false);
  });
});
