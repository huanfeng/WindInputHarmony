// 退格手势组件（移植自安卓 keyboard/BackspaceGesture.kt 的非视图部分，纯逻辑）：
// 主键盘与各面板的退格键共用一套行为——单击、长按连删、左滑扩选、上滑弹「删光标前 | 清空」
// 双选项气泡、下滑弹「恢复」气泡。状态机在 BackspaceGestureMachine，这里管计时与气泡的位置 / 选中项。
//
// 坐标一律是宿主（anchor）内的坐标，单位 vp。安卓的气泡是 PopupWindow；鸿蒙面板内不能建子窗，
// 气泡由宿主的覆盖层按 bubble 状态画（键盘见 KeyboardPopupLayer 的 drawBackspaceBubble）。
// 平台差异：计时器、触感由宿主注入（BackspaceHost），本模块不碰 @kit。
import {
  BackspaceBubble, BackspaceConfig, BackspaceGestureListener, BackspaceGestureMachine, BackspaceTimer,
} from './BackspaceGestureMachine';
import {
  BS_BUBBLE_GAP_VP, BS_CELL_H_VP, BS_CELL_VP, BS_INSET_VP, BubbleBox, RectF, clampNum,
} from './KeyPopupState';

/** 宿主提供的平台能力 */
export interface BackspaceHost {
  setTimer(fn: () => void, delayMs: number): number;
  clearTimer(id: number): void;
  /** 气泡换选项时的轻触感（安卓 KeyHaptics.tap） */
  haptic(): void;
  /** 气泡状态变了：宿主重绘覆盖层 */
  bubbleChanged(): void;
}

/** 双选项 / 恢复气泡的当前状态（宿主据此绘制；visible = false 时不画） */
export class BackspaceBubbleState {
  visible: boolean = false;
  choice: BackspaceBubble = BackspaceBubble.IDLE;
  box: BubbleBox = new BubbleBox(0, 0, 0, 0);

  /** 宽：两格 + 两侧留白 */
  static readonly WIDTH: number = 2 * BS_CELL_VP + 2 * BS_INSET_VP;
  static readonly HEIGHT: number = BS_CELL_H_VP + 2 * BS_INSET_VP;
  /** 右格（删光标前）中心离气泡左沿 */
  static readonly RIGHT_CELL_CENTER: number = BS_INSET_VP + BS_CELL_VP * 1.5;

  get restoring(): boolean {
    return this.choice === BackspaceBubble.RESTORE || this.choice === BackspaceBubble.RESTORE_ARMED;
  }
}

/** 气泡可摆放的范围（宿主坐标）：水平 [minX, maxX]（气泡整块在内），竖直不高于 minY */
export class BubbleBounds {
  minX: number;
  maxX: number;
  minY: number;

  constructor(minX: number, maxX: number, minY: number) {
    this.minX = minX;
    this.maxX = maxX;
    this.minY = minY;
  }
}

class HostTimer implements BackspaceTimer {
  private owner: BackspaceGesture;
  private id: number = -1;

  constructor(owner: BackspaceGesture) {
    this.owner = owner;
  }

  schedule(delayMs: number): void {
    this.cancel();
    this.id = this.owner.host.setTimer((): void => {
      this.id = -1;
      this.owner.fire();
    }, delayMs);
  }

  cancel(): void {
    if (this.id >= 0) {
      this.owner.host.clearTimer(this.id);
      this.id = -1;
    }
  }
}

export class BackspaceGesture {
  readonly host: BackspaceHost;
  readonly bubble: BackspaceBubbleState = new BackspaceBubbleState();
  private listener: BackspaceGestureListener;
  private longPressDelayMs: () => number;
  /** 连删每一下之前的反馈（震动 / 键音），由宿主决定 */
  private feedback: (() => void) | null;
  private machine: BackspaceGestureMachine;
  private keyRect: RectF = new RectF(0, 0, 0, 0);
  private bounds: BubbleBounds = new BubbleBounds(0, 0, 0);
  private lastY: number = 0;
  /** 本次按压气泡已摆过位置（安卓：PopupWindow 已建） */
  private placed: boolean = false;
  private bubbleX: number = 0;
  private restoreX: number = 0;

  /** density = 1：坐标就是 vp，阈值取 dp 同值 */
  constructor(listener: BackspaceGestureListener, longPressDelayMs: () => number, host: BackspaceHost,
    feedback: (() => void) | null = null) {
    this.listener = listener;
    this.longPressDelayMs = longPressDelayMs;
    this.host = host;
    this.feedback = feedback;
    this.machine = new BackspaceGestureMachine(BackspaceConfig.forDensity(1), listener, new HostTimer(this),
      (b: BackspaceBubble): void => this.onBubble(b));
  }

  /** 本次按压已连删过 / 进过滑动（宿主据此屏蔽别的手势） */
  get isEngaged(): boolean {
    return this.machine.isEngaged;
  }

  /** 计时到点（连删的每一下） */
  fire(): void {
    if (!this.machine.isPressed) {
      return;
    }
    if (this.feedback !== null) {
      this.feedback();
    }
    this.machine.onTimer();
  }

  down(keyRect: RectF, x: number, y: number, bounds: BubbleBounds): void {
    this.keyRect = keyRect.copy();
    this.bounds = bounds;
    this.dismissBubble();
    this.machine.down(x, y, this.longPressDelayMs());
    this.lastY = y;
  }

  move(x: number, y: number): void {
    this.lastY = y;
    this.machine.move(x, y);
    if (this.bubble.visible) {
      this.moveBubble(y);
    }
  }

  up(): void {
    this.machine.up();
    this.dismissBubble();
  }

  cancel(): void {
    this.machine.cancel();
    this.dismissBubble();
  }

  // ── 气泡 ─────────────────────────────────────────────────────

  /** 气泡在手势期间只摆一次，状态切换只改显隐 / 选中项；手势结束才 dismissBubble */
  private onBubble(state: BackspaceBubble): void {
    if (state === BackspaceBubble.HIDDEN) {
      this.bubble.visible = false;
      this.host.bubbleChanged();
      return;
    }
    const wasShown = this.bubble.visible;
    this.bubble.choice = state;
    if (!this.placed) {
      this.place();
    }
    // 已摆过（可能是上滑那块收起后又下滑）：换内容，位置按新内容重摆
    this.moveBubble(this.lastY);
    this.bubble.visible = true;
    if (wasShown && state !== BackspaceBubble.IDLE && state !== BackspaceBubble.RESTORE) {
      this.host.haptic();
    }
    this.host.bubbleChanged();
  }

  /** 双选项：右格（删光标前）正对键中心，左格（清空）在它左边；恢复：整块居中对键 */
  private place(): void {
    const w = BackspaceBubbleState.WIDTH;
    const minX = this.bounds.minX;
    const maxX = Math.max(minX, this.bounds.maxX - w);
    this.bubbleX = clampNum(Math.trunc(this.keyRect.centerX - BackspaceBubbleState.RIGHT_CELL_CENTER), minX, maxX);
    this.restoreX = clampNum(Math.trunc(this.keyRect.centerX - w / 2), minX, maxX);
    this.placed = true;
  }

  /**
   * 气泡下沿高出指尖 BS_BUBBLE_GAP_VP：手指高约 40，再近就被遮住；顶到上沿停住。
   * 恢复气泡（手指往下走）不跟手，停在键上方——跟手就压到下面的键上了
   */
  private moveBubble(fingerY: number): void {
    const h = BackspaceBubbleState.HEIGHT;
    const y = this.bubble.restoring ? this.keyRect.centerY : fingerY;
    this.bubble.box = new BubbleBox(
      this.bubble.restoring ? this.restoreX : this.bubbleX,
      Math.max(this.bounds.minY, Math.trunc(y - h - BS_BUBBLE_GAP_VP)),
      BackspaceBubbleState.WIDTH, h);
  }

  private dismissBubble(): void {
    const changed = this.bubble.visible;
    this.bubble.visible = false;
    this.placed = false;
    if (changed) {
      this.host.bubbleChanged();
    }
  }
}
