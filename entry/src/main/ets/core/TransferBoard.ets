// 互传任意文件的列表（移植自安卓 core/TransferBoard.kt，纯逻辑，主线程上用）：由核心报来的待确认、进度、
// 状态拼出，接收页、分享页都看它。时间一律用 unix 毫秒（expiresAtMs 是核心给的 unix 毫秒）。
//
// 核心正常时每份都会报结局；它没报（同步线程异常退出等）时由 sweep 兜底收掉，免得引擎一直被占着。

/** 与核心 TRANSFER_STATE_* 同序 */
export enum TransferState {
  PENDING = 0,
  ACTIVE = 1,
  DONE = 2,
  REJECTED = 3,
  CANCELLED = 4,
  FAILED = 5,
}

/** 还没结束：待确认或进行中 */
export function transferStateLive(s: TransferState): boolean {
  return s === TransferState.PENDING || s === TransferState.ACTIVE;
}

/** 核心的状态码换成枚举；认不得为 null */
export function transferStateOf(code: number): TransferState | null {
  switch (code) {
    case 0:
      return TransferState.PENDING;
    case 1:
      return TransferState.ACTIVE;
    case 2:
      return TransferState.DONE;
    case 3:
      return TransferState.REJECTED;
    case 4:
      return TransferState.CANCELLED;
    case 5:
      return TransferState.FAILED;
    default:
      return null;
  }
}

/** 一份传输。列表里的对象不会被就地修改，更新时整个换新的（界面可按引用判断变化） */
export class TransferItem {
  id: string;
  name: string;
  size: number;
  /** 对端设备名 */
  peer: string;
  /** 本机发出 */
  outgoing: boolean;
  state: TransferState;
  reason: string = '';
  done: number = 0;
  /** 待确认的作废时刻（unix 毫秒）；不是待确认为 0 */
  expiresAtMs: number = 0;
  risky: boolean = false;
  /** 最近一次有消息的时刻 */
  touchedAt: number = 0;
  /** 进入结局的时刻；没结束为 0 */
  endedAt: number = 0;
  /** 收妥后转存好的文件 URI（转存成功才有）与类型 */
  openUri: string = '';
  openMime: string = '';

  constructor(id: string, name: string, size: number, peer: string, outgoing: boolean, state: TransferState) {
    this.id = id;
    this.name = name;
    this.size = size;
    this.peer = peer;
    this.outgoing = outgoing;
    this.state = state;
  }

  /** 等本机用户确认（只有收的方向会有） */
  get awaitingUser(): boolean {
    return this.state === TransferState.PENDING && !this.outgoing;
  }

  get live(): boolean {
    return transferStateLive(this.state);
  }

  copy(): TransferItem {
    const c = new TransferItem(this.id, this.name, this.size, this.peer, this.outgoing, this.state);
    c.reason = this.reason;
    c.done = this.done;
    c.expiresAtMs = this.expiresAtMs;
    c.risky = this.risky;
    c.touchedAt = this.touchedAt;
    c.endedAt = this.endedAt;
    c.openUri = this.openUri;
    c.openMime = this.openMime;
    return c;
  }
}

/** 已传与总数 */
export class TransferProgress {
  readonly done: number;
  readonly total: number;

  constructor(done: number, total: number) {
    this.done = done;
    this.total = total;
  }
}

export class TransferBoard {
  static readonly MAX_ITEMS: number = 50;
  /** 先到的进度最多记几份 */
  static readonly EARLY_MAX: number = 16;
  static readonly KEEP_ENDED_MS: number = 3600000;
  /** 传输中多久没有进度算中断（核心单块时限 30 秒） */
  static readonly STALE_ACTIVE_MS: number = 120000;
  /** 发出去多久没人取算无响应（核心的文件源 6 分钟作废） */
  static readonly STALE_OUTGOING_MS: number = 7 * 60000;
  /** 待确认过了作废时刻再等多久（核心自己会报，这里只兜底） */
  static readonly EXPIRE_GRACE_MS: number = 60000;

  static readonly REASON_EXPIRED: string = '已过期';
  static readonly REASON_NO_RESPONSE: string = '对方未响应';
  static readonly REASON_STALLED: string = '传输中断';

  private readonly maxItems: number;
  private readonly keepEndedMs: number;
  private readonly staleActiveMs: number;
  private readonly staleOutgoingMs: number;

  /** 先来的在前（第一次见到的顺序，后续更新不挪位置） */
  private list: TransferItem[] = [];
  /** 比登记先到的进度（发出的回执还没回来、对方已开始取），登记时补上 */
  private early: Map<string, TransferProgress> = new Map<string, TransferProgress>();

  constructor(maxItems: number = TransferBoard.MAX_ITEMS, keepEndedMs: number = TransferBoard.KEEP_ENDED_MS,
    staleActiveMs: number = TransferBoard.STALE_ACTIVE_MS,
    staleOutgoingMs: number = TransferBoard.STALE_OUTGOING_MS) {
    this.maxItems = maxItems;
    this.keepEndedMs = keepEndedMs;
    this.staleActiveMs = staleActiveMs;
    this.staleOutgoingMs = staleOutgoingMs;
  }

  /** 最新在前 */
  items(): TransferItem[] {
    return this.list.slice().reverse();
  }

  get(id: string): TransferItem | null {
    const i = this.indexOf(id);
    return i < 0 ? null : this.list[i];
  }

  /** 转存成功后记下可打开的 URI；认不得的 id 忽略 */
  setOpen(id: string, uri: string, mime: string): boolean {
    const old = this.get(id);
    if (old === null) {
      return false;
    }
    const c = old.copy();
    c.openUri = uri;
    c.openMime = mime;
    this.put(c);
    return true;
  }

  /** 有已结束的（可清空） */
  hasEnded(): boolean {
    return this.list.some((i: TransferItem): boolean => !i.live);
  }

  /** 清空已结束的记录，进行中与待确认的保留；返回清掉几条 */
  clearEnded(): number {
    const before = this.list.length;
    this.list = this.list.filter((i: TransferItem): boolean => i.live);
    return before - this.list.length;
  }

  /** 等本机确认的，按到达先后 */
  awaiting(): TransferItem[] {
    return this.list.filter((i: TransferItem): boolean => i.awaitingUser);
  }

  /** 正在传的份数（两个方向） */
  activeCount(): number {
    return this.list.filter((i: TransferItem): boolean => i.state === TransferState.ACTIVE).length;
  }

  /** 还有没结束的（待确认或进行中）：引擎得一直开着 */
  holdsEngine(): boolean {
    return this.list.some((i: TransferItem): boolean => i.live);
  }

  /** 正在传的合计（已传、总数） */
  activeProgress(): TransferProgress {
    let done = 0;
    let total = 0;
    for (const i of this.list) {
      if (i.state === TransferState.ACTIVE) {
        done += i.done;
        total += i.size;
      }
    }
    return new TransferProgress(done, total);
  }

  /** 对方要发来一份，等本机确认。同一 id 重复报来时只更新 */
  onPending(id: string, from: string, name: string, size: number, expiresAtMs: number, risky: boolean,
    now: number): boolean {
    const old = this.get(id);
    if (old !== null && !old.live) {
      return false;
    }
    const item = new TransferItem(id, name, size, from, false, TransferState.PENDING);
    item.expiresAtMs = expiresAtMs;
    item.risky = risky;
    item.touchedAt = now;
    this.put(item);
    return true;
  }

  /** 本机发出了一份（核心收到回执）：对方取数前核心不报状态，先记一条待对方处理的 */
  onSent(id: string, name: string, size: number, peer: string, now: number): void {
    if (this.get(id) !== null) {
      return;
    }
    const item = new TransferItem(id, name, size, peer, true, TransferState.PENDING);
    item.touchedAt = now;
    this.put(item);
    this.applyEarly(id, now);
  }

  private applyEarly(id: string, now: number): void {
    const p = this.early.get(id);
    if (p === undefined) {
      return;
    }
    this.early.delete(id);
    this.onProgress(id, p.done, p.total, now);
  }

  /** 进度：只更新认得且没结束的（迟到的进度不让结束的复活）。返回是否有变化 */
  onProgress(id: string, done: number, total: number, now: number): boolean {
    const old = this.get(id);
    if (old === null) {
      // 还不认得：记下最近一次，登记时补上。先删再放，让它排到最新
      this.early.delete(id);
      this.early.set(id, new TransferProgress(done, total));
      while (this.early.size > TransferBoard.EARLY_MAX) {
        this.early.delete(Array.from(this.early.keys())[0]);
      }
      return false;
    }
    if (!old.live) {
      return false;
    }
    const c = old.copy();
    c.state = TransferState.ACTIVE;
    c.done = Math.min(Math.max(done, 0), Math.max(total, 0));
    c.size = total > 0 ? total : old.size;
    c.expiresAtMs = 0;
    c.touchedAt = now;
    this.put(c);
    return true;
  }

  /**
   * 状态变化（每次都带名字、大小、对端）。结束了的不再变（同一 id 的迟到消息），只有一种例外：
   * DONE → CANCELLED（发送方发完后，对方「收齐前已取消」的通知才到，核心改记取消）。
   */
  onState(id: string, state: TransferState, reason: string, name: string, size: number, peer: string,
    outgoing: boolean, now: number): boolean {
    const old = this.get(id);
    if (old !== null && !old.live && !(old.state === TransferState.DONE && state === TransferState.CANCELLED)) {
      return false;
    }
    const c = old === null ? new TransferItem(id, name, size, peer, outgoing, state) : old.copy();
    const baseSize = c.size;
    c.name = name.length > 0 ? name : c.name;
    c.size = size > 0 ? size : baseSize;
    c.peer = peer.length > 0 ? peer : c.peer;
    c.state = state;
    c.reason = reason;
    if (state === TransferState.DONE) {
      c.done = Math.max(size, baseSize);
    }
    if (state !== TransferState.PENDING) {
      c.expiresAtMs = 0;
    }
    c.touchedAt = now;
    c.endedAt = transferStateLive(state) ? 0 : now;
    this.put(c);
    if (state === TransferState.ACTIVE) {
      this.applyEarly(id, now);
    } else if (!transferStateLive(state)) {
      this.early.delete(id);
    }
    this.prune(now);
    return true;
  }

  /**
   * 兜底：核心没报结局的收掉（待确认过了作废时刻一分钟、发出去一直没人取、传输中长时间没进度），
   * 结束满 keepEndedMs 的移除。返回这次被收掉的 id。
   */
  sweep(now: number): string[] {
    const gone: string[] = [];
    for (let i = 0; i < this.list.length; i++) {
      const reason = this.staleReason(this.list[i], now);
      if (reason === null) {
        continue;
      }
      const c = this.list[i].copy();
      c.state = TransferState.FAILED;
      c.reason = reason;
      c.endedAt = now;
      c.touchedAt = now;
      this.list[i] = c;
      gone.push(c.id);
    }
    this.prune(now);
    return gone;
  }

  private staleReason(it: TransferItem, now: number): string | null {
    if (it.awaitingUser && it.expiresAtMs > 0 && now > it.expiresAtMs + TransferBoard.EXPIRE_GRACE_MS) {
      return TransferBoard.REASON_EXPIRED;
    }
    if (it.state === TransferState.PENDING && it.outgoing && now - it.touchedAt > this.staleOutgoingMs) {
      return TransferBoard.REASON_NO_RESPONSE;
    }
    if (it.state === TransferState.ACTIVE && now - it.touchedAt > this.staleActiveMs) {
      return TransferBoard.REASON_STALLED;
    }
    return null;
  }

  private indexOf(id: string): number {
    return this.list.findIndex((i: TransferItem): boolean => i.id === id);
  }

  private put(item: TransferItem): void {
    const i = this.indexOf(item.id);
    if (i >= 0) {
      this.list[i] = item;
    } else {
      this.list.push(item);
    }
  }

  /** 结束满时限的移除；超出条数先挤最老的已结束项 */
  private prune(now: number): void {
    this.list = this.list.filter((i: TransferItem): boolean => i.live || now - i.endedAt < this.keepEndedMs);
    while (this.list.length > this.maxItems) {
      const i = this.list.findIndex((it: TransferItem): boolean => !it.live);
      if (i < 0) {
        break;
      }
      this.list.splice(i, 1);
    }
  }
}
