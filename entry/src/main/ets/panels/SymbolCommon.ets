// 分类符号页的固定数据与版面常量（移植自安卓 panels/SymbolWindow.kt 的 companion）。

export class SymbolCommon {
  static readonly COLUMNS: number = 10;
  static readonly GRID_ROWS: number = 3;
  static readonly COMMON_LABEL: string = '常用';

  /**
   * 「常用」是固定的一组常见符号，不混入最近用过的：最近用过的在条区候选行里（一眼可见、
   * 点了直接上屏），两处都放就重复了。日后「常用」支持自定义，改的也是这一份。
   */
  static readonly COMMON_DEFAULTS: string[] = (
    '， 。 ？ ！ 、 ： ； “ ” ‘ ’ （ ） 《 》 【 】 … — ～ · ￥ ' +
    '@ # % & * + - = / _ ~ ^ | \\ < > ( ) [ ] { } \' " ` $'
  ).split(' ').filter((s: string): boolean => s.length !== 0);

  /** 底行各格宽度权重（按主键盘底行：总权重 10）：返回 = 「符号」键的位置和宽度，锁定一个字母键宽，⌫ 与「换行」同宽 */
  static readonly BACK_WEIGHT: number = 1.35;
  static readonly LOCK_WEIGHT: number = 1;
  static readonly BACKSPACE_WEIGHT: number = 1.4;
  static readonly TOTAL_WEIGHT: number = 10;
  /** tab 文字高度占行高的比例 */
  static readonly TAB_HEIGHT_RATIO: number = 0.7;
}
