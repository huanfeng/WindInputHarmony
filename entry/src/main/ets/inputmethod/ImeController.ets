// 输入法中枢（移植自安卓 service/WindInputImeService.kt，方法顺序与命名尽量逐个对应）。
//
// 结构同安卓：根布局 = 条区（工具栏 ↔ 候选双态）+ 面板区（键盘 / 文本编辑 / 剪贴板 / 表情 / 符号 /
// 展开候选 / 快捷面板 / 键盘选择，可互换），见 InputRootModel 与 pages/Keyboard。
// 输入链路：键盘视图 → Listener → 本类 → DeferredSession（核心在后台构造，未就绪按键交还宿主）
// → KeyResult.ops 按序执行到输入框；核心的候选 / 状态 / 提示经 UiEvent 推回，改各视图模型。
//
// 与安卓的生命周期对应：
//   onCreate                  ← InputMethodExtensionAbility.onCreate
//   onStartInput              ← InputMethodAbility 'inputStart'（拿到 InputClient）
//   onStartInputView          ← 'keyboardShow'（面板显示）
//   onFinishInputView         ← 'keyboardHide'
//   onFinishInput             ← 'inputStop'
//   onUpdateSelection         ← KeyboardDelegate 'selectionChange'
//   onViewClicked             ← 'selectionChange' 且不是自己的编辑引起的（见 onSelectionChange）
//   onKeyDown / onKeyUp       ← KeyboardDelegate 'keyEvent'
//   onCurrentInputMethodSubtypeChanged ← 'setSubtype'（只认出厂静态子类型，见 parity）
import { inputMethodEngine, InputMethodExtensionContext } from '@kit.IMEKit';
import { inputMethod } from '@kit.IMEKit';
import type { InputMethodSubtype } from '@kit.IMEKit';
import { display } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { ConfigurationConstant, Want } from '@kit.AbilityKit';
import { KeyCode, inputDevice } from '@kit.InputKit';
import type { KeyEvent as InputKeyEvent } from '@ohos.multimodalInput.keyEvent';
import {
  CandidateTooltipInfo, CandidateWindow, createWindCore, EditOp, EngineCommand, InputStatus, KeyResult,
  LeadingReadingInfo, PressKey, SchemaInfo, TextSegment as CoreTextSegment, UiEvent, WindCore, initLogging,
} from 'libwind_harmony.so';
import { DataDirs, prepareDataDirs } from '../core/DataDirs';
import {
  BypassReason, CMD_ENGLISH, CMD_SELECT_SCHEMA, CMD_TOGGLE_PUNCT, DeferredSession,
} from '../core/DeferredSession';
import { UserConfig } from '../core/UserConfig';
import { SchemaEntry } from '../core/SchemaEntry';
import { HiddenSchemas } from '../core/HiddenSchemas';
import { KeyDropReason, KeyDropStats } from '../core/KeyDropStats';
import { suspendsLearning } from '../core/LearningPolicy';
import { ClipboardStore, isSensitiveClipTag } from '../core/ClipboardStore';
import { ClipEntries } from '../core/ClipEntries';
import { ClipImages } from '../core/ClipImages';
import { LinkHost } from '../ipc/LinkHub';
import { receivedLine, receivedToast } from '../settings/sync/ClipSyncModel';
import { SyncClip } from '../settings/sync/SyncModel';
import { hasImage, isSyncedImage, PasteImageSource, writePngClip, writeTextClip } from './SystemClip';
import { RecentStore } from '../core/RecentStore';
import { AssocHold, AssocHoldReason } from '../service/AssocHold';
import { DeleteUndo } from '../service/DeleteUndo';
import {
  anchorAfterDelete, CapsMode, CaretMove, capsAtCursor, caretTarget, isCompositionPlaceholder,
} from '../service/EditorText';
import {
  KeyAction, KeyActionKind, KeyboardDimens, KeyboardLayer, KeyDef, SkinGeometry as LayoutGeometry,
} from '../keyboard/KeyboardLayout';
import { T9_SEPARATOR } from '../keyboard/KeyboardLogic';
import { SYSTEM_SETTINGS_ABILITY, SYSTEM_SETTINGS_BUNDLE, imeSettingsUri } from '../settings/SettingsActivity';
import { ImeChoice, ImeInfo, imeChoices } from './ImeChoices';
import { ENGINE_NOTICE_INFO, engineNotice, Notice, NoticeKind, NoticeQueue } from '../keyboard/NoticeQueue';
import { KeyboardModel } from '../keyboard/KeyboardModel';
import { LayoutRepository } from '../keyboard/LayoutRepository';
import { BOTTOM_SPLIT, LayoutTweaks, NUMBER_PAD9 } from '../keyboard/LayoutTweaks';
import { KeymapRepository } from '../keyboard/keymap/KeymapRepository';
import { KeymapMerge } from '../keyboard/keymap/KeymapMerge';
import { KeymapPresets } from '../keyboard/keymap/KeymapPresets';
import { NumberSideSymbols } from '../keyboard/NumberSideSymbols';
import { T9SideSymbols } from '../keyboard/T9SideSymbols';
import { T9Availability } from '../keyboard/T9Availability';
import { ToolbarItem } from '../keyboard/ToolbarItem';
import { OneHandStrip } from '../keyboard/OneHandStrip';
import { HardwareKeys, HardwareSpecialKey } from '../keyboard/HardwareKeys';
import { KeyVibrator } from '../keyboard/KeyVibrator';
import { Palette } from '../keyboard/Palette';
import { applyPalette, currentPalette } from '../keyboard/PaletteResolve';
import { popupMarginVp } from '../keyboard/KeyPopupState';
import { BarModel } from '../bar/BarModel';
import { BarHaptics } from '../bar/BarHaptics';
import { PopupMenuItem } from '../bar/CandidatePopupModel';
import { SkinStore } from '../skin/SkinStore';
import { SkinGeometry } from '../skin/SkinRuntime';
import { SkinRuntime } from '../skin/SkinRuntime';
import { KeyboardChoices, SchemaLayoutPair } from '../panels/KeyboardChoices';
import { SymbolPagesLoader } from '../panels/SymbolPages';
import { PanelFeedback } from '../panels/PanelUi';
import { TextSegment } from '../keyboard/CandidateText';
import { CandidateText } from '../keyboard/CandidateText';
import {
  EditAction, KeyOptions, QuickPanelTarget, ToolbarAction,
} from './ViewContracts';
import { EditorBridge, Selection } from './EditorBridge';
import { InputRootModel, PanelKind, ROOT_KEY, panelKeepsBar } from './InputRootModel';
import {
  HubBarListener, HubCandidateListener, HubClipboardListener, HubEmojiListener, HubExpandedListener,
  HubKeyboardListener, HubKeyboardSelectListener, HubQuickPanelListener, HubSymbolListener, HubTextEditingListener,
  ImeHub, PanelBackspace,
} from './HubListeners';
import {
  FsClipboardFs, FsFile, FsSkinFs, MobilePaths, PrefsRecent, StatePrefs, parseToml,
} from './PlatformIo';
import { BackspaceGestureListener } from '../keyboard/BackspaceGestureMachine';
import { KeyGeom } from '../keyboard/TouchCode';
import { RpcServer } from '../ipc/RpcServer';
import { flattenConfig } from '../settings/ConfigSnapshot';
import { DesktopCandidateWindow } from '../desktop/DesktopCandidateWindow';
import { DesktopMenuItem } from '../desktop/DesktopCandidateModel';
import { DesktopToolbar } from '../desktop/DesktopToolbar';
import { subtypeIdFor } from '../desktop/SubtypeLogic';
import { ToolbarAnchor, ToolbarStatus, toolbarCells, toolbarItems } from '../desktop/DesktopToolbarLogic';
import { EngineCmds } from '../panels/EngineCmds';
import {
  DESKTOP_DEVICE_TYPE, DesktopFrame, DesktopLook, PAGE_NEXT_TAG, PAGE_PREV_TAG, PageCandidates,
} from '../desktop/DesktopCandidateLogic';
import { TOUCH_SELECT_KEY, TOUCH_SELECT_OFF, touchSelectBindings } from '../keyboard/TouchSelectKeys';
import { suggestionTimeoutMs } from '../bar/BarCore';

const DOMAIN = 0x0057;
const TAG = 'WindIme';

// 与 rust/wind-harmony 的常量一一对应
const OP_COMMIT = 0;
const OP_SET_COMPOSITION = 1;
const OP_DELETE_BACKWARD = 2;
const OP_REPLACE_BACKWARD = 3;
const OP_MOVE_CURSOR = 4;
const KEY_CHAR = 0;
const KEY_SPACE = 1;
const KEY_BACKSPACE = 2;
const KEY_ENTER = 3;
const KEY_KEYPAD = 4;
const SOURCE_TOUCH = 0;
const SOURCE_PHYSICAL = 1;
const UI_CANDIDATES = 0;
const UI_HIDE = 1;
const UI_STATUS = 2;
/** 工具栏拖到的位置（StatePrefs，"x,y" px） */
/** 工具栏拖到的位置：离可用区右下角的距离（vp，「right,bottom」）。旧键 desktop_toolbar_pos 记的是左上角绝对 px，弃用 */
const TOOLBAR_ANCHOR_KEY = 'desktop_toolbar_anchor';
const UI_TOAST = 3;

/** 单手模式：off / left / right；last 记着上次用的那一侧 */
const KEY_ONE_HAND = 'ui.android.one_hand';
const KEY_ONE_HAND_LAST = 'ui.android.one_hand_last';
const KEY_SECOND_CANDIDATE_SWIPE = 'ui.android.second_candidate_swipe';
const KEY_THIRD_CANDIDATE_SWIPE = 'ui.android.third_candidate_swipe';
const KEY_T9_SIDE_READINGS = 'ui.android.t9.side_readings';
/** 用九宫格布局的方案 id 集合（ime_state）：布局按方案记 */
const KEY_T9_SCHEMAS = 't9_schemas';

/** 九宫格「分词」键（键面 @#）空闲时候选栏列出的符号（左栏已有中文标点，这里给其余常用符号） */
const T9_BAR_SYMBOLS: string[] = [
  '@', '#', '*', '&', '%', '/', '_', '-', '+', '=', '$', '~', '^', '\\', '|',
  '(', ')', '[', ']', '{', '}', '<', '>', '《', '》', '【', '】', '·',
];

/** 退格上滑清空时向前 / 向后各取多少字：够一般输入框，超长文档清不干净好过一次读几 MB */
const CLEAR_ALL_MAX = 100000;
/** 光标前文报几个字给核心：联想的下一词表只看 4 个字，留些余量 */
const PRECEDING_CHARS = 32;
/** 退格单删前先读光标前多少字备恢复 */
const UNDO_PEEK_CHARS = 64;
/** 与核心 wind-mobile 的 AUTO_SPACE_PUNCT 一致：这几个标点会触发空格换位 */
const AUTO_SPACE_PUNCT = '.,?!;:';
/** 切方案超过这么久还没完才提示「词库准备中」 */
const SWITCH_HINT_DELAY_MS = 300;
const ENGLISH_SCHEMA_ID = 'english';
const SWITCH_IME_LABEL = '切换输入法';
const ACTION_SWITCH_IME = 'switch_ime';
const ACTION_IME_SETTINGS = 'ime_settings';
const IME_SETTINGS_LABEL = '输入法设置';
/** 英文切回中文时找不到切走前的方案就回出厂默认方案（手机用户绝大多数打全拼） */
const DEFAULT_CHINESE_SCHEMA_ID = 'pinyin';
const KEY_LAST_CHINESE = 'last_chinese_schema';
const KEY_FIRST_PICK_SHOWN = 'first_pick_shown';
/** 不是码表的方案：临时拼音对它们没有意义 */
const NON_CODETABLE_SCHEMAS: string[] = ['pinyin', 'shuangpin', 'english'];
/** 电话框九宫格左列的符号（固定不可配） */
const PHONE_SIDE_SYMBOLS: string[] = ['*', '#', '+', '-', '(', ')', ',', ';'];
/** 每次按键预取的候选条数（性能参数，别随手调大：每条都要跨 N-API 再测一次字宽） */
const CANDIDATE_PREFETCH = 24;
/** 续取的步长 */
const CANDIDATE_CHUNK = 60;
/** 核心单次拉取的硬上限（candidate_pull::MAX_WINDOW） */
const CANDIDATE_WINDOW_MAX = 200;
/** 自己的编辑之后多久内的光标回报算「自己引起的」，不当作用户点了输入框 */
const OWN_EDIT_SETTLE_MS = 400;
const DEFAULT_SCHEMA_FOR_CORE = 'pinyin';

/** 方案卡片的种类：候选一变只收候选菜单，方案卡片不收（安卓里是两个字段） */
enum PopupOwner {
  NONE = 0,
  CANDIDATE = 1,
  SCHEMA = 2,
}

/** 皮肤几何 → 键盘尺寸用的几何（KeyboardLayout 里的最小同形类，字段一一对应） */
function toLayoutGeometry(g: SkinGeometry): LayoutGeometry {
  const o = new LayoutGeometry();
  o.keyGapHalfDp = g.keyGapHalfDp;
  o.edgePadDp = g.edgePadDp;
  o.keyRadiusDp = g.keyRadiusDp;
  o.keyHeightDp = g.keyHeightDp;
  o.rowGapDp = g.rowGapDp;
  o.padTopDp = g.padTopDp;
  o.swipeActivateDp = g.swipeActivateDp;
  o.swipeThresholdDp = g.swipeThresholdDp;
  o.cursorStepDp = g.cursorStepDp;
  o.barPreeditDp = g.barPreeditDp;
  o.barMainRowDp = g.barMainRowDp;
  o.labelScale = g.labelScale;
  o.rowGapFixed = g.rowGapFixed;
  return o;
}

function sameGeometry(a: LayoutGeometry, b: LayoutGeometry): boolean {
  return a.keyGapHalfDp === b.keyGapHalfDp && a.edgePadDp === b.edgePadDp && a.keyRadiusDp === b.keyRadiusDp &&
    a.keyHeightDp === b.keyHeightDp && a.rowGapDp === b.rowGapDp && a.padTopDp === b.padTopDp &&
    a.swipeActivateDp === b.swipeActivateDp && a.swipeThresholdDp === b.swipeThresholdDp &&
    a.cursorStepDp === b.cursorStepDp && a.barPreeditDp === b.barPreeditDp && a.barMainRowDp === b.barMainRowDp &&
    a.labelScale === b.labelScale && a.rowGapFixed === b.rowGapFixed;
}

function toEntries(list: SchemaInfo[]): SchemaEntry[] {
  const out: SchemaEntry[] = [];
  for (let i = 0; i < list.length; i++) {
    out.push(new SchemaEntry(i, list[i].id, list[i].name, list[i].iconLabel, list[i].active));
  }
  return out;
}

function coreSegments(src: CoreTextSegment[][] | undefined, size: number): TextSegment[][] {
  const out: TextSegment[][] = [];
  if (src === undefined) {
    return out;
  }
  for (let i = 0; i < src.length && i < size; i++) {
    const row: TextSegment[] = [];
    for (const s of src[i]) {
      row.push(new TextSegment(s.text, s.role === undefined ? null : s.role));
    }
    out.push(row);
  }
  return out;
}

function isPasswordPattern(p: number): boolean {
  return p === inputMethodEngine.PATTERN_PASSWORD || p === inputMethodEngine.PATTERN_PASSWORD_NUMBER ||
    p === inputMethodEngine.PATTERN_PASSWORD_SCREEN_LOCK || p === inputMethodEngine.PATTERN_NEW_PASSWORD;
}

/** 文本密码框（安卓 isPasswordField：TYPE_CLASS_TEXT 的密码变体）；数字密码框走数字层、不算直出 */
function isTextPasswordPattern(p: number): boolean {
  return p === inputMethodEngine.PATTERN_PASSWORD || p === inputMethodEngine.PATTERN_PASSWORD_SCREEN_LOCK ||
    p === inputMethodEngine.PATTERN_NEW_PASSWORD;
}

/** 安卓 TYPE_CLASS_NUMBER / PHONE / DATETIME：初始切数字层 */
function isNumericPattern(p: number): boolean {
  return p === inputMethodEngine.PATTERN_NUMBER || p === inputMethodEngine.PATTERN_PHONE ||
    p === inputMethodEngine.PATTERN_DATETIME || p === inputMethodEngine.PATTERN_PASSWORD_NUMBER ||
    p === inputMethodEngine.PATTERN_NUMBER_DECIMAL || p === inputMethodEngine.PATTERN_ONE_TIME_CODE_NUMBER;
}

/** 安卓 noAutoCapField：网址、邮箱、密码、非文本类不自动大写 */
function noAutoCapPattern(p: number): boolean {
  return p === inputMethodEngine.PATTERN_URI || p === inputMethodEngine.PATTERN_EMAIL || isPasswordPattern(p) ||
    isNumericPattern(p);
}

/** 回车是否执行编辑器动作（而非换行）：标签与行为共用这一个判据 */
function enterPerformsAction(t: number): boolean {
  return t === inputMethodEngine.ENTER_KEY_TYPE_GO || t === inputMethodEngine.ENTER_KEY_TYPE_SEARCH ||
    t === inputMethodEngine.ENTER_KEY_TYPE_SEND || t === inputMethodEngine.ENTER_KEY_TYPE_NEXT ||
    t === inputMethodEngine.ENTER_KEY_TYPE_DONE || t === inputMethodEngine.ENTER_KEY_TYPE_PREVIOUS;
}

/** 回车键动作标签；null = 显示默认换行图标（安卓 enterActionLabel） */
function enterActionLabel(t: number): string | null {
  switch (t) {
    case inputMethodEngine.ENTER_KEY_TYPE_GO:
      return '前往';
    case inputMethodEngine.ENTER_KEY_TYPE_SEARCH:
      return '搜索';
    case inputMethodEngine.ENTER_KEY_TYPE_SEND:
      return '发送';
    case inputMethodEngine.ENTER_KEY_TYPE_NEXT:
      return '下一项';
    case inputMethodEngine.ENTER_KEY_TYPE_DONE:
      return '完成';
    case inputMethodEngine.ENTER_KEY_TYPE_PREVIOUS:
      return '上一项';
    default:
      return null;
  }
}

export class ImeController implements ImeHub {
  private static instance: ImeController | null = null;

  private context: InputMethodExtensionContext | null = null;
  private ability: inputMethodEngine.InputMethodAbility = inputMethodEngine.getInputMethodAbility();
  private delegate: inputMethodEngine.KeyboardDelegate = inputMethodEngine.getKeyboardDelegate();
  private panel: inputMethodEngine.Panel | null = null;
  private panelCreating: boolean = false;
  private extContext: InputMethodExtensionContext | null = null;
  /**
   * 电脑形态（鸿蒙 PC / 二合一）的候选窗；手机、平板上为 null。实体键盘打字时（desktopTyping）收起软键盘、
   * 组字在光标旁的候选窗里显示；离开输入框后复位，下个输入框照常弹软键盘，再按实体键又收起。
   */
  private desktopWindow: DesktopCandidateWindow | null = null;
  private desktopTyping: boolean = false;
  /** 电脑形态的工具栏（STATUS_BAR 面板）；手机、平板上为 null */
  private desktopToolbar: DesktopToolbar | null = null;
  /** 候选窗当前页首的绝对下标（鼠标点选：页内序号 + 它） */
  private desktopPageOffset: number = 0;
  /** 右键菜单针对的候选（绝对下标）；-1 = 无 */
  private desktopMenuIndex: number = -1;
  /** 候选窗外观读的引擎配置（电脑版同名键）：开始实体键盘打字时从核心取一次，设置页改了下次打字生效 */
  private desktopCfg: Map<string, Object> = new Map<string, Object>();
  private kbController: inputMethodEngine.KeyboardController | null = null;
  readonly editor: EditorBridge = new EditorBridge();
  private session: DeferredSession;
  /** 设置 App 的请求经它转到本进程的核心与沙箱（docs/ipc.md） */
  private rpcServer: RpcServer | null = null;

  /** 密码等敏感场景：绕过会话直输 */
  private directInput: boolean = false;
  /** 文本编辑面板的选择模式（方向键扩选） */
  private selecting: boolean = false;
  /** 选择模式的锚点（绝对偏移） */
  private selAnchor: number = -1;
  /** 引擎侧是否有未上屏的编码 */
  private composing: boolean = false;
  /** 退格滑动手势开关：键盘与各面板的退格键共用 */
  private backspaceSwipeOn: boolean = true;
  /** 长按起始延迟：键盘长按与各退格键连删共用 */
  private longPressDelayMs: number = 300;
  private clipSuggestionEnabled: boolean = true;
  private autoCapEnabled: boolean = true;
  /** 编码是否同时写进宿主组合区（ui.android.inline_preedit，默认关） */
  private inlinePreedit: boolean = false;
  /** 当前方案短称（只用于显示） */
  private modeLabel: string = '中';
  /** 引擎当前直接输入英文（中英键的判据，见安卓注释：不能用 chineseMode / modeLabel） */
  private latinInput: boolean = false;
  private lastStatus: InputStatus | null = null;

  private dirs: DataDirs | null = null;
  private paths: MobilePaths | null = null;
  private userConfig: UserConfig | null = null;
  private layoutRepository: LayoutRepository | null = null;
  private keymapRepository: KeymapRepository | null = null;
  private skinStore: SkinStore | null = null;
  private clipboardStore: ClipboardStore | null = null;
  recentEmojiStore: RecentStore | null = null;
  recentSymbolStore: RecentStore | null = null;
  private symbolPages: SymbolPagesLoader | null = null;
  private statePrefs: StatePrefs | null = null;
  private onboardingPrefs: StatePrefs | null = null;

  /** 根布局模型：面板页经 AppStorage 取 */
  readonly root: InputRootModel;
  readonly keyboardListener: HubKeyboardListener = new HubKeyboardListener(this);
  readonly barListener: HubBarListener = new HubBarListener(this);
  readonly candidateListener: HubCandidateListener = new HubCandidateListener(this);
  readonly clipboardListener: HubClipboardListener = new HubClipboardListener(this);
  readonly emojiListener: HubEmojiListener = new HubEmojiListener(this);
  readonly expandedListener: HubExpandedListener = new HubExpandedListener(this);
  readonly quickListener: HubQuickPanelListener = new HubQuickPanelListener(this);
  readonly editListener: HubTextEditingListener = new HubTextEditingListener(this);
  readonly symbolListener: HubSymbolListener = new HubSymbolListener(this);
  readonly selectListener: HubKeyboardSelectListener = new HubKeyboardSelectListener(this);

  /** 已从核心取到的候选（绝对下标即列表下标） */
  private loadedCandidates: string[] = [];
  private loadedComments: string[] = [];
  private loadedSegments: TextSegment[][] = [];
  private candidateTotal: number = 0;

  /** 接了物理键盘、且系统不要软键盘：只在打字中露出条区 */
  private hardKeyboardOnly: boolean = false;
  /** 被引擎吃掉的按下键码：对应的抬起也要吃掉 */
  private consumedHardKeys: Set<number> = new Set<number>();
  /** 正按着的物理键（鸿蒙按键事件没有 repeatCount：按着又来一次按下即重复） */
  private downHardKeys: Set<number> = new Set<number>();
  /** 宿主组合区里是否挂着我们写进去的内联编码 */
  private hasInlineComposition: boolean = false;
  /** 退格下滑恢复用：最近一次输入框里的删除 */
  private deleteUndo: DeleteUndo = new DeleteUndo();
  /** 引擎这一批编辑往输入框里写过字：退格单删期间出现就不记那次删除 */
  private wroteText: boolean = false;
  /** 退格左滑扩选时选中的文字（鸿蒙读不到选区文字，建选区前先记下） */
  private swipeSelected: string = '';

  /** 上次下发给核心的九宫格开关 */
  private t9Requested: boolean = false;
  /** 字母层此刻画的是不是九宫格 */
  private t9Layout: boolean = false;
  private schemeTypes: Map<string, string | null> = new Map<string, string | null>();
  private t9Readings: LeadingReadingInfo[] = [];

  private popupOwner: PopupOwner = PopupOwner.NONE;
  private assocHold: AssocHold;
  private switchHintTimer: number = -1;

  /** 符号页开着时条区候选行放最近用过的符号 */
  private symbolHistoryInBar: boolean = false;
  /** 候选栏正摆着九宫格「分词」键列出的符号 */
  private t9SymbolsInBar: boolean = false;

  /** 输入框要求的无痕（密码框），每个框重算 */
  private fieldSuspendsLearning: boolean = false;
  /** 用户在快捷面板手动开的无痕：只活在本次键盘服务里、不落盘 */
  private manualIncognito: boolean = false;

  /** 面板此刻是否显示（安卓 isInputViewShown） */
  private inputViewShown: boolean = false;
  private enterKeyType: number = inputMethodEngine.ENTER_KEY_TYPE_UNSPECIFIED;
  private inputPattern: number = inputMethodEngine.PATTERN_TEXT;
  private capsMode: CapsMode = CapsMode.NONE;
  private density: number = 1;
  private appliedPanelKey: string = '';

  /** 系统 Toast 的出口：面板页挂上（UIContext 的 promptAction）。键盘开着时不走它，见 notice() */
  toastSink: ((text: string) => void) | null = null;
  private notices: NoticeQueue = new NoticeQueue();
  private noticeTimer: number = -1;

  // off(...) 必须传回同一个函数对象，回调都存成字段
  private onStartCb = (kb: inputMethodEngine.KeyboardController, client: inputMethodEngine.InputClient): void => {
    this.onStartInput(kb, client);
  };
  private onStopCb = (): void => {
    this.onFinishInput();
  };
  private onShowCb = (): void => {
    // 电脑形态实体键盘打字中：面板是候选窗，不按软键盘处理
    if (this.desktopTyping) {
      return;
    }
    // 电脑形态接着实体键盘（见 onStartInput）：inputStart 时没切成（如键盘页刚好在加载），这里再试
    if (this.desktopWindow !== null && this.desktopWindow.ready && this.hasPhysicalKeyboard()) {
      this.enterDesktopTyping();
      if (this.desktopTyping) {
        return;
      }
    }
    // 键盘已显示时又来 keyboardShow = 用户点了输入框（实测：点已聚焦的框只来 editorAttribute + keyboardShow）。
    // 安卓这一下是 onViewClicked → abandonComposition：编码是相对点之前的光标积累的，点了就作废。
    // 宿主清空文本（编码不在宿主里，文本没变）时连 selectionChange / textChange 都没有，只剩这条信号
    if (this.inputViewShown && this.composing) {
      this.abandonComposition();
    }
    this.onStartInputView();
  };
  private onHideCb = (): void => {
    this.onFinishInputView();
  };
  private onCursorCb = (x: number, y: number, height: number): void => {
    if (this.desktopWindow !== null) {
      this.desktopWindow.setCursor(x, y, height);
    }
  };
  private onSelectionCb = (oldBegin: number, oldEnd: number, newBegin: number, newEnd: number): void => {
    this.onUpdateSelection(oldBegin, oldEnd, newBegin, newEnd);
  };
  private onKeyEventCb = (event: InputKeyEvent): boolean => this.onHardKeyEvent(event);
  private onTextChangeCb = (text: string): void => {
    this.onTextChange(text);
  };
  private onAttrCb = (attr: inputMethodEngine.EditorAttribute): void => {
    this.applyEditorAttribute(attr);
    this.applyEditorScene();
  };
  private onSubtypeCb = (subtype: InputMethodSubtype): void => {
    this.onSubtypeSelected(subtype.id);
  };
  private onClipCb = (): void => {
    this.readSystemClip();
  };

  static get(): ImeController {
    if (ImeController.instance === null) {
      ImeController.instance = new ImeController();
    }
    return ImeController.instance;
  }

  private constructor() {
    this.root = new InputRootModel(new KeyboardModel(currentPalette()), new BarModel());
    this.assocHold = new AssocHold((hold: boolean): void => this.session.assocHold(hold));
    this.session = new DeferredSession({
      create: (): Promise<WindCore> => this.createCore(),
      onReady: (core: WindCore): void => this.onCoreReady(core),
      onBusyChanged: (busy: boolean): void => this.onBusyChanged(busy),
      onBypass: (reason: BypassReason): void => {
        KeyDropStats.global.record(KeyDropReason.CORE_BUSY_BYPASS,
          reason === BypassReason.NOT_READY ? '核心未就绪' : '核心忙');
      },
      deliver: (result: KeyResult): void => this.applyEdits(result.ops),
      onError: (what: string, err: Error): void => {
        hilog.error(DOMAIN, TAG, '%{public}s 失败：%{public}s', what, err.message);
      },
    });
  }

  // ── 生命周期 ──────────────────────────────────────────────────

  onCreate(context: InputMethodExtensionContext): void {
    this.context = context;
    initLogging('info');
    const files = context.filesDir;
    // 路径先算好（不拷数据）：出厂数据拷出与核心构造一起在后台做，留在这里会拖过输入分发超时
    const dirs: DataDirs = { dataDir: files + '/data', userRoot: files + '/user', localRoot: files + '/local' };
    this.dirs = dirs;
    const paths = new MobilePaths(dirs);
    this.paths = paths;
    try {
      paths.ensureCreated();
    } catch (e) {
      hilog.warn(DOMAIN, TAG, '建 mobile 目录失败：%{public}s', (e as Error).message);
    }
    const log = (m: string): void => {
      hilog.warn(DOMAIN, TAG, '%{public}s', m);
    };
    this.userConfig = new UserConfig(new FsFile(paths.keyboardConfigFile), parseToml, log);
    this.layoutRepository = new LayoutRepository((rel: string) => paths.resolveDataFile(rel), parseToml, log);
    this.keymapRepository = new KeymapRepository(new FsFile(paths.keymapFile), parseToml, log,
      new FsFile(paths.keymapEditorFile), () => {
        const rel = KeymapPresets.fileFor(this.cfgString(KeymapPresets.SETTING_KEY, KeymapPresets.DEFAULT));
        return rel === null ? null : paths.resolveDataFile(rel);
      });
    this.skinStore = new SkinStore(new FsSkinFs(), parseToml, paths.builtinSkinsDir, paths.userSkinsDir,
      paths.skinPrefsFile);
    this.symbolPages = new SymbolPagesLoader((rel: string) => paths.resolveDataFile(rel), parseToml, log);
    this.statePrefs = new StatePrefs(context, 'ime_state');
    this.onboardingPrefs = new StatePrefs(context, 'ime_onboarding');
    this.recentEmojiStore = new RecentStore(new PrefsRecent(context, 'recent_emoji'));
    this.recentSymbolStore = new RecentStore(new PrefsRecent(context, 'recent_symbol'));
    this.clipboardStore = new ClipboardStore(files + '/' + ClipboardStore.FILE_NAME, new FsClipboardFs());
    this.clipboardStore.load();
    this.clipboardStore.onNewClip = (text: string): void => {
      if (!this.directInput && this.clipSuggestionEnabled) {
        this.root.bar.showClipSuggestion(text);
      }
    };
    this.clipboardStore.onCopied = (text: string, sensitive: boolean): void =>
      this.rpcServer?.link.onLocalCopy(text, sensitive);
    this.clipboardStore.imagesOn = (): boolean => {
      const c = this.linkSettings();
      return c.enabled && c.images;
    };
    this.clipboardStore.imageMaxMb = (): number => this.linkSettings().imageMaxMb;
    this.clipboardStore.onImageCopied = (png: Uint8Array): void => this.rpcServer?.link.onLocalImage(png);
    this.clipboardStore.onImageNotice = (text: string): void => this.notice(NoticeKind.PROBLEM, text);
    this.startClipboardWatch();

    // 触感：视图只调钩子，振动器挂在这里
    BarHaptics.tap = (): void => KeyVibrator.tap();
    BarHaptics.longPress = (): void => KeyVibrator.tap();
    PanelFeedback.tap = (): void => KeyVibrator.tap();

    this.setupRoot();
    AppStorage.setOrCreate<InputRootModel>(ROOT_KEY, this.root);
    this.session.start();
    this.rpcServer = new RpcServer(this.session, dirs, files, context, this.linkHost());
    this.rpcServer.start();
    this.root.bar.setPreparing(true);
    this.createPanel(context);
    if ((deviceInfo.deviceType ?? '') === DESKTOP_DEVICE_TYPE) {
      // 候选窗不另建面板（同时只能有一个软键盘类面板），复用软键盘面板切 FLAG_CANDIDATE
      this.desktopWindow = new DesktopCandidateWindow();
      this.desktopToolbar = new DesktopToolbar(this.savedToolbarAnchor(), (a: ToolbarAnchor): void => {
        if (this.statePrefs !== null) {
          this.statePrefs.putString(TOOLBAR_ANCHOR_KEY, `${a.right},${a.bottom}`);
        }
      });
      this.delegate.on('cursorContextChange', this.onCursorCb);
    }
    this.ability.on('inputStart', this.onStartCb);
    this.ability.on('inputStop', this.onStopCb);
    this.ability.on('keyboardShow', this.onShowCb);
    this.ability.on('keyboardHide', this.onHideCb);
    this.ability.on('setSubtype', this.onSubtypeCb);
    this.delegate.on('selectionChange', this.onSelectionCb);
    this.delegate.on('keyEvent', this.onKeyEventCb);
    this.delegate.on('textChange', this.onTextChangeCb);
    this.delegate.on('editorAttributeChanged', this.onAttrCb);
  }

  onDestroy(): void {
    if (this.rpcServer !== null) {
      this.rpcServer.stop();
      this.rpcServer = null;
    }
    this.ability.off('inputStart', this.onStartCb);
    this.ability.off('inputStop', this.onStopCb);
    this.ability.off('keyboardShow', this.onShowCb);
    this.ability.off('keyboardHide', this.onHideCb);
    this.ability.off('setSubtype', this.onSubtypeCb);
    this.delegate.off('selectionChange', this.onSelectionCb);
    this.delegate.off('keyEvent', this.onKeyEventCb);
    this.delegate.off('textChange', this.onTextChangeCb);
    this.delegate.off('editorAttributeChanged', this.onAttrCb);
    if (this.desktopWindow !== null) {
      this.delegate.off('cursorContextChange', this.onCursorCb);
      this.desktopWindow.attach(null);
      this.desktopWindow = null;
    }
    if (this.desktopToolbar !== null) {
      this.desktopToolbar.destroy(this.ability);
      this.desktopToolbar = null;
    }
    this.stopClipboardWatch();
    this.root.bar.dispose();
    if (this.panel !== null) {
      this.ability.destroyPanel(this.panel);
      this.panel = null;
    }
  }

  /** 出厂数据拷出 + 核心构造，都不在 onCreate 的同步路径上（安卓 AssetsInstaller + DeferredSession） */
  private createCore(): Promise<WindCore> {
    return new Promise<DataDirs>((resolve: (d: DataDirs) => void, reject: (e: Error) => void): void => {
      // 让出这一轮事件循环：面板先建出来、首帧先画，拷数据再占线程
      setTimeout((): void => {
        try {
          resolve(prepareDataDirs(this.context as InputMethodExtensionContext));
        } catch (e) {
          reject(e as Error);
        }
      }, 0);
    }).then((dirs: DataDirs): Promise<WindCore> => {
      // 首装时 data/ 刚拷出：布局、符号页缓存按文件戳自己会发现，这里不用清
      return createWindCore(dirs.dataDir, dirs.userRoot, dirs.localRoot, DEFAULT_SCHEMA_FOR_CORE,
        (ev: UiEvent): void => this.onUiEvent(ev));
    });
  }

  private onCoreReady(core: WindCore): void {
    // 就绪时若已在输入，补一次焦点，否则引擎收不到当前会话
    if (this.editor.connected) {
      core.focusGained();
      this.reportPrecedingText();
    }
    this.root.bar.setPreparing(false);
    this.refreshSchemaKeys();
    // 电脑形态：进程刚起时工具栏可能已按空配置（全部格）显示过，核心就绪后按真配置重刷
    if (this.desktopToolbar !== null) {
      this.refreshDesktopConfig();
      this.refreshToolbar();
    }
    if (this.inputViewShown) {
      this.maybeShowFirstRunPicker();
    }
  }

  /**
   * 切方案时核心可能在现编词库：期间与未就绪同样提示，做完重读方案。
   * 有缓存的切换只要几毫秒，过 300ms 还没完才提示，免得每切一次闪一下。
   */
  private onBusyChanged(busy: boolean): void {
    if (busy) {
      this.clearSwitchHint();
      this.switchHintTimer = setTimeout((): void => {
        this.switchHintTimer = -1;
        this.root.bar.setPreparing(true);
      }, SWITCH_HINT_DELAY_MS);
    } else {
      this.clearSwitchHint();
      this.root.bar.setPreparing(false);
      this.refreshSchemaKeys();
      this.syncSubtype();
      this.root.quick.refresh();
      this.root.select.refresh();
    }
  }

  private clearSwitchHint(): void {
    if (this.switchHintTimer >= 0) {
      clearTimeout(this.switchHintTimer);
      this.switchHintTimer = -1;
    }
  }

  private cfgString(key: string, def: string): string {
    return this.userConfig === null ? def : this.userConfig.getString(key, def);
  }

  private cfgBool(key: string, def: boolean): boolean {
    return this.userConfig === null ? def : this.userConfig.getBoolean(key, def);
  }

  private cfgInt(key: string, def: number): number {
    return this.userConfig === null ? def : this.userConfig.getInt(key, def);
  }

  private cfgRaw(key: string): string | null {
    if (this.userConfig === null) {
      return null;
    }
    const v = this.userConfig.readAll().get(key);
    return typeof v === 'string' ? v as string : null;
  }

  // ── 根布局（安卓 onCreateInputView）─────────────────────────────

  /** 首次建根布局：模型的布局来源、调色板、几何 */
  private setupRoot(): void {
    this.activateSkin();
    this.applyKeyboardDimens();
    const kb = this.root.keyboard;
    this.wireKeyboard(kb);
    this.applyPaletteToModels();
    this.root.popupMarginVp = popupMarginVp(this.root.bar.totalHeight);
  }

  private wireKeyboard(kb: KeyboardModel): void {
    kb.listener = this.keyboardListener;
    // 键位在接上监听之前就排好了，补报一次
    this.session.setKeyGeometry(kb.codeKeyGeometry());
    kb.layoutProvider = (layer: KeyboardLayer): KeyDef[][] => this.layoutFor(layer);
    kb.addRedraw((): void => this.checkPanelSize());
  }

  /** 安卓 layoutProvider：九宫格代替字母层；否则 布局 → 底行改写 → 键位覆盖 → 候选滑动 */
  private layoutFor(layer: KeyboardLayer): KeyDef[][] {
    const repo = this.layoutRepository;
    if (repo === null) {
      return [];
    }
    if (layer === KeyboardLayer.LETTERS && this.t9Layout) {
      return repo.t9Rows();
    }
    const tweaked = LayoutTweaks.apply(repo.rows(layer), layer,
      this.cfgString('ui.android.bottom_row', BOTTOM_SPLIT), this.cfgString('ui.android.number_page', NUMBER_PAD9));
    const merged = this.keymapRepository === null ? tweaked : this.keymapRepository.apply(tweaked, layer);
    const space = this.cfgBool(KEY_SECOND_CANDIDATE_SWIPE, false);
    const lang = this.cfgBool(KEY_THIRD_CANDIDATE_SWIPE, false);
    if (layer !== KeyboardLayer.NUMBER && (space || lang)) {
      return KeymapMerge.fillCandidateSwipes(merged, space, lang);
    }
    return merged;
  }

  private activateSkin(): boolean {
    if (this.skinStore === null) {
      return false;
    }
    const before = SkinRuntime.active;
    try {
      this.skinStore.activate();
    } catch (e) {
      hilog.warn(DOMAIN, TAG, '皮肤载入失败：%{public}s', (e as Error).message);
    }
    return before !== SkinRuntime.active;
  }

  /** 皮肤几何 + 用户调的旋钮 */
  private effectiveGeometry(): SkinGeometry {
    if (this.skinStore === null) {
      return SkinRuntime.active.geometry;
    }
    return this.skinStore.geometryAdjust().applyTo(SkinRuntime.active.geometry);
  }

  private isPortrait(): boolean {
    try {
      const d = display.getDefaultDisplaySync();
      this.density = d.densityPixels;
      this.root.screenWidthVp = d.width / d.densityPixels;
      return d.height >= d.width;
    } catch (e) {
      return true;
    }
  }

  /** 设置里当前方向对应的键行高（vp） */
  private configuredRowHeightDp(): number {
    return this.isPortrait() ? this.cfgInt('ui.android.row_height_portrait', 60) :
      this.cfgInt('ui.android.row_height_landscape', 44);
  }

  /** 条区两段高度（编码行, 候选行）；编码写进输入框时不要编码行 */
  private barDims(): number[] {
    return this.cfgBool('ui.android.inline_preedit', false) ? [0, 42] : [19, 38];
  }

  /** 横竖屏独立键高 + 皮肤几何 + 条区高度。@return 有没有变（变了键盘模型要重建） */
  private applyKeyboardDimens(): boolean {
    const row = this.configuredRowHeightDp();
    const geom = toLayoutGeometry(this.effectiveGeometry());
    const bar = this.barDims();
    const changed = row !== KeyboardDimens.rowHeightDp || !sameGeometry(geom, KeyboardDimens.geometry) ||
      bar[0] !== KeyboardDimens.barPreeditDp || bar[1] !== KeyboardDimens.barMainRowDp;
    KeyboardDimens.rowHeightDp = row;
    KeyboardDimens.geometry = geom;
    KeyboardDimens.barPreeditDp = bar[0];
    KeyboardDimens.barMainRowDp = bar[1];
    this.root.bar.preeditHeight = bar[0];
    this.root.bar.mainRowHeight = bar[1];
    return changed;
  }

  private systemNight(): boolean {
    if (this.context === null) {
      return false;
    }
    return this.context.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
  }

  private applyPaletteToModels(): void {
    const p: Palette = applyPalette(this.cfgString('ui.android.theme', 'system'), this.systemNight());
    const r = this.root;
    r.keyboard.palette = p;
    r.bar.setPalette(p);
    r.quick.palette = p;
    r.select.palette = p;
    r.expanded.palette = p;
    r.symbol.palette = p;
    r.emoji.palette = p;
    r.clip.palette = p;
    r.edit.palette = p;
    r.background = p.background;
  }

  /**
   * 弹键盘时核对配置：键行高 / 皮肤几何 / 条区高度变了就重建键盘模型（字号倍率等在构造时取），
   * 配色变了换调色板（安卓整个输入视图重建，这里改模型即可）。
   */
  private refreshViewsFromConfig(): void {
    const skinChanged = this.activateSkin();
    const dimsChanged = this.applyKeyboardDimens();
    if (dimsChanged || skinChanged) {
      const old = this.root.keyboard;
      old.listener = null;
      const kb = new KeyboardModel(currentPalette());
      this.wireKeyboard(kb);
      this.root.keyboard = kb;
      this.root.epoch++;
    }
    this.applyPaletteToModels();
    this.root.popupMarginVp = popupMarginVp(this.root.bar.totalHeight);
  }

  // ── 面板窗口 ──────────────────────────────────────────────────

  /**
   * 建软键盘面板。失败（实测：鸿蒙电脑模拟器上输入法处于「基础模式」时，任何面板类型 / 标志都报
   * code 1）不放弃：每次开始输入时面板仍缺就再建一次（ensurePanel，切到完整体验模式后即可恢复），
   * 同时只有一个请求在途。面板缺失期间物理键原样交给应用（hardKeyToEngine）。
   */
  private createPanel(context: InputMethodExtensionContext): void {
    this.extContext = context;
    if (this.panelCreating || this.panel !== null) {
      return;
    }
    this.panelCreating = true;
    const info: inputMethodEngine.PanelInfo = {
      type: inputMethodEngine.PanelType.SOFT_KEYBOARD,
      flag: inputMethodEngine.PanelFlag.FLG_FIXED,
    };
    this.ability.createPanel(context, info).then((panel: inputMethodEngine.Panel) => {
      this.panelCreating = false;
      this.panel = panel;
      hilog.info(DOMAIN, TAG, '键盘面板已创建');
      if (this.desktopWindow !== null) {
        this.desktopWindow.attach(panel);
      }
      this.checkPanelSize();
      // 工具栏面板（STATUS_BAR）在键盘面板建好之后建：同时建只成一个
      if (this.desktopToolbar !== null) {
        this.desktopToolbar.create(this.ability, context);
      }
      return panel.setUiContent('pages/Keyboard');
    }).catch((e: BusinessError) => {
      this.panelCreating = false;
      hilog.error(DOMAIN, TAG, '创建键盘面板失败：%{public}d %{public}s', e.code, e.message);
    });
  }

  /** 面板缺失（先前创建失败）时补建 */
  private ensurePanel(): void {
    if (this.panel === null && this.extContext !== null) {
      this.createPanel(this.extContext);
    }
  }

  /**
   * 面板尺寸：总高 = 顶部透明余量 + 条区 + 面板区 + 底部留空。余量用 EnhancedPanelRect 的 avoidY
   * 让宿主只避让真正的键盘区，inputRegion 只含键盘区，余量区的触摸穿透给宿主（architecture.md §3）。
   * 只在尺寸变了时下发。
   */
  private checkPanelSize(): void {
    const panel = this.panel;
    // 候选窗状态下尺寸由候选窗自己管（按位图 resize）
    if (panel === null || this.desktopTyping) {
      return;
    }
    let d: display.Display;
    try {
      d = display.getDefaultDisplaySync();
    } catch (e) {
      return;
    }
    const density = d.densityPixels;
    this.density = density;
    const portrait = d.height >= d.width;
    const pw = portrait ? d.width : d.height;
    const lw = portrait ? d.height : d.width;
    // 横竖屏各按自己方向的键行高算（系统要求避让区不超过该方向屏高的 70%）
    const rows = this.root.keyboard.rows.length;
    const r = this.root;
    const extra = r.popupMarginVp + r.bar.totalHeight + r.bottomGapVp + r.systemInsetVp;
    const areaP = r.hardKeyboardOnly ? 0 : rows * this.cfgInt('ui.android.row_height_portrait', 60);
    const areaL = r.hardKeyboardOnly ? 0 : rows * this.cfgInt('ui.android.row_height_landscape', 44);
    const curPx = Math.round(r.totalVp * density);
    const pPx = portrait ? curPx : Math.round((extra + areaP) * density);
    const lPx = portrait ? Math.round((extra + areaL) * density) : curPx;
    const marginPx = Math.round(r.popupMarginVp * density);
    // 系统限制：避让区（面板高 − 余量）不超过该方向屏高的 70%；超了就截到上限（横屏键行再高也放不下）
    const pPxC = Math.min(pPx, marginPx + Math.floor(lw * 0.7));
    const lPxC = Math.min(lPx, marginPx + Math.floor(pw * 0.7));
    const key = `${pw}x${lw}:${pPxC}/${lPxC}:${marginPx}`;
    if (key === this.appliedPanelKey) {
      return;
    }
    this.appliedPanelKey = key;
    const rect: inputMethodEngine.EnhancedPanelRect = {
      portraitRect: { left: 0, top: 0, width: pw, height: pPxC },
      landscapeRect: { left: 0, top: 0, width: lw, height: lPxC },
      portraitAvoidY: marginPx,
      landscapeAvoidY: marginPx,
      portraitInputRegion: [{ left: 0, top: marginPx, width: pw, height: pPxC - marginPx }],
      landscapeInputRegion: [{ left: 0, top: marginPx, width: lw, height: lPxC - marginPx }],
    };
    try {
      panel.adjustPanelRect(inputMethodEngine.PanelFlag.FLG_FIXED, rect);
      this.querySystemInset(panel);
      hilog.info(DOMAIN, TAG, '面板 %{public}s（余量 %{public}dpx）', key, marginPx);
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(DOMAIN, TAG, 'adjustPanelRect 失败 %{public}d %{public}s，退回 resize', err.code, err.message);
      panel.resize(d.width, curPx).catch((e2: BusinessError) => {
        hilog.error(DOMAIN, TAG, '调整面板尺寸失败：%{public}s', e2.message);
      });
    }
  }

  /**
   * 系统面板（键盘下方的地球 / 语音一排）占的底部高度：用 EnhancedPanelRect 自定义避让后，系统把面板贴到
   * 屏幕底、系统那一排压在面板上，面板要自己在底部让出它（API 21 getSystemPanelCurrentInsets）。
   */
  private querySystemInset(panel: inputMethodEngine.Panel): void {
    panel.getDisplayId().then((id: number) => panel.getSystemPanelCurrentInsets(id))
      .then((insets: inputMethodEngine.SystemPanelInsets) => {
        const vp = insets.bottom / this.density;
        hilog.info(DOMAIN, TAG, '系统面板底部 %{public}dpx', insets.bottom);
        if (Math.abs(vp - this.root.systemInsetVp) > 0.5) {
          this.root.systemInsetVp = vp;
          this.checkPanelSize();
        }
      }).catch((e: BusinessError) => {
        hilog.warn(DOMAIN, TAG, '取系统面板占位失败：%{public}d %{public}s', e.code, e.message);
      });
  }

  // ── 物理键盘 ──────────────────────────────────────────────────

  /**
   * 物理键盘按键与软键走同一条路进引擎（HardwareKeys 映射成 KeyAction）。引擎不接的键原样交回系统。
   * 一次按压归谁在首次按下时定，按住产生的重复按下沿用，不能半途换手。
   */
  private onHardKeyEvent(event: InputKeyEvent): boolean {
    const code = event.key.code as number;
    hilog.debug(DOMAIN, TAG, 'hardKey action=%{public}d code=%{public}d uc=%{public}d shift=%{public}s', event.action,
      code, event.unicodeChar, `${event.shiftKey}`);
    if (event.action === 1) {
      if (this.downHardKeys.has(code)) {
        if (!this.consumedHardKeys.has(code)) {
          return false;
        }
        this.hardKeyToEngine(event);
        return true;
      }
      this.downHardKeys.add(code);
      if (this.hardKeyToEngine(event)) {
        this.consumedHardKeys.add(code);
        return true;
      }
      return false;
    }
    this.downHardKeys.delete(code);
    return this.consumedHardKeys.delete(code);
  }

  /** @return 引擎是否接了这个键 */
  private hardKeyToEngine(event: InputKeyEvent): boolean {
    if (this.directInput || !this.editor.connected) {
      return false;
    }
    // 电脑形态：编码与候选画在光标旁的候选窗里，不依赖软键盘面板
    const desk = this.desktopWindow !== null && this.desktopWindow.ready;
    // 输入法完全不可见：编码与候选无处显示，按键原样给应用
    if (!desk && !this.hardKeyboardOnly && !this.inputViewShown) {
      return false;
    }
    // 面板没建出来（见 createPanel）：同样无处显示，不吞键
    if (!desk && this.panel === null) {
      return false;
    }
    const code = event.key.code as number;
    // 右键菜单开着：Esc 只收菜单（同电脑版），其余键收起菜单后照常处理（新的一帧也会收）
    if (desk && (this.desktopWindow as DesktopCandidateWindow).menuOpen) {
      (this.desktopWindow as DesktopCandidateWindow).closeMenu();
      if (code === KeyCode.KEYCODE_ESCAPE) {
        return true;
      }
    }
    if (code === KeyCode.KEYCODE_ESCAPE) {
      if (!this.composing) {
        return false;
      }
      this.abandonComposition();
      return true;
    }
    let special = HardwareSpecialKey.NONE;
    if (code === KeyCode.KEYCODE_SPACE) {
      special = HardwareSpecialKey.SPACE;
    } else if (code === KeyCode.KEYCODE_ENTER || code === KeyCode.KEYCODE_NUMPAD_ENTER) {
      special = HardwareSpecialKey.ENTER;
    } else if (code === KeyCode.KEYCODE_DEL) {
      special = HardwareSpecialKey.BACKSPACE;
    }
    // 事件不带字符（uitest 注入、部分外接键盘）时按美式布局从键码推
    const uc = event.unicodeChar > 0 ? event.unicodeChar :
      HardwareKeys.usLayoutChar(code, event.shiftKey, event.capsLock);
    const mapped = HardwareKeys.map(special, uc, event.ctrlKey || event.altKey || event.logoKey);
    if (mapped === null) {
      return false;
    }
    if (desk) {
      this.enterDesktopTyping();
    }
    return this.engineKey(mapped.action, mapped.shifted, SOURCE_PHYSICAL);
  }

  // ── 输入开始 / 结束 ───────────────────────────────────────────

  /** 安卓 onStartInput：换了输入框 */
  private onStartInput(kb: inputMethodEngine.KeyboardController, client: inputMethodEngine.InputClient): void {
    hilog.info(DOMAIN, TAG, 'inputStart');
    this.ensurePanel();
    this.kbController = kb;
    this.editor.attach(client);
    this.hasInlineComposition = false;
    this.deleteUndo.invalidate();
    const attr = this.editor.editorAttribute();
    if (attr !== null) {
      this.applyEditorAttribute(attr);
    }
    // 先定学习开关再给焦点：焦点一到，引擎就可能开始记东西
    // 鸿蒙没有 NO_PERSONALIZED_LEARNING 这类标志，只能按密码类输入框判
    this.fieldSuspendsLearning = suspendsLearning(false, isPasswordPattern(this.inputPattern));
    this.applyLearningSuspended();
    this.directInput = isTextPasswordPattern(this.inputPattern);
    this.consumedHardKeys.clear();
    this.downHardKeys.clear();
    this.session.focusGained();
    this.reportPrecedingText();
    // 电脑形态接着实体键盘：点进输入框不弹软键盘，直接按候选窗状态等打字（同小艺电脑版：只露工具栏）；
    // 要软键盘点工具栏的键盘格
    if (this.desktopWindow !== null && this.desktopWindow.ready && this.hasPhysicalKeyboard()) {
      this.enterDesktopTyping();
    }
    // keyboardShow 不一定再来（面板已显示时换输入框）：这里补走一遍弹出流程
    if (this.inputViewShown) {
      this.onStartInputView();
    } else if (this.desktopToolbar !== null) {
      this.refreshToolbar();
    }
  }

  /**
   * 键盘页加载完（面板第一次显示时才加载）：进程刚起时 inputStart / keyboardShow 都早于它，那时切不了候选窗，
   * 软键盘已经弹出来了，这里补切（见 onStartInput）
   */
  onKeyboardUiReady(): void {
    if (this.desktopWindow !== null && this.editor.connected && this.hasPhysicalKeyboard()) {
      this.enterDesktopTyping();
    }
  }

  /** 是否接着字母键盘（电脑形态的实体键盘）：异步查，结果下一次用；查不到按有算（鸿蒙电脑都带键盘） */
  private physicalKeyboard: boolean = true;

  private hasPhysicalKeyboard(): boolean {
    inputDevice.getDeviceList().then((ids: number[]): void => {
      let found = false;
      for (const id of ids) {
        try {
          if (inputDevice.getKeyboardTypeSync(id) === inputDevice.KeyboardType.ALPHABETIC_KEYBOARD) {
            found = true;
          }
        } catch (e) {
          // 这台设备查不到类型，跳过
        }
      }
      this.physicalKeyboard = found;
    }).catch((): void => {
      this.physicalKeyboard = true;
    });
    return this.physicalKeyboard;
  }

  private applyEditorAttribute(attr: inputMethodEngine.EditorAttribute): void {
    this.inputPattern = attr.inputPattern;
    hilog.info(DOMAIN, TAG, 'editorAttribute pattern=%{public}d enter=%{public}d caps=%{public}s', attr.inputPattern,
      attr.enterKeyType, `${attr.capitalizeMode}`);
    this.enterKeyType = attr.enterKeyType;
    const cm = attr.capitalizeMode;
    this.capsMode = cm === undefined ? CapsMode.NONE : (cm as number) as CapsMode;
  }

  /** 安卓 onStartInputView：键盘弹出，按最新配置刷新各视图 */
  private onStartInputView(): void {
    hilog.info(DOMAIN, TAG, 'keyboardShow');
    if (this.desktopToolbar !== null) {
      this.refreshDesktopConfig();
      this.refreshToolbar();
    }
    this.inputViewShown = true;
    // 上次收起时没来得及说的问题
    this.notices.tick(Date.now());
    this.renderNotice();
    this.schemeTypes.clear();
    this.refreshViewsFromConfig();
    this.session.candidateComments = this.cfgBool('ui.android.candidate_comment', true);
    this.applyOneHand();
    KeyVibrator.enabled = this.cfgBool('ui.android.haptic', true);
    KeyVibrator.strength = this.cfgInt('ui.android.haptic_strength', KeyVibrator.strength);
    this.backspaceSwipeOn = this.cfgBool('ui.android.gesture_backspace_select', true);
    this.longPressDelayMs = this.cfgInt('ui.android.long_press_delay', 300);
    const kv = this.root.keyboard;
    kv.soundEnabled = this.cfgBool('ui.android.sound', false);
    kv.previewEnabled = this.cfgBool('ui.android.key_preview', false);
    kv.longPressDelayMs = this.longPressDelayMs;
    kv.spaceSwipeEnabled = this.cfgBool('ui.android.gesture_space_cursor', true);
    kv.spaceLongPressEnabled = this.cfgString('ui.android.space_long_press', 'none') !== 'none';
    kv.backspaceSwipeEnabled = this.backspaceSwipeOn;
    kv.swipeSymbolsEnabled = this.cfgBool('ui.android.gesture_swipe_symbols', true);
    kv.showSwipeHints = this.cfgBool('ui.android.show_swipe_hints', true);
    kv.enterLabel = enterPerformsAction(this.enterKeyType) ? enterActionLabel(this.enterKeyType) : null;
    const bar = this.root.bar;
    bar.candidates.setTextSizeSp(this.cfgInt('ui.android.candidate_text_sp', 21));
    bar.candidates.setShowDividers(this.cfgBool('ui.android.candidate_divider', true));
    bar.showPageNo = this.cfgBool('ui.android.candidate_page_no', false);
    bar.iconChip = this.cfgBool('ui.android.toolbar_icon_chip', false);
    kv.numberPad9 = this.cfgString('ui.android.number_page', NUMBER_PAD9) === NUMBER_PAD9;
    kv.refreshLayout();
    bar.setIncognito(this.manualIncognito || this.fieldSuspendsLearning);
    bar.setPinned(this.visiblePins());
    this.clipSuggestionEnabled = this.cfgBool('ui.android.clip_suggestion', true);
    bar.suggestionTimeoutMs = suggestionTimeoutMs(this.cfgInt('ui.android.clip_suggestion_seconds', 30));
    this.inlinePreedit = this.cfgBool('ui.android.inline_preedit', false);
    this.autoCapEnabled = this.cfgBool('ui.android.auto_cap', true);
    this.session.setAutoSpace(this.cfgBool('ui.android.auto_space', true));
    this.session.setTouchQuickTrigger(this.cfgBool('ui.android.touch_quick_input', false));
    this.session.setTouchKeyBindings(touchSelectBindings(this.cfgString(TOUCH_SELECT_KEY, TOUCH_SELECT_OFF)));
    // 数据同步：到期（距上次满同步间隔）才起一轮，全程异步，不碰按键（安卓 SyncHub.syncIfDue）
    if (this.rpcServer !== null) {
      this.rpcServer.kickSync();
      this.rpcServer.link.keyboardShown();
    }
    this.selecting = false;
    this.applyGaps();
    this.showKeyboard();
    this.applyEditorScene();
    this.refreshSchemaKeys();
    this.checkPanelSize();
    this.maybeShowFirstRunPicker();
  }

  /** 光标动了：重判句首大写、记删除恢复点、光标前文报给核心；用户点了输入框则作废组合 */
  private onUpdateSelection(oldBegin: number, oldEnd: number, newBegin: number, newEnd: number): void {
    this.editor.onSelectionChange(newBegin, newEnd);
    this.updateAutoCaps();
    this.deleteUndo.onSelectionUpdate(Math.min(oldBegin, oldEnd), Math.max(oldBegin, oldEnd),
      Math.min(newBegin, newEnd), Math.max(newBegin, newEnd), Date.now());
    // 安卓 onViewClicked：编码是相对「光标当时的位置」积累的，光标被用户挪走就作废。
    // 鸿蒙没有「点了输入框」的回调：有编码时出现了不是自己编辑引起的光标变动，就当用户挪了光标
    if (this.composing && Date.now() - this.editor.lastOwnEditMs > OWN_EDIT_SETTLE_MS) {
      this.abandonComposition();
    }
    if (!this.hasInlineComposition) {
      this.reportCursor(newBegin !== newEnd);
    }
  }

  /**
   * 宿主文本变了（安卓：宿主 setText 会 restartInput → onStartInput 重置会话）。
   * 鸿蒙宿主程序改文本不重启输入：光标没动时（例如空框打了编码后被清空，光标仍在 0）连
   * selectionChange 都不来，组合态就残留到下一次输入。编码不在宿主里（未开内联），
   * 文本变化又不是我们自己刚改的，就当输入框被重置，作废组合。
   */
  private onTextChange(text: string): void {
    hilog.debug(DOMAIN, TAG, 'textChange len=%{public}d composing=%{public}s', text.length, `${this.composing}`);
    if (this.composing && Date.now() - this.editor.lastOwnEditMs > OWN_EDIT_SETTLE_MS) {
      this.abandonComposition();
      this.deleteUndo.invalidate();
    }
  }

  /** 光标前文报给核心（联想用它把逐字上屏拆开的词凑回来）；密码框不读 */
  private reportPrecedingText(): void {
    const text = this.directInput ? '' : this.editor.textBefore(PRECEDING_CHARS);
    this.session.setPrecedingText(text);
  }

  /**
   * 光标变动后把光标前后的正文报给核心：核心分辨是不是自己上屏的回声，用户挪了光标就按新位置
   * 出光标联想（`[mobile.association] cursor`）。密码框不读。
   */
  private reportCursor(selection: boolean): void {
    if (this.directInput || !this.editor.connected) {
      this.session.setPrecedingText('');
      return;
    }
    this.session.cursorMoved(this.editor.textBefore(PRECEDING_CHARS), this.editor.textAfter(PRECEDING_CHARS), selection);
  }

  /**
   * 句首自动大写：英文模式、没在打字、输入框声明了大写方式且光标处是句首（或词首）时给一个单次 Shift。
   * 安卓用 getCursorCapsMode；鸿蒙按 EditorAttribute.capitalizeMode（API 20）+ 光标前文自己判。
   */
  private updateAutoCaps(): void {
    const on = this.autoCapEnabled && this.latinInput && !this.directInput && !this.composing &&
      this.editor.connected && !noAutoCapPattern(this.inputPattern) && this.capsMode !== CapsMode.NONE &&
      capsAtCursor(this.capsMode, this.editor.textBefore(PRECEDING_CHARS));
    this.root.keyboard.setAutoCaps(on);
  }

  /** 安卓 onFinishInputView：键盘收起，清掉组合态（否则半截码会在下次弹出时冒出来） */
  private onFinishInputView(): void {
    this.inputViewShown = false;
    this.rpcServer?.link.keyboardHidden();
    // 电脑形态实体键盘打字：面板切成候选窗时系统报的隐藏，组字在候选窗里继续
    if (this.desktopTyping) {
      return;
    }
    this.notices.onHidden();
    this.renderNotice();
    this.dismissPopup();
    this.assocHold.clear();
    this.abandonComposition();
    this.selecting = false;
  }

  /** 丢弃当前组合（不上屏）：核心走 ESC 语义；宿主侧若挂着内联编码，一并收掉 */
  private abandonComposition(): void {
    this.session.reset();
    this.clearInlineComposition();
  }

  private clearInlineComposition(): void {
    if (this.hasInlineComposition) {
      this.editor.setPreview('');
      this.editor.finishPreview();
    }
    this.hasInlineComposition = false;
  }

  /** 安卓 onFinishInput：离开输入框 */
  private onFinishInput(): void {
    // 接着实体键盘：面板留在候选窗状态（下个输入框不弹软键盘），只收起候选窗
    if (this.desktopTyping && this.hasPhysicalKeyboard()) {
      (this.desktopWindow as DesktopCandidateWindow).hide();
    } else {
      this.leaveDesktopTyping();
    }
    if (this.desktopToolbar !== null) {
      this.desktopToolbar.hide();
    }
    this.consumedHardKeys.clear();
    this.downHardKeys.clear();
    this.session.focusLost();
    this.editor.detach();
    this.kbController = null;
  }

  /** 输入框场景：密码框直输、数字 / 电话框初始切数字层、电话框左列固定符号 */
  private applyEditorScene(): void {
    const p = this.inputPattern;
    this.directInput = isTextPasswordPattern(p);
    if (this.directInput) {
      this.session.reset();
    }
    const kv = this.root.keyboard;
    kv.setLayer(isNumericPattern(p) ? KeyboardLayer.NUMBER : KeyboardLayer.LETTERS);
    const phone = p === inputMethodEngine.PATTERN_PHONE;
    kv.sideSymbols = phone ? PHONE_SIDE_SYMBOLS : NumberSideSymbols.parse(this.cfgRaw(NumberSideSymbols.CONFIG_KEY));
    kv.sideCustomize = !phone;
    kv.resetSideScroll();
  }

  /**
   * 把模式与当前方案同步到键盘：中英键、空格上的方案名、分词键。核心就绪、每次弹出键盘、
   * 状态推送时都要调（核心起来后不会主动推一次初始状态）。
   */
  private refreshSchemaKeys(): void {
    const schemas = this.schemaEntries();
    let active: SchemaEntry | null = null;
    for (const s of schemas) {
      if (s.active) {
        active = s;
        break;
      }
    }
    const english = this.latinInput || (active !== null && active.id === ENGLISH_SCHEMA_ID);
    const kv = this.root.keyboard;
    kv.modeLabel = this.modeLabel;
    kv.latinInput = this.latinInput;
    kv.spaceLabel = english ? '英文' : (active === null ? '' : active.name);
    kv.splitChar = english ? null : this.session.separatorKey();
    this.syncT9(english, active === null ? null : active.id);
    this.updateAutoCaps();
  }

  private schemaEntries(): SchemaEntry[] {
    return toEntries(this.session.schemas());
  }

  /** 切方案 / 中英前收拾正在组的编码：全键盘上屏字母原文（回车）；九宫格直接清掉 */
  private settleBeforeSwitch(): void {
    if (!this.composing || this.directInput) {
      return;
    }
    if (this.t9Layout) {
      this.session.reset();
    } else {
      this.engineKey(KeyAction.ENTER, false, SOURCE_TOUCH);
    }
  }

  private t9SchemaSet(): Set<string> {
    return this.statePrefs === null ? new Set<string>() : this.statePrefs.getStringSet(KEY_T9_SCHEMAS);
  }

  private setT9For(id: string, on: boolean): void {
    if (this.statePrefs === null) {
      return;
    }
    const cur = this.t9SchemaSet();
    const had = cur.has(id);
    if (had === on) {
      return;
    }
    if (on) {
      cur.add(id);
    } else {
      cur.delete(id);
    }
    this.statePrefs.putStringSet(KEY_T9_SCHEMAS, cur);
  }

  /** 方案类型（每次弹出键盘清缓存）；鸿蒙绑定层暂无 schemeEngineType，用 schemaSettings 的 engineType */
  private schemeType(id: string): string | null {
    const hit = this.schemeTypes.get(id);
    if (hit !== undefined) {
      return hit;
    }
    let t: string | null = null;
    const core = this.coreForQuery();
    if (core !== null) {
      try {
        t = core.schemaSettings(id).engineType;
      } catch (e) {
        t = null;
      }
    }
    this.schemeTypes.set(id, t);
    return t;
  }

  /** 查询用的核心：就绪且不忙时才给（与 DeferredSession 的查询语义一致） */
  private coreForQuery(): WindCore | null {
    return this.session.rawCore();
  }

  /** 这个方案提不提供九宫格：核心判定能用，且方案设置里开着（T9Availability） */
  private t9Allowed(id: string): boolean {
    if (id === ENGLISH_SCHEMA_ID || !this.session.keypadSupported(id)) {
      return false;
    }
    return T9Availability.enabled(this.cfgRaw(T9Availability.KEY_ON), this.cfgRaw(T9Availability.KEY_OFF), id,
      this.schemeType(id));
  }

  private t9Disabled(id: string): boolean {
    return T9Availability.disabled(this.cfgRaw(T9Availability.KEY_ON), this.cfgRaw(T9Availability.KEY_OFF), id,
      this.schemeType(id));
  }

  private t9Capable(schemas: SchemaEntry[]): Set<string> {
    const out = new Set<string>();
    for (const s of schemas) {
      if (this.t9Allowed(s.id)) {
        out.add(s.id);
      }
    }
    return out;
  }

  /** 键盘列表的展开项：方案 × 布局（能用九宫格的方案多一项九宫格） */
  private keyboardEntries(schemas: SchemaEntry[]): SchemaLayoutPair[] {
    return KeyboardChoices.expand(HiddenSchemas.visible(schemas, this.hiddenSchemas()), this.t9Capable(schemas));
  }

  private hiddenSchemas(): Set<string> {
    return HiddenSchemas.parse(this.cfgString(HiddenSchemas.KEY, ''));
  }

  private currentEntryIndex(schemas: SchemaEntry[], entries: SchemaLayoutPair[]): number {
    const ci = this.currentSchemaIndex(schemas);
    if (ci < 0) {
      return -1;
    }
    const cur = schemas[ci];
    const t9 = this.t9SchemaSet().has(cur.id);
    for (let i = 0; i < entries.length; i++) {
      if (entries[i].schema.id === cur.id && entries[i].t9 === t9) {
        return i;
      }
    }
    for (let i = 0; i < entries.length; i++) {
      if (entries[i].schema.id === cur.id) {
        return i;
      }
    }
    return -1;
  }

  /** 九宫格的形态同步：当前方案记着用九宫格就让核心按九宫格解码，字母层跟着核心的判定换 */
  private syncT9(english: boolean, activeId: string | null): void {
    if (activeId !== null && this.t9SchemaSet().has(activeId) && this.t9Disabled(activeId)) {
      this.setT9For(activeId, false);
    }
    const want = !english && activeId !== null && this.t9SchemaSet().has(activeId);
    if (want !== this.t9Requested) {
      this.t9Requested = want;
      this.session.setKeypad(want);
    }
    const layout = want && this.session.keypadActive();
    const changed = layout !== this.t9Layout;
    this.t9Layout = layout;
    const kv = this.root.keyboard;
    kv.letterSideSymbols = layout ? T9SideSymbols.parse(this.cfgRaw(T9SideSymbols.CONFIG_KEY)) : [];
    kv.letterSideCustomize = layout;
    if (changed) {
      kv.refreshLayout();
    }
    this.refreshT9Readings();
  }

  /** 九宫格打字时左列列下一段的拼音读法；不打字 / 不是九宫格 / 设置关掉时左列回到标点 */
  private refreshT9Readings(): void {
    const on = this.t9Layout && this.composing && this.cfgBool(KEY_T9_SIDE_READINGS, true);
    this.t9Readings = on ? this.session.leadingReadings() : [];
    this.root.keyboard.sideReadings = this.t9Readings.map((r: LeadingReadingInfo): string => r.label);
  }

  onSideReading(index: number): void {
    if (index < 0 || index >= this.t9Readings.length) {
      return;
    }
    const r = this.t9Readings[index];
    this.deliverResult(this.session.setLeadingReading(r.head, r.origLen));
  }

  // ── 会话事件 → 编辑器 / 候选条 ─────────────────────────────────

  private onUiEvent(ev: UiEvent): void {
    // 候选一变，菜单记着的下标就指向别的词了——收起
    if (this.popupOwner === PopupOwner.CANDIDATE) {
      this.dismissPopup();
    }
    switch (ev.kind) {
      case UI_CANDIDATES:
        if (ev.candidates !== undefined) {
          const c = ev.candidates;
          this.onCandidateFrame(c.composing, c.hasCandidates, c.preedit, c.modeLabel, c.page, c.totalPages);
          this.updateDesktopWindow(c.hasCandidates, c.preedit, c.preeditCaret, c.modeLabel, c.selected, c.page,
            c.totalPages);
        }
        break;
      case UI_HIDE:
        this.onCandidateFrame(false, false, '', '', 1, 1);
        if (this.desktopWindow !== null) {
          this.desktopWindow.hide();
        }
        break;
      case UI_STATUS:
        if (ev.status !== undefined) {
          this.onStatus(ev.status);
        }
        break;
      case UI_TOAST:
        if (ev.text !== undefined) {
          this.engineNotice(ev.noticeKind === undefined ? ENGINE_NOTICE_INFO : ev.noticeKind, ev.text);
        }
        break;
      default:
        break;
    }
  }

  private onCandidateFrame(composing: boolean, hasCandidates: boolean, preedit: string, modeLabel: string,
    page: number, totalPages: number): void {
    // 引擎推来真候选：条区不再是符号页的历史
    this.symbolHistoryInBar = false;
    this.t9SymbolsInBar = false;
    // 推送帧只画编码栏；候选列表另行拉取（帧里只有当页几条）
    let w: CandidateWindow | null = null;
    if (hasCandidates) {
      w = this.session.candidateWindow(0, CANDIDATE_PREFETCH);
    }
    if (w === null) {
      this.loadedCandidates = [];
      this.loadedComments = [];
      this.loadedSegments = [];
      this.candidateTotal = 0;
    } else {
      this.loadedCandidates = w.items;
      this.loadedComments = CandidateText.align(w.comments, w.items.length, '');
      this.loadedSegments = coreSegments(w.textSegments, w.items.length);
      this.candidateTotal = w.total;
    }
    const composingChanged = this.composing !== composing;
    this.composing = composing;
    this.root.noticeBesidePreedit = preedit.length > 0;
    if (composingChanged) {
      this.notices.setComposing(composing, Date.now());
      this.renderNotice();
    }
    if (this.hardKeyboardOnly && composingChanged) {
      this.applyHardKeyboardOnly();
    }
    const kv = this.root.keyboard;
    kv.composing = composing;
    if (composingChanged && composing && !this.latinInput) {
      kv.splitChar = this.session.separatorKey();
    }
    this.refreshT9Readings();
    this.updateAutoCaps();
    const bar = this.root.bar;
    bar.candidates.strip.total = this.candidateTotal;
    bar.setCandidateFrame(this.loadedCandidates, preedit, modeLabel, page, totalPages, this.loadedComments,
      this.loadedSegments);
    this.root.expanded.setCandidates(this.loadedCandidates, this.loadedComments, this.loadedSegments);
    if (this.root.activePanel === PanelKind.EXPANDED) {
      this.refreshReadings();
      // 候选清空时若停留在展开面板，收回键盘
      if (this.loadedCandidates.length === 0) {
        this.showKeyboard();
      }
    }
    // 内联编码（ui.android.inline_preedit）：编码同时写进宿主预览区
    if (this.inlinePreedit && !this.directInput) {
      if (composing && preedit.length > 0 && !isCompositionPlaceholder(preedit)) {
        this.hasInlineComposition = this.editor.setPreview(preedit);
      } else {
        this.clearInlineComposition();
      }
    }
  }

  private onStatus(s: InputStatus): void {
    this.lastStatus = s;
    this.modeLabel = s.iconLabel.length > 0 ? s.iconLabel : (s.chineseMode ? '中' : '英');
    this.latinInput = s.latinInput;
    this.refreshSchemaKeys();
    this.syncSubtype();
    // 键面标点形态跟引擎的真值走
    this.root.keyboard.chinesePunct = s.chineseMode && s.chinesePunct;
    this.root.quick.updateStatus(s);
    this.root.select.updateStatus(s);
    this.refreshToolbar();
  }

  /** 会话自己发起的调用回的编辑指令 */
  private deliverResult(r: KeyResult | null): boolean {
    if (r === null) {
      return false;
    }
    this.applyEdits(r.ops);
    return r.consumed;
  }

  /**
   * 执行核心下发的编辑指令流。鸿蒙没有 beginBatchEdit：逐条执行（宿主撤销栈里可能记成多步）。
   * SetComposition 默认不写进输入框（编码只在编码栏），开了内联编码才写预览区。
   */
  private applyEdits(ops: EditOp[]): void {
    for (const op of ops) {
      switch (op.kind) {
        case OP_COMMIT:
          // 有内联预览时先清空再收掉（finishPreview 会把预览里的字固定进输入框），再上屏
          this.clearInlineComposition();
          this.editor.commitText(op.text);
          this.wroteText = true;
          this.deleteUndo.invalidate();
          break;
        case OP_SET_COMPOSITION:
          if (op.text.length === 0 || isCompositionPlaceholder(op.text)) {
            this.clearInlineComposition();
          } else if (this.inlinePreedit) {
            this.hasInlineComposition = this.editor.setPreview(op.text);
          }
          break;
        case OP_DELETE_BACKWARD:
          this.editor.deleteBeforeCodePoints(op.count);
          break;
        case OP_REPLACE_BACKWARD:
          this.editor.deleteBeforeCodePoints(op.count);
          this.editor.commitText(op.text);
          this.wroteText = true;
          this.deleteUndo.invalidate();
          break;
        case OP_MOVE_CURSOR:
          this.editor.moveCursor(op.delta);
          break;
        default:
          break;
      }
    }
  }

  // ── 提示：键盘开着时写在条区顶上的一行里（pages/Keyboard 的 NoticeLine），Toast 会压住按键 ──

  /** 屏幕上有没有软键盘。没有（收起了、只用物理键盘、电脑形态）就没东西可挡，提示走系统 Toast */
  private keysVisible(): boolean {
    return this.inputViewShown && !this.hardKeyboardOnly && !this.desktopTyping;
  }

  /** 一句提示。规则见 NoticeQueue */
  private notice(kind: NoticeKind, text: string): void {
    if (text.trim().length === 0) {
      return;
    }
    if (this.keysVisible()) {
      this.offerNotice(new Notice(kind, text));
    } else {
      this.systemToast(text);
    }
  }

  /** 引擎提示：键盘上看得到结果的（切方案、中英、标点）不提示 */
  private engineNotice(kind: number, text: string): void {
    if (text.trim().length === 0) {
      return;
    }
    if (!this.keysVisible()) {
      this.systemToast(text);
      return;
    }
    const n = engineNotice(kind, text);
    if (n !== null) {
      this.offerNotice(n);
    }
  }

  /** 收到剪贴板 / 图片的提示：键盘开着写进提示行、同一设备连着来的合并计数；没开着走 Toast */
  private received(group: string, notify: boolean, toast: string | null, line: (count: number) => string): void {
    if (toast === null) {
      return;
    }
    if (this.keysVisible()) {
      this.offerNotice(new Notice(NoticeKind.MESSAGE, line(1), group, line));
    } else if (notify) {
      this.systemToast(toast);
    }
  }

  private offerNotice(n: Notice): void {
    hilog.info(DOMAIN, TAG, 'notice: %{public}s', n.text);
    this.notices.offer(n, Date.now());
    this.renderNotice();
  }

  private renderNotice(): void {
    const text = this.notices.text;
    this.root.noticeText = text === null ? '' : text;
    this.root.noticeWarn = this.notices.warn;
    if (this.noticeTimer >= 0) {
      clearTimeout(this.noticeTimer);
      this.noticeTimer = -1;
    }
    const wake = this.notices.wakeAt;
    if (wake !== null) {
      this.noticeTimer = setTimeout((): void => {
        this.noticeTimer = -1;
        this.notices.tick(Date.now());
        this.renderNotice();
      }, Math.max(0, wake - Date.now()));
    }
  }

  private systemToast(text: string): void {
    hilog.info(DOMAIN, TAG, 'toast: %{public}s', text);
    if (this.toastSink !== null) {
      this.toastSink(text);
    }
  }

  // ── 键盘回调 ─────────────────────────────────────────────────

  /**
   * 文字 / 空格 / 退格 / 回车 / 九宫格键 / 原样上屏键进核心。软键与物理键共用，区别只在 source。
   * @return true = 已处理；false = 引擎不接，调用方走默认行为
   */
  private engineKey(action: KeyAction, shifted: boolean, source: number): boolean {
    // 前置条件：直出（密码框等）绝不进核心
    if (this.directInput) {
      return false;
    }
    // 句末标点可能触发「自动补的空格挪到标点后」：核心靠光标前文判断，这里同步报一次
    if (action.kind === KeyActionKind.TEXT && this.latinInput && !this.composing &&
      AUTO_SPACE_PUNCT.indexOf(action.value) >= 0) {
      this.reportPrecedingText();
    }
    if (action.kind === KeyActionKind.COMMIT) {
      return this.deliverResult(this.session.pressLiteral(action.value));
    }
    let key: PressKey;
    switch (action.kind) {
      case KeyActionKind.TEXT:
        key = { kind: KEY_CHAR, ch: action.value, shifted: shifted };
        break;
      case KeyActionKind.KEYPAD:
        key = { kind: KEY_KEYPAD, ch: action.value, shifted: false };
        break;
      case KeyActionKind.CLEAR_INPUT:
        this.session.reset();
        return true;
      case KeyActionKind.SPACE:
        key = { kind: KEY_SPACE, ch: '', shifted: false };
        break;
      case KeyActionKind.BACKSPACE:
        key = { kind: KEY_BACKSPACE, ch: '', shifted: false };
        break;
      case KeyActionKind.ENTER:
        key = { kind: KEY_ENTER, ch: '', shifted: false };
        break;
      default:
        return false;
    }
    return this.deliverResult(this.session.press(key, source));
  }

  /** 用户键位覆盖里绑的功能动作（keymap.toml 的 func） */
  onKeyFunc(name: string): void {
    switch (name) {
      case 'select_all':
        this.onEditAction(EditAction.SELECT_ALL);
        break;
      case 'cut':
        this.onEditAction(EditAction.CUT);
        break;
      case 'copy':
        this.onEditAction(EditAction.COPY);
        break;
      case 'paste':
        this.onEditAction(EditAction.PASTE);
        break;
      case 'undo':
        this.onEditAction(EditAction.UNDO);
        break;
      case 'redo':
        this.onEditAction(EditAction.REDO);
        break;
      case 'para_start':
        this.onEditAction(EditAction.HOME);
        break;
      case 'para_end':
        this.onEditAction(EditAction.END);
        break;
      case 'clipboard':
        this.onOpenPanel(QuickPanelTarget.CLIPBOARD);
        break;
      case 'symbol_page':
        this.onKeyAction(KeyAction.SYMBOL_PAGE, false);
        break;
      case 'punct_toggle':
        this.session.runCommand({ kind: CMD_TOGGLE_PUNCT, index: 0, id: '' });
        break;
      case 'one_hand':
        this.onToggleOneHand();
        break;
      case 'candidate_2':
        if (this.composing && this.loadedCandidates.length > 1) {
          this.onCandidateSelected(1);
        }
        break;
      case 'candidate_3':
        if (this.composing && this.loadedCandidates.length > 2) {
          this.onCandidateSelected(2);
        }
        break;
      default:
        break;
    }
  }

  /** keymap.toml 的 phrase：按命令短语编码取第一条启用的，优先用核心现算好的展示文本 */
  onKeyPhrase(code: string): void {
    const core = this.coreForQuery();
    if (core === null) {
      return;
    }
    let text = '';
    try {
      for (const p of core.phrases()) {
        if (p.code === code && p.enabled) {
          text = p.preview.length > 0 ? p.preview : p.text;
          break;
        }
      }
    } catch (e) {
      return;
    }
    if (text.length > 0) {
      this.onKeyAction(KeyAction.commit(text), false);
    }
  }

  onKeyAction(action: KeyAction, shifted: boolean): void {
    hilog.debug(DOMAIN, TAG, 'key %{public}s(%{public}s) shifted=%{public}s', action.kind, action.value, `${shifted}`);
    if (action.kind === KeyActionKind.BACKSPACE) {
      this.recordBackwardDelete((): void => this.performKeyAction(action, shifted));
      return;
    }
    // 输入任何字符都让「恢复刚删的」作废：之后再恢复会插到新字后面
    if (action.kind === KeyActionKind.TEXT || action.kind === KeyActionKind.COMMIT ||
      action.kind === KeyActionKind.SPACE || action.kind === KeyActionKind.ENTER) {
      this.deleteUndo.invalidate();
    }
    this.performKeyAction(action, shifted);
  }

  private performKeyAction(action: KeyAction, shifted: boolean): void {
    // 九宫格「分词」键空闲时不进引擎：候选栏列出 @# 等符号
    if (action.kind === KeyActionKind.KEYPAD && action.value === T9_SEPARATOR && !this.composing) {
      this.showT9Symbols();
      return;
    }
    if (this.t9SymbolsInBar) {
      this.hideT9Symbols();
    }
    if (action.kind === KeyActionKind.SWITCH_LANG) {
      this.toggleLanguage();
      return;
    }
    if (action.kind === KeyActionKind.EMOJI) {
      this.showPanel(PanelKind.EMOJI);
      return;
    }
    if (action.kind === KeyActionKind.SYMBOL_PAGE) {
      this.showPanel(PanelKind.SYMBOL);
      return;
    }
    if (action.kind === KeyActionKind.COMMIT) {
      // 快捷输入等文本缓冲模式下数字页的数字、算符要进缓冲，由核心判定；其余原样上屏
      if (!this.engineKey(action, shifted, SOURCE_TOUCH)) {
        this.commitDirect(action.value);
      }
      return;
    }
    if (this.engineKey(action, shifted, SOURCE_TOUCH)) {
      return;
    }
    if (!this.editor.connected) {
      hilog.warn(DOMAIN, TAG, '默认行为无法执行：没有输入连接 action=%{public}s', action.kind);
      KeyDropStats.global.record(KeyDropReason.NO_INPUT_CONNECTION);
      return;
    }
    switch (action.kind) {
      case KeyActionKind.TEXT:
        this.editor.commitText(shifted ? action.value.toUpperCase() : action.value);
        break;
      case KeyActionKind.SPACE:
        this.editor.commitText(' ');
        break;
      case KeyActionKind.BACKSPACE:
        this.editor.deleteBefore(this.backspaceUnits());
        break;
      case KeyActionKind.ENTER:
        if (enterPerformsAction(this.enterKeyType)) {
          this.editor.sendEnterAction(this.enterKeyType);
        } else {
          this.editor.commitText('\n');
        }
        break;
      default:
        break;
    }
  }

  /** 退格删一个字（安卓 KEYCODE_DEL 由编辑器按字素删；这里至少不删半个代理对） */
  private backspaceUnits(): number {
    const before = this.editor.textBefore(2);
    return before.length === 2 && before.charCodeAt(1) >= 0xDC00 && before.charCodeAt(1) <= 0xDFFF &&
      before.charCodeAt(0) >= 0xD800 && before.charCodeAt(0) <= 0xDBFF ? 2 : 1;
  }

  onBarTouch(down: boolean): void {
    this.assocHold.set(AssocHoldReason.TOUCH, down);
  }

  // ── 单手模式（ui.android.one_hand：off / left / right）──────────

  private oneHandMode(): string {
    return this.cfgString(KEY_ONE_HAND, OneHandStrip.OFF);
  }

  private applyOneHand(): void {
    const mode = this.oneHandMode();
    this.root.oneHand = mode === OneHandStrip.LEFT || mode === OneHandStrip.RIGHT ? mode : OneHandStrip.OFF;
  }

  setOneHand(mode: string): void {
    if (this.userConfig !== null) {
      this.userConfig.put(KEY_ONE_HAND, mode);
      if (mode !== OneHandStrip.OFF) {
        this.userConfig.put(KEY_ONE_HAND_LAST, mode);
      }
    }
    this.applyOneHand();
    this.root.quick.refresh();
  }

  oneHand(): boolean {
    return this.oneHandMode() !== OneHandStrip.OFF;
  }

  onToggleOneHand(): void {
    this.setOneHand(OneHandStrip.toggled(this.oneHandMode(), this.cfgString(KEY_ONE_HAND_LAST, '')));
  }

  /** 单手条上的「换边」 */
  switchOneHandSide(): void {
    this.setOneHand(OneHandStrip.otherSide(this.oneHandMode()));
  }

  /** 键盘边距（设置页「键盘布局 → 边距」）；每次弹出键盘重读。导航避让由系统负责（见 parity） */
  private applyGaps(): void {
    this.root.bottomGapVp = this.cfgInt('ui.android.keyboard_bottom_gap', 0);
    this.root.sideGapVp = this.cfgInt('ui.android.keyboard_side_gap', 0);
  }

  // ── 候选长按：提示卡 / 菜单 ─────────────────────────────────────

  onCandidateLongPressed(index: number): void {
    this.showCandidateMenu(index);
  }

  onExpandedCandidateLongPressed(index: number): void {
    this.showCandidateMenu(index);
  }

  private dismissPopup(): void {
    const owner = this.popupOwner;
    this.popupOwner = PopupOwner.NONE;
    if (owner !== PopupOwner.NONE) {
      this.root.bar.popup.dismiss();
    }
  }

  /** 候选长按的提示卡 / 菜单：开着时暂停联想自动隐藏，收起时恢复 */
  private holdWhileShowing(): void {
    this.popupOwner = PopupOwner.CANDIDATE;
    this.assocHold.set(AssocHoldReason.POPUP, true);
    this.root.bar.popup.onDismissed = (): void => {
      this.popupOwner = PopupOwner.NONE;
      this.assocHold.set(AssocHoldReason.POPUP, false);
    };
  }

  /** 候选长按：先弹提示卡，卡上「更多操作」再换成菜单；没有提示段的直接给菜单 */
  private showCandidateMenu(index: number): void {
    let title = index >= 0 && index < this.loadedCandidates.length ? this.loadedCandidates[index] : '';
    if (title.length === 0) {
      const w = this.session.candidateWindow(index, 1);
      title = w !== null && w.items.length > 0 ? w.items[0] : '';
    }
    const sections: CandidateTooltipInfo[] = this.session.candidateTooltip(index);
    if (sections.length === 0) {
      this.showCandidateActions(index, title);
      return;
    }
    const hasActions = this.session.candidateMenu(index).length > 0;
    this.holdWhileShowing();
    this.root.bar.popup.showTooltip(title, sections, this.session.chaiziFont(), (): void => this.copyCandidate(title),
      hasActions ? (): void => this.showCandidateActions(index, title) : null);
  }

  /** 候选操作菜单：菜单项由核心按候选类型给；「复制」核心不管，在这里写剪贴板 */
  private showCandidateActions(index: number, title: string): void {
    const items = this.session.candidateMenu(index);
    if (items.length === 0) {
      this.dismissPopup();
      return;
    }
    const menu: PopupMenuItem[] = items.map((it) => new PopupMenuItem(it.label, it.action, it.enabled));
    this.holdWhileShowing();
    this.root.bar.popup.show(title, menu, true, (item: PopupMenuItem): void => {
      if (item.action === 'copy') {
        this.copyCandidate(title);
      } else {
        this.session.candidateMenuRun(index, item.action);
      }
    });
  }

  private copyCandidate(text: string): void {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setDataSync(data);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, '复制候选失败：%{public}s', (e as Error).message);
    }
  }

  onCandidateSelected(index: number): void {
    if (this.t9SymbolsInBar) {
      if (index >= 0 && index < this.loadedCandidates.length) {
        const s = this.loadedCandidates[index];
        this.hideT9Symbols();
        this.recordRecentSymbol(s);
        this.commitDirect(s);
      }
      return;
    }
    if (this.symbolHistoryInBar) {
      if (index >= 0 && index < this.loadedCandidates.length) {
        const s = this.loadedCandidates[index];
        this.recordRecentSymbol(s);
        this.commitDirect(s);
        if (!this.isSymbolLocked()) {
          this.onSymbolBack();
        }
      }
      return;
    }
    this.deliverResult(this.session.selectCandidate(index));
  }

  private recordRecentSymbol(s: string): void {
    if (this.recentSymbolStore !== null) {
      this.recentSymbolStore.record(s);
    }
  }

  /**
   * 候选栏 / 展开面板滚到接近尾部：向核心续取一段。两个视图共用同一份 loadedCandidates，
   * 续取一次两边都受益。核心扩容重建了就整份重取到同样长度再加一段（分段，单次最多 200）。
   */
  onNeedMoreCandidates(): void {
    if (this.loadedCandidates.length >= this.candidateTotal) {
      return;
    }
    const page = this.session.candidateWindow(this.loadedCandidates.length, CANDIDATE_CHUNK);
    if (page === null) {
      return;
    }
    if (page.rebuilt) {
      const target = this.loadedCandidates.length + CANDIDATE_CHUNK;
      let items: string[] = [];
      let comments: string[] = [];
      let segments: TextSegment[][] = [];
      let total = page.total;
      while (items.length < target) {
        const w = this.session.candidateWindow(items.length, Math.min(target - items.length, CANDIDATE_WINDOW_MAX));
        if (w === null || w.items.length === 0) {
          break;
        }
        comments = comments.concat(CandidateText.align(w.comments, w.items.length, ''));
        segments = segments.concat(CandidateText.align(coreSegments(w.textSegments, w.items.length), w.items.length,
          [] as TextSegment[]));
        items = items.concat(w.items);
        total = w.total;
      }
      this.loadedCandidates = items;
      this.loadedComments = comments;
      this.loadedSegments = segments;
      this.candidateTotal = total;
      this.root.bar.candidates.strip.total = total;
      this.root.bar.replaceCandidates(items, comments, segments);
      this.root.expanded.replaceCandidates(items, comments, segments);
      return;
    }
    if (page.items.length === 0) {
      return;
    }
    const prev = this.loadedCandidates.length;
    const moreComments = CandidateText.align(page.comments, page.items.length, '');
    const moreSegments = CandidateText.align(coreSegments(page.textSegments, page.items.length), page.items.length,
      [] as TextSegment[]);
    this.loadedCandidates = this.loadedCandidates.concat(page.items);
    this.loadedComments = CandidateText.align(this.loadedComments, prev, '').concat(moreComments);
    this.loadedSegments = CandidateText.align(this.loadedSegments, prev, [] as TextSegment[]).concat(moreSegments);
    this.candidateTotal = page.total;
    this.root.bar.candidates.strip.total = page.total;
    this.root.bar.appendCandidates(page.items, moreComments, moreSegments);
    this.root.expanded.appendCandidates(page.items, moreComments, moreSegments);
  }

  /**
   * 中英键：中文方案 ↔ 英文方案。回中文时回到切走前的方案（持久化），绝不退化成「第一个非英文方案」。
   * 引擎里没装英文方案时退回系统英文模式。
   */
  private toggleLanguage(): void {
    this.settleBeforeSwitch();
    const schemas = this.schemaEntries();
    let active: SchemaEntry | null = null;
    for (const s of schemas) {
      if (s.active) {
        active = s;
        break;
      }
    }
    if (this.latinInput) {
      const lastId = this.statePrefs === null ? null : this.statePrefs.getString(KEY_LAST_CHINESE);
      let target: SchemaEntry | null = active !== null && active.id !== ENGLISH_SCHEMA_ID ? active : null;
      if (target === null) {
        target = this.schemaById(schemas, lastId);
      }
      if (target === null) {
        target = this.schemaById(schemas, DEFAULT_CHINESE_SCHEMA_ID);
      }
      if (target === null) {
        return;
      }
      this.session.runCommand({ kind: CMD_SELECT_SCHEMA, index: target.index, id: '' });
      return;
    }
    if (active !== null && this.statePrefs !== null) {
      this.statePrefs.putString(KEY_LAST_CHINESE, active.id);
    }
    const english = this.schemaById(schemas, ENGLISH_SCHEMA_ID);
    const cmd: EngineCommand = english !== null ? { kind: CMD_SELECT_SCHEMA, index: english.index, id: '' } :
      { kind: CMD_ENGLISH, index: 0, id: '' };
    this.session.runCommand(cmd);
  }

  private schemaById(schemas: SchemaEntry[], id: string | null): SchemaEntry | null {
    if (id === null) {
      return null;
    }
    for (const s of schemas) {
      if (s.id === id) {
        return s;
      }
    }
    return null;
  }

  /**
   * 长按：空格 → 按设置切输入法 / 语音；中英键 → 方案选择卡片（核心没起来时退回快捷面板）。
   */
  onKeyLongPress(action: KeyAction): void {
    if (action.kind === KeyActionKind.SPACE) {
      this.abandonComposition();
      const mode = this.cfgString('ui.android.space_long_press', 'none');
      if (mode === 'voice') {
        if (this.voiceInputAvailable()) {
          this.onVoiceInput();
        } else {
          this.onSwitchInputMethod();
        }
      } else if (mode === 'switch_ime') {
        this.onSwitchInputMethod();
      }
      return;
    }
    if (action.kind !== KeyActionKind.SWITCH_LANG) {
      return;
    }
    if (!this.showSchemaPicker('切换方案')) {
      this.showPanel(PanelKind.QUICK);
    }
  }

  /**
   * 首次使用：第一次在普通文本框里弹出键盘时，先弹方案卡片让用户选。只弹一次（真弹出来了才记下）。
   */
  private maybeShowFirstRunPicker(): void {
    const prefs = this.onboardingPrefs;
    if (prefs === null || prefs.getBoolean(KEY_FIRST_PICK_SHOWN, false)) {
      return;
    }
    if (!this.editor.connected || this.inputPattern !== inputMethodEngine.PATTERN_TEXT) {
      return;
    }
    // 条区要先量好才能定位卡片：下一轮再弹
    setTimeout((): void => {
      if (prefs.getBoolean(KEY_FIRST_PICK_SHOWN, false)) {
        return;
      }
      if (!this.inputViewShown || !this.editor.connected) {
        return;
      }
      if (this.showSchemaPicker('选一个输入方案（以后长按中英键随时换）')) {
        prefs.putBoolean(KEY_FIRST_PICK_SHOWN, true);
      }
    }, 0);
  }

  /** 方案选择卡片（长按中英键、首次使用共用）。@return 是否弹出（核心未就绪时为 false） */
  private showSchemaPicker(title: string): boolean {
    const schemas = this.schemaEntries();
    if (schemas.length === 0) {
      return false;
    }
    const choices = this.keyboardEntries(schemas);
    const current = this.currentEntryIndex(schemas, choices);
    const entries: PopupMenuItem[] = [];
    for (let i = 0; i < choices.length; i++) {
      entries.push(new PopupMenuItem(KeyboardChoices.menuLabelOf(choices[i].schema, choices[i].t9), `${i}`,
        i !== current, i === current));
    }
    entries.push(new PopupMenuItem(SWITCH_IME_LABEL, ACTION_SWITCH_IME, true));
    this.dismissPopup();
    this.popupOwner = PopupOwner.SCHEMA;
    this.root.bar.popup.onDismissed = (): void => {
      this.popupOwner = PopupOwner.NONE;
    };
    this.root.bar.popup.show(title, entries, false, (item: PopupMenuItem): void => {
      if (item.action === ACTION_SWITCH_IME) {
        this.onSwitchInputMethod();
        return;
      }
      const i = Number.parseInt(item.action);
      if (i >= 0 && i < choices.length) {
        this.selectSchemaFromKey(schemas, choices[i].schema, choices[i].t9);
      }
    });
    return this.root.bar.popup.isShowing;
  }

  /** 方案列表里「当前」那项的下标；英文模式下当前算英文 */
  private currentSchemaIndex(schemas: SchemaEntry[]): number {
    const english = this.latinInput;
    for (let i = 0; i < schemas.length; i++) {
      const s = schemas[i];
      if (english ? s.id === ENGLISH_SCHEMA_ID : (s.active && s.id !== ENGLISH_SCHEMA_ID)) {
        return i;
      }
    }
    return -1;
  }

  /** 从中英键 / 键盘选择面板选中一个方案；t9 非 null 时一并记下这个方案的布局 */
  private selectSchemaFromKey(schemas: SchemaEntry[], target: SchemaEntry, t9: boolean | null): void {
    if (t9 !== null && target.id !== ENGLISH_SCHEMA_ID) {
      this.setT9For(target.id, t9);
    }
    if (this.statePrefs !== null) {
      if (target.id !== ENGLISH_SCHEMA_ID) {
        this.statePrefs.putString(KEY_LAST_CHINESE, target.id);
      } else {
        for (const s of schemas) {
          if (s.active && s.id !== ENGLISH_SCHEMA_ID) {
            this.statePrefs.putString(KEY_LAST_CHINESE, s.id);
            break;
          }
        }
      }
    }
    this.settleBeforeSwitch();
    this.session.runCommand({ kind: CMD_SELECT_SCHEMA, index: target.index, id: '' });
    // 同一方案换布局时引擎不推状态，这里直接同步
    this.syncT9(target.id === ENGLISH_SCHEMA_ID, target.id);
  }

  /** 长按中英键的竖排菜单：各方案 + 切换输入法 */
  longPressOptions(action: KeyAction): KeyOptions | null {
    if (action.kind !== KeyActionKind.SWITCH_LANG) {
      return null;
    }
    const schemas = this.schemaEntries();
    if (schemas.length === 0) {
      return null;
    }
    const entries = this.keyboardEntries(schemas);
    const labels = entries.map((p: SchemaLayoutPair): string => KeyboardChoices.menuLabelOf(p.schema, p.t9));
    labels.push(SWITCH_IME_LABEL);
    return new KeyOptions(labels, Math.max(this.currentEntryIndex(schemas, entries), 0));
  }

  onKeyTouch(x: number, y: number, valid: boolean): void {
    this.session.noteTouch(x, y, valid);
  }

  onKeyGeometry(keys: KeyGeom[]): void {
    this.session.setKeyGeometry(keys);
  }

  onLongPressOption(action: KeyAction, index: number | null): void {
    if (action.kind !== KeyActionKind.SWITCH_LANG || index === null) {
      return;
    }
    const schemas = this.schemaEntries();
    const entries = this.keyboardEntries(schemas);
    if (index >= entries.length) {
      this.abandonComposition();
      this.onSwitchInputMethod();
    } else {
      this.selectSchemaFromKey(schemas, entries[index].schema, entries[index].t9);
    }
  }

  /** 空格滑动移光标（安卓连发方向键） */
  onCursorMove(delta: number): void {
    if (delta === 0) {
      return;
    }
    this.editor.moveCursorByKeys(delta);
  }

  /**
   * 退格左滑扩选：实时选中光标前 count 个字符。有编码时不碰宿主文本（整个手势等价于清空编码）。
   * 鸿蒙读不到选区文字：从光标前文截出将被选中的那段记下，抬手删除时用来记恢复。
   */
  onBackspaceSelect(count: number): void {
    if (this.composing) {
      return;
    }
    const sel = this.editor.selection();
    if (sel === null) {
      return;
    }
    const end = sel.end;
    const start = Math.max(end - count, 0);
    // 选区起点之前的文字在 getForward 里：光标在 end（扩选前选区已折叠到 end）
    const before = this.editor.textBefore(end - sel.start + (end - start));
    this.swipeSelected = before.substring(Math.max(before.length - (end - start), 0));
    this.editor.setSelection(start, end);
  }

  /** 退格滑动抬手：有编码 → 清空编码；否则删除选区 */
  onBackspaceSwipeDelete(): void {
    if (this.composing) {
      this.abandonComposition();
      return;
    }
    if (!this.editor.connected) {
      return;
    }
    const sel = this.editor.selection();
    if (sel !== null && sel.start !== sel.end) {
      const selected = this.swipeSelected;
      this.editor.deleteBefore(1);
      this.recordDeleted(selected, '', sel.start);
    }
    this.swipeSelected = '';
  }

  /** 退格上滑（正上方）抬手：有编码 → 放弃编码；否则删光标前的全部（有选区先删选区） */
  onBackspaceDeleteBeforeCursor(): void {
    if (this.composing) {
      this.abandonComposition();
      return;
    }
    if (!this.editor.connected) {
      return;
    }
    const sel0 = this.editor.selection();
    const selected = this.deleteSelectionIfAny();
    const before = this.editor.textBefore(CLEAR_ALL_MAX);
    if (before.length > 0) {
      this.editor.deleteBefore(before.length);
    }
    if (sel0 !== null) {
      this.recordDeleted(before + selected, '', anchorAfterDelete(sel0.start, before.length));
    }
  }

  /** 有选区就删掉选区，返回删掉的文字（读不到时为空串：恢复时少这一段） */
  private deleteSelectionIfAny(): string {
    const sel = this.editor.selection();
    if (sel === null || sel.start === sel.end) {
      return '';
    }
    const selected = this.swipeSelected;
    this.editor.deleteBefore(1);
    this.swipeSelected = '';
    return selected;
  }

  private panelBackspace(del: () => void): BackspaceGestureListener {
    return new PanelBackspace(this, (): void => {
      // 有编码（符号页保留条区）时先交引擎退格，引擎不接再走面板自己的删除
      if (this.composing && this.engineKey(KeyAction.BACKSPACE, false, SOURCE_TOUCH)) {
        return;
      }
      this.recordBackwardDelete(del);
    }, (): number => this.longPressDelayMs, (): boolean => this.backspaceSwipeOn);
  }

  symbolBackspaceGesture(): BackspaceGestureListener {
    return this.panelBackspace((): void => this.onSymbolBackspace());
  }

  emojiBackspaceGesture(): BackspaceGestureListener {
    return this.panelBackspace((): void => this.onEmojiBackspace());
  }

  editBackspaceGesture(): BackspaceGestureListener {
    return this.panelBackspace((): void => this.editor.deleteBefore(this.backspaceUnits()));
  }

  /** 退格上滑后左移抬手：有编码 → 清空编码；否则清空整个输入框 */
  onBackspaceClearAll(): void {
    if (this.composing) {
      this.abandonComposition();
      return;
    }
    if (!this.editor.connected) {
      return;
    }
    const sel0 = this.editor.selection();
    const selected = this.deleteSelectionIfAny();
    const before = this.editor.textBefore(CLEAR_ALL_MAX);
    const after = this.editor.textAfter(CLEAR_ALL_MAX);
    if (before.length > 0) {
      this.editor.deleteBefore(before.length);
    }
    if (after.length > 0) {
      this.editor.deleteAfter(after.length);
    }
    if (sel0 !== null) {
      this.recordDeleted(before + selected, after, anchorAfterDelete(sel0.start, before.length));
    }
  }

  /**
   * 退格单删：删前删后各取光标，两次之间那段就是删掉的，记进 deleteUndo。
   * 有编码时不记；密码框不记；引擎这一下顺带往输入框写了字也不记。
   */
  private recordBackwardDelete(del: () => void): void {
    const old: Selection | null = this.composing || this.directInput || !this.editor.connected ? null :
      this.editor.selection();
    if (old === null) {
      del();
      return;
    }
    const before = this.editor.textBefore(UNDO_PEEK_CHARS);
    const selected = old.start !== old.end ? this.swipeSelected : '';
    this.wroteText = false;
    del();
    if (this.wroteText) {
      return;
    }
    const now = this.editor.selection();
    if (now === null) {
      return;
    }
    this.deleteUndo.onBackwardDelete(before, selected, old.start, old.end, now.start, now.end, Date.now());
  }

  /**
   * 扩选删 / 删光标前 / 清空之后：记一条。恢复点 anchor 由调用方按删前选区推算（anchorAfterDelete）：
   * 安卓删完再读选区，鸿蒙删完立刻读到的光标多半还是删前的，不能用。
   */
  private recordDeleted(before: string, after: string, anchor: number): void {
    if (this.directInput) {
      return;
    }
    hilog.debug(DOMAIN, TAG, 'deleteUndo.record before=%{public}d after=%{public}d anchor=%{public}d', before.length,
      after.length, anchor);
    this.deleteUndo.record(before, after, anchor);
  }

  /** 退格下滑抬手：把最近一次删除放回原处（清空则先放前段、再放后段，光标停在中间） */
  onBackspaceRestore(): void {
    if (this.composing) {
      return;
    }
    const sel = this.editor.selection();
    if (sel === null) {
      return;
    }
    const canRestore = this.deleteUndo.canRestore;
    const e = this.deleteUndo.take(sel.start, sel.end);
    hilog.debug(DOMAIN, TAG, 'restore sel=%{public}d,%{public}d had=%{public}s got=%{public}s', sel.start, sel.end,
      `${canRestore}`, `${e !== null}`);
    if (e === null) {
      return;
    }
    if (e.before.length > 0) {
      this.editor.commitText(e.before);
    }
    if (e.after.length > 0) {
      // 安卓 commitText(after, 0)：光标停在后段开头。鸿蒙插入后光标在后段末尾，再往回挪
      this.editor.commitText(e.after);
      this.editor.moveCursorByKeys(-e.after.length);
    }
  }

  canRestoreDeleted(): boolean {
    return !this.composing && this.deleteUndo.canRestore;
  }

  /**
   * 撤销 / 重做：安卓发 Ctrl+Z / Ctrl+Shift+Z；鸿蒙 InputClient 没有发按键的接口，ExtendAction 公开枚举只有
   * 全选 / 剪切 / 复制 / 粘贴（0、3、4、5）。实测（API 26 模拟器）硬发 1、2 宿主框无反应，做不到，只提示
   */
  private sendUndoRedo(redo: boolean): void {
    if (this.composing) {
      this.abandonComposition();
    }
    this.notice(NoticeKind.FAILED, redo ? '此输入框不支持重做' : '此输入框不支持撤销');
  }

  // ── 工具栏 ───────────────────────────────────────────────────

  onToolbarAction(action: ToolbarAction): void {
    if (action === ToolbarAction.QUICK_PANEL) {
      this.showPanel(PanelKind.QUICK);
    } else {
      this.requestHideSelf();
    }
  }

  private requestHideSelf(): void {
    const kb = this.kbController;
    if (kb !== null) {
      kb.hide().catch((e: BusinessError) => {
        hilog.warn(DOMAIN, TAG, '收起键盘失败：%{public}s', e.message);
      });
    } else if (this.panel !== null) {
      this.panel.hide().catch((): void => {
      });
    }
  }

  // ── 快捷面板 ─────────────────────────────────────────────────

  onQuickCommand(cmd: EngineCommand): void {
    this.session.runCommand(cmd);
  }

  quickSchemas(): SchemaEntry[] {
    return HiddenSchemas.visible(this.schemaEntries(), this.hiddenSchemas());
  }

  onOpenPanel(target: QuickPanelTarget): void {
    switch (target) {
      case QuickPanelTarget.EMOJI:
        this.showPanel(PanelKind.EMOJI);
        break;
      case QuickPanelTarget.CLIPBOARD:
        this.showPanel(PanelKind.CLIPBOARD);
        break;
      case QuickPanelTarget.TEXT_EDIT:
        this.showPanel(PanelKind.TEXT_EDIT);
        break;
      case QuickPanelTarget.KEYBOARD_SELECT:
        this.showPanel(PanelKind.KEYBOARD_SELECT);
        break;
      default:
        break;
    }
  }

  // ── 键盘选择面板 ─────────────────────────────────────────────

  onKeyboardSelectSchema(index: number, t9: boolean): void {
    const schemas = this.schemaEntries();
    for (const s of schemas) {
      if (s.index === index) {
        this.selectSchemaFromKey(schemas, s, t9);
        return;
      }
    }
  }

  t9CapableSchemas(schemas: SchemaEntry[]): Set<string> {
    return this.t9Capable(schemas);
  }

  t9Schemas(): Set<string> {
    return this.t9SchemaSet();
  }

  onKeyboardManage(): void {
    this.openSettings('schema', null, null);
  }

  onOpenSettings(): void {
    this.openSettings(null, null, null);
  }

  onSideCustomize(t9: boolean): void {
    // 九宫格左栏的齿轮：当前方案设置里的「九宫格键盘」组；数字键盘：键盘设置的「数字键盘符号」
    let active: string | null = null;
    for (const s of this.schemaEntries()) {
      if (s.active) {
        active = s.id;
        break;
      }
    }
    if (t9 && active !== null) {
      this.openSettings('schema', `scheme:${active}`, '九宫格键盘');
    } else {
      this.openSettings('keyboard', '数字键盘符号', null);
    }
  }

  // ── 工具栏常驻按钮 ───────────────────────────────────────────

  toolbarPins(): ToolbarItem[] {
    return ToolbarItem.parse(this.cfgString(ToolbarItem.CONFIG_KEY, ToolbarItem.DEFAULT_PINS));
  }

  onToolbarPinsChanged(pins: ToolbarItem[]): void {
    if (this.userConfig !== null) {
      this.userConfig.put(ToolbarItem.CONFIG_KEY, ToolbarItem.format(pins));
    }
    this.root.bar.setPinned(this.visiblePins());
  }

  /** 实际摆上工具栏的：没有语音输入法时不摆语音，当前方案进不了临时拼音时不摆它 */
  private visiblePins(): ToolbarItem[] {
    return this.toolbarPins().filter((it: ToolbarItem): boolean => {
      if (it === ToolbarItem.VOICE) {
        return this.voiceInputAvailable();
      }
      if (it === ToolbarItem.TEMP_PINYIN) {
        return this.tempPinyinAvailable();
      }
      return true;
    });
  }

  /** 临时拼音是码表方案里临时打一个拼音；拼音、双拼、英文方案用不上 */
  tempPinyinAvailable(): boolean {
    for (const s of this.schemaEntries()) {
      if (s.active) {
        return !this.latinInput && NON_CODETABLE_SCHEMAS.indexOf(s.id) < 0;
      }
    }
    return false;
  }

  onToolbarItemFromPanel(item: ToolbarItem): void {
    this.showKeyboard();
    this.onToolbarItem(item);
  }

  onToolbarItem(item: ToolbarItem): void {
    if (item === ToolbarItem.KEYBOARD) {
      this.onOpenPanel(QuickPanelTarget.KEYBOARD_SELECT);
    } else if (item === ToolbarItem.CLIPBOARD) {
      this.onOpenPanel(QuickPanelTarget.CLIPBOARD);
    } else if (item === ToolbarItem.TEXT_EDIT) {
      this.onOpenPanel(QuickPanelTarget.TEXT_EDIT);
    } else if (item === ToolbarItem.EMOJI) {
      this.onOpenPanel(QuickPanelTarget.EMOJI);
    } else if (item === ToolbarItem.VOICE) {
      this.onVoiceInput();
    } else if (item === ToolbarItem.SWITCH_IME) {
      this.onSwitchInputMethod();
    } else if (item === ToolbarItem.SETTINGS) {
      this.onOpenSettings();
    } else if (item === ToolbarItem.ONE_HAND) {
      this.onToggleOneHand();
    } else if (item === ToolbarItem.INCOGNITO) {
      this.onToggleIncognito();
    } else if (item === ToolbarItem.TEMP_PINYIN) {
      // 替用户按一下引导键（电脑上空码时按 ` / ; 进这两个模式）
      this.sendLeadKey('`');
    } else if (item === ToolbarItem.QUICK_INPUT) {
      this.sendLeadKey(';');
    }
  }

  private sendLeadKey(key: string): void {
    if (this.directInput) {
      return;
    }
    if (this.composing) {
      this.commitDirect('');
    }
    // 工具栏按钮必须进模式：用 PHYSICAL 绕开「触摸 ; 不是引导键」的开关
    this.engineKey(KeyAction.text(key), false, SOURCE_PHYSICAL);
  }

  /**
   * 切换输入法（安卓 showInputMethodPicker 弹系统选择框）。鸿蒙的系统选择框 showOptionalInputMethods 已废弃，
   * 弹出来也不是给用户看的样子；当前输入法可以列出已启用的输入法并直接切过去，所以在键盘里自己画一张卡片。
   * 键盘没显示（只用物理键盘、电脑形态）时没处画，改去系统的输入法设置。
   */
  onSwitchInputMethod(): void {
    if (!this.keysVisible()) {
      this.openSystemImeSettings();
      return;
    }
    inputMethod.getSetting().getInputMethods(true).then((list: inputMethod.InputMethodProperty[]): void => {
      this.showImeCard(list);
    }).catch((e: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, '取输入法列表失败：%{public}d %{public}s', e.code, e.message);
      this.openSystemImeSettings();
    });
  }

  private showImeCard(list: inputMethod.InputMethodProperty[]): void {
    let current = '';
    try {
      current = inputMethod.getCurrentInputMethod().name;
    } catch (e) {
      current = '';
    }
    const choices = imeChoices(list.map((p: inputMethod.InputMethodProperty): ImeInfo =>
      new ImeInfo(p.name, p.label === undefined ? '' : p.label)), current);
    const entries: PopupMenuItem[] = choices.map((c: ImeChoice): PopupMenuItem =>
      new PopupMenuItem(c.label, `${c.index}`, !c.current, c.current));
    entries.push(new PopupMenuItem(IME_SETTINGS_LABEL, ACTION_IME_SETTINGS, true));
    this.dismissPopup();
    this.popupOwner = PopupOwner.SCHEMA;
    this.root.bar.popup.onDismissed = (): void => {
      this.popupOwner = PopupOwner.NONE;
    };
    this.root.bar.popup.show(SWITCH_IME_LABEL, entries, false, (item: PopupMenuItem): void => {
      if (item.action === ACTION_IME_SETTINGS) {
        this.openSystemImeSettings();
        return;
      }
      const i = Number.parseInt(item.action);
      if (i >= 0 && i < list.length) {
        this.switchToIme(list[i]);
      }
    });
    if (!this.root.bar.popup.isShowing) {
      this.openSystemImeSettings();
    }
  }

  private switchToIme(target: inputMethod.InputMethodProperty): void {
    if (this.composing) {
      this.abandonComposition();
    }
    inputMethod.switchInputMethod(target).then((ok: boolean): void => {
      if (!ok) {
        this.notice(NoticeKind.FAILED, '切换输入法失败');
      }
    }).catch((e: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, '切换输入法失败：%{public}d %{public}s', e.code, e.message);
      this.notice(NoticeKind.FAILED, '切换输入法失败');
    });
  }

  /** 系统的输入法设置页（启用、设默认都在那里） */
  private openSystemImeSettings(): void {
    const ctx = this.context;
    if (ctx === null) {
      return;
    }
    this.requestHideSelf();
    const want: Want = {
      bundleName: SYSTEM_SETTINGS_BUNDLE,
      abilityName: SYSTEM_SETTINGS_ABILITY,
      uri: imeSettingsUri(this.desktopWindow !== null),
    };
    ctx.startAbility(want).catch((e: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, '打开系统输入法设置失败：%{public}d %{public}s', e.code, e.message);
    });
  }

  /** 鸿蒙子类型没有 voice 模式（mode 只有 upper / lower），找不到可转发的语音输入法 */
  voiceInputAvailable(): boolean {
    return false;
  }

  private applyLearningSuspended(): void {
    const suspended = this.manualIncognito || this.fieldSuspendsLearning;
    this.session.setLearningSuspended(suspended);
    if (this.recentEmojiStore !== null) {
      this.recentEmojiStore.paused = suspended;
    }
    if (this.recentSymbolStore !== null) {
      this.recentSymbolStore.paused = suspended;
    }
    this.root.bar.setIncognito(suspended);
  }

  incognito(): boolean {
    return this.manualIncognito;
  }

  incognitoForced(): boolean {
    return this.fieldSuspendsLearning;
  }

  onToggleIncognito(): void {
    this.manualIncognito = !this.manualIncognito;
    this.applyLearningSuspended();
  }

  onVoiceInput(): void {
    this.notice(NoticeKind.FAILED, '没有可用的语音输入法');
  }

  /**
   * 打开设置页：收起键盘，startAbility 拉起 EntryAbility。给了 page / sub 就直接进那一页
   * （参数名 settings_page / settings_sub / settings_detail；设置页的路由解析尚未实现）。
   */
  private openSettings(page: string | null, sub: string | null, detail: string | null): void {
    this.requestHideSelf();
    const ctx = this.context;
    if (ctx === null) {
      return;
    }
    const params: Record<string, Object> = {};
    if (page !== null) {
      params['settings_page'] = page;
    }
    if (sub !== null) {
      params['settings_sub'] = sub;
    }
    if (detail !== null) {
      params['settings_detail'] = detail;
    }
    const want: Want = { bundleName: ctx.applicationInfo.name, abilityName: 'EntryAbility', parameters: params };
    ctx.startAbility(want).catch((e: BusinessError) => {
      hilog.warn(DOMAIN, TAG, '打开设置失败：%{public}d %{public}s', e.code, e.message);
    });
  }

  onToggleExpanded(): void {
    if (this.root.activePanel === PanelKind.EXPANDED) {
      this.showKeyboard();
    } else {
      this.showPanel(PanelKind.EXPANDED);
      this.refreshReadings();
    }
  }

  onPasteSuggestion(text: string): void {
    this.editor.commitText(text);
  }

  /** 展开页的读法栏：拉一次核心的首单元读法 */
  private refreshReadings(): void {
    this.root.expanded.setReadings(this.session.leadingReadings());
  }

  onReadingTapped(reading: LeadingReadingInfo): void {
    this.deliverResult(this.session.setLeadingReading(reading.head, reading.origLen));
  }

  onExpandedCandidateSelected(index: number): void {
    this.deliverResult(this.session.selectCandidate(index));
    // 选中即原位返回
    this.showKeyboard();
  }

  onBackToKeyboard(): void {
    this.selecting = false;
    this.showKeyboard();
  }

  // ── 面板区窗口切换（安卓 InputWindowManager）───────────────────

  private showPanel(kind: PanelKind): void {
    const r = this.root;
    if (r.activePanel === kind) {
      return;
    }
    if (kind === PanelKind.SYMBOL && this.symbolPages !== null) {
      r.symbol.categories = this.symbolPages.load();
      r.symbol.locked = this.isSymbolLocked();
    }
    if (kind === PanelKind.QUICK) {
      r.quick.refresh();
      if (this.lastStatus !== null) {
        r.quick.updateStatus(this.lastStatus);
      }
    }
    if (kind === PanelKind.KEYBOARD_SELECT) {
      r.select.refresh();
      if (this.lastStatus !== null) {
        r.select.updateStatus(this.lastStatus);
      }
    }
    if (kind === PanelKind.CLIPBOARD) {
      r.clip.refresh();
    }
    if (kind === PanelKind.TEXT_EDIT) {
      r.edit.refreshSelectState();
    }
    if (r.activePanel === PanelKind.QUICK) {
      r.quick.onDetached();
    }
    r.activePanel = kind;
    // 面板打开时条区让位（面板自带返回）；展开候选、符号页保留条区
    r.barVisible = panelKeepsBar(kind);
    r.bar.setExpanded(kind === PanelKind.EXPANDED);
    this.assocHold.set(AssocHoldReason.EXPANDED, kind === PanelKind.EXPANDED);
  }

  private showKeyboard(): void {
    this.showPanel(PanelKind.KEYBOARD);
  }

  // ── 文本编辑面板 ─────────────────────────────────────────────

  isSelecting(): boolean {
    return this.selecting;
  }

  /**
   * 编辑动作基于选区读写实现（不发带 Shift 的方向键）：选择模式下焦点端随方向键走、与锚点合成选区。
   * 全选 / 剪切 / 复制 / 粘贴走 sendExtendAction。
   */
  onEditAction(action: EditAction): void {
    if (!this.editor.connected) {
      return;
    }
    switch (action) {
      case EditAction.TOGGLE_SELECT: {
        this.selecting = !this.selecting;
        const sel = this.editor.selection();
        this.selAnchor = this.selecting && sel !== null ? sel.end : -1;
        break;
      }
      case EditAction.SELECT_ALL:
        this.editor.sendExtend(inputMethodEngine.ExtendAction.SELECT_ALL);
        this.selecting = false;
        break;
      case EditAction.CUT:
        this.editor.sendExtend(inputMethodEngine.ExtendAction.CUT);
        this.selecting = false;
        break;
      case EditAction.COPY:
        this.editor.sendExtend(inputMethodEngine.ExtendAction.COPY);
        this.selecting = false;
        break;
      case EditAction.PASTE:
        this.editor.sendExtend(inputMethodEngine.ExtendAction.PASTE);
        break;
      case EditAction.BACKSPACE:
        this.editor.deleteBefore(this.backspaceUnits());
        break;
      case EditAction.UNDO:
        this.sendUndoRedo(false);
        break;
      case EditAction.REDO:
        this.sendUndoRedo(true);
        break;
      default:
        this.moveCaret(action);
        break;
    }
    this.root.edit.refreshSelectState();
  }

  /** 方向 / 行首行尾：算出新焦点，选择模式下与锚点合成选区。读不到正文时退回方向键（能移不能选） */
  private moveCaret(action: EditAction): void {
    const sel = this.editor.selection();
    if (sel === null) {
      this.moveCaretByKeys(action);
      return;
    }
    // 正文 = 光标前 + 光标后（取文以选区两端为界：前文止于 start，后文起于 end）
    const before = this.editor.textBefore(CLEAR_ALL_MAX);
    const after = this.editor.textAfter(CLEAR_ALL_MAX);
    const base = sel.start - before.length;
    const selectedLen = sel.end - sel.start;
    // 选区里的文字读不到：用占位字符补齐长度（只影响行首行尾的判断落在选区内的少数情况）
    const text = before + 'x'.repeat(Math.max(selectedLen, 0)) + after;
    const anchor = this.selecting && this.selAnchor >= 0 ? this.selAnchor : sel.end;
    const focus = this.selecting ? (sel.start === anchor ? sel.end : sel.start) : sel.end;
    const newFocus = base + caretTarget(text, focus - base, action as number as CaretMove);
    if (this.selecting) {
      if (this.selAnchor < 0) {
        this.selAnchor = anchor;
      }
      this.editor.setSelection(Math.min(this.selAnchor, newFocus), Math.max(this.selAnchor, newFocus));
    } else {
      this.editor.setSelection(newFocus, newFocus);
    }
  }

  private moveCaretByKeys(action: EditAction): void {
    switch (action) {
      case EditAction.UP:
        this.editor.moveCursorDir(inputMethodEngine.Direction.CURSOR_UP);
        break;
      case EditAction.DOWN:
        this.editor.moveCursorDir(inputMethodEngine.Direction.CURSOR_DOWN);
        break;
      case EditAction.LEFT:
        this.editor.moveCursorDir(inputMethodEngine.Direction.CURSOR_LEFT);
        break;
      case EditAction.RIGHT:
        this.editor.moveCursorDir(inputMethodEngine.Direction.CURSOR_RIGHT);
        break;
      default:
        break;
    }
  }

  // ── 剪贴板 ───────────────────────────────────────────────────

  onPasteText(text: string): void {
    this.editor.commitText(text);
    this.showKeyboard();
  }

  onPickImage(id: string): void {
    const server = this.rpcServer;
    if (server === null) {
      return;
    }
    this.notice(NoticeKind.DONE, ClipImages.FETCHING);
    server.link.fetchImage(id).then((err: string | null): void => {
      if (err !== null) {
        this.notice(NoticeKind.FAILED, '图片获取失败：' + err);
      }
    });
  }

  onReadClip(): void {
    this.readSystemClip();
  }

  private linkSettings(): SyncClip {
    return this.rpcServer === null ? new SyncClip() : this.rpcServer.link.clipSettings();
  }

  /** 设备互联收到的东西落到键盘上（安卓 SyncHub.ClipHost） */
  private linkHost(): LinkHost {
    const host: LinkHost = {
      onClipReceived: (id: string, from: string, text: string, notify: boolean): void => {
        if (this.clipboardStore === null || !this.clipboardStore.addFromSync(text, from, id)) {
          return;
        }
        // 提示不带正文；粘贴建议与本机复制一样，只在键盘上显示
        const c = this.linkSettings();
        const suggest = !this.directInput && this.clipSuggestionEnabled;
        this.received('text:' + from, notify, receivedToast(from, c.notify, c.autoWrite), (n: number): string =>
          receivedLine(from, c.notify, c.autoWrite, suggest && !this.composing, n));
        if (suggest) {
          this.root.bar.showClipSuggestion(text);
        }
      },
      writeClipboard: (text: string): Promise<boolean> => {
        // 先登记：监听报回的那一次只留内存，不进历史文件
        this.clipboardStore?.expectSyncWrite(text);
        return writeTextClip(text);
      },
      onImageOffered: (id: string, from: string, size: number, thumb: Uint8Array, notify: boolean): void => {
        if (this.clipboardStore === null || !this.clipboardStore.addImageFromSync(id, from, size, thumb)) {
          return;
        }
        const mode = this.linkSettings().notify;
        this.received('image:' + from, notify, ClipImages.receivedToast(from, mode), (n: number): string =>
          ClipImages.receivedLine(from, mode, n));
      },
      // 鸿蒙没有把图片直接插进输入框的接口，一律放进系统剪贴板
      writeImage: (png: Uint8Array): Promise<boolean> => writePngClip(png).then((ok: boolean): boolean => {
        this.notice(NoticeKind.DONE, ClipImages.ON_CLIPBOARD);
        return ok;
      }),
      onNotice: (text: string, problem: boolean): void =>
        this.notice(problem ? NoticeKind.PROBLEM : NoticeKind.MESSAGE, text),
      onClipDisabled: (): void => this.clipboardStore?.clearSync(),
    };
    return host;
  }

  /**
   * 系统剪贴板监听（安卓 ClipboardManager.OnPrimaryClipChangedListener）：变化时读出文本交给
   * ClipboardStore.offerClip（入库规则在那里）。读其他应用复制的内容需要 ohos.permission.READ_PASTEBOARD，
   * 拿不到时只记一笔日志，剪贴板面板改放系统的粘贴控件（onReadClip）。
   */
  private startClipboardWatch(): void {
    try {
      pasteboard.getSystemPasteboard().on('update', this.onClipCb);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, '剪贴板监听失败：%{public}s', (e as Error).message);
    }
  }

  private stopClipboardWatch(): void {
    try {
      pasteboard.getSystemPasteboard().off('update', this.onClipCb);
    } catch (e) {
      // 没注册上，无害
    }
  }

  private readSystemClip(): void {
    const store = this.clipboardStore;
    if (store === null) {
      return;
    }
    try {
      const data = pasteboard.getSystemPasteboard().getDataSync();
      const sensitive = isSensitiveClipTag(data.getProperty().tag);
      const mimes = data.getMimeTypes();
      if (!sensitive && hasImage(mimes)) {
        if (!isSyncedImage(data)) {
          store.offerImage(mimes, new PasteImageSource(data));
        }
        return;
      }
      const text = data.getPrimaryText();
      store.offerClip(text === undefined ? null : text, sensitive, ClipEntries.isText(mimes));
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(DOMAIN, TAG, '读剪贴板失败：%{public}d %{public}s', err.code, err.message);
    }
  }

  /** 剪贴板面板用的存储 */
  clipStore(): ClipboardStore | null {
    return this.clipboardStore;
  }

  // ── 表情面板 ─────────────────────────────────────────────────

  onEmojiSelected(emoji: string): void {
    this.commitDirect(emoji);
  }

  // ── 分类符号页 ───────────────────────────────────────────────

  onSymbolSelected(symbol: string): void {
    this.commitDirect(symbol);
  }

  private setBarFrame(items: string[]): void {
    this.loadedCandidates = items;
    this.loadedComments = [];
    this.loadedSegments = [];
    this.candidateTotal = items.length;
    this.root.bar.candidates.strip.total = items.length;
    this.root.bar.setCandidateFrame(items, '', '', 1, 1);
  }

  private showT9Symbols(): void {
    this.t9SymbolsInBar = true;
    this.setBarFrame(T9_BAR_SYMBOLS);
  }

  private hideT9Symbols(): void {
    this.t9SymbolsInBar = false;
    this.setBarFrame([]);
  }

  /** 符号页打开：没在打字时把最近用过的符号摆进条区候选行；收起时还原 */
  onSymbolPageShown(shown: boolean): void {
    if (shown) {
      if (this.composing || this.recentSymbolStore === null) {
        return;
      }
      const recent = this.recentSymbolStore.list();
      hilog.debug(DOMAIN, TAG, 'symbolPage recent=%{public}d composing=%{public}s', recent.length, `${this.composing}`);
      if (recent.length === 0) {
        return;
      }
      this.symbolHistoryInBar = true;
      this.setBarFrame(recent);
    } else if (this.symbolHistoryInBar) {
      this.symbolHistoryInBar = false;
      this.setBarFrame([]);
    }
  }

  onSymbolBackspace(): void {
    this.editor.deleteBefore(this.backspaceUnits());
  }

  /** 回到进来前的那一层：键盘的层没动过 */
  onSymbolBack(): void {
    this.showKeyboard();
  }

  isSymbolLocked(): boolean {
    return this.cfgBool('ui.android.symbol_lock', false);
  }

  onSymbolLockChanged(locked: boolean): void {
    if (this.userConfig !== null) {
      this.userConfig.put('ui.android.symbol_lock', locked);
    }
  }

  /**
   * 不经引擎、原样上屏（数字键盘、符号页、表情）。有编码时先把首选上屏（没有候选就上屏原文），
   * 再接这个字符——与在编码后打一个标点的效果一样。
   */
  private commitDirect(text: string): void {
    this.deleteUndo.invalidate();
    if (this.composing && !this.directInput) {
      if (this.loadedCandidates.length > 0) {
        this.deliverResult(this.session.selectCandidatePlain(0));
      } else {
        this.engineKey(KeyAction.ENTER, false, SOURCE_TOUCH);
      }
    }
    this.editor.commitText(text);
  }

  onEmojiBackspace(): void {
    this.editor.deleteBefore(this.backspaceUnits());
  }

  // ── 电脑形态候选窗（鸿蒙 PC / 二合一）──────────────────────────

  /** 实体键盘开始打字：面板切成候选窗（收起软键盘），组字改在光标旁显示 */
  private enterDesktopTyping(): void {
    const w = this.desktopWindow;
    if (this.desktopTyping || w === null) {
      return;
    }
    // 先置位：切状态时系统会报 keyboardHide，那时不能清组字
    this.desktopTyping = true;
    this.refreshDesktopConfig();
    if (!w.activate()) {
      this.desktopTyping = false;
    }
    this.refreshToolbar();
  }

  /** 离开输入框：面板切回软键盘，下个输入框照常弹出 */
  private leaveDesktopTyping(): void {
    const w = this.desktopWindow;
    if (!this.desktopTyping || w === null) {
      return;
    }
    this.desktopTyping = false;
    w.deactivate();
    // 切回固定面板后尺寸与避让区要重新下发
    this.appliedPanelKey = '';
    this.checkPanelSize();
  }

  private refreshDesktopConfig(): void {
    const snap = this.session.configSnapshot();
    if (snap === null) {
      return;
    }
    try {
      this.desktopCfg = flattenConfig(parseToml(snap));
    } catch (e) {
      hilog.warn(DOMAIN, TAG, '读引擎配置失败：%{public}s', (e as Error).message);
    }
  }

  private deskStr(key: string, def: string): string {
    const v = this.desktopCfg.get(key);
    return typeof v === 'string' ? v as string : def;
  }

  private deskNum(key: string, def: number): number {
    const v = this.desktopCfg.get(key);
    return typeof v === 'number' ? v as number : def;
  }

  /** 候选窗外观：电脑版同名配置（引擎配置，不是键盘的 keyboard.toml） */
  private desktopLook(): DesktopLook {
    const look = new DesktopLook();
    look.vertical = this.deskStr('ui.candidate.layout', 'horizontal') === 'vertical';
    // 电脑版 ui.theme.style：浅色 / 深色 / 跟随系统
    const style = this.deskStr('ui.theme.style', 'system');
    look.dark = style === 'dark' || (style !== 'light' && this.systemNight());
    try {
      look.scale = display.getDefaultDisplaySync().densityPixels;
    } catch (e) {
      look.scale = this.density;
    }
    look.fontSize = this.deskNum('ui.candidate.font_size', 0);
    look.fontFamily = this.deskStr('ui.font.family', '');
    look.fontWeight = this.deskNum('ui.font.weight', 0);
    return look;
  }

  private updateDesktopWindow(hasCandidates: boolean, preedit: string, caret: number, modeLabel: string,
    selected: number, page: number, totalPages: number): void {
    const w = this.desktopWindow;
    if (w === null) {
      return;
    }
    if (!this.desktopTyping) {
      w.hide();
      return;
    }
    const f = new DesktopFrame();
    f.preedit = preedit;
    f.caret = caret;
    f.modeLabel = modeLabel;
    f.selected = selected;
    f.page = page;
    f.totalPages = totalPages;
    const pc = hasCandidates ? this.session.pageCandidates() : null;
    this.desktopPageOffset = pc === null ? 0 : pc.offset;
    const items = pc === null ? [] : pc.items;
    const comments = pc === null ? [] : pc.comments;
    w.update(f, new PageCandidates(items, comments), this.desktopLook(), this.deskStr('ui.theme.name', 'default'));
  }

  /** 鼠标点候选窗（位图 px）：候选上屏，箭头翻页 */
  onDesktopClick(x: number, y: number): void {
    const w = this.desktopWindow;
    if (w === null || !this.desktopTyping) {
      return;
    }
    // 菜单开着：这一下只是「点菜单外面」，收起菜单
    if (w.menuOpen) {
      w.closeMenu();
      return;
    }
    const tag = w.hitAt(x, y);
    if (tag === PAGE_PREV_TAG || tag === PAGE_NEXT_TAG) {
      this.session.pageClick(tag === PAGE_NEXT_TAG);
    } else if (tag >= 0) {
      this.onCandidateSelected(this.desktopPageOffset + tag);
    }
  }

  /** 右键按下（位图 px）：在所点候选旁弹菜单（项由核心按候选类型给）；点在别处只收起已开的菜单 */
  onDesktopRightPress(x: number, y: number): void {
    const w = this.desktopWindow;
    if (w === null || !this.desktopTyping) {
      return;
    }
    w.closeMenu();
    const tag = w.hitAt(x, y);
    if (tag < 0 || tag >= PAGE_PREV_TAG) {
      this.desktopMenuIndex = -1;
      return;
    }
    this.desktopMenuIndex = this.desktopPageOffset + tag;
    const items: DesktopMenuItem[] = [];
    for (const it of this.session.candidateMenu(this.desktopMenuIndex)) {
      items.push(new DesktopMenuItem(it.label, it.action, it.enabled));
    }
    w.openMenu(tag, items, this.desktopLook().scale);
  }

  /** 右键菜单选了一项：「复制」写剪贴板，其余交核心（置顶 / 删词……，候选随即刷新） */
  onDesktopMenu(action: string): void {
    const index = this.desktopMenuIndex;
    this.desktopMenuIndex = -1;
    if (this.desktopWindow !== null) {
      this.desktopWindow.closeMenu();
    }
    if (index < 0) {
      return;
    }
    if (action === 'copy') {
      const w = this.session.candidateWindow(index, 1);
      if (w !== null && w.items.length > 0) {
        this.copyCandidate(w.items[0]);
      }
      return;
    }
    this.session.candidateMenuRun(index, action);
  }

  // ── 电脑形态工具栏 ─────────────────────────────────────────────

  private savedToolbarAnchor(): ToolbarAnchor | null {
    const raw = this.statePrefs === null ? null : this.statePrefs.getString(TOOLBAR_ANCHOR_KEY);
    if (raw === null) {
      return null;
    }
    const parts = raw.split(',');
    const right = Number(parts[0]);
    const bottom = Number(parts.length > 1 ? parts[1] : '');
    return Number.isFinite(right) && Number.isFinite(bottom) ? { right: right, bottom: bottom } : null;
  }

  // ── 子类型（任务栏输入法指示）──────────────────────────────────

  /** 系统当前显示的子类型 id；切换在途时已先记成目标 */
  private shownSubtypeId: string = '';
  /** 本输入法声明的子类型（第一次同步时向系统取） */
  private subtypes: InputMethodSubtype[] | null = null;
  /** 已按当前方案同步过指示（之前系统报来的子类型不当作用户选择） */
  private subtypeSynced: boolean = false;

  /** 在任务栏菜单里选了子类型：切到同 id 的方案（英文子类型 = 英文方案，同中英键） */
  private onSubtypeSelected(id: string): void {
    this.shownSubtypeId = id;
    // 还没按方案同步过（输入法刚起、系统报的是它记着的子类型）：以方案为准，反过来改指示
    if (!this.subtypeSynced) {
      this.syncSubtype();
      return;
    }
    const cur = subtypeIdFor(this.activeSchemaId(), this.latinInput);
    if (id === cur) {
      return;
    }
    const schemas = this.schemaEntries();
    const target = this.schemaById(schemas, id);
    if (target === null) {
      hilog.warn(DOMAIN, TAG, '子类型 %{public}s 没有对应的已启用方案', id);
      return;
    }
    this.selectSchemaFromKey(schemas, target, null);
  }

  private activeSchemaId(): string | null {
    for (const s of this.schemaEntries()) {
      if (s.active) {
        return s.id;
      }
    }
    return null;
  }

  /** 方案 / 中英变了（状态推送、切方案忙完）：任务栏指示跟着换（电脑形态才有任务栏；导入的方案没有子类型，指示不动） */
  private syncSubtype(): void {
    // 切方案的命令还在队里时方案列表是旧缓存，按它同步会把指示改错（系统再回调过来就成了误选）：等忙完再同步
    if (this.desktopToolbar === null || this.session.busy) {
      return;
    }
    const want = subtypeIdFor(this.activeSchemaId(), this.latinInput);
    if (want === null) {
      return;
    }
    this.subtypeSynced = true;
    if (want === this.shownSubtypeId) {
      return;
    }
    this.shownSubtypeId = want;
    const list = this.subtypes;
    if (list === null) {
      inputMethod.getSetting().listCurrentInputMethodSubtype().then((l: InputMethodSubtype[]): void => {
        this.subtypes = l;
        this.switchSubtype(l, want);
      }).catch((e: BusinessError): void => {
        this.shownSubtypeId = '';
        hilog.warn(DOMAIN, TAG, '取子类型失败：%{public}d %{public}s', e.code, e.message);
      });
    } else {
      this.switchSubtype(list, want);
    }
  }

  private switchSubtype(list: InputMethodSubtype[], id: string): void {
    for (const st of list) {
      if (st.id === id) {
        inputMethod.switchCurrentInputMethodSubtype(st).catch((e: BusinessError): void => {
          this.shownSubtypeId = '';
          hilog.warn(DOMAIN, TAG, '切换子类型失败：%{public}d %{public}s', e.code, e.message);
        });
        return;
      }
    }
  }

  /** 按配置与输入状态刷新工具栏（电脑版 ui.toolbar.visible / items）；关着或没在输入框里就收起 */
  private refreshToolbar(): void {
    const t = this.desktopToolbar;
    if (t === null) {
      return;
    }
    const visible = this.desktopCfg.get('ui.toolbar.visible');
    if (visible === false || !this.editor.connected) {
      t.hide();
      return;
    }
    const raw = this.desktopCfg.get('ui.toolbar.items');
    const cfg: string[] = Array.isArray(raw) ? (raw as Object[]).map((o: Object): string => `${o}`) : [];
    const st = new ToolbarStatus();
    const s = this.lastStatus;
    if (s !== null) {
      st.chineseMode = s.chineseMode;
      st.latinInput = s.latinInput;
      st.iconLabel = s.iconLabel;
      st.fullWidth = s.fullWidth;
      st.chinesePunct = s.chinesePunct;
      st.s2tEnabled = s.s2tEnabled;
    }
    const softShown = !this.desktopTyping && this.inputViewShown;
    t.show(toolbarCells(toolbarItems(cfg), st, softShown), this.desktopLook().dark);
  }

  /** 点工具栏的格：同电脑版各格的左键动作 */
  onToolbarClick(key: string): void {
    if (key === 'mode') {
      this.toggleLanguage();
    } else if (key === 'punct') {
      this.session.runCommand(EngineCmds.togglePunct());
    } else if (key === 'full_width') {
      this.session.runCommand(EngineCmds.toggleWidth());
    } else if (key === 's2t') {
      this.session.runCommand(EngineCmds.toggleS2t());
    } else if (key === 'soft_keyboard') {
      this.toggleSoftKeyboard();
    } else if (key === 'settings') {
      this.openSettings(null, null, null);
    }
    this.refreshToolbar();
  }

  /** 软键盘格：实体键盘打字中 → 切回软键盘弹出；软键盘开着 → 收起 */
  private toggleSoftKeyboard(): void {
    const panel = this.panel;
    if (panel === null) {
      return;
    }
    if (this.desktopTyping) {
      this.leaveDesktopTyping();
      panel.show().catch((e: BusinessError) => {
        hilog.warn(DOMAIN, TAG, '弹出软键盘失败：%{public}d %{public}s', e.code, e.message);
      });
    } else if (this.inputViewShown) {
      panel.hide().catch((e: BusinessError) => {
        hilog.warn(DOMAIN, TAG, '收起软键盘失败：%{public}d %{public}s', e.code, e.message);
      });
    }
  }

  /** 拖工具栏：phase 0 开始 / 1 移动（相对起点的位移 px）/ 2 松手 */
  onToolbarDrag(phase: number, dx: number, dy: number): void {
    const t = this.desktopToolbar;
    if (t === null) {
      return;
    }
    if (phase === 0) {
      t.dragBegin();
    } else if (phase === 1) {
      t.dragMove(dx, dy);
    } else {
      t.dragEnd();
    }
  }

  /** 鼠标在候选窗上移动（位图 px；离开传负数）：悬停高亮 */
  onDesktopHover(x: number, y: number): void {
    const w = this.desktopWindow;
    if (w !== null) {
      w.setHover(x < 0 ? -1 : w.hitAt(x, y));
    }
  }

  // ── 只露条区（物理键盘）──────────────────────────────────────

  private applyHardKeyboardOnly(): void {
    this.root.hardKeyboardOnly = this.hardKeyboardOnly;
    this.checkPanelSize();
  }
}
