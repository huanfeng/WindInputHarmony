// 剪贴板历史存储（移植自安卓 core/ClipboardStore.kt 的存储逻辑，纯逻辑）。
//
// 能力对齐 fcitx5 ClipboardManager 的核心子集：置顶、删除、清空(跳过置顶)、条数上限、
// 敏感内容跳过（安卓 13 IS_SENSITIVE 标记；鸿蒙由服务从系统剪贴板的数据属性判断后传入）。
// 数据量小（上限 50 条未置顶），全量读写 JSON 文件；设备本地，不进 user 同步树。
//
// 与安卓的分工：
// - 系统剪贴板监听（安卓 ClipboardManager.OnPrimaryClipChangedListener）留给服务：
//   服务取到文本后调 offerClip(text, sensitive)，入库规则（空白 / 超长 / 敏感丢弃）在这里；
// - 文件访问经 ClipboardFs 注入（host 上用内存实现测）；写盘的线程由 writer 注入
//   （默认当场同步写；服务可换成丢给工作线程，安卓是单线程 IO 执行器）。读盘同理：
//   服务在工作线程里 readFromDisk()，回到主线程再 merge()；不关心线程时直接 load()。

/** 一条历史 */
export class ClipboardEntry {
  readonly text: string;
  readonly time: number;
  readonly pinned: boolean;

  constructor(text: string, time: number, pinned: boolean) {
    this.text = text;
    this.time = time;
    this.pinned = pinned;
  }
}

/** 文件访问口：同安卓 File.isFile / readText / writeText / renameTo */
export interface ClipboardFs {
  isFile(path: string): boolean;
  readText(path: string): string;
  /** 整文件写入；父目录不存在时自动建 */
  writeText(path: string, text: string): void;
  /** 改名（覆盖目标）；失败返回 false */
  rename(from: string, to: string): boolean;
}

/** Kotlin String.isBlank：全是空白字符（含全角空格、NBSP；不含 U+FEFF，与 JS 的 \s 不同） */
const BLANK: RegExp = /^[\t\n\x0B\f\r \x1C-\x1F\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000]*$/;

/**
 * 本包自己复制敏感内容（同步密钥、配置文本）时打在 PasteDataProperty.tag 上的标记。
 * 安卓用系统的 IS_SENSITIVE；鸿蒙剪贴板没有通用的敏感标记，只能认自家约定的 tag
 * （别的应用复制的密码无从识别，见 parity 平台差异）。
 */
export const CLIP_SENSITIVE_TAG = 'com.windinput.ime.sensitive';

/** 剪贴板数据的 tag 是否为本包的敏感标记 */
export function isSensitiveClipTag(tag: string | undefined | null): boolean {
  return tag === CLIP_SENSITIVE_TAG;
}

export class ClipboardStore {
  static readonly FILE_NAME: string = 'clipboard.json';
  /** 未置顶条数上限；置顶项不受限 */
  static readonly MAX_UNPINNED: number = 50;
  /** 单条最长字数，超过的不入库 */
  static readonly MAX_TEXT_LEN: number = 100000;

  private path: string;
  private fs: ClipboardFs;
  private now: () => number;
  private writer: (task: () => void) => void;
  private warn: (msg: string) => void;
  private entries: ClipboardEntry[] = [];

  /** 盘上的历史读进来之前不写盘：那时写下去的只有新复制的几条，会盖掉旧历史 */
  private loaded: boolean = false;
  private dirtyBeforeLoad: boolean = false;

  /** 历史变化通知（面板刷新用） */
  onChanged: (() => void) | null = null;

  /** 新复制内容通知（候选条「粘贴建议」用，与 onChanged 独立） */
  onNewClip: ((text: string) => void) | null = null;

  /**
   * @param path clipboard.json 的完整路径（安卓 filesDir/clipboard.json）
   * @param now 时钟（毫秒），测试注入
   * @param writer 写盘执行器：默认当场执行
   */
  constructor(path: string, fs: ClipboardFs, now: () => number = (): number => Date.now(),
    writer: (task: () => void) => void = (task: () => void): void => task(),
    warn: (msg: string) => void = (_m: string): void => {}) {
    this.path = path;
    this.fs = fs;
    this.now = now;
    this.writer = writer;
    this.warn = warn;
  }

  /** 最新在前，置顶优先 */
  list(): ClipboardEntry[] {
    return this.entries.slice().sort((a: ClipboardEntry, b: ClipboardEntry): number => {
      if (a.pinned !== b.pinned) {
        return a.pinned ? -1 : 1;
      }
      return b.time - a.time;
    });
  }

  /**
   * 系统剪贴板有新内容：按入库规则筛一遍再 add。
   * @param text 第 0 项转成的文本；取不到传 null
   * @param sensitive 数据带「敏感」标记（密码管理器等）
   * @returns 入库了返回 true
   */
  offerClip(text: string | null, sensitive: boolean): boolean {
    if (sensitive || text === null) {
      return false; // 敏感内容不入历史
    }
    if (BLANK.test(text) || text.length > ClipboardStore.MAX_TEXT_LEN) {
      return false;
    }
    this.add(text);
    if (this.onNewClip !== null) {
      this.onNewClip(text);
    }
    return true;
  }

  add(text: string): void {
    // 同文重复：仅刷新时间（保留置顶态）
    const existing = this.indexOfText(text);
    if (existing >= 0) {
      this.entries[existing] = new ClipboardEntry(text, this.now(), this.entries[existing].pinned);
    } else {
      this.entries.push(new ClipboardEntry(text, this.now(), false));
      this.trim();
    }
    this.persistAndNotify();
  }

  setPinned(text: string, pinned: boolean): void {
    const i = this.indexOfText(text);
    if (i < 0) {
      return;
    }
    this.entries[i] = new ClipboardEntry(text, this.entries[i].time, pinned);
    this.persistAndNotify();
  }

  remove(text: string): void {
    const kept = this.entries.filter((e: ClipboardEntry): boolean => e.text !== text);
    if (kept.length !== this.entries.length) {
      this.entries = kept;
      this.persistAndNotify();
    }
  }

  /** 清空（保留置顶项） */
  clearUnpinned(): void {
    const kept = this.entries.filter((e: ClipboardEntry): boolean => e.pinned);
    if (kept.length !== this.entries.length) {
      this.entries = kept;
      this.persistAndNotify();
    }
  }

  /** 读盘：文件不存在或解析失败（含任何一条缺字段）返回空表，不抛 */
  readFromDisk(): ClipboardEntry[] {
    if (!this.fs.isFile(this.path)) {
      return [];
    }
    try {
      const arr: Object = JSON.parse(this.fs.readText(this.path)) as Object;
      if (!Array.isArray(arr)) {
        throw new Error('不是数组');
      }
      const out: ClipboardEntry[] = [];
      for (const item of arr as Object[]) {
        const o = item as Record<string, Object>;
        const text = o['text'];
        const time = o['time'];
        const pinned = o['pinned'];
        if (typeof text !== 'string' || typeof time !== 'number' || typeof pinned !== 'boolean') {
          throw new Error('条目字段缺失或类型不对');
        }
        out.push(new ClipboardEntry(text, time, pinned));
      }
      return out;
    } catch (e) {
      this.warn(`load clipboard failed: ${e}`);
      return [];
    }
  }

  /** 读盘 + 合并（不关心线程时用） */
  load(): void {
    this.merge(this.readFromDisk());
  }

  /** 读盘结果并进内存：读完之前已复制的条目保留，同文以内存里的为准 */
  merge(fromDisk: ClipboardEntry[]): void {
    const known = new Set<string>();
    for (const e of this.entries) {
      known.add(e.text);
    }
    for (const e of fromDisk) {
      if (!known.has(e.text)) {
        this.entries.push(e);
      }
    }
    this.trim();
    this.loaded = true;
    if (this.dirtyBeforeLoad) {
      this.persistAndNotify();
    } else if (this.onChanged !== null) {
      this.onChanged();
    }
  }

  private indexOfText(text: string): number {
    for (let i = 0; i < this.entries.length; i++) {
      if (this.entries[i].text === text) {
        return i;
      }
    }
    return -1;
  }

  /** 未置顶的只留最新的 MAX_UNPINNED 条，置顶不受限 */
  private trim(): void {
    const unpinned = this.entries.filter((e: ClipboardEntry): boolean => !e.pinned)
      .sort((a: ClipboardEntry, b: ClipboardEntry): number => b.time - a.time);
    if (unpinned.length <= ClipboardStore.MAX_UNPINNED) {
      return;
    }
    const evict = new Set<string>();
    for (const e of unpinned.slice(ClipboardStore.MAX_UNPINNED)) {
      evict.add(e.text);
    }
    this.entries = this.entries.filter((e: ClipboardEntry): boolean => !evict.has(e.text));
  }

  private persistAndNotify(): void {
    if (this.loaded) {
      const snapshot = this.entries.slice();
      this.writer((): void => this.writeFile(snapshot));
    } else {
      this.dirtyBeforeLoad = true;
    }
    if (this.onChanged !== null) {
      this.onChanged();
    }
  }

  private writeFile(snapshot: ClipboardEntry[]): void {
    try {
      const arr: Object[] = [];
      for (const e of snapshot) {
        const o: Record<string, Object> = {};
        o['text'] = e.text;
        o['time'] = e.time;
        o['pinned'] = e.pinned;
        arr.push(o);
      }
      // 先写临时文件再改名：写到一半被杀不会留下半截 JSON（那样整份历史都读不回来）
      const tmp = this.path + '.tmp';
      this.fs.writeText(tmp, JSON.stringify(arr));
      if (!this.fs.rename(tmp, this.path)) {
        this.warn('replace clipboard.json failed');
      }
    } catch (e) {
      this.warn(`persist clipboard failed: ${e}`);
    }
  }
}
