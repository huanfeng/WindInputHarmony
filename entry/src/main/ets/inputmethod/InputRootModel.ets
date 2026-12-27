// 输入法面板根布局的模型（对应安卓 keyboard/InputRootView.kt + InputWindowManager 的状态部分）。
//
// 服务（ImeController）写，面板页（pages/Keyboard）经 AppStorage 读——两者在输入法扩展的同一进程、
// 同一 ArkTS 运行时里（面板页由 Panel.setUiContent 加载，不是另一个 Ability）。
//
// 面板自上而下：顶部透明余量（气泡伸出键区用，不挤占宿主、不拦触摸）→ 条区 → 面板区（键盘 / 各面板，
// 单手时一侧让出一条）→ 底部留空。键盘模型与条区模型各自 @Observed，视图直接绑它们。
import { BarModel } from '../bar/BarModel';
import { KeyboardModel } from '../keyboard/KeyboardModel';
import { OneHandStrip } from '../keyboard/OneHandStrip';
import { QuickPanelModel } from '../panels/QuickPanel';
import { KeyboardSelectModel } from '../panels/KeyboardSelectPanel';
import { ExpandedCandidatesModel } from '../panels/ExpandedCandidatesPanel';
import { SymbolModel } from '../panels/SymbolPanel';
import { EmojiModel } from '../panels/EmojiPanel';
import { ClipboardModel } from '../panels/ClipboardPanel';
import { TextEditingModel } from '../panels/TextEditingPanel';

export const ROOT_KEY = 'windInputRoot';

/** 面板区当前窗口（安卓 InputWindowManager.current） */
export enum PanelKind {
  KEYBOARD = 0,
  TEXT_EDIT = 1,
  CLIPBOARD = 2,
  EMOJI = 3,
  SYMBOL = 4,
  EXPANDED = 5,
  QUICK = 6,
  KEYBOARD_SELECT = 7,
}

/** 安卓 InputWindow.keepsBar：展开候选与分类符号页保留条区，其余面板让位（自带返回栏） */
export function panelKeepsBar(kind: PanelKind): boolean {
  return kind === PanelKind.KEYBOARD || kind === PanelKind.EXPANDED || kind === PanelKind.SYMBOL;
}

@Observed
export class InputRootModel {
  keyboard: KeyboardModel;
  bar: BarModel;
  // 各面板的模型（面板组件以 @ObjectLink 绑定）
  quick: QuickPanelModel = new QuickPanelModel();
  select: KeyboardSelectModel = new KeyboardSelectModel();
  expanded: ExpandedCandidatesModel = new ExpandedCandidatesModel();
  symbol: SymbolModel = new SymbolModel();
  emoji: EmojiModel = new EmojiModel();
  clip: ClipboardModel = new ClipboardModel();
  edit: TextEditingModel = new TextEditingModel();
  /** 键盘模型换新实例（几何变了要重建）时递增，面板页据此重建键区组件 */
  epoch: number = 0;
  activePanel: PanelKind = PanelKind.KEYBOARD;
  /** 条区是否显示（面板让位时隐藏） */
  barVisible: boolean = true;
  /** 单手：off / left / right（OneHandStrip 常量） */
  oneHand: string = OneHandStrip.OFF;
  /** 接了物理键盘且系统不要软键盘：只露条区，面板区收起 */
  hardKeyboardOnly: boolean = false;
  /** 顶部透明余量（vp） */
  popupMarginVp: number = 0;
  /** 用户设的底部 / 左右留空（vp），设置项 ui.android.keyboard_bottom_gap / keyboard_side_gap */
  bottomGapVp: number = 0;
  sideGapVp: number = 0;
  /** 系统面板（键盘下方系统的一排按钮）压在面板底部的高度（vp），内容在底部让出它 */
  systemInsetVp: number = 0;
  /** 面板底色（ARGB） */
  background: number = 0xFFFFFFFF;
  /** 键盘内提示（条区顶上的一行细字）；空 = 不显示。排队规则见 keyboard/NoticeQueue */
  noticeText: string = '';
  noticeWarn: boolean = false;
  /** 编码行正显示着：提示靠右让开编码，最多占一半宽 */
  noticeBesidePreedit: boolean = false;
  /** 屏宽（vp），单手条宽按它的比例算 */
  screenWidthVp: number = 360;

  constructor(keyboard: KeyboardModel, bar: BarModel) {
    this.keyboard = keyboard;
    this.bar = bar;
  }

  /** 面板区（键盘）高度（vp）：面板与键盘同高，切换时整体不跳 */
  get panelAreaVp(): number {
    return this.keyboard.heightVp;
  }

  /** 面板窗口总高（vp）：余量 + 条区 + 面板区 + 底部留空 */
  get totalVp(): number {
    const bar = this.bar.totalHeight;
    const area = this.hardKeyboardOnly ? 0 : this.panelAreaVp;
    return this.popupMarginVp + bar + area + this.bottomGapVp + this.systemInsetVp;
  }
}
