// IME 层（对应安卓 WindInputImeService 的核心部分）：输入法生命周期、按键进核心、执行编辑指令。
//
// 通道形状同安卓：
//   正向  面板页按键 → onKey → WindCore.press → KeyResult.ops 按序执行；consumed=false 走默认行为
//   反向  核心泵线程 → ThreadsafeFunction → onUiEvent（已在 JS 线程上）→ KeyboardState
//
// 组合区：同安卓默认（inline_preedit 关），编码只显示在自绘编码栏，SetComposition 不写进输入框。

import { inputMethodEngine, InputMethodExtensionContext } from '@kit.IMEKit';
import { display } from '@kit.ArkUI';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  WindCore, KeyResult, EditOp, UiEvent, PressKey, SchemaInfo, EngineCommand, CandidateWindow, initLogging,
} from 'libwind_harmony.so';
import { DataDirs, prepareDataDirs } from '../core/DataDirs';
import { KeyboardState, KeyLayer, ShiftState, STATE_KEY } from './KeyboardState';

const DOMAIN = 0x0057;
const TAG = 'WindIme';

// 与 rust/wind-harmony 的常量一一对应
const OP_COMMIT = 0;
const OP_DELETE_BACKWARD = 2;
const OP_REPLACE_BACKWARD = 3;
const OP_MOVE_CURSOR = 4;
const KEY_CHAR = 0;
const KEY_SPACE = 1;
const KEY_BACKSPACE = 2;
const KEY_ENTER = 3;
const SOURCE_TOUCH = 0;
const CMD_ENGLISH = 0;
const CMD_SELECT_SCHEMA = 1;
const UI_CANDIDATES = 0;
const UI_HIDE = 1;
const UI_STATUS = 2;
const UI_TOAST = 3;

const ENGLISH_SCHEMA_ID = 'english';
const DEFAULT_SCHEMA_ID = 'wubi86';
/** 一次拉多少候选：铺满候选栏一两屏即可，滚到尾部再续取 */
const CANDIDATE_WINDOW = 40;

/** 面板几何（vp）：候选栏 + 4 行键 + 上下留白 */
export const BAR_HEIGHT = 46;
export const KEY_ROW_HEIGHT = 54;
export const PANEL_PADDING = 6;

/** 面板页发来的按键动作 */
export enum KeyAction {
  CHAR = 0,
  SPACE = 1,
  BACKSPACE = 2,
  ENTER = 3,
  SHIFT = 4,
  LAYER = 5,
  LANGUAGE = 6,
  /** 原样上屏（数字页符号等不进核心的字符） */
  LITERAL = 7,
}

const PREFS_NAME = 'ime_state';
const KEY_LAST_CHINESE = 'last_chinese_schema';

export class ImeController {
  private static instance: ImeController | null = null;

  private context: InputMethodExtensionContext | null = null;
  private ability: inputMethodEngine.InputMethodAbility = inputMethodEngine.getInputMethodAbility();
  private panel: inputMethodEngine.Panel | null = null;
  private client: inputMethodEngine.InputClient | null = null;
  private core: WindCore | null = null;
  private prefs: preferences.Preferences | null = null;
  /** 宿主直出：密码框、数字框等，按键绝不进核心（核心的英文判断含密码框强制英文） */
  private directInput: boolean = false;
  private enterKeyType: number = inputMethodEngine.ENTER_KEY_TYPE_UNSPECIFIED;
  private state: KeyboardState = new KeyboardState();
  private toastTimer: number = -1;
  // off('inputStop') 必须传回同一个函数对象，所以两个回调都存成字段
  private onStartCb = (_kb: inputMethodEngine.KeyboardController, client: inputMethodEngine.InputClient): void => {
    this.onInputStart(client);
  };
  private onStopCb = (): void => {
    this.onInputStop();
  };

  static get(): ImeController {
    if (ImeController.instance === null) {
      ImeController.instance = new ImeController();
    }
    return ImeController.instance;
  }

  // ── 生命周期 ──────────────────────────────────────────────────

  onCreate(context: InputMethodExtensionContext): void {
    this.context = context;
    AppStorage.setOrCreate<KeyboardState>(STATE_KEY, this.state);
    this.prefs = preferences.getPreferencesSync(context, { name: PREFS_NAME });
    this.initCore(context);
    this.createPanel(context);
    this.registerListeners();
  }

  onDestroy(): void {
    this.ability.off('inputStart', this.onStartCb);
    this.ability.off('inputStop', this.onStopCb);
    if (this.panel !== null && this.context !== null) {
      this.ability.destroyPanel(this.panel);
      this.panel = null;
    }
    this.core = null;
  }

  private initCore(context: InputMethodExtensionContext): void {
    initLogging('info');
    let dirs: DataDirs;
    try {
      dirs = prepareDataDirs(context);
    } catch (e) {
      hilog.error(DOMAIN, TAG, '出厂数据拷出失败：%{public}s', (e as BusinessError).message);
      return;
    }
    this.core = new WindCore(dirs.dataDir, dirs.userRoot, dirs.localRoot, DEFAULT_SCHEMA_ID,
      (ev: UiEvent) => this.onUiEvent(ev));
    this.state.ready = true;
    this.refreshSchemaName();
  }

  private createPanel(context: InputMethodExtensionContext): void {
    const info: inputMethodEngine.PanelInfo = {
      type: inputMethodEngine.PanelType.SOFT_KEYBOARD,
      flag: inputMethodEngine.PanelFlag.FLG_FIXED,
    };
    this.ability.createPanel(context, info).then((panel: inputMethodEngine.Panel) => {
      this.panel = panel;
      this.resizePanel();
      return panel.setUiContent('pages/Keyboard');
    }).catch((e: BusinessError) => {
      hilog.error(DOMAIN, TAG, '创建键盘面板失败：%{public}d %{public}s', e.code, e.message);
    });
  }

  /** 面板宽 = 屏宽，高 = 候选栏 + 4 行键（Panel.resize 的单位是 px） */
  private resizePanel(): void {
    if (this.panel === null) {
      return;
    }
    const d = display.getDefaultDisplaySync();
    const heightVp = BAR_HEIGHT + KEY_ROW_HEIGHT * 4 + PANEL_PADDING * 2;
    this.panel.resize(d.width, Math.round(heightVp * d.densityPixels)).catch((e: BusinessError) => {
      hilog.error(DOMAIN, TAG, '调整面板尺寸失败：%{public}s', e.message);
    });
  }

  private registerListeners(): void {
    this.ability.on('inputStart', this.onStartCb);
    this.ability.on('inputStop', this.onStopCb);
  }

  private onInputStart(client: inputMethodEngine.InputClient): void {
    this.client = client;
    let attr: inputMethodEngine.EditorAttribute | null = null;
    try {
      attr = client.getEditorAttributeSync();
    } catch (e) {
      hilog.warn(DOMAIN, TAG, '读输入框属性失败：%{public}s', (e as BusinessError).message);
    }
    const pattern = attr !== null ? attr.inputPattern : inputMethodEngine.PATTERN_TEXT;
    this.enterKeyType = attr !== null ? attr.enterKeyType : inputMethodEngine.ENTER_KEY_TYPE_UNSPECIFIED;
    this.directInput = isDirectInputPattern(pattern);
    this.state.enterLabel = enterLabelOf(this.enterKeyType);
    this.state.shift = ShiftState.OFF;
    this.state.layer = isNumericPattern(pattern) ? KeyLayer.NUMBER : KeyLayer.ALPHA;
    this.clearCandidates();
    if (this.core !== null) {
      // 无痕：每次都按当前输入框显式传，不传会把上一个密码框的暂停带进普通输入框
      this.core.setLearningSuspended(isPasswordPattern(pattern));
      this.core.focusGained();
      this.core.setPrecedingText(this.textBeforeCursor(64));
    }
    this.refreshLatin();
  }

  private onInputStop(): void {
    if (this.core !== null) {
      this.core.focusLost();
    }
    this.clearCandidates();
    this.client = null;
  }

  // ── 反向通道 ──────────────────────────────────────────────────

  private onUiEvent(ev: UiEvent): void {
    switch (ev.kind) {
      case UI_CANDIDATES:
        if (ev.candidates !== undefined) {
          this.state.preedit = ev.candidates.composing ? ev.candidates.preedit : '';
          this.pullCandidates();
        }
        break;
      case UI_HIDE:
        this.clearCandidates();
        break;
      case UI_STATUS:
        if (ev.status !== undefined) {
          this.state.modeLabel = ev.status.iconLabel;
          this.state.latinInput = this.directInput || ev.status.latinInput;
          this.refreshSchemaName();
        }
        break;
      case UI_TOAST:
        if (ev.text !== undefined) {
          this.showToast(ev.text);
        }
        break;
      default:
        break;
    }
  }

  private pullCandidates(): void {
    if (this.core === null) {
      return;
    }
    const w: CandidateWindow = this.core.candidates(0, CANDIDATE_WINDOW);
    this.state.candidates = w.items;
    this.state.candidateTotal = w.total;
    this.state.selected = w.total > 0 ? w.selected : -1;
  }

  /** 候选栏滚到尾部时续取 */
  loadMoreCandidates(): void {
    if (this.core === null || this.state.candidates.length >= this.state.candidateTotal) {
      return;
    }
    const w = this.core.candidates(this.state.candidates.length, CANDIDATE_WINDOW);
    if (w.rebuilt) {
      // 核心扩容重建：前面已取到的候选可能变了，整份重取
      this.state.candidates = this.core.candidates(0, this.state.candidates.length + CANDIDATE_WINDOW).items;
    } else {
      this.state.candidates = this.state.candidates.concat(w.items);
    }
    this.state.candidateTotal = w.total;
  }

  private clearCandidates(): void {
    this.state.preedit = '';
    this.state.candidates = [];
    this.state.candidateTotal = 0;
    this.state.selected = -1;
  }

  private showToast(text: string): void {
    this.state.toast = text;
    if (this.toastTimer >= 0) {
      clearTimeout(this.toastTimer);
    }
    this.toastTimer = setTimeout(() => {
      this.state.toast = '';
      this.toastTimer = -1;
    }, 1500);
  }

  // ── 正向通道：面板页按键 ─────────────────────────────────────────

  /** 面板页的按键入口。`text` 只对 CHAR / LITERAL 有意义 */
  onKey(action: KeyAction, text: string): void {
    switch (action) {
      case KeyAction.SHIFT:
        this.state.shift = this.state.shift === ShiftState.OFF ? ShiftState.ONCE :
          (this.state.shift === ShiftState.ONCE ? ShiftState.LOCKED : ShiftState.OFF);
        return;
      case KeyAction.LAYER:
        this.state.layer = this.state.layer === KeyLayer.ALPHA ? KeyLayer.NUMBER : KeyLayer.ALPHA;
        return;
      case KeyAction.LANGUAGE:
        this.toggleLanguage();
        return;
      case KeyAction.CHAR:
        this.pressChar(text);
        return;
      case KeyAction.LITERAL:
        this.pressLiteral(text);
        return;
      case KeyAction.SPACE:
        this.pressSimple(KEY_SPACE, () => this.insert(' '));
        return;
      case KeyAction.BACKSPACE:
        this.pressSimple(KEY_BACKSPACE, () => this.deleteBefore(1));
        return;
      case KeyAction.ENTER:
        this.pressSimple(KEY_ENTER, () => this.defaultEnter());
        return;
      default:
        return;
    }
  }

  private pressChar(ch: string): void {
    const shifted = this.state.shift !== ShiftState.OFF;
    const out = shifted ? ch.toUpperCase() : ch;
    if (this.state.shift === ShiftState.ONCE) {
      this.state.shift = ShiftState.OFF;
    }
    if (this.directInput || this.core === null) {
      this.insert(out);
      return;
    }
    const key: PressKey = { kind: KEY_CHAR, ch: ch, shifted: shifted };
    const r = this.core.press(key, SOURCE_TOUCH);
    this.applyOps(r);
    if (!r.consumed) {
      this.insert(out);
    }
  }

  private pressLiteral(text: string): void {
    if (this.directInput || this.core === null) {
      this.insert(text);
      return;
    }
    const r = this.core.pressLiteral(text);
    this.applyOps(r);
    if (!r.consumed) {
      // 有编码时先顶首选再上屏符号（同安卓 commitDirect）
      if (this.state.candidateTotal > 0) {
        this.applyOps(this.core.selectCandidatePlain(Math.max(this.state.selected, 0)));
      }
      this.insert(text);
    }
  }

  private pressSimple(kind: number, fallback: () => void): void {
    if (this.directInput || this.core === null) {
      fallback();
      return;
    }
    const key: PressKey = { kind: kind, ch: '', shifted: false };
    const r = this.core.press(key, SOURCE_TOUCH);
    this.applyOps(r);
    if (!r.consumed) {
      fallback();
    }
  }

  selectCandidate(index: number): void {
    if (this.core === null) {
      return;
    }
    this.applyOps(this.core.selectCandidate(index));
  }

  /**
   * 中英切换（同安卓 toggleLanguage）。英文在本端是一个**方案**，`SelectSchema` 会把 chineseMode
   * 设回 true，所以判据只能用 latinInput；回中文时回到切走前的方案，绝不退化成「第一个非英文方案」。
   */
  private toggleLanguage(): void {
    if (this.core === null || this.directInput) {
      return;
    }
    const schemas: SchemaInfo[] = this.core.schemas();
    let active: SchemaInfo | null = null;
    for (const s of schemas) {
      if (s.active) {
        active = s;
      }
    }
    if (this.state.latinInput) {
      const lastId = this.prefs !== null ? this.prefs.getSync(KEY_LAST_CHINESE, DEFAULT_SCHEMA_ID) as string :
        DEFAULT_SCHEMA_ID;
      let target = -1;
      for (let i = 0; i < schemas.length; i++) {
        if (active !== null && active.id !== ENGLISH_SCHEMA_ID && schemas[i].id === active.id) {
          target = i;
        }
      }
      if (target < 0) {
        target = schemas.findIndex((s: SchemaInfo) => s.id === lastId);
      }
      if (target < 0) {
        target = schemas.findIndex((s: SchemaInfo) => s.id === DEFAULT_SCHEMA_ID);
      }
      if (target >= 0) {
        this.runCommand({ kind: CMD_SELECT_SCHEMA, index: target, id: '' });
      }
      return;
    }
    if (active !== null && this.prefs !== null) {
      this.prefs.putSync(KEY_LAST_CHINESE, active.id);
      this.prefs.flush();
    }
    const english = schemas.findIndex((s: SchemaInfo) => s.id === ENGLISH_SCHEMA_ID);
    if (english >= 0) {
      this.runCommand({ kind: CMD_SELECT_SCHEMA, index: english, id: '' });
    } else {
      this.runCommand({ kind: CMD_ENGLISH, index: 0, id: '' });
    }
  }

  /** 循环切到下一个方案（候选栏左侧方案键） */
  nextSchema(): void {
    if (this.core === null) {
      return;
    }
    const schemas = this.core.schemas();
    if (schemas.length === 0) {
      return;
    }
    const cur = schemas.findIndex((s: SchemaInfo) => s.active);
    let next = (cur + 1) % schemas.length;
    // 英文由中英键负责，方案键只在中文方案间轮转
    if (schemas[next].id === ENGLISH_SCHEMA_ID && schemas.length > 1) {
      next = (next + 1) % schemas.length;
    }
    this.runCommand({ kind: CMD_SELECT_SCHEMA, index: next, id: '' });
  }

  private runCommand(cmd: EngineCommand): void {
    if (this.core !== null) {
      this.core.runCommand(cmd);
    }
  }

  private refreshSchemaName(): void {
    if (this.core === null) {
      return;
    }
    for (const s of this.core.schemas()) {
      if (s.active) {
        this.state.schemaName = s.name;
      }
    }
  }

  private refreshLatin(): void {
    if (this.directInput) {
      this.state.latinInput = true;
    }
  }

  // ── 编辑指令执行 ──────────────────────────────────────────────

  private applyOps(r: KeyResult): void {
    for (const op of r.ops) {
      this.applyOp(op);
    }
  }

  private applyOp(op: EditOp): void {
    switch (op.kind) {
      case OP_COMMIT:
        this.insert(op.text);
        break;
      case OP_DELETE_BACKWARD:
        this.deleteBefore(op.count);
        break;
      case OP_REPLACE_BACKWARD:
        this.deleteBefore(op.count);
        this.insert(op.text);
        break;
      case OP_MOVE_CURSOR:
        this.moveCursor(op.delta);
        break;
      default:
        // SetComposition：编码只在编码栏显示（同安卓默认），不写进输入框
        break;
    }
  }

  private insert(text: string): void {
    if (this.client === null || text.length === 0) {
      return;
    }
    try {
      this.client.insertTextSync(text);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, '上屏失败：%{public}s', (e as BusinessError).message);
    }
  }

  /**
   * 删光标前 `count` 个**码点**。核心按字符计数，而 deleteForward 的单位是 UTF-16 码元，
   * emoji 等增补平面字符直接删会删半个——先取光标前文本换算码元数。
   * （鸿蒙命名：deleteForward 删光标**前**，deleteBackward 删光标后。）
   */
  private deleteBefore(count: number): void {
    if (this.client === null || count <= 0) {
      return;
    }
    try {
      const before = this.client.getForwardSync(count * 2);
      this.client.deleteForwardSync(utf16LengthOfLastCodePoints(before, count));
    } catch (e) {
      hilog.warn(DOMAIN, TAG, '删除失败：%{public}s', (e as BusinessError).message);
    }
  }

  private moveCursor(delta: number): void {
    if (this.client === null) {
      return;
    }
    const dir = delta < 0 ? inputMethodEngine.Direction.CURSOR_LEFT : inputMethodEngine.Direction.CURSOR_RIGHT;
    for (let i = 0; i < Math.abs(delta); i++) {
      this.client.moveCursorSync(dir);
    }
  }

  private defaultEnter(): void {
    if (this.client === null) {
      return;
    }
    if (enterPerformsAction(this.enterKeyType)) {
      // 只有异步版；回车动作不需要等结果，失败记一笔
      this.client.sendKeyFunction(this.enterKeyType).catch((e: BusinessError) => {
        hilog.warn(DOMAIN, TAG, '回车动作失败：%{public}s', e.message);
      });
    } else {
      this.insert('\n');
    }
  }

  private textBeforeCursor(length: number): string {
    if (this.client === null) {
      return '';
    }
    try {
      return this.client.getForwardSync(length);
    } catch (e) {
      return '';
    }
  }

  /** 收起键盘（候选栏收起键） */
  hideKeyboard(): void {
    if (this.panel !== null) {
      this.panel.hide().catch((e: BusinessError) => {
        hilog.warn(DOMAIN, TAG, '收起面板失败：%{public}s', e.message);
      });
    }
  }
}

/** `text` 末尾 `count` 个码点占多少 UTF-16 码元 */
export function utf16LengthOfLastCodePoints(text: string, count: number): number {
  let units = 0;
  let i = text.length;
  let n = 0;
  while (i > 0 && n < count) {
    const lo = text.charCodeAt(i - 1);
    if (lo >= 0xDC00 && lo <= 0xDFFF && i >= 2) {
      const hi = text.charCodeAt(i - 2);
      if (hi >= 0xD800 && hi <= 0xDBFF) {
        i -= 2;
        units += 2;
        n++;
        continue;
      }
    }
    i -= 1;
    units += 1;
    n++;
  }
  // 光标前文本不够（取不到或在开头）：照核心给的数删，由宿主截断
  return n < count ? units + (count - n) : units;
}

function isPasswordPattern(p: number): boolean {
  return p === inputMethodEngine.PATTERN_PASSWORD || p === inputMethodEngine.PATTERN_PASSWORD_NUMBER ||
    p === inputMethodEngine.PATTERN_PASSWORD_SCREEN_LOCK;
}

function isNumericPattern(p: number): boolean {
  return p === inputMethodEngine.PATTERN_NUMBER || p === inputMethodEngine.PATTERN_PHONE ||
    p === inputMethodEngine.PATTERN_PASSWORD_NUMBER;
}

/** 直出：密码、数字、电话、邮箱、网址——这些框里中文候选只会添乱（同安卓 directInput） */
function isDirectInputPattern(p: number): boolean {
  return isPasswordPattern(p) || isNumericPattern(p) || p === inputMethodEngine.PATTERN_EMAIL ||
    p === inputMethodEngine.PATTERN_URI;
}

function enterPerformsAction(t: number): boolean {
  return t === inputMethodEngine.ENTER_KEY_TYPE_GO || t === inputMethodEngine.ENTER_KEY_TYPE_SEARCH ||
    t === inputMethodEngine.ENTER_KEY_TYPE_SEND || t === inputMethodEngine.ENTER_KEY_TYPE_NEXT ||
    t === inputMethodEngine.ENTER_KEY_TYPE_DONE || t === inputMethodEngine.ENTER_KEY_TYPE_PREVIOUS;
}

function enterLabelOf(t: number): string {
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
      return '换行';
  }
}
