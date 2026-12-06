// 快捷面板格子的显隐判据（同安卓 panels/QuickPanelWindow.kt companion 的 s2tTileVisible，
// 被 QuickPanelTileTest 覆盖）。面板视图本身属于 UI 层。

/**
 * 简繁格仅在用户启用简繁功能后出现（与桌面工具栏同一判据）。
 * 引擎状态还没推送（null）时也不能摆：否则首次打开多出一格，状态一到又少一格
 * （首次 12 格、进一次设置回来 11 格）。
 */
export function s2tTileVisible(s2tShown: boolean | null): boolean {
  return s2tShown === true;
}
