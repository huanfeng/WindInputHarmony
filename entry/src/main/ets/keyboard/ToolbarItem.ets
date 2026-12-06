// 可以常驻在工具栏上的功能（同安卓 keyboard/ToolbarItem.kt，快捷面板里的入口类格子）。
//
// 工具栏空着时只有「快捷功能」与「收起」两头，剪贴板、文本编辑这类最常用的要先进快捷面板
// 再点一下（真机反馈）。常驻哪几个由用户在快捷面板的「编辑工具栏」里挑，存成 id 的列表
// （设置项 ui.android.toolbar_pins）。
//
// glyph 是矢量图标（PanelGlyph 的 Glyph）；为 null 时用 text（「拼」这类本身就是字的入口）。
import { Glyph } from './PanelGlyph';

export class ToolbarItem {
  readonly id: string;
  readonly label: string;
  readonly glyph: Glyph | null;
  readonly text: string | null;

  private constructor(id: string, label: string, glyph: Glyph | null, text: string | null) {
    this.id = id;
    this.label = label;
    this.glyph = glyph;
    this.text = text;
  }

  /** 键盘选择面板（照微信「键盘选择」：切方案、九宫数字、键盘管理） */
  static readonly KEYBOARD: ToolbarItem = new ToolbarItem('keyboard', '键盘', Glyph.KEYBOARD, null);
  static readonly CLIPBOARD: ToolbarItem = new ToolbarItem('clipboard', '剪贴板', Glyph.CLIPBOARD, null);
  static readonly TEXT_EDIT: ToolbarItem = new ToolbarItem('text_edit', '文本编辑', Glyph.TEXT_EDIT, null);
  static readonly EMOJI: ToolbarItem = new ToolbarItem('emoji', '表情', Glyph.EMOJI, null);
  static readonly VOICE: ToolbarItem = new ToolbarItem('voice', '语音输入', Glyph.MIC, null);
  static readonly SWITCH_IME: ToolbarItem = new ToolbarItem('switch_ime', '切换输入法', Glyph.GLOBE, null);
  static readonly SETTINGS: ToolbarItem = new ToolbarItem('settings', '设置', Glyph.SETTINGS, null);
  static readonly ONE_HAND: ToolbarItem = new ToolbarItem('one_hand', '单手', Glyph.ONE_HAND, null);
  static readonly INCOGNITO: ToolbarItem = new ToolbarItem('incognito', '无痕', Glyph.INCOGNITO, null);

  /**
   * 临时拼音 / 快捷输入：电脑上是空码时按 ` / ; 进入，手机上这两个字符藏在上滑里没人找得到。
   * 点它等于替用户按一下引导键（引擎侧行为与电脑一致）。
   * 快捷输入不用「;」当图标：引导键是什么用户看不出含义（真机反馈），换成闪电。
   */
  static readonly TEMP_PINYIN: ToolbarItem = new ToolbarItem('temp_pinyin', '临时拼音', null, '拼');
  static readonly QUICK_INPUT: ToolbarItem = new ToolbarItem('quick_input', '快捷输入', Glyph.QUICK_INPUT, null);

  /** 声明顺序（同安卓 enum entries） */
  static readonly entries: ToolbarItem[] = [
    ToolbarItem.KEYBOARD, ToolbarItem.CLIPBOARD, ToolbarItem.TEXT_EDIT, ToolbarItem.EMOJI, ToolbarItem.VOICE,
    ToolbarItem.SWITCH_IME, ToolbarItem.SETTINGS, ToolbarItem.ONE_HAND, ToolbarItem.INCOGNITO,
    ToolbarItem.TEMP_PINYIN, ToolbarItem.QUICK_INPUT,
  ];

  static readonly CONFIG_KEY: string = 'ui.android.toolbar_pins';

  /**
   * 出厂常驻：键盘选择、表情、剪贴板、文本编辑（主流输入法工具栏上都有，键盘选择放最前同微信）。
   * 只是缺省值：已保存过常驻配置的用户不强加，要的话在「编辑工具栏」里加
   */
  static readonly DEFAULT_PINS: string = 'keyboard,emoji,clipboard,text_edit';

  /** 工具栏放得下的上限：两头各一格之外，再多就挤得点不准 */
  static readonly MAX_PINS: number = 5;

  /** 配置串 → 列表（未知 id 跳过、去重、截到上限），顺序即工具栏上的顺序 */
  static parse(value: string): ToolbarItem[] {
    const out: ToolbarItem[] = [];
    const ids = value.split(',');
    for (let i = 0; i < ids.length; i++) {
      const id = ids[i].trim();
      for (let j = 0; j < ToolbarItem.entries.length; j++) {
        const item = ToolbarItem.entries[j];
        if (item.id === id) {
          if (out.indexOf(item) < 0) {
            out.push(item);
          }
          break;
        }
      }
    }
    return out.slice(0, ToolbarItem.MAX_PINS);
  }

  static format(items: ToolbarItem[]): string {
    return items.map((it: ToolbarItem): string => it.id).join(',');
  }
}
