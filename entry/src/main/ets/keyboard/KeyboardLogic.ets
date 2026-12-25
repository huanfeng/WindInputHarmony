// 软键盘主视图的状态与手势（移植自安卓 keyboard/KeyboardView.kt 中与绘制 API 无关的全部行为，纯逻辑）。
//
// 安卓的 KeyboardView 是一个自定义 View：状态、手势、绘制在一个类里。鸿蒙拆成三层：
// - 本模块（host 可测）：服务可设的属性（= 安卓被 Service 调用的 setter / 方法）、键位命中、
//   点按 / 长按气泡 / 上滑下滑 / 空格移光标 / 退格手势 / Shift / 多指 rollover / 左列滚动，
//   以及绘制要用的派生量（键面文字、角标、高亮）。
// - KeyboardModel（@Observed，UI 层）：继承本类，注入平台能力（计时、振动、测字宽）。
// - KeyboardView / KeyboardPopupLayer（ArkUI 组件）：只按本类的状态画，把触摸转成 onDown/onMove/…。
//
// 坐标单位 vp（安卓 dp 同值，density 当 1）；手势阈值、时序、文案逐字照安卓。
// 无障碍（安卓 ExploreByTouchHelper 虚拟节点）暂未移植。
import { KeyOptions, KeyboardViewListener } from '../inputmethod/ViewContracts';
import { KeyDropReason, KeyDropStats } from '../core/KeyDropStats';
import {
  KeyAction, KeyActionKind, KeyDef, KeyboardDimens, KeyboardLayer, KeyboardLayouts, isLetterChar,
} from './KeyboardLayout';
import { KeyOutput, KeyOutputKind } from './keymap/Keymap';
import { KeymapMerge } from './keymap/KeymapMerge';
import { KeyTemplate, LocalDateTime } from './keymap/KeyTemplate';
import { Punct } from './Punct';
import { symbolActionFor } from './SymbolAction';
import { HitRect, shouldCancelOnMove, tapMargin } from './TapHit';
import { KeyGeom, touchCodeChar } from './TouchCode';
import { BackspaceGestureListener } from './BackspaceGestureMachine';
import { BackspaceGesture, BackspaceHost, BubbleBounds } from './BackspaceGesture';
import { KeyPopupState, RectF, clampNum } from './KeyPopupState';
import { Palette } from './Palette';
import { SkinRuntime } from '../skin/SkinRuntime';

/** 按下高亮的最小可见时长；约 4 帧，短于此人眼捕捉不到 */
export const MIN_HIGHLIGHT_MS = 70;

/** 系统 touchSlop（安卓 ViewConfiguration.scaledTouchSlop = 8dp） */
export const TOUCH_SLOP_VP = 8;

/** 惯性滑行的最小 / 最大起始速度（安卓 ViewConfiguration 缺省 50 / 8000 dp/s） */
const MIN_FLING_VP = 50;
const MAX_FLING_VP = 8000;

/** Shift 双击判定（300ms 内二连击 → 大写锁定） */
const SHIFT_DOUBLE_TAP_MS = 300;

/** 九宫格分词键上报的键字符（与核心的分词符一致） */
export const T9_SEPARATOR = '\'';

/** 九宫格分词键空闲时的键面（左栏已有，。？！，这个键给的是其余符号） */
export const T9_SYMBOL_LABEL = '@#';

/** 选候选的上滑（R7）：不画角标——空格 / 中英键上本来就没有字可写，画个「次选」反而像要上屏的字 */
const CANDIDATE_SWIPES: string[] = ['candidate_2', 'candidate_3'];

/** 按键音的类别（安卓 AudioManager.FX_KEYPRESS_*） */
export enum KeySoundKind {
  STANDARD = 0,
  SPACEBAR = 1,
  DELETE = 2,
  RETURN = 3,
}

/** 平台能力：由 UI 层（KeyboardModel）注入；单测注入假实现 */
export interface KeyboardPlatform {
  now(): number;
  setTimer(fn: () => void, delayMs: number): number;
  clearTimer(id: number): void;
  /** 按键振动（安卓 KeyHaptics.tap，受振动开关 / 强度控制） */
  haptic(): void;
  /** 按键音（仅在 soundEnabled 时调用） */
  keySound(kind: KeySoundKind): void;
  /** 文字宽度（vp），字号 fp：竖排菜单按最长项定宽 */
  measureText(text: string, sizeFp: number): number;
  /** 竖排菜单弹出（安卓打 WindMenu 日志，e2e 据此按文字选项）；y 为键区坐标 */
  menuShown(labels: string[], centersY: number[]): void;
  warn(msg: string): void;
}

/** 每次布局重算的键位命中区域；row 用于落在空白处时找同一行最近的键 */
export class KeyBounds {
  key: KeyDef;
  rect: RectF;
  row: number;

  constructor(key: KeyDef, rect: RectF, row: number) {
    this.key = key;
    this.rect = rect;
    this.row = row;
  }
}

/** 一根手指的位置（onMove 传入当前所有手指） */
export class TouchPoint {
  id: number;
  x: number;
  y: number;

  constructor(id: number, x: number, y: number) {
    this.id = id;
    this.x = x;
    this.y = y;
  }
}

class VelocitySample {
  t: number;
  y: number;

  constructor(t: number, y: number) {
    this.t = t;
    this.y = y;
  }
}

/** Kotlin Char.isLetterOrDigit() 的近似 */
function isLetterOrDigit(c: string): boolean {
  return isLetterChar(c) || /\p{Nd}/u.test(c);
}

function isUpperCaseChar(c: string): boolean {
  return c.toUpperCase() === c && c.toLowerCase() !== c;
}

function sameList(a: string[], b: string[]): boolean {
  if (a.length !== b.length) {
    return false;
  }
  for (let i = 0; i < a.length; i++) {
    if (a[i] !== b[i]) {
      return false;
    }
  }
  return true;
}

/** 退格手势 → 键盘 Listener 的转接（安卓 KeyboardView 里的匿名 BackspaceGesture.Listener） */
class KeyboardBackspaceListener extends BackspaceGestureListener {
  private kb: KeyboardLogic;

  constructor(kb: KeyboardLogic) {
    super();
    this.kb = kb;
  }

  onDelete(): void {
    const l = this.kb.listener;
    if (l !== null) {
      l.onKeyAction(KeyAction.BACKSPACE, this.kb.isShifted || this.kb.isShiftLocked);
    }
  }

  onSelect(count: number): void {
    const l = this.kb.listener;
    if (l !== null) {
      l.onBackspaceSelect(count);
    }
  }

  onSelectionDelete(): void {
    const l = this.kb.listener;
    if (l !== null) {
      l.onBackspaceSwipeDelete();
    }
  }

  onDeleteBeforeCursor(): void {
    const l = this.kb.listener;
    if (l !== null) {
      l.onBackspaceDeleteBeforeCursor();
    }
  }

  onClearAll(): void {
    const l = this.kb.listener;
    if (l !== null) {
      l.onBackspaceClearAll();
    }
  }

  onRestoreDeleted(): void {
    const l = this.kb.listener;
    if (l !== null) {
      l.onBackspaceRestore();
    }
  }

  canRestoreDeleted(): boolean {
    const l = this.kb.listener;
    return l !== null && l.canRestoreDeleted();
  }

  swipeEnabled(): boolean {
    return this.kb.backspaceSwipeEnabled;
  }
}

class KeyboardBackspaceHost implements BackspaceHost {
  private kb: KeyboardLogic;

  constructor(kb: KeyboardLogic) {
    this.kb = kb;
  }

  setTimer(fn: () => void, delayMs: number): number {
    return this.kb.platform.setTimer(fn, delayMs);
  }

  clearTimer(id: number): void {
    this.kb.platform.clearTimer(id);
  }

  haptic(): void {
    this.kb.platform.haptic();
  }

  bubbleChanged(): void {
    this.kb.invalidate();
  }
}

export class KeyboardLogic {
  readonly platform: KeyboardPlatform;

  /** 往上报的回调（服务实现）；不是状态变量 */
  listener: KeyboardViewListener | null = null;

  // ── 服务可设的开关（读时生效，不需重绘） ──

  /** 按键音开关（设置项 ui.android.sound） */
  soundEnabled: boolean = false;
  /** 按键预览气泡开关（设置项 ui.android.key_preview） */
  previewEnabled: boolean = false;
  /**
   * 长按判定时长（设置项 ui.android.long_press_delay）。退格连删的起始延迟与它**共用**：
   * 两者在用户感知里是同一件事——「按住多久算按住」，分开配只会互相打架。
   */
  longPressDelayMs: number = 300;
  /** 空格横滑移光标 / 退格左滑扩选 / 上滑副字符 三个手势的开关（设置项 ui.android.gesture_*） */
  spaceSwipeEnabled: boolean = true;
  /** 长按空格有没有动作（设置项 ui.android.space_long_press ≠ none）；做什么由服务决定 */
  spaceLongPressEnabled: boolean = false;
  backspaceSwipeEnabled: boolean = true;
  swipeSymbolsEnabled: boolean = true;
  /**
   * 当前方案短称（「五」/「拼」/「英」），**只用于显示**。短称是用户可配的（`ui.labels`），
   * 不能拿它判断是不是英文——英文与否看 latinInput。
   */
  modeLabel: string = '中';
  /** 字母层的 123 键先进九宫数字页（设置项 ui.android.number_page，默认 pad9；设成 full 先进全键盘数字） */
  numberPad9: boolean = true;

  /** 键面字号倍率（外观里调）；几何变了整个输入视图重建，构造时取一次 */
  readonly labelScale: number;

  // ── 带重绘的属性（安卓 setter 里 invalidate 的那些） ──

  private _layoutProvider: (layer: KeyboardLayer) => KeyDef[][] =
    (layer: KeyboardLayer): KeyDef[][] => KeyboardLayouts.rows(layer);
  private _palette: Palette;
  private _chinesePunct: boolean = true;
  private _latinInput: boolean = false;
  private _enterLabel: string | null = null;
  private _englishMode: boolean = false;
  private _composing: boolean = false;
  private _splitChar: string | null = null;
  private _showSwipeHints: boolean = true;
  private _sideSymbols: string[] = [];
  private _letterSideSymbols: string[] = [];
  private _sideReadings: string[] = [];
  private _letterSideCustomize: boolean = false;
  private _sideCustomize: boolean = false;
  private _spaceLabel: string = '';

  // ── 布局 ──
  private layer: KeyboardLayer = KeyboardLayer.LETTERS;
  /** 数字键盘「←」回到哪一层：从 123 层进来回 123 层，数字框直接调起的回字母层 */
  private numberReturnLayer: KeyboardLayer = KeyboardLayer.LETTERS;
  private _rows: KeyDef[][];
  private _width: number = 0;
  readonly keyBounds: KeyBounds[] = [];
  /**
   * 左列符号的区域：布局从第 1 行起、每行打头的等宽占位空白连成的一列（数字键盘 / 九宫格的左列）。
   * 没有这样的列时为 null，视图就是普通键盘。
   */
  private _sideRect: RectF | null = null;

  // ── Shift ──
  private shifted: boolean = false;
  /** 大写锁定（Shift 双击） */
  private shiftLocked: boolean = false;
  /** 当前的单次 Shift 是自动大写给的（不是用户按的）：条件消失时要自己撤回 */
  private autoShifted: boolean = false;
  private lastShiftTapTime: number = -100000;

  // ── 尺寸（vp） ──
  private readonly keyGap: number = KeyboardDimens.KEY_GAP_DP;
  private readonly edgePad: number = KeyboardDimens.EDGE_PAD_DP;
  private readonly padTop: number = KeyboardDimens.PAD_TOP_DP;
  private readonly swipeThreshold: number = KeyboardDimens.SWIPE_THRESHOLD_DP;
  private readonly swipeActivate: number = KeyboardDimens.SWIPE_ACTIVATE_DP;
  private readonly cursorStep: number = KeyboardDimens.CURSOR_STEP_DP;

  // ── 左列 ──
  private _sideScroll: number = 0;
  private sideTouch: boolean = false;
  private sideDragging: boolean = false;
  private sideLastY: number = 0;
  private sidePressed: number = -1;
  private sidePointerId: number = -1;
  private sideSamples: VelocitySample[] = [];
  /** 左列**绘制用**的按下格，同按键的 highlightKey：抬手后至少亮 MIN_HIGHLIGHT_MS */
  private _sideHighlight: number = -1;
  private sideHighlightAt: number = 0;
  private clearSideHighlightTimer: number = -1;
  /** 惯性滑行（安卓 OverScroller.fling）：起点、距离、时长、开始时刻 */
  private flingTimer: number = -1;
  private flingFrom: number = 0;
  private flingDistance: number = 0;
  private flingDuration: number = 0;
  private flingStart: number = 0;

  // ── 按压 ──
  private pressedKey: KeyDef | null = null;
  private pressedRect: RectF | null = null;
  /**
   * **绘制用**的按下高亮，与手势状态 pressedKey 分开：快速点击时按下与抬起常落在同一帧内，
   * 抬手时不立刻清高亮，而是保证它至少可见 MIN_HIGHLIGHT_MS（约 4 帧）。
   */
  private _highlightKey: KeyDef | null = null;
  private highlightAt: number = 0;
  /** 高亮实际经历的帧数：自检用，验证按下态确实被绘制过 */
  private highlightFrames: number = 0;
  private clearHighlightTimer: number = -1;

  readonly popup: KeyPopupState;
  readonly backspaceGesture: BackspaceGesture;

  private downX: number = 0;
  private downY: number = 0;
  /** 上滑的一体式气泡已长出（本次按压改由气泡决定上屏什么） */
  private swipeShown: boolean = false;
  /** 上滑已过阈值：抬手上屏副字符 */
  private swipeArmed: boolean = false;
  /** 下滑手势（仅用户键位覆盖里绑了下滑的键）：已开始 / 已过阈值（抬手才执行，滑回去可反悔） */
  private swipeDownShown: boolean = false;
  private swipeDownArmed: boolean = false;
  /** 正弹着长按菜单的功能键（中英键）；抬手时按菜单上的选中项回调 */
  private optionsAction: KeyAction | null = null;
  private optionsInitial: number = 0;
  /**
   * 菜单弹出时手指所在的 y；手指真正上移过触摸阈值之前不改选中项。按住不动时系统照样会发
   * 移动事件（坐标有抖动），不拦的话选中项会跟着跳，抬手就误切了方案
   */
  private optionsAnchorY: number = 0;
  private optionsMoved: boolean = false;
  /** 本次按压最近一次的手指位置（长按弹菜单时记作锚点） */
  private lastY: number = 0;
  /** 空格滑动移光标进行中 */
  private spaceSwipeActive: boolean = false;
  private lastStepX: number = 0;
  /** 长按已触发（抬手时不再补发单击） */
  private longPressFired: boolean = false;
  private longPressTimer: number = -1;
  /**
   * 当前跟踪的手指。快打时常是「上一指未抬、下一指已落」（rollover）：只认第一指的话，
   * 第二指整次按键都丢了。做法同 AOSP LatinIME——新手指落下时把上一指的按压按单击收尾，
   * 改跟新手指；之后只看这根手指的事件，已收尾的那根抬起时不再处理。
   */
  private activePointerId: number = -1;

  /** 视图的重绘回调（键区与覆盖层各注册一个） */
  private redraws: (() => void)[] = [];

  constructor(platform: KeyboardPlatform, palette: Palette = SkinRuntime.DEFAULT.light) {
    this.platform = platform;
    this._palette = palette;
    this.labelScale = KeyboardDimens.geometry.labelScale;
    this._rows = this._layoutProvider(this.layer);
    this.popup = new KeyPopupState(
      (t: string, s: number): number => this.platform.measureText(t, s),
      (labels: string[], ys: number[]): void => this.platform.menuShown(labels, ys));
    this.backspaceGesture = new BackspaceGesture(
      new KeyboardBackspaceListener(this),
      (): number => this.longPressDelayMs,
      new KeyboardBackspaceHost(this),
      (): void => {
        if (this.pressedKey !== null) {
          this.feedback(this.pressedKey);
        }
      });
  }

  // ════════════════ 服务接口（= 安卓 KeyboardView 被 Service 调用的属性 / 方法） ════════════════

  /** 布局来源，缺省内置；服务注入 LayoutRepository + keymap 合并结果 */
  get layoutProvider(): (layer: KeyboardLayer) => KeyDef[][] {
    return this._layoutProvider;
  }

  set layoutProvider(value: (layer: KeyboardLayer) => KeyDef[][]) {
    this._layoutProvider = value;
    this.reloadLayout();
  }

  /** 调色板（服务按皮肤与深浅色注入；安卓取 Palette.current） */
  get palette(): Palette {
    return this._palette;
  }

  set palette(value: Palette) {
    if (this._palette === value) {
      return;
    }
    this._palette = value;
    this.invalidate();
  }

  /**
   * 中文标点形态开关：键面、角标、长按气泡里的标点按它显示成「，。？」还是「,.?」。
   * 真值来自引擎推送（chineseMode && chinesePunct），本地不自记。初值取中文，与 englishMode 的初值一致。
   */
  get chinesePunct(): boolean {
    return this._chinesePunct;
  }

  set chinesePunct(value: boolean) {
    if (this._chinesePunct === value) {
      return;
    }
    this._chinesePunct = value;
    this.invalidate();
  }

  /**
   * 引擎当前是否直接输入英文（核心给的语义字段，由引擎推送），决定 englishMode。
   * 用它而不是 chineseMode：英文在本端是一个方案，切过去后 chineseMode 仍为 true。
   */
  get latinInput(): boolean {
    return this._latinInput;
  }

  set latinInput(value: boolean) {
    if (this._latinInput === value) {
      return;
    }
    this._latinInput = value;
    this.englishMode = value;
  }

  /** 回车键动作标签（输入框的回车动作驱动：发送/搜索/下一项…），null = 缺省 label */
  get enterLabel(): string | null {
    return this._enterLabel;
  }

  set enterLabel(value: string | null) {
    this._enterLabel = value;
    this.invalidate();
  }

  /**
   * 英文模式（中英键显示「英」时）。决定字母键面大小写（中文大写、英文小写）、中英键哪个字高亮，
   * 以及逗号句号合一键输出哪一个。随 latinInput 自动更新。
   */
  get englishMode(): boolean {
    return this._englishMode;
  }

  set englishMode(value: boolean) {
    if (this._englishMode === value) {
      return;
    }
    this._englishMode = value;
    this.invalidate();
  }

  /** 引擎里有未上屏的编码。有编码时回车写「确定」，可分词的方案（见 splitChar）⇧ 写「分词」 */
  get composing(): boolean {
    return this._composing;
  }

  set composing(value: boolean) {
    if (this._composing === value) {
      return;
    }
    this._composing = value;
    this.invalidate();
  }

  /**
   * 当前方案的手动音节分隔符（`'` 或 `` ` ``），由引擎按键位占用情况定。null = 没有，⇧ 不变「分词」。
   * 「分词」键发的就是它——写死哪个都会和引擎对不上。
   */
  get splitChar(): string | null {
    return this._splitChar;
  }

  set splitChar(value: string | null) {
    if (this._splitChar === value) {
      return;
    }
    this._splitChar = value;
    this.invalidate();
  }

  /**
   * 字母键顶上是否画上滑字符角标（设置项 ui.android.show_swipe_hints，默认开）。关掉只是不画，
   * 上滑功能本身不受影响；非字母键的角标始终画。
   */
  get showSwipeHints(): boolean {
    return this._showSwipeHints;
  }

  set showSwipeHints(value: boolean) {
    if (this._showSwipeHints === value) {
      return;
    }
    this._showSwipeHints = value;
    this.invalidate();
  }

  /** 九宫格数字键盘左列的符号（数字框和电话框不同，由服务按输入框类型给），可上下滚动，点选原样上屏 */
  get sideSymbols(): string[] {
    return this._sideSymbols;
  }

  set sideSymbols(value: string[]) {
    if (sameList(this._sideSymbols, value)) {
      return;
    }
    this._sideSymbols = value;
    this.resetSideScroll();
  }

  /** 九宫格拼音（字母层换成九宫格时）左列的标点；与 sideSymbols 分开，两层来回切时各显示各的 */
  get letterSideSymbols(): string[] {
    return this._letterSideSymbols;
  }

  set letterSideSymbols(value: string[]) {
    if (sameList(this._letterSideSymbols, value)) {
      return;
    }
    this._letterSideSymbols = value;
    this.resetSideScroll();
  }

  /**
   * 九宫格打字时左列改列拼音读法（核心 leading_readings 给的 label）。非空时盖过 letterSideSymbols，
   * 点一格回调 onSideReading；不打字时宿主置空，列回标点。
   */
  get sideReadings(): string[] {
    return this._sideReadings;
  }

  set sideReadings(value: string[]) {
    if (sameList(this._sideReadings, value)) {
      return;
    }
    this._sideReadings = value;
    this.resetSideScroll();
  }

  /** 九宫格拼音的标点列最底下是否带「自定义」格 */
  get letterSideCustomize(): boolean {
    return this._letterSideCustomize;
  }

  set letterSideCustomize(value: boolean) {
    if (this._letterSideCustomize === value) {
      return;
    }
    this._letterSideCustomize = value;
    this.resetSideScroll();
  }

  /** 左列最底下是否带一格「自定义」（齿轮，点开设置页；数字框带，电话框不带） */
  get sideCustomize(): boolean {
    return this._sideCustomize;
  }

  set sideCustomize(value: boolean) {
    if (this._sideCustomize === value) {
      return;
    }
    this._sideCustomize = value;
    this.resetSideScroll();
  }

  /** 空格上的灰色小字：当前方案名。空串 = 不画 */
  get spaceLabel(): string {
    return this._spaceLabel;
  }

  set spaceLabel(value: string) {
    if (this._spaceLabel === value) {
      return;
    }
    this._spaceLabel = value;
    this.invalidate();
  }

  /** 左列回到顶上、停住滑行（换列表时自动调；服务在换输入框时也调，不留上一个框的滚动位置） */
  resetSideScroll(): void {
    this.stopFling();
    this._sideScroll = 0;
    this._sideHighlight = -1;
    this.invalidate();
  }

  /**
   * 自动首字母大写（英文模式句首 / 输入框开头，由服务判定）。给的是**单次** Shift：键面变大写，
   * 打一个字母后复位，和用户按一次 ⇧ 一样。条件消失时只撤回自己给的那次，用户手按的 ⇧ 不动。
   */
  setAutoCaps(on: boolean): void {
    if (this.shiftLocked || this.layer !== KeyboardLayer.LETTERS) {
      return;
    }
    if (on && !this.shifted) {
      this.shifted = true;
      this.autoShifted = true;
    } else if (!on && this.autoShifted) {
      this.shifted = false;
      this.autoShifted = false;
    } else {
      return;
    }
    this.invalidate();
  }

  /** 切换布局层（输入框场景感知 / 符号键共用入口）。returnTo：进数字键盘时记下「←」回哪一层 */
  setLayer(newLayer: KeyboardLayer, returnTo: KeyboardLayer = KeyboardLayer.LETTERS): void {
    if (newLayer === KeyboardLayer.NUMBER) {
      this.numberReturnLayer = returnTo;
    }
    if (this.layer === newLayer) {
      return;
    }
    this.layer = newLayer;
    this.resetSideScroll();
    this.shifted = false;
    this.shiftLocked = false;
    this.autoShifted = false;
    this.reloadLayout();
  }

  /** 当前层 */
  get currentLayer(): KeyboardLayer {
    return this.layer;
  }

  /** 设置里改了布局相关项（底行排法、数字页默认）：按当前设置重取键位 */
  refreshLayout(): void {
    this.reloadLayout();
  }

  /** 视图摘下（面板收起）：收掉手势、气泡与计时（安卓 onDetachedFromWindow） */
  detach(): void {
    this.backspaceGesture.cancel();
    this.cancelLongPress();
    this.popup.dismissAll();
    this.clearTimer(this.clearHighlightTimer);
    this.clearHighlightTimer = -1;
    this.clearTimer(this.clearSideHighlightTimer);
    this.clearSideHighlightTimer = -1;
    this.stopFling();
    this.sideSamples = [];
    this.sideTouch = false;
    this._sideHighlight = -1;
    this._highlightKey = null;
    this.highlightFrames = 0;
    this.pressedKey = null;
    this.pressedRect = null;
    this.activePointerId = -1;
  }

  // ════════════════ 视图接线 ════════════════

  addRedraw(fn: () => void): void {
    this.redraws.push(fn);
  }

  removeRedraw(fn: () => void): void {
    this.redraws = this.redraws.filter((f: () => void): boolean => f !== fn);
  }

  invalidate(): void {
    for (const f of this.redraws) {
      f();
    }
  }

  /** 当前布局的行 */
  get rows(): KeyDef[][] {
    return this._rows;
  }

  /** 键区高度（vp）：行数 × 行高（安卓 onMeasure） */
  get heightVp(): number {
    return KeyboardDimens.keyboardHeightPx(1, this._rows.length);
  }

  get width(): number {
    return this._width;
  }

  /** 键区宽度变了（安卓 onSizeChanged） */
  setWidth(w: number): void {
    if (w === this._width) {
      return;
    }
    this._width = w;
    this.popup.anchorWidth = w;
    this.rebuildBounds();
    this.invalidate();
  }

  /** 覆盖层上沿相对键区上沿的 y（≤ 0）：气泡最高到这里（UI 层按两组件的位置算好后设） */
  setOverlayTop(minY: number): void {
    this.popup.minY = minY;
  }

  // ── 绘制要用的派生量 ──

  get isShifted(): boolean {
    return this.shifted;
  }

  get isShiftLocked(): boolean {
    return this.shiftLocked;
  }

  get highlightKey(): KeyDef | null {
    return this._highlightKey;
  }

  get sideRect(): RectF | null {
    return this._sideRect;
  }

  get sideScroll(): number {
    return this._sideScroll;
  }

  get sideHighlight(): number {
    return this._sideHighlight;
  }

  /** 绘制时调一次：高亮经历的帧数 +1（自检按下态确实画过） */
  noteFrameDrawn(): void {
    if (this._highlightKey !== null) {
      this.highlightFrames++;
    }
  }

  /** 左列此刻列的是读法（不是符号） */
  get showingReadings(): boolean {
    return this.layer === KeyboardLayer.LETTERS && this._sideReadings.length > 0;
  }

  /** 此刻左列画哪一份：九宫格打字时是读法，字母层其余时候用 letterSideSymbols，其余层用 sideSymbols */
  get sideItems(): string[] {
    if (this.showingReadings) {
      return this._sideReadings;
    }
    return this.layer === KeyboardLayer.LETTERS ? this._letterSideSymbols : this._sideSymbols;
  }

  /** 「自定义」格：数字键盘那一列看 sideCustomize，九宫格拼音的标点列看 letterSideCustomize（列读法时不带） */
  get sideCustomizeOn(): boolean {
    return this.layer === KeyboardLayer.LETTERS
      ? this._letterSideCustomize && !this.showingReadings : this._sideCustomize;
  }

  /** 左列的格数：符号 + 末尾的「自定义」格 */
  get sideCount(): number {
    return this.sideItems.length + (this.sideCustomizeOn ? 1 : 0);
  }

  get sideItemHeight(): number {
    return KeyboardDimens.rowHeightPx(1) * 0.75;
  }

  /** 第 i 格（滚动后）的位置 */
  sideCell(rect: RectF, i: number): RectF {
    const top = rect.top + i * this.sideItemHeight - this._sideScroll;
    return new RectF(rect.left, top, rect.right, top + this.sideItemHeight);
  }

  /** 有编码且方案支持分词：⇧ 这一格临时当「分词」用（发 splitChar） */
  get splitMode(): boolean {
    return this._composing && this._splitChar !== null;
  }

  displayLabel(key: KeyDef): string {
    if (key.action.kind === KeyActionKind.ENTER) {
      // 有编码时回车上屏编码原文，键面写「确定」
      if (this._composing) {
        return '确定';
      }
      if (this._enterLabel !== null) {
        return this._enterLabel;
      }
    }
    if (key.action.kind === KeyActionKind.SHIFT) {
      if (this.splitMode) {
        return '分词';
      }
      if (this.shiftLocked) {
        return '⇪';
      }
    }
    // 九宫格的分词键：组码时切音节，空闲时键面 @#（候选栏列出符号来选）
    if (key.action.kind === KeyActionKind.KEYPAD && key.action.value === T9_SEPARATOR && !this._composing) {
      return T9_SYMBOL_LABEL;
    }
    const ch = key.textFor(this._englishMode);
    // 标点键：键面随模式显示中英形态（布局里写的是 ASCII）
    if (ch !== null && !isLetterOrDigit(ch)) {
      return Punct.display(ch, this._chinesePunct);
    }
    // 字母键面：中文模式大写、英文模式小写（键面本身就是模式提示）；英文下按 ⇧ 变大写
    const upper = !this._englishMode || this.shifted || this.shiftLocked;
    if (upper && key.action.kind === KeyActionKind.TEXT && isLetterChar(key.action.value)) {
      return key.label.toUpperCase();
    }
    return key.label;
  }

  /** 两个字以上的功能键（换行 / 发送 / 分词 / 123）字号收小，免得挤出键帽 */
  labelSize(label: string): number {
    return (label.length >= 2 ? 16 : 20) * this.labelScale;
  }

  /** 是不是字母字符键（角标画在顶上居中、受 showSwipeHints 控制） */
  isLetterKey(key: KeyDef): boolean {
    return key.action.kind === KeyActionKind.TEXT && isLetterChar(key.action.value);
  }

  /** 键面上滑角标；null = 不画 */
  upHintOf(key: KeyDef): string | null {
    const isLetter = this.isLetterKey(key);
    // 预编辑次选（R7）的上滑藏着：空格 / 中英键上常驻一个「次选」角标没意义
    const up = key.upOut;
    if (isLetter && !this._showSwipeHints ||
      (up !== null && up.kind === KeyOutputKind.FUNC && CANDIDATE_SWIPES.indexOf(up.value) >= 0)) {
      return null;
    }
    return this.upLabelOf(key);
  }

  /** 键面下滑角标；null = 不画 */
  downHintOf(key: KeyDef): string | null {
    if (this.isLetterKey(key) && !this._showSwipeHints) {
      return null;
    }
    return this.downLabelOf(key);
  }

  /** 上滑角标 / 气泡上显示的文字：用户覆盖的文本与功能名，或出厂的副字符（按当前中英标点形态） */
  upLabelOf(key: KeyDef): string | null {
    const o = key.upOut;
    if (o === null) {
      const s = key.swipeFor(this._englishMode);
      return s === null ? null : Punct.display(s, this._chinesePunct);
    }
    return KeymapMerge.outputLabel(o);
  }

  downLabelOf(key: KeyDef): string | null {
    const o = key.downOut;
    if (o === null) {
      return null;
    }
    if (o.kind === KeyOutputKind.CHAR) {
      return Punct.display(o.value, this._chinesePunct);
    }
    if (o.kind === KeyOutputKind.TEXT) {
      return o.value.length === 1 ? Punct.display(o.value, this._chinesePunct) : o.value;
    }
    return KeymapMerge.outputLabel(o);
  }

  // ════════════════ 布局 ════════════════

  private reloadLayout(): void {
    this._rows = this._layoutProvider(this.layer);
    if (this._width > 0) {
      this.rebuildBounds();
    }
    this.invalidate();
  }

  private rebuildBounds(): void {
    this.keyBounds.length = 0;
    const width = this._width;
    const rowH = KeyboardDimens.rowHeightPx(1);
    const gapV = KeyboardDimens.keyGapVPx(1);
    for (let rowIndex = 0; rowIndex < this._rows.length; rowIndex++) {
      const row = this._rows[rowIndex];
      let totalWeight = 0;
      for (const k of row) {
        totalWeight += k.widthWeight;
      }
      const unit = (width - 2 * this.edgePad) / totalWeight;
      let x = this.edgePad;
      const top = this.padTop + rowIndex * rowH;
      for (const key of row) {
        const keyWidth = unit * key.widthWeight;
        // 占位空白只占宽度，不进命中表也不绘制
        if (key.action.kind !== KeyActionKind.SPACER) {
          this.keyBounds.push(new KeyBounds(key, new RectF(
            x + this.keyGap, top + gapV,
            x + keyWidth - this.keyGap, top + rowH * key.rowSpan - gapV,
          ), rowIndex));
        }
        x += keyWidth;
      }
    }
    this._sideRect = this.computeSideRect(width);
    const l = this.listener;
    if (l !== null) {
      l.onKeyGeometry(this.codeKeyGeometry());
    }
  }

  /**
   * 当前层打编码的键的位置：26 键的小写字母，或九宫格的数字键（2–9）。尺寸取含键缝的整格：
   * 相邻两键的中心距恰为一个键宽，核心按键尺寸归一时才不走样。
   */
  codeKeyGeometry(): KeyGeom[] {
    const gapV = KeyboardDimens.keyGapVPx(1);
    const out: KeyGeom[] = [];
    for (const b of this.keyBounds) {
      const c = touchCodeChar(b.key.action.kind, b.key.action.value);
      if (c !== null) {
        out.push(new KeyGeom(c, b.rect.centerX, b.rect.centerY, b.rect.width + 2 * this.keyGap,
          b.rect.height + 2 * gapV));
      }
    }
    return out;
  }

  private computeSideRect(width: number): RectF | null {
    if (this._rows.length === 0 || this._rows[0].length === 0) {
      return null;
    }
    const first = this._rows[0][0];
    if (first.action.kind !== KeyActionKind.SPACER) {
      return null;
    }
    let count = 0;
    for (const row of this._rows) {
      if (row.length > 0 && row[0].action.kind === KeyActionKind.SPACER && row[0].widthWeight === first.widthWeight) {
        count++;
      } else {
        break;
      }
    }
    let total = 0;
    for (const k of this._rows[0]) {
      total += k.widthWeight;
    }
    const unit = (width - 2 * this.edgePad) / total;
    const rowH = KeyboardDimens.rowHeightPx(1);
    const gapV = KeyboardDimens.keyGapVPx(1);
    return new RectF(
      this.edgePad + this.keyGap, this.padTop + gapV,
      this.edgePad + unit * first.widthWeight - this.keyGap, this.padTop + rowH * count - gapV,
    );
  }

  /**
   * 命中的键。落在键缝或占位空白里时，归同一行水平距离最近的键——第 2 行缩进的
   * 半个键位、键与键之间的缝都不该是「点空」。
   */
  findBounds(x: number, y: number): KeyBounds | null {
    for (const b of this.keyBounds) {
      if (b.rect.contains(x, y)) {
        return b;
      }
    }
    if (this._rows.length === 0) {
      return null;
    }
    const row = clampNum(Math.trunc((y - this.padTop) / KeyboardDimens.rowHeightPx(1)), 0, this._rows.length - 1);
    let best: KeyBounds | null = null;
    let bestDist = Number.POSITIVE_INFINITY;
    for (const b of this.keyBounds) {
      if (b.row !== row) {
        continue;
      }
      const d = Math.abs(b.rect.centerX - x);
      if (d < bestDist) {
        bestDist = d;
        best = b;
      }
    }
    return best;
  }

  // ════════════════ 左列 ════════════════

  private get maxSideScroll(): number {
    const rect = this._sideRect;
    if (rect === null) {
      return 0;
    }
    return Math.max(0, this.sideCount * this.sideItemHeight - rect.height);
  }

  private sideIndexAt(y: number): number {
    const rect = this._sideRect;
    if (rect === null) {
      return -1;
    }
    const i = Math.trunc((y - rect.top + this._sideScroll) / this.sideItemHeight);
    return i >= 0 && i < this.sideCount ? i : -1;
  }

  private sideHit(x: number, y: number): boolean {
    const side = this._sideRect;
    return side !== null && this.sideCount > 0 && side.contains(x, y);
  }

  /** 左列按下：先停住滑行（这一下只是「停」，不算点选），否则记下按的是哪格 */
  private startSideTouch(id: number, y: number): void {
    const stoppedFling = this.flingTimer >= 0;
    this.stopFling();
    this.sideTouch = true;
    this.sidePointerId = id;
    this.sideDragging = false;
    this.downY = y;
    this.sideLastY = y;
    this.sideSamples = [new VelocitySample(this.platform.now(), y)];
    this.sidePressed = stoppedFling ? -1 : this.sideIndexAt(y);
    this.clearTimer(this.clearSideHighlightTimer);
    this.clearSideHighlightTimer = -1;
    this._sideHighlight = this.sidePressed;
    this.sideHighlightAt = this.platform.now();
    this.platform.haptic();
    this.invalidate();
  }

  /** 左列的触摸：竖向拖动是滚动（抬手按速度惯性滑行），没拖动就抬手是点选 */
  private sideMove(y: number): void {
    this.sideSamples.push(new VelocitySample(this.platform.now(), y));
    if (!this.sideDragging && Math.abs(y - this.downY) > TOUCH_SLOP_VP) {
      this.sideDragging = true;
      this.sidePressed = -1;
      this._sideHighlight = -1;
      this.sideLastY = y;
    }
    if (this.sideDragging) {
      this._sideScroll = clampNum(this._sideScroll - (y - this.sideLastY), 0, this.maxSideScroll);
      this.sideLastY = y;
      this.invalidate();
    }
  }

  private sideUp(): void {
    const index = this.sidePressed;
    if (this.sideDragging) {
      this.fling();
    }
    this.endSideTouch();
    if (index >= 0) {
      this.clickSide(index);
    }
  }

  /** 抬手速度（vp/s，向下为正）：取最近 100ms 内的样本首尾 */
  private sideVelocity(): number {
    const s = this.sideSamples;
    if (s.length < 2) {
      return 0;
    }
    const last = s[s.length - 1];
    let first = s[s.length - 2];
    for (let i = s.length - 2; i >= 0; i--) {
      if (last.t - s[i].t > 100) {
        break;
      }
      first = s[i];
    }
    const dt = last.t - first.t;
    if (dt <= 0) {
      return 0;
    }
    return clampNum((last.y - first.y) * 1000 / dt, -MAX_FLING_VP, MAX_FLING_VP);
  }

  /**
   * 惯性滑行：距离与时长按安卓 OverScroller 的样条衰减公式（摩擦 0.015、160dpi），
   * 过程曲线用同指数的缓出近似。不越界、不回弹。
   */
  private fling(): void {
    const vy = this.sideVelocity();
    if (Math.abs(vy) < MIN_FLING_VP) {
      return;
    }
    const friction = 0.015;
    const physical = 9.80665 * 39.37 * 160 * 0.84;
    const decel = Math.log(0.78) / Math.log(0.9);
    const l = Math.log(0.35 * Math.abs(vy) / (friction * physical));
    const duration = 1000 * Math.exp(l / (decel - 1));
    const distance = friction * physical * Math.exp(decel / (decel - 1) * l);
    // 手指往下甩 = 内容往下 = 滚动量减小
    this.flingFrom = this._sideScroll;
    this.flingDistance = vy > 0 ? -distance : distance;
    this.flingDuration = duration;
    this.flingStart = this.platform.now();
    this.scheduleFlingFrame();
  }

  private scheduleFlingFrame(): void {
    this.flingTimer = this.platform.setTimer((): void => this.flingFrame(), 16);
  }

  private flingFrame(): void {
    this.flingTimer = -1;
    const t = Math.min(1, (this.platform.now() - this.flingStart) / this.flingDuration);
    const decel = Math.log(0.78) / Math.log(0.9);
    const p = 1 - Math.pow(1 - t, decel);
    const max = this.maxSideScroll;
    const pos = clampNum(this.flingFrom + this.flingDistance * p, 0, max);
    this._sideScroll = pos;
    this.invalidate();
    const atEdge = (pos <= 0 && this.flingDistance < 0) || (pos >= max && this.flingDistance > 0);
    if (t < 1 && !atEdge) {
      this.scheduleFlingFrame();
    }
  }

  private stopFling(): void {
    this.clearTimer(this.flingTimer);
    this.flingTimer = -1;
  }

  /** 收尾按压；按下格的高亮补足最短可见时长再清 */
  private endSideTouch(): void {
    this.sideTouch = false;
    this.sidePressed = -1;
    this.sidePointerId = -1;
    this.sideSamples = [];
    if (this._sideHighlight >= 0) {
      const left = MIN_HIGHLIGHT_MS - (this.platform.now() - this.sideHighlightAt);
      if (left > 0) {
        this.clearSideHighlightTimer = this.platform.setTimer((): void => {
          this.clearSideHighlightTimer = -1;
          this._sideHighlight = -1;
          this.invalidate();
        }, left);
      } else {
        this._sideHighlight = -1;
      }
    }
    this.invalidate();
  }

  /** 左列第 index 格被点：符号原样上屏，「自定义」格开设置页，读法回调 onSideReading */
  clickSide(index: number): void {
    const l = this.listener;
    if (this.showingReadings) {
      if (index >= 0 && index < this._sideReadings.length && l !== null) {
        l.onSideReading(index);
      }
      return;
    }
    const items = this.sideItems;
    if (index >= 0 && index < items.length) {
      if (l !== null) {
        l.onKeyAction(KeyAction.commit(items[index]), false);
      }
    } else if (this.sideCustomizeOn && index === items.length) {
      if (l !== null) {
        l.onSideCustomize(this.layer === KeyboardLayer.LETTERS);
      }
    }
  }

  // ════════════════ 触摸（安卓 onTouchEvent 的五种动作） ════════════════

  /** 第一根手指落下（ACTION_DOWN） */
  onDown(id: number, x: number, y: number): void {
    if (this.sideTouch) {
      return;
    }
    if (this.sideHit(x, y)) {
      this.startSideTouch(id, y);
      return;
    }
    this.startPress(id, x, y);
  }

  /** 又一根手指落下（ACTION_POINTER_DOWN） */
  onPointerDown(id: number, x: number, y: number): void {
    // 侧栏滚动只跟第一指，其余手指的落下/抬起忽略
    if (this.sideTouch) {
      return;
    }
    // 上一指正处在手势里（气泡选字、空格移光标、退格扩选/连删、长按）时不打断它
    if (this.pressedKey !== null && this.gestureInProgress()) {
      KeyDropStats.global.record(KeyDropReason.SECOND_FINGER_IGNORED);
      return;
    }
    if (this.pressedKey !== null) {
      this.finishPress();
    }
    // 落在左侧符号列：那里不是键（占位空白），按键位找会命中同行最近的数字键、打错字。
    // 侧列滚动只认单指，这根手指忽略
    if (this.sideHit(x, y)) {
      this.activePointerId = -1;
      return;
    }
    this.startPress(id, x, y);
  }

  /** 手指移动（ACTION_MOVE）：points 是此刻所有手指 */
  onMove(points: TouchPoint[]): void {
    if (this.sideTouch) {
      for (const p of points) {
        if (p.id === this.sidePointerId) {
          this.sideMove(p.y);
        }
      }
      return;
    }
    for (const p of points) {
      if (p.id === this.activePointerId) {
        this.movePress(p.x, p.y);
        return;
      }
    }
  }

  /** 非最后一根手指抬起（ACTION_POINTER_UP） */
  onPointerUp(id: number): void {
    if (this.sideTouch) {
      return;
    }
    if (id === this.activePointerId) {
      this.finishPress();
    }
  }

  /** 最后一根手指抬起（ACTION_UP） */
  onUp(id: number): void {
    if (this.sideTouch) {
      this.sideUp();
      return;
    }
    if (id === this.activePointerId) {
      this.finishPress();
    }
    this.activePointerId = -1;
  }

  /** 系统取消（ACTION_CANCEL） */
  onCancel(): void {
    if (this.sideTouch) {
      this.endSideTouch();
      return;
    }
    if (this.pressedKey !== null) {
      KeyDropStats.global.record(KeyDropReason.CANCEL_ACTION);
    }
    this.cancelPress();
    this.activePointerId = -1;
  }

  private gestureInProgress(): boolean {
    return this.popup.isPopupShown || this.swipeShown || this.swipeDownShown || this.spaceSwipeActive ||
      this.backspaceGesture.isEngaged || this.longPressFired;
  }

  private startPress(pointerId: number, x: number, y: number): void {
    this.activePointerId = pointerId;
    this.lastY = y;
    this.downX = x;
    this.downY = y;
    this.swipeShown = false;
    this.swipeArmed = false;
    this.swipeDownShown = false;
    this.swipeDownArmed = false;
    this.optionsAction = null;
    this.longPressFired = false;
    this.spaceSwipeActive = false;
    this.lastStepX = x;
    const bounds = this.findBounds(x, y);
    this.pressedKey = bounds !== null ? bounds.key : null;
    this.pressedRect = bounds !== null ? bounds.rect : null;
    // 高亮立刻改指新键（连击时上一键的延迟清除不会误伤：已撤销）
    this.clearTimer(this.clearHighlightTimer);
    this.clearHighlightTimer = -1;
    this._highlightKey = this.pressedKey;
    this.highlightFrames = 0;
    this.highlightAt = this.platform.now();
    if (bounds !== null) {
      const key = bounds.key;
      this.feedback(key);
      if (this.previewEnabled && !key.isSpecial && key.action.kind === KeyActionKind.TEXT) {
        this.popup.showPreview(bounds.rect, this.displayLabel(key));
      }
      if (key.action.kind === KeyActionKind.BACKSPACE) {
        this.backspaceGesture.down(bounds.rect, x, y, new BubbleBounds(0, this._width, this.popup.minY));
      }
      if (this.popupChars(key).length > 0 || this.hasLongPressAction(key.action)) {
        this.cancelLongPress();
        this.longPressTimer = this.platform.setTimer((): void => this.onLongPress(), this.longPressDelayMs);
      }
    }
    this.invalidate();
  }

  private onLongPress(): void {
    this.longPressTimer = -1;
    const key = this.pressedKey;
    const rect = this.pressedRect;
    if (key === null || rect === null) {
      return;
    }
    const popup = this.popupChars(key);
    if (popup.length > 0) {
      this.popup.dismissPreview();
      // 气泡里显示中英形态，抬手时按**下标**映回布局里的 ASCII 字符再喂引擎
      const shown: string[] = [];
      for (const c of popup.split('')) {
        shown.push(Punct.display(c, this._chinesePunct));
      }
      this.popup.showPopup(rect, shown, key.popupInitialIndex(this._englishMode));
      this.repeatHaptic();
    } else if (this.hasLongPressAction(key.action)) {
      // 功能键长按走独立回调（没有字符气泡可弹）。置位后抬手不补单击，
      // 否则「长按开面板」会连带触发一次「点击切模式」。
      this.longPressFired = true;
      this.repeatHaptic();
      const options: KeyOptions | null = this.listener !== null ? this.listener.longPressOptions(key.action) : null;
      if (options !== null) {
        this.optionsAction = key.action;
        this.optionsInitial = options.selected;
        this.optionsAnchorY = this.lastY;
        this.optionsMoved = false;
        this.popup.dismissPreview();
        this.popup.showMenu(rect, options.labels, options.selected);
      } else if (this.listener !== null) {
        this.listener.onKeyLongPress(key.action);
      }
    }
    this.invalidate();
  }

  private hasLongPressAction(action: KeyAction): boolean {
    return action.kind === KeyActionKind.SWITCH_LANG ||
      (action.kind === KeyActionKind.SPACE && this.spaceLongPressEnabled);
  }

  /** 长按气泡的字符集，字母键是「大写 | 符号 | 小写」，见 KeyDef.popupChars */
  private popupChars(key: KeyDef): string {
    return key.popupChars(this._englishMode);
  }

  private movePress(x: number, y: number): void {
    const key = this.pressedKey;
    if (key === null) {
      return;
    }
    this.lastY = y;
    if (this.popup.isPopupShown) {
      if (this.optionsAction !== null && !this.optionsMoved) {
        if (Math.abs(y - this.optionsAnchorY) < TOUCH_SLOP_VP) {
          return;
        }
        this.optionsMoved = true;
      }
      const before = this.popup.selectedIndex;
      this.popup.updatePopupSelection(x, y);
      if (before !== this.popup.selectedIndex) {
        this.invalidate();
      }
      return;
    }
    const dy = this.downY - y;
    const dx = x - this.downX;

    // 空格横向滑动：移动光标（步进制，进入后不再出空格）
    if (key.action.kind === KeyActionKind.SPACE && this.spaceSwipeEnabled) {
      if (!this.spaceSwipeActive && Math.abs(dx) > this.swipeActivate) {
        this.spaceSwipeActive = true;
        this.cancelLongPress();
        this.popup.dismissAll();
        this.lastStepX = x;
        this.invalidate();
      }
      if (this.spaceSwipeActive) {
        const steps = Math.trunc((x - this.lastStepX) / this.cursorStep);
        if (steps !== 0) {
          if (this.listener !== null) {
            this.listener.onCursorMove(steps);
          }
          this.lastStepX += steps * this.cursorStep;
        }
        return;
      }
    }

    // 退格：点按 / 连删 / 左滑扩选 / 上滑双选项都在 BackspaceGesture 里
    if (key.action.kind === KeyActionKind.BACKSPACE) {
      this.backspaceGesture.move(x, y);
      if (this.backspaceGesture.isEngaged) {
        return;
      }
    }

    // 上滑副字符：往上一动就从键位长出一体式气泡，过阈值副字符变强调色，抬手才上屏——
    // 上滑途中看得见要出什么，滑过头了退回来还能反悔
    const upLabel = this.upLabelOf(key);
    if (this.swipeSymbolsEnabled && upLabel !== null) {
      if (!this.swipeShown && dy > this.swipeActivate && dy > Math.abs(dx)) {
        const rect = this.pressedRect;
        if (rect === null) {
          return;
        }
        this.swipeShown = true;
        this.cancelLongPress();
        this.popup.showSwipeBubble(rect, this.displayLabel(key), upLabel, y);
      }
      if (this.swipeShown) {
        this.popup.moveSwipeBubble(y);
        const armed = dy > this.swipeThreshold;
        if (armed !== this.swipeArmed) {
          this.swipeArmed = armed;
          this.popup.setSwipeArmed(armed);
          if (armed) {
            this.platform.haptic();
          }
        }
        this.invalidate();
        return;
      }
    }
    // 下滑（只有用户在 keymap.toml 里给这个键绑了下滑才有）：过起算距离后进入，过阈值「上膛」，
    // 抬手执行；滑回阈值内再抬手就作罢。没有上滑那样的气泡，靠键帽底部的角标提示
    if (this.swipeSymbolsEnabled && key.downOut !== null) {
      const down = -dy;
      if (!this.swipeDownShown && down > this.swipeActivate && down > Math.abs(dx)) {
        this.swipeDownShown = true;
        this.cancelLongPress();
        this.popup.dismissAll();
        this.invalidate();
      }
      if (this.swipeDownShown) {
        const armed = down > this.swipeThreshold;
        if (armed !== this.swipeDownArmed) {
          this.swipeDownArmed = armed;
          if (armed) {
            this.platform.haptic();
          }
        }
        return;
      }
    }
    // 滑出键位即取消。判据以**按下的键**为准、带键缝一半 + touchSlop 的容差：
    // 此前一出矩形就按「同行最近键」改判，快打时拇指蹭几像素整次点按就丢了（B4）
    const r = this.pressedRect;
    if (r === null) {
      return;
    }
    // 绑了下滑的键：向下漂移不判取消（否则漂过容差就在起算距离之前被取消了）
    if (key.downOut !== null && dy < 0) {
      return;
    }
    if (shouldCancelOnMove(new HitRect(r.left, r.top, r.right, r.bottom), x, y,
      tapMargin(this.keyGap, TOUCH_SLOP_VP), dy, this.swipeThreshold)) {
      KeyDropStats.global.record(KeyDropReason.DRIFT_CANCEL);
      this.cancelPress();
    }
  }

  /** 当前手指抬起（或被下一指顶替）：按本次按压的状态决定发什么 */
  private finishPress(): void {
    const l = this.listener;
    const optAction = this.optionsAction;
    if (optAction !== null) {
      const sel = this.popup.popupSelectedIndex();
      const index = sel !== null && sel !== this.optionsInitial ? sel : null;
      this.optionsAction = null;
      this.cancelPress();
      if (l !== null) {
        l.onLongPressOption(optAction, index);
      }
      return;
    }
    const key = this.pressedKey;
    let swipeOutput: KeyOutput | null = null;
    if (this.swipeArmed && key !== null && key.upOut !== null) {
      swipeOutput = key.upOut;
    } else if (this.swipeDownArmed && key !== null) {
      swipeOutput = key.downOut;
    }
    const swipeChar = this.swipeArmed && swipeOutput === null && key !== null ? key.swipeFor(this._englishMode) : null;
    const selIdx = this.popup.popupSelectedIndex();
    let popupChoice: string | null = null;
    if (selIdx !== null && key !== null) {
      const chars = this.popupChars(key);
      popupChoice = selIdx < chars.length ? chars.charAt(selIdx) : null;
    }
    // 长按触发过、或字符气泡弹出过（含下滑取消）都不补单击
    const skipTap = this.longPressFired || this.popup.isPopupShown;
    // 字符气泡弹着、手指却滑出了气泡（选中项为空）：抬手既不上屏也不补单击——记一笔供诊断
    if (key !== null && this.popup.isPopupShown && popupChoice === null && !this.longPressFired) {
      KeyDropStats.global.record(KeyDropReason.POPUP_CANCEL);
    }
    const wasSpaceSwipe = this.spaceSwipeActive;
    if (key !== null && key.action.kind === KeyActionKind.BACKSPACE) {
      this.backspaceGesture.up();
      this.cancelPress();
      return;
    }
    this.cancelPress();
    const isKeypad = key !== null && key.action.kind === KeyActionKind.KEYPAD;
    if (swipeOutput !== null) {
      this.performOutput(swipeOutput);
      this.resetSingleShift(key);
    } else if (swipeChar !== null && isKeypad) {
      // 九宫格编码键上滑出的是真数字：原样上屏（有编码先顶首选），不能再当编码键
      if (l !== null) {
        l.onKeyAction(KeyAction.commit(swipeChar), false);
      }
    } else if (swipeChar !== null) {
      if (l !== null) {
        l.onKeyAction(this.symbolAction(swipeChar), false);
      }
      this.resetSingleShift(key);
    } else if (wasSpaceSwipe) {
      // 空格滑动移光标：抬手什么都不发
    } else if (popupChoice !== null && isKeypad) {
      // 九宫格编码键的长按气泡（数字、大小写字母）：选中的就是要的那个字，原样上屏
      if (l !== null) {
        l.onKeyAction(KeyAction.commit(popupChoice), false);
      }
    } else if (popupChoice !== null && isUpperCaseChar(popupChoice)) {
      // 大写字母按「Shift + 小写」发：与 ⇧ 单次态走同一条路（直接上屏大写）
      if (l !== null) {
        l.onKeyAction(KeyAction.text(popupChoice.toLowerCase()), true);
      }
      this.resetSingleShift(key);
    } else if (popupChoice !== null) {
      if (l !== null) {
        l.onKeyAction(this.symbolAction(popupChoice), false);
      }
      this.resetSingleShift(key);
    } else if (key !== null && !skipTap) {
      // 编码键带上按下的落点（邻键纠错用），发完作废，免得被下一次不带落点的按键用上
      const touched = l !== null && touchCodeChar(key.action.kind, key.action.value) !== null;
      if (l !== null && touched) {
        l.onKeyTouch(this.downX, this.downY, true);
      }
      this.handleKey(key);
      if (l !== null && touched) {
        l.onKeyTouch(0, 0, false);
      }
    }
  }

  /**
   * 上滑 / 长按气泡选中的符号转动作：ASCII 走引擎（标点转换、配对）；非 ASCII 字面字符
   * （中文模式 j 的右引号 ”）引擎翻不出 VK，直接上屏（有编码时先顶首选）。
   */
  private symbolAction(c: string): KeyAction {
    return symbolActionFor(c, this._chinesePunct);
  }

  /** 执行上滑 / 下滑绑定的输出：字符走原有的符号动作，多字符文本原样上屏，功能交给宿主 */
  private performOutput(o: KeyOutput): void {
    const l = this.listener;
    if (l === null) {
      return;
    }
    switch (o.kind) {
      case KeyOutputKind.CHAR:
        l.onKeyAction(this.symbolAction(o.value), false);
        break;
      case KeyOutputKind.TEXT:
        if (o.value.length === 1) {
          l.onKeyAction(this.symbolAction(o.value), false);
        } else {
          l.onKeyAction(KeyAction.commit(o.value), false);
        }
        break;
      case KeyOutputKind.FUNC:
        l.onKeyFunc(o.value);
        break;
      case KeyOutputKind.TEMPLATE: {
        const text = KeyTemplate.render(o.value, LocalDateTime.fromDate(new Date(this.platform.now())));
        if (text.length > 0) {
          l.onKeyAction(KeyAction.commit(text), false);
        }
        break;
      }
      default:
        l.onKeyPhrase(o.value);
        break;
    }
  }

  /** 按下反馈：震动 + 按键音，各自受开关控制（震动开关在平台层） */
  private feedback(key: KeyDef): void {
    this.platform.haptic();
    if (this.soundEnabled) {
      // 四种键音按键型分发（空格/退格/回车各有音色），与系统键盘一致
      let kind = KeySoundKind.STANDARD;
      if (key.action.kind === KeyActionKind.SPACE) {
        kind = KeySoundKind.SPACEBAR;
      } else if (key.action.kind === KeyActionKind.BACKSPACE) {
        kind = KeySoundKind.DELETE;
      } else if (key.action.kind === KeyActionKind.ENTER) {
        kind = KeySoundKind.RETURN;
      }
      this.platform.keySound(kind);
    }
  }

  private repeatHaptic(): void {
    if (this.pressedKey !== null) {
      this.feedback(this.pressedKey);
    }
  }

  private cancelLongPress(): void {
    this.clearTimer(this.longPressTimer);
    this.longPressTimer = -1;
  }

  private clearTimer(id: number): void {
    if (id >= 0) {
      this.platform.clearTimer(id);
    }
  }

  /**
   * 清手势状态；高亮另按最小可见时长延迟清除（见 highlightKey）。
   * 已满时长的直接清，未满的补足剩余毫秒——快点慢点都恰好亮一下。
   */
  private clearPressed(): void {
    this.pressedKey = null;
    this.pressedRect = null;
    if (this._highlightKey !== null) {
      const shown = this.platform.now() - this.highlightAt;
      if (shown >= MIN_HIGHLIGHT_MS) {
        this.finishHighlight();
      } else {
        this.clearTimer(this.clearHighlightTimer);
        this.clearHighlightTimer = this.platform.setTimer((): void => {
          this.clearHighlightTimer = -1;
          this.finishHighlight();
          this.invalidate();
        }, MIN_HIGHLIGHT_MS - shown);
      }
    }
    this.invalidate();
  }

  /**
   * 结束高亮并自检。记录**实际绘制帧数**而不是时长：标脏了但没轮到重绘，
   * 时长达标而帧数为 0 依然是没有按下效果。帧数 ≥1 才算真的画过。
   */
  private finishHighlight(): void {
    if (this._highlightKey !== null && this.highlightFrames === 0) {
      this.platform.warn(`按下高亮一帧未绘制（${this.platform.now() - this.highlightAt}ms）`);
    }
    this._highlightKey = null;
    this.highlightFrames = 0;
  }

  private cancelPress(): void {
    this.backspaceGesture.cancel();
    this.cancelLongPress();
    this.popup.dismissAll();
    this.clearPressed();
  }

  /**
   * 读屏「双击」第 index 个键（安卓无障碍节点的 ACTION_CLICK）：与手指点按同走 handleKey，
   * 不经气泡、触感与按下高亮（读屏用户没有按下过程）。下标是 keyBounds 的下标。
   */
  a11yClickKey(index: number): boolean {
    if (index < 0 || index >= this.keyBounds.length) {
      return false;
    }
    this.handleKey(this.keyBounds[index].key);
    this.invalidate();
    return true;
  }

  private handleKey(key: KeyDef): void {
    const l = this.listener;
    switch (key.action.kind) {
      case KeyActionKind.SHIFT: {
        if (this.splitMode) {
          if (l !== null && this._splitChar !== null) {
            l.onKeyAction(KeyAction.text(this._splitChar), false);
          }
          return;
        }
        // 中文有编码、方案又没有分隔键（双拼、码表）：⇧ 没有用处，按下去只会把下一个字母
        // 顶成大写直出、打断编码，所以忽略
        if (this._composing && !this._englishMode) {
          return;
        }
        const now = this.platform.now();
        this.autoShifted = false;
        if (this.shiftLocked) {
          this.shiftLocked = false;
          this.shifted = false;
        } else if (this.shifted && now - this.lastShiftTapTime < SHIFT_DOUBLE_TAP_MS) {
          // 双击（300ms 内二连击）→ 大写锁定
          this.shiftLocked = true;
        } else {
          this.shifted = !this.shifted;
        }
        this.lastShiftTapTime = now;
        this.invalidate();
        return;
      }
      case KeyActionKind.SWITCH_SYMBOLS: {
        if (this.layer === KeyboardLayer.LETTERS && this.numberPad9) {
          this.setLayer(KeyboardLayer.NUMBER, KeyboardLayer.LETTERS);
          return;
        }
        if (this.layer === KeyboardLayer.LETTERS) {
          this.setLayer(KeyboardLayer.SYMBOLS);
        } else if (this.layer === KeyboardLayer.SYMBOLS) {
          this.setLayer(KeyboardLayer.LETTERS);
        } else {
          this.setLayer(this.numberReturnLayer);
        }
        return;
      }
      // 九宫页上的「123」：去 123 全键盘数字页（九宫作默认时的互切键，见 LayoutTweaks）
      case KeyActionKind.NUMBER_PAD: {
        if (this.layer === KeyboardLayer.NUMBER) {
          this.setLayer(KeyboardLayer.SYMBOLS);
        } else {
          this.setLayer(KeyboardLayer.NUMBER, this.layer);
        }
        return;
      }
      default: {
        // 逗号句号合一键：英文模式点按改出句点
        const t = key.textFor(this._englishMode);
        const action = t !== null && !key.action.isTextChar(t) ? KeyAction.text(t) : key.action;
        if (l !== null) {
          l.onKeyAction(action, this.shifted || this.shiftLocked);
        }
        this.resetSingleShift(key);
      }
    }
  }

  /** 单次 Shift：出字后自动复位（锁定态保持）；长按气泡选字与点按同一规则 */
  private resetSingleShift(key: KeyDef | null): void {
    if (this.shifted && !this.shiftLocked && key !== null && key.action.kind === KeyActionKind.TEXT) {
      this.shifted = false;
      this.autoShifted = false;
      this.invalidate();
    }
  }
}
