// 退格下滑「恢复刚删的内容」的记录（同安卓 service/DeleteUndo.kt，纯逻辑）。
//
// 由输入法自己记最近一次**输入框里的**删除，不发 Ctrl+Z，所有输入框都有效。只留一条，恢复后清掉。
// - 单删 / 连删（onBackwardDelete）：紧挨着上一条单删（上一条的恢复点 = 这次恢复点 + 删掉的长度）就合并，
//   同一次按压的连删、相邻两次按压之间没有别的输入时都合成一条。
// - 扩选删、删光标前、清空（record）：各记一条，清空记光标前后两段。
//
// 位置一律是输入框里的绝对下标（UTF-16 code unit，与光标回报同口径）。
//
// **作废**：光标不在恢复点就作废，防止把旧内容插到别处。光标回报是异步的，删除前的旧回报
// 可能在记录之后才到——记录后先等「光标到恢复点」的那条回报（就是这次删除自己引起的），之前到的一律不管；
// 等到之后光标再离开恢复点（移光标、上屏、出现选区）即作废。换输入框、打字由宿主调 invalidate。
// 恢复时宿主再同步取一次光标交给 take 核对，回报漏掉的情况在那里兜住。
//
// **单删的结果可能晚到**：退格多是发按键事件，应用那边把按键再投递一次才删，宿主删完立刻读光标
// 可能还是删前的位置。这时先挂起（Pending），等「旧选区 = 删前选区」的那条光标回报来了再算删掉了什么；
// 挂起超过 PENDING_TTL_MS 还没等到就丢掉（应用吞了这个键），免得之后用户挪光标被误认成删除。

/** 恢复：在 anchor 处放回 before（光标前）与 after（光标后），光标停在两段之间 */
export class DeleteUndoEntry {
  before: string;
  after: string;
  anchor: number;

  constructor(before: string, after: string, anchor: number) {
    this.before = before;
    this.after = after;
    this.anchor = anchor;
  }
}

/** 删前读到的光标前文、选区文字与选区位置，删除结果还没回报时挂着 */
class Pending {
  textBefore: string;
  selected: string;
  oldStart: number;
  oldEnd: number;
  atMs: number;

  constructor(textBefore: string, selected: string, oldStart: number, oldEnd: number, atMs: number) {
    this.textBefore = textBefore;
    this.selected = selected;
    this.oldStart = oldStart;
    this.oldEnd = oldEnd;
    this.atMs = atMs;
  }
}

const MAX_PENDING: number = 8;

export class DeleteUndo {
  static readonly PENDING_TTL_MS: number = 1000;

  private entry: DeleteUndoEntry | null = null;
  private pending: Pending[] = [];

  /** 当前这条是单删记的，下一次紧挨着的单删可以并进来 */
  private mergeable: boolean = false;

  /** 还没等到这次删除自己引起的那条光标回报 */
  private awaitingOwn: boolean = false;

  get canRestore(): boolean {
    return this.entry !== null;
  }

  /**
   * 一次单删：删前选区 oldStart..oldEnd、读到的光标前文 textBefore 与选区文字 selected，
   * 删完立刻读到的选区 newStart..newEnd。光标还没动就挂起，等回报。
   */
  onBackwardDelete(textBefore: string, selected: string, oldStart: number, oldEnd: number,
    newStart: number, newEnd: number, nowMs: number): void {
    if (newStart === oldStart && newEnd === oldEnd) {
      if (this.pending.length === MAX_PENDING) {
        this.pending.shift();
      }
      this.pending.push(new Pending(textBefore, selected, oldStart, oldEnd, nowMs));
      return;
    }
    this.resolve(textBefore, selected, oldStart, newStart, newEnd);
  }

  private resolve(textBefore: string, selected: string, oldStart: number, newStart: number, newEnd: number): void {
    const deleted = DeleteUndo.deletedBefore(textBefore, selected, oldStart, newStart, newEnd);
    if (deleted === null) {
      return;
    }
    if (selected.length === 0) {
      this.recordBackward(deleted, newStart);
    } else {
      this.record(deleted, '', newStart);
    }
  }

  recordBackward(deleted: string, anchor: number): void {
    if (deleted.length === 0) {
      return;
    }
    const e = this.entry;
    if (this.mergeable && e !== null && e.anchor === anchor + deleted.length) {
      this.entry = new DeleteUndoEntry(deleted + e.before, e.after, anchor);
    } else {
      this.entry = new DeleteUndoEntry(deleted, '', anchor);
    }
    this.mergeable = true;
    this.awaitingOwn = true;
  }

  record(before: string, after: string, anchor: number): void {
    if (before.length === 0 && after.length === 0) {
      return;
    }
    this.entry = new DeleteUndoEntry(before, after, anchor);
    this.mergeable = false;
    this.awaitingOwn = true;
  }

  onSelectionUpdate(oldStart: number, oldEnd: number, newStart: number, newEnd: number, nowMs: number): void {
    while (this.pending.length > 0 && nowMs - this.pending[0].atMs > DeleteUndo.PENDING_TTL_MS) {
      this.pending.shift();
    }
    let i = -1;
    for (let k = 0; k < this.pending.length; k++) {
      if (this.pending[k].oldStart === oldStart && this.pending[k].oldEnd === oldEnd) {
        i = k;
        break;
      }
    }
    if (i >= 0) {
      const p = this.pending[i];
      // 更早挂起的已不会再有回报（回报按顺序到）
      this.pending.splice(0, i + 1);
      this.resolve(p.textBefore, p.selected, p.oldStart, newStart, newEnd);
      // 这条就是删除自己的回报
      if (this.entry !== null && this.entry.anchor === newStart) {
        this.awaitingOwn = false;
      }
      return;
    }
    const e = this.entry;
    if (e === null) {
      return;
    }
    const atAnchor = newStart === e.anchor && newEnd === e.anchor;
    if (this.awaitingOwn) {
      if (atAnchor) {
        this.awaitingOwn = false;
      }
      return;
    }
    if (!atAnchor) {
      this.invalidate();
    }
  }

  invalidate(): void {
    this.entry = null;
    this.pending = [];
    this.mergeable = false;
    this.awaitingOwn = false;
  }

  /** 取出记录并清掉；光标（selStart, selEnd）不在恢复点返回 null（记录同样作废） */
  take(selStart: number, selEnd: number): DeleteUndoEntry | null {
    const e = this.entry;
    this.invalidate();
    if (e !== null && selStart === e.anchor && selEnd === e.anchor) {
      return e;
    }
    return null;
  }

  /**
   * 一次光标前删除删掉了什么：删前读到的光标前文 textBefore（只需覆盖删掉的部分）与选区文字
   * selected，删前选区起点 oldStart，删后选区 newStart..newEnd。
   * 按两次光标的差取，emoji 代理对、组合字符删几个单元就取几个。
   * 返回 null = 对不上（删后还有选区、光标往右了、删掉的超出读到的前文），不记。
   */
  static deletedBefore(textBefore: string, selected: string, oldStart: number, newStart: number,
    newEnd: number): string | null {
    if (newStart !== newEnd || newStart > oldStart) {
      return null;
    }
    const count = oldStart - newStart;
    if (count > textBefore.length) {
      return null;
    }
    return textBefore.slice(textBefore.length - count) + selected;
  }
}
