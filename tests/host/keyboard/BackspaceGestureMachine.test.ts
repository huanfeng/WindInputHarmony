// 移植自安卓 app/src/test/.../keyboard/BackspaceGestureMachineTest.kt（用例一一对应）
import { beforeEach, describe, expect, it } from 'vitest';
import {
  BackspaceBubble as Bubble, BackspaceConfig, BackspaceGestureListener, BackspaceGestureMachine, BackspaceTimer,
} from '../../../entry/src/main/ets/keyboard/BackspaceGestureMachine';

class TestTimer implements BackspaceTimer {
  delays: number[] = [];
  active = false;
  schedule(delayMs: number): void {
    this.delays.push(delayMs);
    this.active = true;
  }
  cancel(): void {
    this.active = false;
  }
}

class TestListener extends BackspaceGestureListener {
  actions: string[];
  restorable = true;
  swipeOn = true;
  constructor(actions: string[]) {
    super();
    this.actions = actions;
  }
  onDelete(): void { this.actions.push('delete'); }
  onSelect(count: number): void { this.actions.push(`select:${count}`); }
  onSelectionDelete(): void { this.actions.push('selDel'); }
  onDeleteBeforeCursor(): void { this.actions.push('delBefore'); }
  onClearAll(): void { this.actions.push('clearAll'); }
  onRestoreDeleted(): void { this.actions.push('restore'); }
  canRestoreDeleted(): boolean { return this.restorable; }
  swipeEnabled(): boolean { return this.swipeOn; }
}

describe('BackspaceGestureMachine', () => {
  // 1px = 1 单位：activate 16、threshold 40、step 12、left 28
  const cfg = BackspaceConfig.forDensity(1);
  let actions: string[];
  let bubbles: Bubble[];
  let timer: TestTimer;
  let listener: TestListener;
  let m: BackspaceGestureMachine;

  beforeEach(() => {
    actions = [];
    bubbles = [];
    timer = new TestTimer();
    listener = new TestListener(actions);
    m = new BackspaceGestureMachine(cfg, listener, timer, (b: Bubble) => { bubbles.push(b); });
  });

  const down = () => m.down(100, 100, 300);

  it('单击抬手删一个', () => {
    down(); m.up();
    expect(actions).toEqual(['delete']);
  });

  it('长按连删节奏为300加50且抬手不再补单击', () => {
    down();
    m.onTimer(); m.onTimer(); m.onTimer();
    m.up();
    expect(timer.delays).toEqual([300, 50, 50, 50]);
    expect(actions).toEqual(['delete', 'delete', 'delete']);
    expect(timer.active).toBe(false);
  });

  it('左滑N字符回调select加N', () => {
    down();
    m.move(100 - 17, 100);   // 超过 activate：1 字
    m.move(100 - 50, 100);   // 50/12 = 4
    expect(actions).toEqual(['select:1', 'select:4']);
  });

  it('左滑扩选后抬手删选区', () => {
    down(); m.move(60, 100); m.up();
    expect(actions).toEqual(['select:3', 'selDel']);
  });

  it('左滑再滑回起点收回选区且抬手不删', () => {
    down(); m.move(60, 100); m.move(95, 100); m.up();
    expect(actions).toEqual(['select:3', 'select:0']);
  });

  it('左滑回起点再上滑过阈值抬手删光标前', () => {
    down();
    m.move(60, 100);
    m.move(100, 100);
    m.move(100, 70);    // 上滑 30：气泡出现，未过阈值
    m.move(100, 50);    // 上滑 50：过阈值
    m.up();
    expect(actions).toEqual(['select:3', 'select:0', 'delBefore']);
  });

  it('上滑正上方抬手删光标前', () => {
    down(); m.move(100, 40); m.up();
    expect(actions).toEqual(['delBefore']);
    expect(bubbles).toEqual([Bubble.BEFORE, Bubble.HIDDEN]);
  });

  it('上滑后左移过阈值抬手清空', () => {
    down(); m.move(100, 40); m.move(60, 40); m.up();
    expect(actions).toEqual(['clearAll']);
    expect(bubbles[bubbles.length - 2]).toBe(Bubble.ALL);
  });

  it('上滑后左移再右移回正上方改为删光标前', () => {
    down(); m.move(100, 40); m.move(60, 40); m.move(100, 40); m.up();
    expect(actions).toEqual(['delBefore']);
  });

  it('上滑未过阈值抬手不删', () => {
    down(); m.move(100, 70); m.up();
    expect(actions).toEqual([]);
    expect(bubbles).toEqual([Bubble.IDLE, Bubble.HIDDEN]);
  });

  it('上滑过阈值再滑回起点抬手不删且不补单击', () => {
    down(); m.move(100, 40); m.move(100, 100); m.up();
    expect(actions).toEqual([]);
  });

  it('上滑滑回起点后可直接左滑扩选', () => {
    down(); m.move(100, 40); m.move(100, 100); m.move(60, 100); m.up();
    expect(actions).toEqual(['select:3', 'selDel']);
  });

  it('手势开关关闭时只剩单击', () => {
    listener.swipeOn = false;
    m.down(100, 100, 300); m.move(100, 20); m.up();
    expect(actions).toEqual(['delete']);
  });

  it('连删起始延迟取按下时传入的值', () => {
    m.down(100, 100, 650);
    expect(timer.delays).toEqual([650]);
  });

  it('上滑气泡下滑收起后残留左移不进扩选', () => {
    down();
    m.move(100, 40); m.move(60, 40); m.move(60, 95);
    m.up();
    expect(actions).toEqual([]);
  });

  it('上滑气泡收起后回到水平原点再左滑可扩选', () => {
    down();
    m.move(100, 40); m.move(60, 40); m.move(60, 95);
    m.move(100, 95);     // 回到水平原点：解除限制
    m.move(60, 95);
    m.up();
    expect(actions).toEqual(['select:3', 'selDel']);
  });

  it('激活阈值附近抖动不反复触发扩选', () => {
    down();
    for (let i = 0; i < 4; i++) { m.move(100 - 17, 100); m.move(100 - 15, 100); }
    expect(actions).toEqual(['select:1']);
  });

  it('激活阈值附近抖动气泡不反复切换', () => {
    down();
    for (let i = 0; i < 4; i++) { m.move(100, 100 - 17); m.move(100, 100 - 15); }
    expect(bubbles).toEqual([Bubble.IDLE]);
  });

  it('选项阈值附近抖动不在IDLE与BEFORE间反复切换', () => {
    down();
    m.move(100, 100 - 42);
    for (let i = 0; i < 4; i++) { m.move(100, 100 - 38); m.move(100, 100 - 42); }
    expect(bubbles).toEqual([Bubble.BEFORE]);
    m.move(100, 100 - 34);   // 低于回差下沿才退回 IDLE
    expect(bubbles).toEqual([Bubble.BEFORE, Bubble.IDLE]);
  });

  it('清空阈值附近抖动不在BEFORE与ALL间反复切换', () => {
    down();
    m.move(100, 40); m.move(100 - 30, 40);
    for (let i = 0; i < 4; i++) { m.move(100 - 26, 40); m.move(100 - 30, 40); }
    expect(bubbles).toEqual([Bubble.BEFORE, Bubble.ALL]);
  });

  it('滑动一旦开始就停掉连删计时', () => {
    down(); m.move(60, 100);
    expect(timer.active).toBe(false);
  });

  it('扩选途中被取消选区收回光标', () => {
    down(); m.move(60, 100); m.cancel();
    expect(actions).toEqual(['select:3', 'select:0']);
  });

  // ── 下滑恢复 ─────────────────────────────────────────────────

  it('下滑过阈值抬手恢复', () => {
    down(); m.move(100, 160); m.up();
    expect(actions).toEqual(['restore']);
    expect(bubbles).toEqual([Bubble.RESTORE_ARMED, Bubble.HIDDEN]);
  });

  it('下滑先出未选中气泡再过阈值高亮', () => {
    down(); m.move(100, 130); m.move(100, 150);
    expect(bubbles).toEqual([Bubble.RESTORE, Bubble.RESTORE_ARMED]);
  });

  it('下滑未过阈值抬手不恢复也不补单击', () => {
    down(); m.move(100, 130); m.up();
    expect(actions).toEqual([]);
  });

  it('下滑过阈值再滑回起点抬手反悔', () => {
    down(); m.move(100, 160); m.move(100, 100); m.up();
    expect(actions).toEqual([]);
    expect(bubbles).toEqual([Bubble.RESTORE_ARMED, Bubble.HIDDEN]);
  });

  it('下滑阈值附近抖动不反复切换', () => {
    down();
    m.move(100, 142);
    for (let i = 0; i < 4; i++) { m.move(100, 138); m.move(100, 142); }
    expect(bubbles).toEqual([Bubble.RESTORE_ARMED]);
    m.move(100, 134);   // 低于回差下沿才退回未选中
    expect(bubbles).toEqual([Bubble.RESTORE_ARMED, Bubble.RESTORE]);
  });

  it('没有可恢复内容时下滑照旧是单击', () => {
    listener.restorable = false;
    down(); m.move(100, 160); m.up();
    expect(actions).toEqual(['delete']);
    expect(bubbles).toEqual([]);
  });

  it('没有可恢复内容时下滑不打断连删', () => {
    listener.restorable = false;
    down(); m.move(100, 160);
    expect(timer.active).toBe(true);
  });

  it('手势开关关闭时下滑也只是单击', () => {
    listener.swipeOn = false;
    m.down(100, 100, 300); m.move(100, 160); m.up();
    expect(actions).toEqual(['delete']);
  });

  it('斜下偏横向为主时不进下滑', () => {
    down(); m.move(60, 120); m.up();
    expect(actions).toEqual(['select:3', 'selDel']);
  });

  it('扩选中往下移不串成恢复', () => {
    down(); m.move(60, 100); m.move(60, 160); m.up();
    expect(actions).toEqual(['select:3', 'selDel']);
  });

  it('下滑中往左移不串成扩选', () => {
    down(); m.move(100, 160); m.move(60, 160); m.up();
    expect(actions).toEqual(['restore']);
  });

  it('下滑后直接上滑改为删光标前', () => {
    down(); m.move(100, 160); m.move(100, 40); m.up();
    expect(actions).toEqual(['delBefore']);
  });

  it('上滑后直接下滑改为恢复', () => {
    down(); m.move(100, 40); m.move(100, 160); m.up();
    expect(actions).toEqual(['restore']);
  });

  it('下滑气泡收起后残留左移不进扩选', () => {
    down(); m.move(100, 160); m.move(60, 160); m.move(60, 105); m.up();
    expect(actions).toEqual([]);
  });
});
