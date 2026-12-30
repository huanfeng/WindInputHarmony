// 视图 → 输入法服务的回调契约（逐个对应安卓各视图的 `interface Listener`）。
//
// 安卓：服务实现每个视图的 Listener，视图持有它往上报；服务往下调视图的方法推状态。
// 鸿蒙：往上同样走这些 Listener（ArkTS 接口不能带默认实现，安卓里带默认方法的改成抽象类、默认空实现）；
// 往下改为各视图自己的 @Observed 模型（XxxModel），服务改模型、视图重绘。
//
// 名字、参数、语义与安卓一一对应——实现某个视图时先读安卓同名 Listener 的注释。
// 纯类型模块（不 import @kit），供视图与服务两边引用。

import type { EngineCommand, LeadingReadingInfo } from 'libwind_harmony.so';
import { KeyAction } from '../keyboard/KeyboardLayout';
import { ToolbarItem } from '../keyboard/ToolbarItem';
import { SchemaEntry } from '../core/SchemaEntry';
import { BackspaceGestureListener } from '../keyboard/BackspaceGestureMachine';
import { KeyGeom } from '../keyboard/TouchCode';

// ── 键盘（安卓 keyboard/KeyboardView.Listener）──────────────────────

/** 功能键长按竖排菜单的选项（安卓 KeyboardView.KeyOptions） */
export class KeyOptions {
  labels: string[];
  selected: number;

  constructor(labels: string[], selected: number) {
    this.labels = labels;
    this.selected = selected;
  }
}

export abstract class KeyboardViewListener {
  abstract onKeyAction(action: KeyAction, shifted: boolean): void;

  /** 空格滑动移光标：delta 为有符号步数（右正左负） */
  abstract onCursorMove(delta: number): void;

  /** 退格左滑扩选：选中光标前 count 个字符（实时更新） */
  abstract onBackspaceSelect(count: number): void;

  /** 退格滑动抬手：删除当前选区 */
  abstract onBackspaceSwipeDelete(): void;

  /** 退格上滑过阈值、正上方抬手：删光标前的全部（有编码清编码；光标后的内容保留） */
  abstract onBackspaceDeleteBeforeCursor(): void;

  /** 退格上滑后左移过阈值抬手：清空（有编码清编码，否则清空整个输入框） */
  abstract onBackspaceClearAll(): void;

  /** 退格下滑过阈值抬手：恢复刚删的内容 */
  onBackspaceRestore(): void {
  }

  /** 有没有可恢复的删除；没有时退格下滑不进恢复（照旧是单击 / 连删） */
  canRestoreDeleted(): boolean {
    return false;
  }

  /** 用户键位覆盖里的功能动作（select_all、paste 等，名字见 KeymapMerge） */
  onKeyFunc(name: string): void {
  }

  /** 九宫格左列第 index 条读法被点（锁定这一段的拼音） */
  onSideReading(index: number): void {
  }

  /** 用户键位覆盖里的短语（命令短语的编码）；宿主查短语库后上屏 */
  onKeyPhrase(code: string): void {
  }

  /** 功能键长按（空格 → 按设置切输入法 / 语音；中英键弹不出菜单时退到这里） */
  abstract onKeyLongPress(action: KeyAction): void;

  /** 功能键长按的竖排菜单；null = 没有菜单，长按走 onKeyLongPress */
  longPressOptions(action: KeyAction): KeyOptions | null {
    return null;
  }

  /** 菜单抬手：index 是手指停住的那项；停在初始项或没滑进菜单为 null（作罢） */
  onLongPressOption(action: KeyAction, index: number | null): void {
  }

  /**
   * 紧接着那一次 onKeyAction 的触点（与 onKeyGeometry 同一坐标系），供邻键纠错用；valid = false 作废。
   * 只在点按编码键（小写字母、九宫格数字键）时报。
   */
  onKeyTouch(x: number, y: number, valid: boolean): void {
  }

  /** 当前层各编码键的位置；键位变了（换层、改尺寸）就重报，没有编码键的层报空表 */
  onKeyGeometry(keys: KeyGeom[]): void {
  }

  /** 点了左列最底下的「自定义」格；t9 = 九宫格拼音的标点列（否则是数字键盘那一列） */
  onSideCustomize(t9: boolean): void {
  }
}

// ── 条区（安卓 keyboard/BarView.Listener、CandidateBarView.Listener）──

/** 安卓 BarView.ToolbarAction */
export enum ToolbarAction {
  QUICK_PANEL = 0,
  HIDE_IME = 1,
}

export abstract class BarViewListener {
  abstract onToolbarAction(action: ToolbarAction): void;

  /** 展开/收起候选全览（同一个钮往返） */
  abstract onToggleExpanded(): void;

  /** 候选栏滚到接近尾部、且核心那边还有更多：请求续取一段 */
  abstract onNeedMoreCandidates(): void;

  abstract onPasteSuggestion(text: string): void;

  /** 工具栏上常驻的功能按钮 */
  abstract onToolbarItem(item: ToolbarItem): void;

  /** 手指按在条区上（down = true）/ 离开。联想候选正被滑动、长按时不该被计时收掉 */
  onBarTouch(down: boolean): void {
  }
}

export abstract class CandidateBarListener {
  /** 按**绝对下标**选词 */
  abstract onCandidateSelected(index: number): void;

  /** 长按某个候选：弹候选菜单（置顶 / 删除 …） */
  onCandidateLongPressed(index: number): void {
  }
}

// ── 面板（安卓 panels/*Window.Listener）──────────────────────────────

export abstract class ClipboardWindowListener {
  abstract onPasteText(text: string): void;

  /** 点了同步来的图片：去来源设备取原图 */
  abstract onPickImage(id: string): void;

  /** 点了系统的粘贴控件：此刻能读一次系统剪贴板 */
  abstract onReadClip(): void;
  /** 没允许读剪贴板时，去设置里允许 */
  abstract onClipAccess(): void;

  abstract onBackToKeyboard(): void;
}

export abstract class EmojiWindowListener {
  abstract onEmojiSelected(emoji: string): void;

  abstract onEmojiBackspace(): void;

  /** 退格键的手势回调（单击 / 连删 / 扩选 / 上滑删光标前或清空） */
  abstract emojiBackspaceGesture(): BackspaceGestureListener;

  abstract onBackToKeyboard(): void;
}

export abstract class ExpandedCandidatesListener {
  abstract onExpandedCandidateSelected(index: number): void;

  /** 长按某个候选：弹候选菜单（与候选栏长按同一个菜单） */
  onExpandedCandidateLongPressed(index: number): void {
  }

  /** 滚到接近底部、且核心那边还有更多：请求续取一段 */
  abstract onNeedMoreCandidates(): void;

  /** 点了左栏的一种读法：候选按它重算（编码不动） */
  onReadingTapped(reading: LeadingReadingInfo): void {
  }
}

/** 安卓 QuickPanelWindow.Target */
export enum QuickPanelTarget {
  EMOJI = 0,
  CLIPBOARD = 1,
  TEXT_EDIT = 2,
  KEYBOARD_SELECT = 3,
}

export abstract class QuickPanelListener {
  abstract onQuickCommand(cmd: EngineCommand): void;

  /** 打开某个面板（表情/剪贴板/文本编辑/键盘选择） */
  abstract onOpenPanel(target: QuickPanelTarget): void;

  abstract onOpenSettings(): void;

  abstract onBackToKeyboard(): void;

  /** 弹系统输入法选择器 */
  abstract onSwitchInputMethod(): void;

  /** 系统里有没有可转发的语音输入法（没有就不摆入口） */
  abstract voiceInputAvailable(): boolean;

  /** 切到系统语音输入法 */
  abstract onVoiceInput(): void;

  /** 用户手动开的无痕（本次键盘服务内有效，不落盘） */
  abstract incognito(): boolean;

  /** 当前输入框自己要求无痕（密码框等），手动关不掉 */
  abstract incognitoForced(): boolean;

  abstract onToggleIncognito(): void;

  /** 单手模式开着 */
  abstract oneHand(): boolean;

  /** 单手模式开关：打开到上次那一侧，再点关掉 */
  abstract onToggleOneHand(): void;

  /** 工具栏上常驻的按钮（顺序即排列） */
  abstract toolbarPins(): ToolbarItem[];

  /** 编辑工具栏后保存 */
  abstract onToolbarPinsChanged(pins: ToolbarItem[]): void;

  /** 当前方案能进临时拼音（码表方案） */
  abstract tempPinyinAvailable(): boolean;

  /** 面板里点了一个也能常驻工具栏的入口（临时拼音 / 快捷输入），与工具栏上点它同一处理 */
  abstract onToolbarItemFromPanel(item: ToolbarItem): void;
}

/** 安卓 TextEditingWindow.EditAction */
export enum EditAction {
  UP = 0,
  DOWN = 1,
  LEFT = 2,
  RIGHT = 3,
  HOME = 4,
  END = 5,
  TOGGLE_SELECT = 6,
  SELECT_ALL = 7,
  CUT = 8,
  COPY = 9,
  PASTE = 10,
  BACKSPACE = 11,
  UNDO = 12,
  REDO = 13,
}

export abstract class TextEditingListener {
  abstract onEditAction(action: EditAction): void;

  /** 当前选择模式状态（按住方向键扩选） */
  abstract isSelecting(): boolean;

  abstract onBackToKeyboard(): void;

  /** 退格键的手势回调 */
  abstract editBackspaceGesture(): BackspaceGestureListener;
}

export abstract class SymbolWindowListener {
  abstract onSymbolSelected(symbol: string): void;

  abstract onSymbolBackspace(): void;

  /** 退格键的手势回调 */
  abstract symbolBackspaceGesture(): BackspaceGestureListener;

  abstract onSymbolBack(): void;

  /** 锁定态（点完符号是否停在本页）：由宿主持久化，缺省不锁 */
  isSymbolLocked(): boolean {
    return false;
  }

  onSymbolLockChanged(locked: boolean): void {
  }

  /** 符号页打开 / 收起：打开时条区的候选行用来放最近用过的符号 */
  onSymbolPageShown(shown: boolean): void {
  }
}

export abstract class KeyboardSelectListener {
  abstract onQuickCommand(cmd: EngineCommand): void;

  /** 当前可选方案（启用的） */
  abstract quickSchemas(): SchemaEntry[];

  abstract onBackToKeyboard(): void;

  /** 切到第 index 个方案并用 t9 指定的布局（与中英键选方案同一路径） */
  abstract onKeyboardSelectSchema(index: number, t9: boolean): void;

  /** schemas 里能用九宫格的方案 id（全拼、纯字母双拼） */
  t9CapableSchemas(schemas: SchemaEntry[]): Set<string> {
    return new Set<string>();
  }

  /** 记着用九宫格布局的方案 id */
  t9Schemas(): Set<string> {
    return new Set<string>();
  }

  /** 打开设置里的「启用的方案」页 */
  abstract onKeyboardManage(): void;
}
