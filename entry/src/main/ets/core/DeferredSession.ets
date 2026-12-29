// 延迟构造的会话：**核心在后台构造，构造期照常收键**（同安卓 core/DeferredSession.kt，语义逐条对齐）。
//
// # 为什么必须异步
// WindCore 构造含三层配置加载与词库编译（首装数百毫秒到数秒），切到新方案时还要现编词库
// （白霜拼音约 60 万条，安卓模拟器上主线程卡 4.75 秒）。鸿蒙上这些都经 napi AsyncTask 在
// 工作线程里做（createWindCore / runCommandAsync），本类负责「就绪前 / 忙时」的宿主侧语义。
//
// # 未就绪 / 忙时的行为（与安卓一致）
// - 按键：返回 null（= 宿主执行默认行为，字母直接上屏），绝不吞键、不等待、不缓冲重放；记一笔诊断。
// - 带返回值的查询：给空值（候选空页、菜单空、读法空、separatorKey null…）；schemas() 给最近一次的缓存。
// - 不取返回值的调用：未就绪直接丢弃（几个开关先记下，就绪后补设）；忙时排进同一条队列保序。
// - 可能现编词库的命令（切方案 / 切英文 / 重载配置 / 换双拼布局）一律入队，在工作线程执行。
//
// 与安卓的差异只在并发模型：安卓用单线程 Executor，这里用 promise 链（JS 单线程，轻调用在轮到时于
// JS 线程同步执行，重命令 await 工作线程）。「忙」= 链上还有没做完的项。
//
// 纯逻辑模块：只依赖绑定层的**类型**（import type，编译后擦除），host 上用假核心测试。

import type {
  CandidateMenuItemInfo, CandidateTooltipInfo, CandidateWindow, EngineCommand, KeyResult, LayoutInfo,
  LeadingReadingInfo, PressKey, SchemaInfo, TouchKey, WindCore,
} from 'libwind_harmony.so';
import { KeyGeom } from '../keyboard/TouchCode';

/** 引擎命令 kind（同 index.d.ts EngineCommand） */
export const CMD_ENGLISH = 0;
export const CMD_SELECT_SCHEMA = 1;
export const CMD_TOGGLE_PUNCT = 2;
export const CMD_TOGGLE_WIDTH = 3;
export const CMD_TOGGLE_S2T = 4;
export const CMD_RELOAD_CONFIG = 5;
export const CMD_SET_SHUANGPIN_LAYOUT = 6;

/** Esc 虚拟键码：reset = keyDown(ESC)（同安卓 RustSession.reset） */
export const VK_ESCAPE = 0x1B;

/** 切方案这类命令可能现编词库：一律入队到工作线程（同安卓 mayBuildDict） */
export function mayBuildDict(cmd: EngineCommand): boolean {
  return cmd.kind === CMD_SELECT_SCHEMA || cmd.kind === CMD_ENGLISH ||
    cmd.kind === CMD_RELOAD_CONFIG || cmd.kind === CMD_SET_SHUANGPIN_LAYOUT;
}

/** 按键被交还宿主的原因（诊断用，同安卓 KeyDropStats.CORE_BUSY_BYPASS 的两种说明） */
export enum BypassReason {
  NOT_READY = 0,
  BUSY = 1,
}

export interface DeferredSessionHooks {
  /** 构造核心（含出厂数据拷出）；失败 reject，会话保持直输 */
  create: () => Promise<WindCore>;
  /** 就绪（核心已补设完毕） */
  onReady: (core: WindCore) => void;
  /** 后台命令开始（true）/ 全部做完（false）。做完时 UI 要重读方案与状态 */
  onBusyChanged: (busy: boolean) => void;
  /** 按键因未就绪 / 忙被交还宿主 */
  onBypass: (reason: BypassReason) => void;
  /** 派发会话自己发起的调用（reset / setKeypad）所回的编辑指令，同安卓 RustSession.deliver */
  deliver: (result: KeyResult) => void;
  /** 后台执行失败（只记日志，不打断队列） */
  onError: (what: string, err: Error) => void;
}

type Work = (core: WindCore) => void | Promise<void>;

class ReadyWaiter {
  resolve: () => void;
  reject: (e: Error) => void;

  constructor(resolve: () => void, reject: (e: Error) => void) {
    this.resolve = resolve;
    this.reject = reject;
  }
}

/** 按键来源：触摸（同 index.d.ts press 的 source） */
const SOURCE_TOUCH = 0;
const KEY_KIND_CHAR = 0;
const KEY_KIND_KEYPAD = 4;

/** 带落点交给邻键纠错的按键：没按 Shift 的小写字母、九宫格的数字键 2–9 */
function isTouchCodeKey(key: PressKey): boolean {
  if (key.ch.length !== 1) {
    return false;
  }
  if (key.kind === KEY_KIND_CHAR) {
    return !key.shifted && key.ch >= 'a' && key.ch <= 'z';
  }
  return key.kind === KEY_KIND_KEYPAD && key.ch >= '2' && key.ch <= '9';
}

function toTouchKeys(keys: KeyGeom[]): TouchKey[] {
  const out: TouchKey[] = [];
  for (const k of keys) {
    const t: TouchKey = { ch: k.ch, cx: k.cx, cy: k.cy, w: k.w, h: k.h };
    out.push(t);
  }
  return out;
}

export class DeferredSession {
  private hooks: DeferredSessionHooks;
  private core: WindCore | null = null;
  private started: boolean = false;
  private pending: number = 0;
  private tail: Promise<void> = Promise.resolve();
  private lastSchemas: SchemaInfo[] = [];
  /** 等就绪的调用方（设置页经 RPC 来的请求）；构造失败时以该错误 reject */
  private readyWaiters: ReadyWaiter[] = [];
  private failure: Error | null = null;

  // 未就绪时先记下、就绪后补设的开关（同安卓：首次弹键盘往往落在无痕框里，不补设就学进去了）
  private learningSuspended: boolean = false;
  private autoSpace: boolean = true;
  private touchQuickTrigger: boolean = false;
  private touchKeyBindings: string = '';
  private keypad: boolean = false;
  /** 键盘报上来的编码键位置；键盘先于核心就绪，就绪后补报 */
  private keyGeometry: KeyGeom[] = [];
  /** 紧接着那一次 press 的触点（noteTouch 报的）；touchValid 为 false 时没有 */
  private touchX: number = 0;
  private touchY: number = 0;
  private touchValid: boolean = false;
  /** 候选是否带编码注释（决定走 candidates 还是 candidatesWithComments） */
  candidateComments: boolean = false;

  constructor(hooks: DeferredSessionHooks) {
    this.hooks = hooks;
  }

  get ready(): boolean {
    return this.core !== null;
  }

  /** 后台命令进行中：核心可能正占着锁现编词库，主线程不碰它 */
  get busy(): boolean {
    return this.pending > 0;
  }

  /** 启动后台构造（幂等） */
  start(): void {
    if (this.started) {
      return;
    }
    this.started = true;
    this.hooks.create().then((core: WindCore) => {
      core.setLearningSuspended(this.learningSuspended);
      core.setAutoSpace(this.autoSpace);
      core.setTouchQuickTrigger(this.touchQuickTrigger);
      core.setTouchKeyBindings(this.touchKeyBindings);
      // 补设九宫格：此刻还没有组合，回的指令为空，不必派发
      core.setKeypad(this.keypad);
      core.setKeyGeometry(toTouchKeys(this.keyGeometry));
      this.core = core;
      this.hooks.onReady(core);
      this.settleWaiters(null);
    }).catch((e: Error) => {
      this.failure = e;
      this.hooks.onError('核心构造（保持直输）', e);
      this.settleWaiters(e);
    });
  }

  private settleWaiters(err: Error | null): void {
    const waiters = this.readyWaiters;
    this.readyWaiters = [];
    for (const w of waiters) {
      if (err === null) {
        w.resolve();
      } else {
        w.reject(err);
      }
    }
  }

  /** 就绪时 resolve；构造失败 reject（调用方自己加超时） */
  whenReady(): Promise<void> {
    if (this.core !== null) {
      return Promise.resolve();
    }
    if (this.failure !== null) {
      return Promise.reject(this.failure);
    }
    return new Promise<void>((resolve: () => void, reject: (e: Error) => void): void => {
      this.readyWaiters.push(new ReadyWaiter(resolve, reject));
    });
  }

  /**
   * 设置页（经 RPC）对核心的一次调用，取回结果。与按键共用同一条保序语义：
   * - 未就绪：reject（调用方先 whenReady）；
   * - 忙（队列里有活）或 heavy（work 要 await 工作线程，如 runCommandAsync）：排到队尾，期间算忙；
   * - 否则在 JS 线程立即同步做。
   * 不走 enqueue：那条路把失败交给 onError 吞掉，这里要把结果 / 错误交回调用方。
   */
  submit<T>(what: string, work: (core: WindCore) => T | Promise<T>, heavy: boolean): Promise<T> {
    const core = this.core;
    if (core === null) {
      return Promise.reject(new Error('核心未就绪：' + what));
    }
    if (!heavy && !this.busy) {
      try {
        return Promise.resolve(work(core));
      } catch (e) {
        return Promise.reject(e as Error);
      }
    }
    if (this.pending++ === 0) {
      this.hooks.onBusyChanged(true);
    }
    const run: Promise<T> = this.tail.then((): T | Promise<T> => work(core));
    this.tail = run.then((): void => {
    }, (): void => {
    }).then((): void => {
      if (--this.pending === 0) {
        this.hooks.onBusyChanged(false);
      }
    });
    return run;
  }

  private enqueue(what: string, work: Work): void {
    const core = this.core;
    if (core === null) {
      return;
    }
    if (this.pending++ === 0) {
      this.hooks.onBusyChanged(true);
    }
    this.tail = this.tail
      .then(() => work(core))
      .catch((e: Error) => {
        this.hooks.onError(what, e);
      })
      .then(() => {
        if (--this.pending === 0) {
          this.hooks.onBusyChanged(false);
        }
      });
  }

  /** 不取返回值的调用：忙时排队（保序），不忙直接做，未就绪丢弃 */
  private call(what: string, work: Work): void {
    const core = this.core;
    if (core === null) {
      return;
    }
    if (this.busy) {
      this.enqueue(what, work);
    } else {
      work(core);
    }
  }

  /** 可用的核心：未就绪或忙时为 null（查询一律给空值） */
  private idle(): WindCore | null {
    return this.busy ? null : this.core;
  }

  /**
   * 本类没有包装的查询（命令短语、方案设置等）直接取核心：同样只在就绪且不忙时给，忙时为 null。
   * 调用方只做查询，不能拿去改状态（那会绕过排队保序）。
   */
  rawCore(): WindCore | null {
    return this.idle();
  }

  // ── 不取返回值 ───────────────────────────────────────────────

  focusGained(): void {
    this.call('focusGained', (c: WindCore) => c.focusGained());
  }

  focusLost(): void {
    this.call('focusLost', (c: WindCore) => c.focusLost());
  }

  setLearningSuspended(on: boolean): void {
    this.learningSuspended = on;
    this.call('setLearningSuspended', (c: WindCore) => c.setLearningSuspended(on));
  }

  setPrecedingText(text: string): void {
    this.call('setPrecedingText', (c: WindCore) => c.setPrecedingText(text));
  }

  /** 光标变动后报光标前后的正文（没有组合区时），光标联想用 */
  cursorMoved(before: string, after: string, selection: boolean): void {
    this.call('cursorMoved', (c: WindCore) => {
      c.cursorMoved(before, after, selection);
    });
  }

  assocHold(hold: boolean): void {
    this.call('assocHold', (c: WindCore) => c.assocHold(hold));
  }

  setAutoSpace(on: boolean): void {
    this.autoSpace = on;
    this.call('setAutoSpace', (c: WindCore) => c.setAutoSpace(on));
  }

  /** 触屏字符键的「键=动作」绑定（keyboard/TouchSelectKeys 产出；空串 = 不绑） */
  setTouchKeyBindings(spec: string): void {
    this.touchKeyBindings = spec;
    this.call('setTouchKeyBindings', (c: WindCore) => c.setTouchKeyBindings(spec));
  }

  setTouchQuickTrigger(on: boolean): void {
    this.touchQuickTrigger = on;
    this.call('setTouchQuickTrigger', (c: WindCore) => c.setTouchQuickTrigger(on));
  }

  setKeypad(on: boolean): void {
    this.keypad = on;
    this.call('setKeypad', (c: WindCore) => {
      this.hooks.deliver(c.setKeypad(on));
    });
  }

  /** 放弃当前组合（同安卓 reset = keyDown(ESC)），回的编辑指令经 deliver 派发 */
  reset(): void {
    this.call('reset', (c: WindCore) => {
      this.hooks.deliver(c.keyDown(VK_ESCAPE, 0));
    });
  }

  runCommand(cmd: EngineCommand): void {
    if (mayBuildDict(cmd)) {
      this.enqueue('runCommand(' + cmd.kind + ')', (c: WindCore) => c.runCommandAsync(cmd).then(() => {
      }));
    } else {
      this.call('runCommand(' + cmd.kind + ')', (c: WindCore) => {
        c.runCommand(cmd);
      });
    }
  }

  // ── 按键与选词：未就绪 / 忙 → null（交还宿主） ─────────────────

  press(key: PressKey, source: number): KeyResult | null {
    // 落点只归紧接着的这一次按键，不管用没用上都作废
    const touched = this.touchValid && source === SOURCE_TOUCH && isTouchCodeKey(key);
    this.touchValid = false;
    const core = this.core;
    if (this.busy || core === null) {
      this.hooks.onBypass(core === null ? BypassReason.NOT_READY : BypassReason.BUSY);
      return null;
    }
    return touched ? core.pressAt(key, source, this.touchX, this.touchY) : core.press(key, source);
  }

  /** 报紧接着那一次 press 的触点（与 setKeyGeometry 同一坐标系）；valid = false 作废 */
  noteTouch(x: number, y: number, valid: boolean): void {
    this.touchX = x;
    this.touchY = y;
    this.touchValid = valid;
  }

  /** 报当前键盘各编码键的位置（邻键纠错用）；未就绪时先记下，就绪后补报 */
  setKeyGeometry(keys: KeyGeom[]): void {
    this.keyGeometry = keys;
    this.call('setKeyGeometry', (c: WindCore) => c.setKeyGeometry(toTouchKeys(keys)));
  }

  pressLiteral(text: string): KeyResult | null {
    const c = this.idle();
    return c === null ? null : c.pressLiteral(text);
  }

  keyDown(vk: number, modifiers: number): KeyResult | null {
    const c = this.idle();
    return c === null ? null : c.keyDown(vk, modifiers);
  }

  selectCandidate(index: number): KeyResult | null {
    const c = this.idle();
    return c === null ? null : c.selectCandidate(index);
  }

  selectCandidatePlain(index: number): KeyResult | null {
    const c = this.idle();
    return c === null ? null : c.selectCandidatePlain(index);
  }

  setLeadingReading(head: string, origLen: number): KeyResult | null {
    const c = this.idle();
    return c === null ? null : c.setLeadingReading(head, origLen);
  }

  // ── 查询：未就绪 / 忙 → 空值 ───────────────────────────────────

  candidateWindow(offset: number, limit: number): CandidateWindow | null {
    const c = this.idle();
    if (c === null) {
      return null;
    }
    return this.candidateComments ? c.candidatesWithComments(offset, limit) : c.candidates(offset, limit);
  }

  /** 当前视图页的候选（电脑形态候选窗）；注释跟 candidateComments 走 */
  pageCandidates(): CandidateWindow | null {
    const c = this.idle();
    return c === null ? null : c.pageCandidates(this.candidateComments);
  }

  /** 引擎生效配置（TOML 文本）；核心没好时 null */
  configSnapshot(): string | null {
    const c = this.idle();
    return c === null ? null : c.configSnapshot();
  }

  /** 鼠标点候选窗翻页箭头（电脑形态）：只翻页，新页经候选帧推送 */
  pageClick(down: boolean): void {
    const c = this.idle();
    if (c !== null) {
      c.pageClick(down);
    }
  }

  leadingReadings(): LeadingReadingInfo[] {
    const c = this.idle();
    return c === null ? [] : c.leadingReadings();
  }

  candidateMenu(index: number): CandidateMenuItemInfo[] {
    const c = this.idle();
    return c === null ? [] : c.candidateMenu(index);
  }

  candidateTooltip(index: number): CandidateTooltipInfo[] {
    const c = this.idle();
    return c === null ? [] : c.candidateTooltip(index);
  }

  /** 当前方案的字根字体文件；方案没配或核心忙时 null */
  chaiziFont(): string | null {
    const c = this.idle();
    return c === null ? null : c.chaiziFont();
  }

  candidateMenuRun(index: number, action: string): boolean {
    const c = this.idle();
    return c === null ? false : c.candidateMenuRun(index, action);
  }

  /** 忙时给最近一次读到的列表，不去等锁 */
  schemas(): SchemaInfo[] {
    const c = this.idle();
    if (c === null) {
      return this.busy ? this.lastSchemas : [];
    }
    this.lastSchemas = c.schemas();
    return this.lastSchemas;
  }

  separatorKey(): string | null {
    const c = this.idle();
    return c === null ? null : c.separatorKey();
  }

  shuangpinLayouts(): LayoutInfo[] {
    const c = this.idle();
    return c === null ? [] : c.shuangpinLayouts();
  }

  keypadActive(): boolean {
    const c = this.idle();
    return c === null ? false : c.keypadActive();
  }

  keypadSupported(schemaId: string): boolean {
    const c = this.idle();
    return c === null ? false : c.keypadSupported(schemaId);
  }
}
