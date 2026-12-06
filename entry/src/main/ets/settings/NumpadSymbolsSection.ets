// 「数字键盘符号」页与九宫格标点编辑器的文案（移植自安卓 settings/NumpadSymbolsSection.kt 里的字符串逻辑）。
// 列表的增删挪与配置串格式在 keyboard/NumberSideSymbols、T9SideSymbols（已移植）；这里只放页面的摘要与确认文案。

/** 键盘布局页底部「数字键盘符号」入口的副标题：前 6 个符号，多了加省略号，清空后写「已清空」 */
export function numpadEntrySummary(symbols: string[]): string {
  if (symbols.length === 0) {
    return '数字框九宫格左列：已清空';
  }
  if (symbols.length > 6) {
    return '数字框九宫格左列：' + symbols.slice(0, 6).join(' ') + ' …';
  }
  return '数字框九宫格左列：' + symbols.join(' ');
}

/** 「恢复默认」确认框的正文 */
export function sideSymbolsRestoreText(defaults: string[]): string {
  return `符号列表回到出厂的 ${defaults.length} 个：${defaults.join(' ')}`;
}

export function sideSymbolsTitle(count: number): string {
  return `左列符号 · ${count} 个`;
}

export const SIDE_SYMBOLS_EMPTY_TITLE: string = '列表是空的';
export const SIDE_SYMBOLS_EMPTY_SUMMARY: string = '键盘左列只剩「自定义」格';
