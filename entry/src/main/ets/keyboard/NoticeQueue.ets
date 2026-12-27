// 键盘内提示的排队规则（安卓 keyboard/NoticeQueue.kt）。纯逻辑，时间由调用方传入。
//
// 键盘开着时提示写在条区顶上的一行细字里，不弹 Toast 压住按键。一个显示位、一个等待位，不排长队。
// 优先级：操作的回应 > 后台问题 > 后台消息。

/** 提示的种类，决定停多久、打字时要不要等、要不要用警示色 */
export class NoticeKind {
  /** 操作做完了：加词 */
  static readonly DONE: NoticeKind = new NoticeKind(2000, true, false);
  /** 用户刚做的操作没成。每次都要回应，不去重 */
  static readonly FAILED: NoticeKind = new NoticeKind(4000, true, true);
  /** 后台来的消息：收到剪贴板 / 图片 / 文件 */
  static readonly MESSAGE: NoticeKind = new NoticeKind(2500, false, false);
  /** 后台出的问题：接收失败。同一句 60 秒内只报一次 */
  static readonly PROBLEM: NoticeKind = new NoticeKind(4000, false, true);

  readonly durationMs: number;
  /** 用户刚做的操作的回应：打字中也立即显示；其余等打完再显示 */
  readonly immediate: boolean;
  readonly warn: boolean;

  private constructor(durationMs: number, immediate: boolean, warn: boolean) {
    this.durationMs = durationMs;
    this.immediate = immediate;
    this.warn = warn;
  }
}

export class Notice {
  readonly kind: NoticeKind;
  readonly text: string;
  /** 同组的消息合并计数（如「文字 + 设备名」）；null = 不合并 */
  readonly group: string | null;
  /** 合并后的文案，参数是条数 */
  readonly counted: ((count: number) => string) | null;

  constructor(kind: NoticeKind, text: string, group: string | null = null,
    counted: ((count: number) => string) | null = null) {
    this.kind = kind;
    this.text = text;
    this.group = group;
    this.counted = counted;
  }
}

class Item {
  readonly notice: Notice;
  readonly at: number;
  count: number;

  constructor(notice: Notice, at: number, count: number) {
    this.notice = notice;
    this.at = at;
    this.count = count;
  }

  get text(): string {
    const counted = this.notice.counted;
    return this.count > 1 && counted !== null ? counted(this.count) : this.notice.text;
  }
}

/** 一组消息上次开始显示的时刻，与此后没显示出来的条数 */
class Group {
  shownAt: number;
  unseen: number = 0;

  constructor(shownAt: number) {
    this.shownAt = shownAt;
  }
}

export class NoticeQueue {
  /** 同组消息在这段时间内只弹一次 */
  static readonly MERGE_MS: number = 10000;
  /** 后台消息等这么久还没机会显示就作废 */
  static readonly STALE_MS: number = 10000;
  static readonly PROBLEM_REPEAT_MS: number = 60000;

  private current: Item | null = null;
  private until: number = 0;
  private waiting: Item | null = null;
  private composing: boolean = false;
  private groups: Map<string, Group> = new Map<string, Group>();
  private problems: Map<string, number> = new Map<string, number>();

  get text(): string | null {
    return this.current === null ? null : this.current.text;
  }

  get warn(): boolean {
    return this.current !== null && this.current.notice.kind.warn;
  }

  /** 下次该调 tick 的时刻；null = 不用定时 */
  get wakeAt(): number | null {
    return this.current === null ? null : this.until;
  }

  offer(n: Notice, now: number): void {
    this.advance(now);
    if (n.kind.immediate) {
      if (this.current !== null) {
        this.giveWay(this.current);
      }
      this.show(new Item(n, now, 1), now);
    } else if (n.kind === NoticeKind.PROBLEM) {
      this.offerProblem(n, now);
    } else {
      this.offerMessage(n, now);
    }
    this.advance(now);
  }

  private offerProblem(n: Notice, now: number): void {
    const expired: string[] = [];
    this.problems.forEach((at: number, text: string): void => {
      if (now - at >= NoticeQueue.PROBLEM_REPEAT_MS) {
        expired.push(text);
      }
    });
    expired.forEach((text: string): void => {
      this.problems.delete(text);
    });
    if (this.problems.has(n.text)) {
      return;
    }
    this.problems.set(n.text, now);
    const item = new Item(n, now, 1);
    if (this.current !== null && this.current.notice.kind === NoticeKind.MESSAGE && !this.composing) {
      this.show(item, now);
    } else {
      this.waiting = item;
    }
  }

  private offerMessage(n: Notice, now: number): void {
    const g = n.group;
    let unseen = 0;
    if (g !== null) {
      // 正显示或正等着的同组消息：原地改条数
      const cur = this.current;
      const wait = this.waiting;
      if (cur !== null && cur.notice.group === g) {
        cur.count++;
        this.until = Math.max(this.until, Math.min(now + n.kind.durationMs, cur.at + NoticeQueue.MERGE_MS));
        return;
      }
      if (wait !== null && wait.notice.group === g) {
        wait.count++;
        return;
      }
      const seen = this.groups.get(g);
      if (seen !== undefined) {
        // 刚提示过、已经消失：不再弹，条数并进下一次提示
        if (now - seen.shownAt < NoticeQueue.MERGE_MS) {
          seen.unseen++;
          return;
        }
        unseen = seen.unseen;
      }
    }
    const item = new Item(n, now, 1 + unseen);
    const curKind = this.current === null ? null : this.current.notice.kind;
    if (!this.composing && ((curKind === null && this.waiting === null) || curKind === NoticeKind.MESSAGE)) {
      this.show(item, now);
    } else if (this.waiting === null || this.waiting.notice.kind !== NoticeKind.PROBLEM) {
      this.waiting = item;
    }
  }

  /** 开始 / 结束打字（有没有未上屏的编码） */
  setComposing(on: boolean, now: number): void {
    this.composing = on;
    this.advance(now);
  }

  tick(now: number): void {
    this.advance(now);
  }

  /** 撤掉这一句（事情做完了，结果用户自己看得到） */
  dismiss(text: string, now: number): void {
    if (this.current !== null && this.current.notice.text === text) {
      this.current = null;
    }
    this.advance(now);
  }

  /** 键盘收起：后台消息作废，没显示过的问题留到下次弹出 */
  onHidden(): void {
    this.current = null;
    this.composing = false;
    if (this.waiting !== null && this.waiting.notice.kind !== NoticeKind.PROBLEM) {
      this.waiting = null;
    }
  }

  private show(item: Item, now: number): void {
    this.current = item;
    this.until = now + item.notice.kind.durationMs;
    if (item.notice.group !== null) {
      this.groups.set(item.notice.group, new Group(now));
    }
  }

  /** 让出显示位：后台来的退回等待位（问题优先），操作的回应过时就算了 */
  private giveWay(item: Item): void {
    if (item.notice.kind.immediate) {
      return;
    }
    if (this.waiting === null || item.notice.kind === NoticeKind.PROBLEM) {
      this.waiting = item;
    }
  }

  private advance(now: number): void {
    const cur = this.current;
    if (cur !== null) {
      if (now >= this.until) {
        this.current = null;
      } else if (this.composing && !cur.notice.kind.immediate) {
        this.current = null;
        this.giveWay(cur);
      }
    }
    const wait = this.waiting;
    if (wait === null) {
      return;
    }
    if (wait.notice.kind === NoticeKind.MESSAGE && now - wait.at > NoticeQueue.STALE_MS) {
      this.waiting = null;
      return;
    }
    if (this.current === null && !this.composing) {
      this.waiting = null;
      this.show(wait, now);
    }
  }
}

/** 核心给的提示类别（绑定层 UiEvent.noticeKind） */
export const ENGINE_NOTICE_STATUS = 0;
export const ENGINE_NOTICE_INFO = 1;
export const ENGINE_NOTICE_SUCCESS = 2;
export const ENGINE_NOTICE_ERROR = 3;

/**
 * 引擎提示 → 键盘内提示。类别由核心给出，不看文案。
 * null = 键盘开着时不提示：切方案、中英、标点等是用户自己按的，键面和条区已经变了
 */
export function engineNotice(kind: number, text: string): Notice | null {
  if (kind === ENGINE_NOTICE_STATUS) {
    return null;
  }
  // 只有一行：多行的（配置语法错误带文件路径）取第一行
  const line = text.split('\n').map((l: string): string => l.trim()).find((l: string): boolean => l.length > 0);
  if (line === undefined) {
    return null;
  }
  return new Notice(kind === ENGINE_NOTICE_ERROR ? NoticeKind.FAILED : NoticeKind.DONE, line);
}

/** 警示色（ARGB）：按条区底色的明暗取 */
export function noticeWarnColor(barBackground: number): number {
  const ch = (shift: number): number => ((barBackground >>> shift) & 0xFF) / 255.0;
  const lum = 0.2126 * ch(16) + 0.7152 * ch(8) + 0.0722 * ch(0);
  return lum < 0.5 ? 0xFFF28B82 : 0xFFC5221F;
}
