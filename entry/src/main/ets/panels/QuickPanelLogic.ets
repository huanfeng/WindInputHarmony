// 快捷面板的格子清单与编辑工具栏的版面算术（移植自安卓 panels/QuickPanelWindow.kt 的 rebuildTiles /
// previewCell，纯逻辑；视图在 QuickPanel.ets）。
//
// 界面完全由本端定义，不镜像桌面菜单树。Rust 侧只提供 EngineCommand（能调到什么）与
// 引擎状态（当前是什么），排布与命名归这里。开关的显示态一律来自引擎推送，本地不记一份：
// 方案切换会改写模式短称，密码框会强制英文，都发生在引擎内部，本地自记必然漂移。
import { Glyph } from '../keyboard/PanelGlyph';
import { ToolbarItem } from '../keyboard/ToolbarItem';
import { s2tTileVisible } from './QuickPanelTile';

/** 点格子要做的事（视图据此调 Listener） */
export enum QuickTileKind {
  PUNCT,
  WIDTH,
  S2T,
  INCOGNITO,
  TEMP_PINYIN,
  QUICK_INPUT,
  KEYBOARD,
  EMOJI,
  CLIPBOARD,
  TEXT_EDIT,
  VOICE,
  SWITCH_IME,
  ONE_HAND,
  SETTINGS,
}

/**
 * 一个格子。图标二选一：glyph（矢量图标）或 char（本身就是字符的「，」「Ａ」「繁」「拼」，
 * 画成同线宽的圆角方框里放字，与线条风格的矢量图标并排时看着是一套）。
 * selected 为 null = 纯入口（无选中态）；true/false = 开关，开着用强调色实底。
 * pin 为这一格能常驻工具栏时对应的项（编辑工具栏时据此出 ＋ / ✓）。
 */
export class QuickTile {
  kind: QuickTileKind;
  glyph: Glyph | null;
  char: string | null;
  label: string;
  selected: boolean | null;
  pin: ToolbarItem | null;

  constructor(kind: QuickTileKind, glyph: Glyph | null, char: string | null, label: string,
    selected: boolean | null, pin: ToolbarItem | null) {
    this.kind = kind;
    this.glyph = glyph;
    this.char = char;
    this.label = label;
    this.selected = selected;
    this.pin = pin;
  }
}

/** 建格子清单需要的状态（引擎状态 null = 还没推送） */
export class QuickTileInput {
  chinesePunct: boolean | null = null;
  fullWidth: boolean | null = null;
  s2tShown: boolean | null = null;
  s2tEnabled: boolean | null = null;
  incognito: boolean = false;
  incognitoForced: boolean = false;
  /** 当前方案能进临时拼音（码表方案） */
  tempPinyinAvailable: boolean = false;
  /** 系统里有可转发的语音输入法 */
  voiceAvailable: boolean = false;
  oneHand: boolean = false;
}

export class QuickPanelLogic {
  static readonly EDIT_HINT: string = '按住拖动调顺序，点 ⊖ 移除，点 ＋ 加入';
  static readonly EMPTY_PREVIEW_TEXT: string = '点下面带 ＋ 的功能加到工具栏';
  static readonly TITLE: string = '快捷功能';
  static readonly EDIT_BUTTON: string = '编辑工具栏';
  static readonly DONE_BUTTON: string = '完成';
  /** 编辑态里不能常驻的格子变淡 */
  static readonly UNPINNABLE_ALPHA: number = 0.35;
  /** 已满时「＋」变灰 */
  static readonly FULL_BADGE_ALPHA: number = 0.5;
  /** 预览行槽之间的间距 */
  static readonly SLOT_GAP: number = 6;

  static fullHint(maxPins: number): string {
    return `工具栏最多 ${maxPins} 个，先移除一个`;
  }

  /** 功能格子：开关在前（带选中态），入口在后；「设置」固定在最后一格，新加的格子插在它前面 */
  static buildTiles(input: QuickTileInput): QuickTile[] {
    const t: QuickTile[] = [];
    t.push(new QuickTile(QuickTileKind.PUNCT, null, '，', '中文标点',
      input.chinesePunct === null ? true : input.chinesePunct, null));
    t.push(new QuickTile(QuickTileKind.WIDTH, null, 'Ａ', '全角',
      input.fullWidth === null ? false : input.fullWidth, null));
    // 简繁格仅在用户启用简繁功能后出现（与桌面工具栏同一判据）
    if (s2tTileVisible(input.s2tShown)) {
      t.push(new QuickTile(QuickTileKind.S2T, null, '繁', '简入繁出',
        input.s2tEnabled === null ? false : input.s2tEnabled, null));
    }
    // 无痕是键盘自己的状态，选中态显示**实际**是否无痕：密码框里条区亮着「🕶 无痕」，这格却灭着就对不上了
    t.push(new QuickTile(QuickTileKind.INCOGNITO, Glyph.INCOGNITO, null,
      input.incognitoForced ? '无痕·本框' : '无痕', input.incognito || input.incognitoForced, ToolbarItem.INCOGNITO));
    // 临时拼音只对码表方案（五笔）有意义：拼音方案本来就在打拼音
    if (input.tempPinyinAvailable) {
      t.push(new QuickTile(QuickTileKind.TEMP_PINYIN, null, '拼', '临时拼音', null, ToolbarItem.TEMP_PINYIN));
    }
    t.push(new QuickTile(QuickTileKind.QUICK_INPUT, Glyph.QUICK_INPUT, null, '快捷输入', null, ToolbarItem.QUICK_INPUT));
    t.push(new QuickTile(QuickTileKind.KEYBOARD, Glyph.KEYBOARD, null, '键盘', null, ToolbarItem.KEYBOARD));
    t.push(new QuickTile(QuickTileKind.EMOJI, Glyph.EMOJI, null, '表情', null, ToolbarItem.EMOJI));
    t.push(new QuickTile(QuickTileKind.CLIPBOARD, Glyph.CLIPBOARD, null, '剪贴板', null, ToolbarItem.CLIPBOARD));
    t.push(new QuickTile(QuickTileKind.TEXT_EDIT, Glyph.TEXT_EDIT, null, '文本编辑', null, ToolbarItem.TEXT_EDIT));
    if (input.voiceAvailable) {
      t.push(new QuickTile(QuickTileKind.VOICE, Glyph.MIC, null, '语音输入', null, ToolbarItem.VOICE));
    }
    t.push(new QuickTile(QuickTileKind.SWITCH_IME, Glyph.GLOBE, null, '切换输入法', null, ToolbarItem.SWITCH_IME));
    t.push(new QuickTile(QuickTileKind.ONE_HAND, Glyph.ONE_HAND, null, '单手', input.oneHand, ToolbarItem.ONE_HAND));
    t.push(new QuickTile(QuickTileKind.SETTINGS, Glyph.SETTINGS, null, '设置', null, ToolbarItem.SETTINGS));
    return t;
  }

  /** 行数（4 列） */
  static rowsOf(tileCount: number, columns: number): number {
    return Math.trunc((tileCount + columns - 1) / columns);
  }

  /**
   * 预览行相邻两槽左边的距离：预览行恒有 MAX_PINS 个等宽槽，每槽右边留 SLOT_GAP
   * （安卓取第 2 个子视图与第 1 个的 left 之差）。
   */
  static previewPitch(rowWidth: number, slots: number): number {
    return (rowWidth - slots * QuickPanelLogic.SLOT_GAP) / slots + QuickPanelLogic.SLOT_GAP;
  }

  /** 预览槽宽 */
  static previewSlotWidth(rowWidth: number, slots: number): number {
    return (rowWidth - slots * QuickPanelLogic.SLOT_GAP) / slots;
  }

  /** 网格里能常驻格子右上角的小圆钮文字：✓ = 已常驻（点了移除），＋ = 未常驻 */
  static gridBadgeMark(pinned: boolean): string {
    return pinned ? '✓' : '+';
  }

  /** 小圆钮的读屏描述（e2e 也按它找） */
  static gridBadgeDesc(pinned: boolean, label: string): string {
    return pinned ? `已加入 ${label}` : `加入 ${label}`;
  }

  static previewBadgeDesc(label: string): string {
    return `移除 ${label}`;
  }

  static previewCellDesc(label: string): string {
    return `工具栏·${label}`;
  }
}
