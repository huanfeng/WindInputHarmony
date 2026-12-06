// 「按键没出字」的原因计数与最近记录（同安卓 core/KeyDropStats.kt，B4 诊断）。
//
// 触屏上丢键是用户最难描述、开发者最难复现的一类问题：手指碰了、屏幕没反应，没有任何
// 报错。这里把键盘各条**静默丢弃**的路径各记一笔，导出诊断时能直接看出是哪条路径在丢。
// 只记原因与时间，不记按了什么键、也不含任何输入内容。
//
// 安卓里计数是原子的、环形记录加锁（多线程）；ArkTS 的键盘逻辑在单线程里，不需要。

export enum KeyDropReason {
  /** 系统发来 ACTION_CANCEL（手势导航边缘、父视图拦截等） */
  CANCEL_ACTION = 'CANCEL_ACTION',

  /** 点按中手指漂出按下键的容差区，被当作滑走而取消 */
  DRIFT_CANCEL = 'DRIFT_CANCEL',

  /** 长按气泡弹出后手指滑出气泡，抬手不上屏也不补单击 */
  POPUP_CANCEL = 'POPUP_CANCEL',

  /** 前一根手指还在手势里（气泡 / 空格滑动 / 退格手势 / 长按），第二指整次按键被忽略 */
  SECOND_FINGER_IGNORED = 'SECOND_FINGER_IGNORED',

  /** 核心未就绪或在后台切方案，按键交还宿主默认处理（字母没进引擎） */
  CORE_BUSY_BYPASS = 'CORE_BUSY_BYPASS',

  /** 输入连接已失效，按键丢弃 */
  NO_INPUT_CONNECTION = 'NO_INPUT_CONNECTION',
}

/** 声明顺序（同安卓 Reason.entries），summary 按它列 */
const ALL_REASONS: KeyDropReason[] = [
  KeyDropReason.CANCEL_ACTION,
  KeyDropReason.DRIFT_CANCEL,
  KeyDropReason.POPUP_CANCEL,
  KeyDropReason.SECOND_FINGER_IGNORED,
  KeyDropReason.CORE_BUSY_BYPASS,
  KeyDropReason.NO_INPUT_CONNECTION,
];

export class KeyDropEntry {
  timeMs: number;
  reason: KeyDropReason;
  detail: string | null;

  constructor(timeMs: number, reason: KeyDropReason, detail: string | null) {
    this.timeMs = timeMs;
    this.reason = reason;
    this.detail = detail;
  }
}

export class KeyDropStats {
  private capacity: number;
  private now: () => number;
  private counts: Map<KeyDropReason, number> = new Map<KeyDropReason, number>();
  private ring: KeyDropEntry[] = [];

  constructor(capacity: number = 50, now: () => number = (): number => Date.now()) {
    this.capacity = capacity;
    this.now = now;
  }

  /** 进程内的全局实例，键盘各处直接记；诊断导出读它 */
  static readonly global: KeyDropStats = new KeyDropStats();

  record(reason: KeyDropReason, detail: string | null = null): void {
    this.counts.set(reason, this.count(reason) + 1);
    if (this.ring.length >= this.capacity) {
      this.ring.shift();
    }
    this.ring.push(new KeyDropEntry(this.now(), reason, detail));
  }

  count(reason: KeyDropReason): number {
    const c = this.counts.get(reason);
    return c === undefined ? 0 : c;
  }

  /** 最近的记录，旧→新 */
  recent(): KeyDropEntry[] {
    return this.ring.slice();
  }

  /** 一行摘要，只列非零项，如 `DRIFT_CANCEL=3 POPUP_CANCEL=1`；全零返回「无」 */
  summary(): string {
    const parts: string[] = [];
    for (let i = 0; i < ALL_REASONS.length; i++) {
      const c = this.count(ALL_REASONS[i]);
      if (c > 0) {
        parts.push(`${ALL_REASONS[i]}=${c}`);
      }
    }
    return parts.length === 0 ? '无' : parts.join(' ');
  }

  reset(): void {
    this.counts.clear();
    this.ring = [];
  }
}
