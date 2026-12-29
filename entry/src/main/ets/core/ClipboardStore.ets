// 剪贴板历史存储（移植自安卓 core/ClipboardStore.kt 的存储逻辑，纯逻辑）。
//
// 能力对齐 fcitx5 ClipboardManager 的核心子集：置顶、删除、清空(跳过置顶)、条数上限、
// 敏感内容跳过（安卓 13 IS_SENSITIVE 标记；鸿蒙由服务从系统剪贴板的数据属性判断后传入）。
// 数据量小（上限 50 条未置顶），全量读写 JSON 文件；设备本地，不进 user 同步树。条目逻辑在 ClipEntries。
//
// 局域网剪贴板同步：本机复制经 onCopied 交给同步（敏感内容只报「有一次敏感复制」，不带正文）；
// 同步来的条目经 addFromSync 进历史，标来源设备、按 id 去重、只在内存（置顶后才落盘）。
// 图片：服务见到图片时调 offerImage，开了「同步图片」（imagesOn）才读出、转成 PNG 交给 onImageCopied；
// 同步来的图片经 addImageFromSync 只以缩略图进历史（内存）。
//
// 与安卓的分工：
// - 系统剪贴板监听（安卓 ClipboardManager.OnPrimaryClipChangedListener）留给服务：
//   服务取到文本后调 offerClip(text, sensitive)，入库规则（空白 / 超长 / 敏感丢弃）在这里；
// - 文件访问经 ClipboardFs 注入（host 上用内存实现测）；写盘的线程由 writer 注入
//   （默认当场同步写；服务可换成丢给工作线程，安卓是单线程 IO 执行器）。读盘同理：
//   服务在工作线程里 readFromDisk()，回到主线程再 merge()；不关心线程时直接 load()。

import { CLIP_IMAGE_DEFAULT_MB } from '../settings/sync/SyncModel';
import { ClipEntries, ClipEntry, isBlank } from './ClipEntries';
import { ClipImageDecision, ClipImageRead, ClipImageReadKind, ClipImages } from './ClipImages';

/** 一条历史（面板与服务沿用这个名字） */
export { ClipEntry as ClipboardEntry };

/** 剪贴板里那张图片的读取口，由服务按系统剪贴板的内容实现；抛错一律按读取失败处理 */
export interface ClipImageSource {
  /** 字节数；取不到返回 -1 */
  size(): Promise<number>;
  /** 读出原始字节，至多 maxBytes（见 ClipImages.readAll） */
  read(size: number, maxBytes: number): Promise<ClipImageRead>;
  /** 把 read 读出的非 PNG 内容转成 PNG；转不了返回 null */
  toPng(bytes: Uint8Array): Promise<Uint8Array | null>;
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
  private entries: ClipEntries = new ClipEntries(ClipboardStore.MAX_UNPINNED);
  /** 读图排队：先复制的先交出去 */
  private imageQueue: Promise<void> = Promise.resolve();

  /** 盘上的历史读进来之前不写盘：那时写下去的只有新复制的几条，会盖掉旧历史 */
  private loaded: boolean = false;
  private dirtyBeforeLoad: boolean = false;

  /** 历史变化通知（面板刷新用） */
  onChanged: (() => void) | null = null;

  /** 新复制内容通知（候选条「粘贴建议」用，与 onChanged 独立） */
  onNewClip: ((text: string) => void) | null = null;

  /**
   * 每次本机复制都报给剪贴板同步：(text, sensitive)。敏感内容报 ('', true)，正文不出这个类；
   * 同步据此只更新防回弹状态、不发送。
   */
  onCopied: ((text: string, sensitive: boolean) => void) | null = null;

  /** 「同步图片」开着没有（每次复制图片时问一次） */
  imagesOn: () => boolean = (): boolean => false;

  /** 单张图片上限（MB，随设置）；读剪贴板图片时取一次 */
  imageMaxMb: () => number = (): number => CLIP_IMAGE_DEFAULT_MB;

  /** 本机复制了图片（PNG） */
  onImageCopied: ((png: Uint8Array) => void) | null = null;

  /** 图片没发出去的提示 */
  onImageNotice: ((text: string) => void) | null = null;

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
  list(): ClipEntry[] {
    return this.entries.list();
  }

  /**
   * 系统剪贴板有新内容：按入库规则筛一遍再 add。
   * @param text 第 0 项转成的文本；取不到传 null
   * @param sensitive 数据带「敏感」标记（密码管理器等）
   * @param isText 剪贴板内容是文字（ClipEntries.isText）；文件地址等不是文字的照常入历史，但不发给别的设备
   * @returns 入库了返回 true
   */
  offerClip(text: string | null, sensitive: boolean, isText: boolean = true): boolean {
    if (sensitive) {
      this.notifyCopied('', true); // 敏感内容不入历史、不同步
      return false;
    }
    if (text === null) {
      return false;
    }
    if (isBlank(text) || text.length > ClipboardStore.MAX_TEXT_LEN) {
      return false;
    }
    this.add(text);
    if (this.onNewClip !== null) {
      this.onNewClip(text);
    }
    // 不是文字：不发，只让同步作废防回弹记忆
    this.notifyCopied(isText ? text : '', !isText);
    return true;
  }

  private notifyCopied(text: string, sensitive: boolean): void {
    if (this.onCopied !== null) {
      this.onCopied(text, sensitive);
    }
  }

  /**
   * 系统剪贴板里是图片：按开关与类型决定读不读，读出后交给同步（不进历史、不落盘）。
   * 开关与上限取调用此刻的值。返回的 Promise 在这张处理完时完成。
   */
  offerImage(mimeTypes: string[], source: ClipImageSource): Promise<void> {
    const on = this.imagesOn();
    const maxMb = this.imageMaxMb();
    const run = this.imageQueue.then((): Promise<void> => this.readImage(mimeTypes, source, on, maxMb));
    // 回调抛错只影响这一张，后面的照常排
    this.imageQueue = run.catch((): void => {});
    return run;
  }

  private async readImage(mimeTypes: string[], source: ClipImageSource, on: boolean, maxMb: number): Promise<void> {
    const maxBytes = ClipImages.maxBytes(maxMb);
    let size = -1;
    if (on) {
      try {
        size = await source.size();
      } catch (e) {
        size = -1;
      }
    }
    const decision = ClipImages.readDecision(on, mimeTypes, size, maxBytes);
    if (decision === ClipImageDecision.SKIP) {
      // 剪贴板已换成别的东西：让同步作废防回弹记忆，但不发
      this.notifyCopied('', true);
      return;
    }
    const read = decision === ClipImageDecision.TOO_LARGE ? ClipImageRead.tooLarge() :
      await this.readPng(source, size, maxBytes, decision === ClipImageDecision.CONVERT);
    const notice = ClipImages.readNotice(read, maxMb);
    if (notice !== null) {
      if (this.onImageNotice !== null) {
        this.onImageNotice(notice);
      }
      return;
    }
    if (this.onImageCopied !== null) {
      this.onImageCopied(read.png);
    }
  }

  private async readPng(source: ClipImageSource, size: number, maxBytes: number,
    convert: boolean): Promise<ClipImageRead> {
    try {
      const raw = await source.read(size, maxBytes);
      if (!convert || raw.kind !== ClipImageReadKind.OK) {
        return raw;
      }
      const png = await source.toPng(raw.png);
      return png === null ? ClipImageRead.failed() : ClipImageRead.ok(png);
    } catch (e) {
      this.warn(`read clipboard image failed: ${e}`);
      return ClipImageRead.failed();
    }
  }

  /**
   * 同步即将把这段正文写进系统剪贴板（自动写入）：监听报回的那一次按同步条目只留内存，不进历史文件；
   * 仍照常报给同步，好让它认出是回弹。
   */
  expectSyncWrite(text: string): void {
    this.entries.expectSyncWrite(text);
  }

  /** 关掉同步剪贴板：同步来的条目清掉 */
  clearSync(): void {
    if (this.entries.clearSync()) {
      this.persistAndNotify();
    }
  }

  add(text: string): void {
    this.entries.add(text, this.now());
    this.persistAndNotify();
  }

  /** 同步来的一条：标来源设备、按 id 去重。返回是否新收 */
  addFromSync(text: string, fromName: string, id: string): boolean {
    if (!this.entries.addFromSync(text, fromName, id, this.now())) {
      return false;
    }
    this.persistAndNotify();
    return true;
  }

  /** 同步来的图片预告：只有缩略图。返回是否新收 */
  addImageFromSync(id: string, fromName: string, size: number, thumb: Uint8Array): boolean {
    if (!this.entries.addImageFromSync(id, fromName, size, thumb, this.now())) {
      return false;
    }
    this.persistAndNotify();
    return true;
  }

  removeSync(id: string): void {
    if (this.entries.removeSync(id)) {
      this.persistAndNotify();
    }
  }

  setPinned(text: string, pinned: boolean): void {
    if (this.entries.setPinned(text, pinned)) {
      this.persistAndNotify();
    }
  }

  remove(text: string): void {
    if (this.entries.remove(text)) {
      this.persistAndNotify();
    }
  }

  /** 清空（保留置顶项） */
  clearUnpinned(): void {
    if (this.entries.clearUnpinned()) {
      this.persistAndNotify();
    }
  }

  /** 读盘：文件不存在或解析失败（含任何一条缺字段）返回空表，不抛 */
  readFromDisk(): ClipEntry[] {
    if (!this.fs.isFile(this.path)) {
      return [];
    }
    try {
      const arr: Object = JSON.parse(this.fs.readText(this.path)) as Object;
      if (!Array.isArray(arr)) {
        throw new Error('不是数组');
      }
      const out: ClipEntry[] = [];
      for (const item of arr as Object[]) {
        const o = item as Record<string, Object>;
        const text = o['text'];
        const time = o['time'];
        const pinned = o['pinned'];
        if (typeof text !== 'string' || typeof time !== 'number' || typeof pinned !== 'boolean') {
          throw new Error('条目字段缺失或类型不对');
        }
        out.push(new ClipEntry(text, time, pinned));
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
  merge(fromDisk: ClipEntry[]): void {
    this.entries.merge(fromDisk);
    this.loaded = true;
    if (this.dirtyBeforeLoad) {
      this.persistAndNotify();
    } else if (this.onChanged !== null) {
      this.onChanged();
    }
  }

  private persistAndNotify(): void {
    if (this.loaded) {
      const snapshot = this.entries.persistable();
      this.writer((): void => this.writeFile(snapshot));
    } else {
      this.dirtyBeforeLoad = true;
    }
    if (this.onChanged !== null) {
      this.onChanged();
    }
  }

  private writeFile(snapshot: ClipEntry[]): void {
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
