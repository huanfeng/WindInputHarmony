// 剪贴板历史的条目逻辑（移植自安卓 core/ClipEntries.kt，纯逻辑）：本机复制与同步来的条目、去重、条数上限、哪些落盘。
//
// 同步来的条目（局域网剪贴板同步）只留在内存：剪贴板同步的内容不明文落盘。用户置顶即表示要留着，转为普通条目、
// 随历史落盘。同步条目按 id 去重，同一条经不同路径再到也只收一次。
//
// 同步来的图片（addImageFromSync）只有缩略图与大小：原图在来源设备，点选后才去取。图片条目 text 为空、
// 按 syncId 删除，不能置顶（置顶要落盘，而本机没有原图）。
//
// 安卓的 isSensitive（读 IS_SENSITIVE 标记）不移植：鸿蒙剪贴板没有这个标记，见 ClipboardStore.isSensitiveClipTag。

/** Kotlin String.isBlank：全是空白字符（含全角空格、NBSP；不含 U+FEFF，与 JS 的 \s 不同） */
const BLANK: RegExp = /^[\t\n\x0B\f\r \x1C-\x1F\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000]*$/;

export function isBlank(s: string): boolean {
  return BLANK.test(s);
}

/** 一条历史 */
export class ClipEntry {
  readonly text: string;
  readonly time: number;
  readonly pinned: boolean;
  /** 来源设备名；本机复制为 null */
  readonly from: string | null;
  /** 同步条目的 id；本机复制或已置顶转存的为 null（空串是有效值，见 WRITTEN_BY_SYNC） */
  readonly syncId: string | null;
  /** 图片原图字节数；文字为 null */
  readonly imageSize: number | null;
  /** 图片缩略图（PNG，只在内存） */
  readonly thumb: Uint8Array | null;

  constructor(text: string, time: number, pinned: boolean, from: string | null = null, syncId: string | null = null,
    imageSize: number | null = null, thumb: Uint8Array | null = null) {
    this.text = text;
    this.time = time;
    this.pinned = pinned;
    this.from = from;
    this.syncId = syncId;
    this.imageSize = imageSize;
    this.thumb = thumb;
  }

  /** 写进历史文件：同步来的（未置顶）只在内存 */
  get persistent(): boolean {
    return this.syncId === null;
  }
}

export class ClipEntries {
  /** 同步写进剪贴板、还没对上 id 的条目的占位 id（只为标「只在内存」） */
  static readonly WRITTEN_BY_SYNC: string = '';

  private readonly maxUnpinned: number;
  private readonly maxSyncIds: number;
  private entries: ClipEntry[] = [];
  /** 收过的同步 id（最近 maxSyncIds 个，按到达顺序） */
  private seenIds: string[] = [];
  /** 同步刚写进系统剪贴板、监听随后会报回来的正文（自动写入）：那一次不是本机复制，只留内存 */
  private syncWrites: string[] = [];

  constructor(maxUnpinned: number = 50, maxSyncIds: number = 256) {
    this.maxUnpinned = maxUnpinned;
    this.maxSyncIds = maxSyncIds;
  }

  expectSyncWrite(text: string): void {
    this.syncWrites.push(text);
    while (this.syncWrites.length > 8) {
      this.syncWrites.shift();
    }
  }

  consumeSyncWrite(text: string): boolean {
    const i = this.syncWrites.indexOf(text);
    if (i < 0) {
      return false;
    }
    this.syncWrites.splice(i, 1);
    return true;
  }

  /** 最新在前，置顶优先 */
  list(): ClipEntry[] {
    return this.entries.slice().sort((a: ClipEntry, b: ClipEntry): number => {
      if (a.pinned !== b.pinned) {
        return a.pinned ? -1 : 1;
      }
      return b.time - a.time;
    });
  }

  /** 要落盘的条目 */
  persistable(): ClipEntry[] {
    return this.entries.filter((e: ClipEntry): boolean => e.persistent);
  }

  /**
   * 本机剪贴板变了。同文重复只刷新时间（保留置顶态与来源）。是同步自己写进去的（expectSyncWrite）
   * 则按同步条目只留内存：隐私说明承诺收到的内容置顶前不进历史文件。
   */
  add(text: string, now: number): void {
    const fromSync = this.consumeSyncWrite(text);
    const i = this.indexOfText(text);
    if (i >= 0) {
      const e = this.entries[i];
      this.entries[i] = new ClipEntry(text, now, e.pinned, e.from, e.syncId);
    } else {
      this.entries.push(new ClipEntry(text, now, false, null, fromSync ? ClipEntries.WRITTEN_BY_SYNC : null));
      this.trim();
    }
  }

  /**
   * 同步来的一条。同 id 已收过返回 false、什么都不改；同文已在历史里则刷新时间并标上来源
   * （本机已有的条目仍照常落盘）。
   */
  addFromSync(text: string, fromName: string, id: string, now: number): boolean {
    if (!this.markSeen(id)) {
      return false;
    }
    const i = this.indexOfText(text);
    if (i >= 0) {
      const e = this.entries[i];
      // 自动写入先报回来的那条：补上真正的 id，仍只在内存
      this.entries[i] = new ClipEntry(text, now, e.pinned, fromName, e.syncId !== null ? id : null);
    } else {
      this.entries.push(new ClipEntry(text, now, false, fromName, id));
      this.trim();
    }
    return true;
  }

  /** 同步来的一张图片的预告。同 id 已收过返回 false */
  addImageFromSync(id: string, fromName: string, size: number, thumb: Uint8Array, now: number): boolean {
    if (!this.markSeen(id)) {
      return false;
    }
    this.entries.push(new ClipEntry('', now, false, fromName, id, size, thumb));
    this.trim();
    return true;
  }

  /** 按同步 id 删一条（图片条目用） */
  removeSync(id: string): boolean {
    return this.keep((e: ClipEntry): boolean => e.syncId !== id);
  }

  /** 置顶 / 取消置顶；置顶的同步条目转为普通条目（随历史落盘）。返回有没有这一条 */
  setPinned(text: string, pinned: boolean): boolean {
    const i = this.indexOfText(text);
    if (i < 0) {
      return false;
    }
    const e = this.entries[i];
    this.entries[i] = new ClipEntry(text, e.time, pinned, e.from, pinned ? null : e.syncId);
    return true;
  }

  remove(text: string): boolean {
    return this.keep((e: ClipEntry): boolean => e.text !== text || e.imageSize !== null);
  }

  /** 清空（保留置顶项） */
  clearUnpinned(): boolean {
    return this.keep((e: ClipEntry): boolean => e.pinned);
  }

  /** 关掉同步剪贴板：同步来的（未置顶，只在内存的）条目一并清掉，与桌面一致 */
  clearSync(): boolean {
    return this.keep((e: ClipEntry): boolean => e.syncId === null || e.pinned);
  }

  /** 读盘结果并入：已在内存里的同文条目为准 */
  merge(fromDisk: ClipEntry[]): void {
    const known = new Set<string>();
    for (const e of this.entries) {
      if (e.imageSize === null) {
        known.add(e.text);
      }
    }
    for (const e of fromDisk) {
      if (!known.has(e.text)) {
        this.entries.push(e);
      }
    }
    this.trim();
  }

  /** 记下收过的 id；已收过返回 false */
  private markSeen(id: string): boolean {
    if (this.seenIds.includes(id)) {
      return false;
    }
    this.seenIds.push(id);
    while (this.seenIds.length > this.maxSyncIds) {
      this.seenIds.shift();
    }
    return true;
  }

  /** 只留满足条件的，返回有没有删掉什么 */
  private keep(pred: (e: ClipEntry) => boolean): boolean {
    const kept = this.entries.filter(pred);
    const changed = kept.length !== this.entries.length;
    this.entries = kept;
    return changed;
  }

  /** 文字条目的下标（图片条目不算） */
  private indexOfText(text: string): number {
    return this.entries.findIndex((e: ClipEntry): boolean => e.text === text && e.imageSize === null);
  }

  /** 未置顶的只留最新的 maxUnpinned 条，置顶不受限 */
  private trim(): void {
    const unpinned = this.entries.filter((e: ClipEntry): boolean => !e.pinned)
      .sort((a: ClipEntry, b: ClipEntry): number => b.time - a.time);
    if (unpinned.length <= this.maxUnpinned) {
      return;
    }
    const evict = new Set<ClipEntry>(unpinned.slice(this.maxUnpinned));
    this.entries = this.entries.filter((e: ClipEntry): boolean => !evict.has(e));
  }

  /**
   * 剪贴板描述是文字（`text/` 开头）：只有这种才当文字发给别的设备。文件地址与应用跳转除外：
   * 标准的 text/uri-list，以及鸿蒙剪贴板自己的 text/uri、text/want。
   */
  static isText(mimeTypes: string[]): boolean {
    return mimeTypes.some((m: string): boolean =>
      m.startsWith('text/') && m !== 'text/uri-list' && m !== 'text/uri' && m !== 'text/want');
  }
}
