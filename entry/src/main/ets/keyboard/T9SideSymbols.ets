// 九宫格拼音左栏（不打字时）的标点（同安卓 keyboard/T9SideSymbols.kt）：存在 `ui.android.t9.side_symbols`，
// 格式与增删挪规则同 NumberSideSymbols，只是出厂列表不同。键不存在 = 出厂列表；空串 = 用户清空了。
import { NumberSideSymbols } from './NumberSideSymbols';

export class T9SideSymbols {
  static readonly CONFIG_KEY: string = 'ui.android.t9.side_symbols';

  /** 出厂列表：中文常用标点 */
  static readonly DEFAULTS: string[] = ['，', '。', '？', '！', '、', '：', '；', '…', '～', '“', '”', '@'];

  static parse(raw: string | null): string[] {
    return NumberSideSymbols.parse(raw, T9SideSymbols.DEFAULTS);
  }
}
