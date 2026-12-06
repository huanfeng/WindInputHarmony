// 九宫格数字键盘（数字框）左列的符号表：配置串的解析 / 格式化与设置页的增删挪（同安卓 keyboard/NumberSideSymbols.kt）。
//
// 存在 `ui.android.number_side_symbols`：每项之间用 `\n` 分隔（单项里允许 `,`，所以不用逗号分隔）。
// 键不存在 = 出厂列表；空串 = 用户清空了（左列只剩「自定义」格）。电话框用固定的另一套，不走这里。

/** 添加结果：Added（list 有值）或 Rejected（reason 有值）。安卓是 sealed interface，这里合成一个类便于 toEqual */
export class AddResult {
  list: string[] | null;
  reason: string | null;

  constructor(list: string[] | null, reason: string | null) {
    this.list = list;
    this.reason = reason;
  }

  static added(list: string[]): AddResult {
    return new AddResult(list, null);
  }

  static rejected(reason: string): AddResult {
    return new AddResult(null, reason);
  }

  isRejected(): boolean {
    return this.reason !== null;
  }
}

/** 同 Kotlin Char.isWhitespace：Java isWhitespace ∪ isSpaceChar（Zs/Zl/Zp 与 \t\n\v\f\r、0x1C-0x1F） */
function isWhitespaceCode(c: number): boolean {
  return (c >= 0x09 && c <= 0x0D) || (c >= 0x1C && c <= 0x20) || c === 0xA0 || c === 0x1680 ||
    (c >= 0x2000 && c <= 0x200A) || c === 0x2028 || c === 0x2029 || c === 0x202F || c === 0x205F ||
    c === 0x3000;
}

/** 去掉所有空白：符号里夹空格没有意义，换行更会把一项拆成两项 */
function clean(s: string): string {
  let out = '';
  for (let i = 0; i < s.length; i++) {
    if (!isWhitespaceCode(s.charCodeAt(i))) {
      out += s.charAt(i);
    }
  }
  return out;
}

/** 代码点数（成对代理算一个，😂 算一个；孤立代理各算一个，同 Java codePointCount） */
function codePointCount(s: string): number {
  let n = 0;
  let i = 0;
  while (i < s.length) {
    const c = s.charCodeAt(i);
    if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length) {
      const d = s.charCodeAt(i + 1);
      if (d >= 0xDC00 && d <= 0xDFFF) {
        i++;
      }
    }
    n++;
    i++;
  }
  return n;
}

export class NumberSideSymbols {
  static readonly CONFIG_KEY: string = 'ui.android.number_side_symbols';

  /** 单项最多几个字符（按代码点数，😂 算一个） */
  static readonly MAX_CHARS: number = 4;

  /** 出厂列表：算式和常见分隔符 */
  static readonly DEFAULTS: string[] = ['+', '-', '*', '/', '%', '=', ',', ':', '@', '#', '(', ')'];

  private static valid(item: string): boolean {
    return item.length > 0 && codePointCount(item) <= NumberSideSymbols.MAX_CHARS;
  }

  /**
   * 配置值 → 列表。手改配置写坏的项（空白、超长、重复）跳过，不让整列失效。
   * defaults 是键不存在时的出厂列表（九宫格拼音左栏另有一套，见 T9SideSymbols）。
   */
  static parse(raw: string | null, defaults: string[] = NumberSideSymbols.DEFAULTS): string[] {
    if (raw === null) {
      return defaults;
    }
    const out: string[] = [];
    const parts = raw.split('\n');
    for (let i = 0; i < parts.length; i++) {
      const item = clean(parts[i]);
      if (NumberSideSymbols.valid(item) && out.indexOf(item) < 0) {
        out.push(item);
      }
    }
    return out;
  }

  static format(list: string[]): string {
    return list.join('\n');
  }

  /** 设置页「添加」：去掉空白后校验长度与重复，通过则排到末尾 */
  static add(list: string[], input: string): AddResult {
    const item = clean(input);
    if (item.length === 0) {
      return AddResult.rejected('请输入符号');
    }
    if (!NumberSideSymbols.valid(item)) {
      return AddResult.rejected(`每项最多 ${NumberSideSymbols.MAX_CHARS} 个字符`);
    }
    if (list.indexOf(item) >= 0) {
      return AddResult.rejected(`已有「${item}」`);
    }
    return AddResult.added(list.concat([item]));
  }

  static remove(list: string[], index: number): string[] {
    return list.filter((_v: string, i: number): boolean => i !== index);
  }

  static move(list: string[], from: number, to: number): string[] {
    if (from === to) {
      return list;
    }
    const m = list.slice();
    const removed = m.splice(from, 1);
    m.splice(to, 0, removed[0]);
    return m;
  }

  /**
   * 拖动排序：第 from 行被拖动了 offsetPx（下正上负），行高 rowPx，越过半行即换到相邻位置。
   * 调用方换位后把偏移减去换过的行数 × 行高，手指下的行就接着跟手。
   */
  static dragTarget(from: number, offsetPx: number, rowPx: number, size: number): number {
    return Math.min(size - 1, Math.max(0, from + Math.round(offsetPx / rowPx)));
  }
}
