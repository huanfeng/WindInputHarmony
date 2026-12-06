// 标点与符号的中英形态（同安卓 keyboard/Punct.kt）：键面一律用 ASCII 定义，中英两种形态都由这里派生。
//
// 为什么布局文件里不能直接写「，」「。」：键面上写死的东西不会随模式变，
// 中文模式上滑出来的 `!?:;` 会是英文、英文模式的逗号句号却是中文。正确的分工是：
// 布局只说「这个键是逗号」，中英取决于当前模式。
//
// 输出走核心（ASCII 经 press 译成 VK，中文标点转换、智能引号配对、全角半角都是引擎的事），
// K 侧不做任何标点转换；这里只管**显示**：键面 / 角标 / 长按气泡按 display 换成中文形态。
// 宁可显示偏一格，不能让 K 侧长出第二份转换逻辑。

/**
 * 中文标点显示形态（通行约定，与搜狗 / Rime 默认一致）。
 * 成对符号只显示**左**边一个：键面放不下一对，且引擎会自己配对。
 */
function buildChineseDisplay(): Map<string, string> {
  const m = new Map<string, string>();
  m.set(',', '，');
  m.set('.', '。');
  m.set('?', '？');
  m.set('!', '！');
  m.set(':', '：');
  m.set(';', '；');
  m.set('(', '（');
  m.set(')', '）');
  m.set('<', '《');
  m.set('>', '》');
  m.set('[', '「');
  m.set(']', '」');
  m.set('{', '『');
  m.set('}', '』');
  m.set('\\', '、');
  m.set('~', '～');
  m.set('^', '…');
  m.set('$', '￥');
  m.set('`', '·');
  m.set('_', '—');
  m.set('"', '“');
  m.set('\'', '‘');
  return m;
}

const CHINESE_DISPLAY: Map<string, string> = buildChineseDisplay();

export class Punct {
  /** 按当前模式给出键面显示文本 */
  static display(c: string, chinese: boolean): string {
    if (!chinese) {
      return c;
    }
    const v = CHINESE_DISPLAY.get(c);
    return v === undefined ? c : v;
  }
}
