// 电脑形态工具栏面板页的模型（输入法进程内：中枢写，pages/DesktopToolbar 读）。
import { ToolbarCell } from './DesktopToolbarLogic';

export const DESKTOP_TOOLBAR_KEY = 'windDesktopToolbar';

/** 一格的宽、整条的高、两端留白（vp） */
export const TOOLBAR_CELL_VP = 34;
export const TOOLBAR_PAD_VP = 4;

@Observed
export class DesktopToolbarModel {
  cells: ToolbarCell[] = [];
  dark: boolean = false;
}

/** 整条的尺寸（vp）：一字排开 */
export function toolbarWidthVp(cells: number): number {
  return TOOLBAR_CELL_VP * cells + TOOLBAR_PAD_VP * 2;
}

export function toolbarHeightVp(): number {
  return TOOLBAR_CELL_VP + TOOLBAR_PAD_VP * 2;
}
