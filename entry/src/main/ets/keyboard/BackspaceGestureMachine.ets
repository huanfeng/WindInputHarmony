// 退格手势状态机（同安卓 keyboard/BackspaceGestureMachine.kt，纯逻辑，不依赖平台）。
//
// 一次按压里每次移动都按**当前位置**重新判定模式，不抬手可在各模式间来回切换：
// - 空闲：未滑动。抬手 = 单击（没触发连删、也没进过任何滑动时才补）。
// - 扩选：左滑量 > activatePx。每 stepPx 多选一个字符（onSelect）。
//   左滑量回到 exitPx 以内即退出，选区回到光标（onSelect(0)），之后可直接上滑。抬手 = 删选区。
// - 气泡：上滑量 > activate 且大于横向位移（且不在扩选里）时弹出；上滑量回到 exit 以内收起。
//   收起后须先回到水平原点附近（左移量 <= activate）才允许进入扩选，
//   否则「上滑 -> 左移 -> 下滑收起」会把残留的左移量误当成扩选。
//   上滑量 > thresholdPx 才算「选中」：手指偏左超过 leftPx = 清空输入框，
//   否则 = 删光标前全部；未过阈值抬手 = 反悔，什么都不删。
// - 恢复：下滑量 > activate 且大于横向位移、且宿主有可恢复的删除（canRestoreDeleted）时进入，
//   气泡显示「恢复」；下滑量 > threshold 抬手 = 恢复刚删的内容，未过阈值抬手 = 反悔；
//   下滑量回到 exit 以内退出，收起后同样须先回到水平原点附近才允许扩选。
//   没有可恢复内容时下滑不进入（照旧是单击 / 连删）。
//
// 进入用 activate / threshold，退出用更小的 exit / threshold - hysteresisPx（滞回），
// 手指在阈值附近抖动不会反复切换。
//
// 长按 down 传入的延迟后每 repeatIntervalMs 连删一下。延迟由宿主在按下时读设置
// （ui.android.long_press_delay），计时经 BackspaceTimer 提供：到点调 onTimer。
//
// 数值用 number（双精度）；安卓是 Float，测试用的整数坐标下两者结果一致。
// 气泡视图、触摸接线（BackspaceGesture.kt 的 Android 部分）留给 UI 层。

/** 键盘尺寸常量（安卓 KeyboardLayout.kt 的 KeyboardDimens，属 Layout 区；此处只取手势用到的三个） */
const SWIPE_ACTIVATE_DP: number = 16;
const SWIPE_THRESHOLD_DP: number = 40;
const CURSOR_STEP_DP: number = 12;

/** 同安卓 BackspaceGesture.Listener（含默认实现：手势默认开、不可恢复、300ms） */
export abstract class BackspaceGestureListener {
  /** 单次退格（单击一下、连删的每一下） */
  abstract onDelete(): void;

  /** 左滑扩选：选中光标前 count 个字符（实时；0 = 选区收回光标） */
  abstract onSelect(count: number): void;

  /** 扩选后抬手：删选区 */
  abstract onSelectionDelete(): void;

  /** 上滑正上方抬手：删光标前的全部（光标后的保留） */
  abstract onDeleteBeforeCursor(): void;

  /** 上滑后左移抬手：清空整个输入框 */
  abstract onClearAll(): void;

  /** 设置里的「退格滑动手势」开关；关了只剩单击 / 连删 */
  swipeEnabled(): boolean {
    return true;
  }

  /** 下滑抬手：恢复刚删的内容 */
  onRestoreDeleted(): void {
  }

  /** 有没有可恢复的删除；没有时下滑不进恢复模式 */
  canRestoreDeleted(): boolean {
    return false;
  }

  /** 连删起始延迟（毫秒）；面板宿主取设置里的同一项 */
  longPressDelayMs(): number {
    return 300;
  }
}

export interface BackspaceTimer {
  schedule(delayMs: number): void;
  cancel(): void;
}

/** RESTORE / RESTORE_ARMED = 下滑恢复气泡（未过 / 已过阈值） */
export enum BackspaceBubble {
  HIDDEN,
  IDLE,
  BEFORE,
  ALL,
  RESTORE,
  RESTORE_ARMED,
}

enum Mode {
  IDLE,
  SELECT,
  BUBBLE,
  RESTORE,
}

export const REPEAT_INTERVAL_MS: number = 50;

export class BackspaceConfig {
  activatePx: number;
  thresholdPx: number;
  stepPx: number;
  leftPx: number;
  repeatIntervalMs: number;

  constructor(activatePx: number, thresholdPx: number, stepPx: number, leftPx: number,
    repeatIntervalMs: number = REPEAT_INTERVAL_MS) {
    this.activatePx = activatePx;
    this.thresholdPx = thresholdPx;
    this.stepPx = stepPx;
    this.leftPx = leftPx;
    this.repeatIntervalMs = repeatIntervalMs;
  }

  /** 扩选 / 气泡的退出距离：进入距离的一半 */
  get exitPx(): number {
    return this.activatePx / 2;
  }

  /** 选项阈值（BEFORE / ALL）的回差 */
  get hysteresisPx(): number {
    return this.thresholdPx / 10;
  }

  static forDensity(density: number): BackspaceConfig {
    return new BackspaceConfig(
      SWIPE_ACTIVATE_DP * density,
      SWIPE_THRESHOLD_DP * density,
      CURSOR_STEP_DP * density,
      28 * density,
    );
  }
}

export class BackspaceGestureMachine {
  private cfg: BackspaceConfig;
  private listener: BackspaceGestureListener;
  private timer: BackspaceTimer;
  private onBubble: (b: BackspaceBubble) => void;

  private pressed: boolean = false;
  private swipeOn: boolean = false;
  private mode: Mode = Mode.IDLE;
  private bubble: BackspaceBubble = BackspaceBubble.HIDDEN;
  private consumed: boolean = false;
  private repeatFired: boolean = false;
  private needsRecenter: boolean = false;
  private lastCount: number = 0;
  private downX: number = 0;
  private downY: number = 0;

  constructor(cfg: BackspaceConfig, listener: BackspaceGestureListener, timer: BackspaceTimer,
    onBubble: (b: BackspaceBubble) => void) {
    this.cfg = cfg;
    this.listener = listener;
    this.timer = timer;
    this.onBubble = onBubble;
  }

  get isPressed(): boolean {
    return this.pressed;
  }

  /** 本次按压已不是一次单纯的点按（连删过 / 进过滑动）：宿主据此屏蔽别的手势 */
  get isEngaged(): boolean {
    return this.pressed && (this.consumed || this.repeatFired || this.mode !== Mode.IDLE);
  }

  down(x: number, y: number, longPressDelayMs: number): void {
    this.reset();
    this.pressed = true;
    this.swipeOn = this.listener.swipeEnabled();
    this.downX = x;
    this.downY = y;
    this.timer.schedule(longPressDelayMs);
  }

  onTimer(): void {
    if (!this.pressed) {
      return;
    }
    this.repeatFired = true;
    this.listener.onDelete();
    this.timer.schedule(this.cfg.repeatIntervalMs);
  }

  move(x: number, y: number): void {
    if (!this.pressed || !this.swipeOn) {
      return;
    }
    const left = this.downX - x;
    const up = this.downY - y;
    const down = -up;
    if (this.needsRecenter && left <= this.cfg.activatePx) {
      this.needsRecenter = false;
    }
    if (this.mode === Mode.SELECT) {
      if (left > this.cfg.exitPx) {
        this.select(left);
        return;
      }
      this.select(0);
      this.mode = Mode.IDLE;
    }
    if (this.mode === Mode.BUBBLE) {
      if (up > this.cfg.exitPx) {
        this.chooseBubble(left, up);
        return;
      }
      this.setBubble(BackspaceBubble.HIDDEN);
      this.mode = Mode.IDLE;
      this.needsRecenter = left > this.cfg.activatePx;
    }
    if (this.mode === Mode.RESTORE) {
      if (down > this.cfg.exitPx) {
        this.chooseRestore(down);
        return;
      }
      this.setBubble(BackspaceBubble.HIDDEN);
      this.mode = Mode.IDLE;
      this.needsRecenter = left > this.cfg.activatePx;
    }
    const sideways = Math.abs(x - this.downX);
    if (up > this.cfg.activatePx && up > sideways) {
      this.engage();
      this.mode = Mode.BUBBLE;
      this.chooseBubble(left, up);
    } else if (down > this.cfg.activatePx && down > sideways && this.listener.canRestoreDeleted()) {
      this.engage();
      this.mode = Mode.RESTORE;
      this.chooseRestore(down);
    } else if (left > this.cfg.activatePx && !this.needsRecenter) {
      this.engage();
      this.mode = Mode.SELECT;
      this.select(left);
    }
  }

  up(): void {
    if (!this.pressed) {
      return;
    }
    const m = this.mode;
    const b = this.bubble;
    const plainTap = !this.consumed && !this.repeatFired;
    this.finish();
    if (m === Mode.SELECT) {
      this.listener.onSelectionDelete();
    } else if (m === Mode.BUBBLE) {
      if (b === BackspaceBubble.BEFORE) {
        this.listener.onDeleteBeforeCursor();
      } else if (b === BackspaceBubble.ALL) {
        this.listener.onClearAll();
      }
    } else if (m === Mode.RESTORE) {
      if (b === BackspaceBubble.RESTORE_ARMED) {
        this.listener.onRestoreDeleted();
      }
    } else if (plainTap) {
      this.listener.onDelete();
    }
  }

  /** 被打断（系统取消、被别的键顶替）：不执行任何删除，扩选的选区收回光标 */
  cancel(): void {
    if (!this.pressed) {
      return;
    }
    const hadSelection = this.mode === Mode.SELECT && this.lastCount !== 0;
    this.finish();
    if (hadSelection) {
      this.listener.onSelect(0);
    }
  }

  private engage(): void {
    this.consumed = true;
    this.timer.cancel();
  }

  private select(left: number): void {
    const count = Math.max(0, Math.trunc(left / this.cfg.stepPx));
    if (count !== this.lastCount) {
      this.lastCount = count;
      this.listener.onSelect(count);
    }
  }

  private chooseBubble(left: number, up: number): void {
    const h = this.cfg.hysteresisPx;
    const chosen = this.bubble === BackspaceBubble.BEFORE || this.bubble === BackspaceBubble.ALL;
    const armed = up > (chosen ? this.cfg.thresholdPx - h : this.cfg.thresholdPx);
    const toAll = left > (this.bubble === BackspaceBubble.ALL ? this.cfg.leftPx - h : this.cfg.leftPx);
    if (!armed) {
      this.setBubble(BackspaceBubble.IDLE);
    } else if (toAll) {
      this.setBubble(BackspaceBubble.ALL);
    } else {
      this.setBubble(BackspaceBubble.BEFORE);
    }
  }

  private chooseRestore(down: number): void {
    const threshold = this.bubble === BackspaceBubble.RESTORE_ARMED
      ? this.cfg.thresholdPx - this.cfg.hysteresisPx : this.cfg.thresholdPx;
    this.setBubble(down > threshold ? BackspaceBubble.RESTORE_ARMED : BackspaceBubble.RESTORE);
  }

  private setBubble(b: BackspaceBubble): void {
    if (b === this.bubble) {
      return;
    }
    this.bubble = b;
    this.onBubble(b);
  }

  private finish(): void {
    this.pressed = false;
    this.timer.cancel();
    this.setBubble(BackspaceBubble.HIDDEN);
  }

  private reset(): void {
    this.mode = Mode.IDLE;
    this.bubble = BackspaceBubble.HIDDEN;
    this.consumed = false;
    this.repeatFired = false;
    this.needsRecenter = false;
    this.lastCount = 0;
  }
}
