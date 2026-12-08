// 设置页大屏分栏的规则（纯逻辑，安卓 settings/SettingsLayout.kt 同名对应，用例一一对应）。
//
// 平板 / PC 宽窗口：左栏常驻首页（一级页列表），右栏是当前一级页及其下钻。手机任何方向都不分栏。
// 分栏时右栏不能空：栈空时压默认页并标 auto；用户没动过它就变窄时清栈回首页（「首页 → 变宽 → 变窄」原地不动）。
import { ImeSetup } from './SettingsActivity';
import { HIDDEN_SEGMENT, SettingPage } from './SettingsManifest';

export const SPLIT_MIN_WIDTH: number = 600;
export const NAV_WIDTH: number = 300;
export const NAV_WIDTH_WIDE: number = 340;
export const NAV_WIDE_AT: number = 1000;
export const CONTENT_MAX_WIDTH: number = 720;

/**
 * 分栏时「开始使用」（启用 / 切换 / 试一试）收成左栏一行，点进右栏这一页（代码画，不在清单里）。
 * 单栏首页仍是三行。
 */
export const START_PAGE: string = 'start';
export const START_TITLE: string = '开始使用';

export function startSummary(setup: ImeSetup): string {
  switch (setup) {
    case ImeSetup.ENABLE:
      return '下一步：启用清风输入法';
    case ImeSetup.SWITCH:
      return '下一步：切换到清风输入法';
    default:
      return '已在使用 ✓ · 试一试';
  }
}

/** 没装好时这一行摘要用强调色，新用户不用猜卡在哪 */
export function startHighlight(setup: ImeSetup): boolean {
  return setup !== ImeSetup.READY;
}

/** deviceInfo.deviceType 是否大屏形态（平板、PC / 二合一） */
export function isLargeDeviceType(deviceType: string): boolean {
  return deviceType === 'tablet' || deviceType === '2in1';
}

/** largeDevice：不是手机；widthVp：当前窗口宽 */
export function splitLayout(largeDevice: boolean, widthVp: number): boolean {
  return largeDevice && widthVp >= SPLIT_MIN_WIDTH;
}

export function navWidth(widthVp: number): number {
  return widthVp >= NAV_WIDE_AT ? NAV_WIDTH_WIDE : NAV_WIDTH;
}

/** 首页上第一个一级页 */
export function defaultPage(pages: SettingPage[]): string | null {
  const p = pages.find((x: SettingPage) => x.segment !== HIDDEN_SEGMENT);
  return p === undefined ? null : p.id;
}

/** 实际显示的一级页：分栏且在首页时补上默认页 */
export function displayPage(split: boolean, page: string | null, defaultPageId: string | null): string | null {
  return split && page === null ? defaultPageId : page;
}

/** 标题栏返回箭头：分栏时右栏根页（深度 1）没有 */
export function showBack(split: boolean, depth: number): boolean {
  return depth > (split ? 1 : 0);
}

/** 一页的深度：一级页 1、二级页 2、详情 3 */
export function routeDepth(sub: string | null, detail: string | null): number {
  if (sub === null) {
    return 1;
  }
  return detail === null ? 2 : 3;
}

/** 变窄时是否清栈回首页：栈里只有自动压的那一页、用户没动过 */
export function collapseOnNarrow(stackSize: number, rootAuto: boolean): boolean {
  return stackSize === 1 && rootAuto;
}
