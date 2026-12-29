// 「发送到」分享页的状态与流程（移植自安卓 settings/ShareModel.kt；文案同安卓 strings.xml 的 share_*）。
//
// 引擎会话由页面的显示 / 离开成对开关（onShown / onHidden）；发送结果回来时页面已销毁（dispose）的不再碰界面，只收尾。
// 平台能力经两个口注入：
// - ShareHub：引擎会话、同圈设备、发送、互传进度（输入法进程里的同步句柄）；
// - ShareIO：读分享来的文件与图片、解码转 PNG、临时文件、Toast、时钟。
// 界面层用 @Observed 子类包一层，ui 每次整个换新，变化即重绘。
//
// 与安卓的差异：分享内容由系统分享面板给成一条条记录（ShareItem），类型随记录来，不再另问来源应用。

import { ShareReason } from '../../core/ClipGate';
import { TransferItem, TransferState } from '../../core/TransferBoard';
import { TransferPolicy } from '../../core/TransferPolicy';
import { TransferTemp } from '../../core/TransferTemp';
import { PeerState, PeerUsability, ShareResult as PeerShareResult, ShareResultKind } from '../PeerState';
import {
  ByteSink,
  ByteSource,
  copyCapped,
  CopyEnd,
  FileStep,
  fileName,
  fileSize,
  fileStep,
  ImageStep,
  imageStep,
  lastSegmentOf,
  MAX_IMAGES,
  MAX_TEXT_BYTES,
  maxFileBytes,
  maxImageBytes,
  passThrough,
  PlanFiles,
  PlanImages,
  PlanReject,
  planItems,
  PlanText,
  RETRY_POLL_MS,
  RETRY_WAIT_MS,
  retryDecision,
  sampleSize,
  ShareItem,
  ShareReject,
  ShareRetry,
  sniffImageMime,
} from './ShareInput';
import { clampImageMb, CLIP_IMAGE_DEFAULT_MB, SyncClip, TRANSFER_FILE_MAX_DEFAULT_MB } from './SyncModel';

// ── 与核心之间的形态 ──

/** 同圈设备：files 对方收不收文件互传，compat 为 false 需升级 */
export interface SharePeer {
  key: string;
  name: string;
  online: boolean;
  files: boolean;
  compat: boolean;
}

/**
 * 发送结果。kind：'ok' 'noPeer' 'offline' 'tooLarge' 'tooLong' 'disabled' 'filesOff' 'peerNoFiles'
 * 'peerIncompatible' 'notRunning' 'empty' 'failed'；tooLarge 时 limit 是 MB，tooLong 时是 KB，其余为 0
 */
export interface ShareResult {
  kind: string;
  limit: number;
}

/** 换成 PeerState 用的结果；不认识的按失败 */
export function peerShareResult(r: ShareResult): PeerShareResult {
  switch (r.kind) {
    case 'ok':
      return PeerShareResult.of(ShareResultKind.Ok);
    case 'noPeer':
      return PeerShareResult.of(ShareResultKind.NoPeer);
    case 'offline':
      return PeerShareResult.of(ShareResultKind.Offline);
    case 'tooLarge':
      return PeerShareResult.tooLarge(r.limit);
    case 'tooLong':
      return PeerShareResult.tooLong(r.limit);
    case 'disabled':
      return PeerShareResult.of(ShareResultKind.Disabled);
    case 'filesOff':
      return PeerShareResult.of(ShareResultKind.FilesOff);
    case 'peerNoFiles':
      return PeerShareResult.of(ShareResultKind.PeerNoFiles);
    case 'peerIncompatible':
      return PeerShareResult.of(ShareResultKind.PeerIncompatible);
    case 'notRunning':
      return PeerShareResult.of(ShareResultKind.NotRunning);
    case 'empty':
      return PeerShareResult.of(ShareResultKind.Empty);
    default:
      return PeerShareResult.of(ShareResultKind.Failed);
  }
}

/** 发送结果的提示；ok 为空串 */
export function shareResultText(r: ShareResult): string {
  return PeerState.resultText(peerShareResult(r));
}

/** 要发的文字或图片：image 为空时发 text */
export class ShareContent {
  readonly text: string;
  readonly image: Uint8Array | null;

  constructor(text: string, image: Uint8Array | null = null) {
    this.text = text;
    this.image = image;
  }
}

/** 准备好、要交给核心的文件；fd 交出前归本类，用不上要关 */
export class ShareFile {
  readonly fd: number;
  readonly name: string;
  readonly size: number;

  constructor(fd: number, name: string, size: number) {
    this.fd = fd;
    this.name = name;
    this.size = size;
  }
}

/** 文件发送的回执：id 是这份传输的编号（result 为 ok 时有效） */
export interface ShareSent {
  id: string;
  result: ShareResult;
}

/** 引擎一侧（安卓 SyncHub 里分享用到的那些） */
export interface ShareHub {
  /** 开会话或续租 */
  sessionStart(): void;
  /** 结束会话；没有会话时什么都不做 */
  sessionEnd(): void;
  /** 一次发送正在进行 */
  busy(): boolean;
  peers(): Promise<SharePeer[]>;
  /** 设备列表为空的原因 */
  status(): Promise<ShareReason>;
  /** 会话与引擎都就绪 */
  ready(): Promise<boolean>;
  /** 发文字 / 图片；会话不在或正在发时不收，resolve null */
  sendTo(peerKey: string, what: ShareContent): Promise<ShareResult | null>;
  /** 发文件；不收时 resolve null（描述符仍归调用方），其余情况描述符已被收走 */
  sendFile(peerKey: string, peerName: string, file: ShareFile): Promise<ShareSent | null>;
  clipSettings(): Promise<SyncClip>;
  observeTransfers(cb: () => void): void;
  unobserveTransfers(cb: () => void): void;
  /** 互传列表里的一份；没有为 null */
  getTransfer(id: string): TransferItem | null;
  /** 取消一份传输；resolve 失败原因，成功为 null */
  cancelTransfer(id: string): Promise<string | null>;
}

/** 提供方给的名字与大小；取不到为 null */
export interface ShareMeta {
  name: string | null;
  size: number | null;
}

/** 打开了的文件：size 是描述符报的长度，regular 是否普通文件（能随机读） */
export interface ShareOpened {
  fd: number;
  size: number;
  regular: boolean;
}

export interface ShareImageSize {
  width: number;
  height: number;
}

export interface ShareSource extends ByteSource {
  close(): void;
}

/** 私有临时文件 */
export interface ShareTemp extends ByteSink {
  /** 写完：以只读方式打开并返回描述符 */
  open(): Promise<number>;
  /** 关写端、删路径（已打开的描述符照常可读）；可重复调 */
  remove(): void;
}

/** 解码转码时内存不够：平台一侧抛这个，换成对应的提示 */
export class ShareOutOfMemory extends Error {
}

/** 平台一侧（读文件、解码、Toast、时钟） */
export interface ShareIO {
  /** 单调毫秒时钟 */
  nowMs(): number;
  toast(text: string): void;
  queryMeta(uri: string): Promise<ShareMeta>;
  /** 顺序读；打不开 resolve null 或 reject */
  openSource(uri: string): Promise<ShareSource | null>;
  openFile(uri: string): Promise<ShareOpened | null>;
  /** 用描述符顺序读（管道等拷贝用）；close 时关掉该描述符 */
  sourceOf(fd: number): ShareSource;
  closeFd(fd: number): void;
  /** 临时目录的可用空间（字节） */
  tempFree(): Promise<number>;
  createTemp(): Promise<ShareTemp>;
  /** 只读尺寸，不解码；读不出 resolve null */
  imageBounds(bytes: Uint8Array): Promise<ShareImageSize | null>;
  /** 按 sample（2 的幂）缩小解码、按 EXIF 转正、编成 PNG；解不出 resolve null */
  toPng(bytes: Uint8Array, sample: number): Promise<Uint8Array | null>;
}

// ── 文案与时序 ──

/** 分享面板里的入口名、页面标题与按钮 */
export const SHARE_LABEL = '发送到（清风）';
export const SHARE_TITLE = '发送到';
export const SHARE_CANCEL = '取消';
export const SHARE_CANCEL_SEND = '取消发送';
export const SHARE_RETRY = '重试';
export const SHARE_CLOSE = '完成';

export const SHARE_SEARCHING = '正在查找同圈设备…';
export const SHARE_NO_PEER = '没发现同圈设备，确认在同一 Wi-Fi';
export const SHARE_LOADING = '正在读取…';
export const SHARE_INTERRUPTED = '发送中断，请重试';
export const SHARE_FAILED = '发送失败，请重试';
export const SHARE_CANCELLING = '正在取消…';

const IMAGE_READ = '读不了这张图片';
const IMAGE_BAD = '不支持的图片';
const IMAGE_DIMS = '图片尺寸太大，发不了';
const IMAGE_OOM = '内存不足，处理不了这张图片，换一张小一点的';
const IMAGE_TIMEOUT = '读取图片超时，请重试';
const FILE_READ = '读不了这个文件';
const FILE_EMPTY = '文件是空的';
const NO_SPACE = '存储空间不足，没法准备这个文件';

function imageTooLarge(mb: number): string {
  return '图片超过 ' + mb + ' MB 上限';
}

function fileTooLarge(mb: number): string {
  return '文件超过 ' + mb + ' MB 上限';
}

export const SHARE_POLL_MS = 1000;
/** 引擎在跑却一直没有设备，多久后改说「没发现」 */
export const SHARE_NO_PEER_MS = 8000;
/** 引擎刚拉起的宽限 */
export const SHARE_STARTUP_GRACE_MS = 4000;
export const SHARE_LEASE_RENEW_MS = 4 * 60 * 1000;
/** 读取 + 转码这一整段的总时限：慢流（网络盘 / 卡死的提供方）不会一直占着页面 */
export const SHARE_PREP_TIMEOUT_MS = 30000;

export function shareRejectText(r: ShareReject): string {
  switch (r) {
    case ShareReject.EMPTY:
      return '没有可发送的内容';
    case ShareReject.TEXT_TOO_LONG:
      return '文字超过 ' + MAX_TEXT_BYTES / 1024 + ' KB，发不了';
    case ShareReject.TOO_MANY:
      return '一次最多发送 ' + MAX_IMAGES + ' 张图片';
    default:
      return '不支持的内容，只能发送文字和图片';
  }
}

/** 设备列表为空时的一句；elapsedMs 是本轮会话开始至今 */
export function shareEmptyHint(reason: ShareReason, elapsedMs: number): string {
  switch (reason) {
    case ShareReason.NoLan:
      return '没连上 Wi-Fi 或有线网络，连上后再试';
    case ShareReason.SyncClipDisabled:
      return '设备互联没开，请先在设置里打开';
    case ShareReason.NoKey:
      return '还没有同步密钥，请先在设置里配对设备';
    case ShareReason.NotRunning:
      // 引擎刚拉起时还没跑起来：先别报错
      return elapsedMs < SHARE_STARTUP_GRACE_MS ? SHARE_SEARCHING : '同步没有运行，请稍后重试';
    default:
      return elapsedMs >= SHARE_NO_PEER_MS ? SHARE_NO_PEER : SHARE_SEARCHING;
  }
}

// ── 准备（读取、转码、拷贝） ──

/** 准备结果：image / file 有一个非空即成功，否则 error 是原因 */
export class SharePrepared {
  readonly image: Uint8Array | null;
  readonly file: ShareFile | null;
  readonly error: string;

  private constructor(image: Uint8Array | null, file: ShareFile | null, error: string) {
    this.image = image;
    this.file = file;
    this.error = error;
  }

  static ofImage(bytes: Uint8Array): SharePrepared {
    return new SharePrepared(bytes, null, '');
  }

  static ofFile(f: ShareFile): SharePrepared {
    return new SharePrepared(null, f, '');
  }

  static fail(error: string): SharePrepared {
    return new SharePrepared(null, null, error);
  }
}

function concat(chunks: Uint8Array[], total: number): Uint8Array {
  const out = new Uint8Array(total);
  let at = 0;
  for (let i = 0; i < chunks.length; i++) {
    out.set(chunks[i], at);
    at += chunks[i].length;
  }
  return out;
}

/** 先读尺寸再按像素预算缩放解码成 PNG；解不出为 null */
async function convertPng(io: ShareIO, bytes: Uint8Array): Promise<Uint8Array | null> {
  const b = await io.imageBounds(bytes);
  if (b === null) {
    return null;
  }
  const sample = sampleSize(b.width, b.height);
  return sample === null ? null : await io.toPng(bytes, sample);
}

/** 读取 / 转码图片；cancelled 在读流的每一块之间查，已取消就放弃 */
export async function prepareImage(io: ShareIO, uri: string, maxMb: number,
  cancelled: () => boolean = (): boolean => false): Promise<SharePrepared> {
  const max = maxImageBytes(maxMb);
  const deadline = io.nowMs() + SHARE_PREP_TIMEOUT_MS;
  try {
    const src = await io.openSource(uri);
    if (src === null) {
      return SharePrepared.fail(IMAGE_READ);
    }
    const chunks: Uint8Array[] = [];
    let total = 0;
    try {
      // 超了上限就停：够判断「超限」，不把更大的文件整个读进内存
      while (total <= max) {
        if (cancelled()) {
          return SharePrepared.fail(IMAGE_READ);
        }
        if (io.nowMs() > deadline) {
          return SharePrepared.fail(IMAGE_TIMEOUT);
        }
        const c = await src.read();
        if (c.length === 0) {
          break;
        }
        chunks.push(c);
        total += c.length;
      }
    } finally {
      src.close();
    }
    if (total > max) {
      return SharePrepared.fail(imageTooLarge(maxMb));
    }
    const bytes = concat(chunks, total);
    if (imageStep(sniffImageMime(bytes), total, max) === ImageStep.PASS) {
      // 认得的格式原样发，但尺寸也要在上限内（畸形声明巨大尺寸的文件对端解不了）
      const b = await io.imageBounds(bytes);
      if (b === null) {
        return SharePrepared.fail(IMAGE_BAD);
      }
      if (sampleSize(b.width, b.height) === null) {
        return SharePrepared.fail(IMAGE_DIMS);
      }
      if (passThrough(b.width, b.height)) {
        return SharePrepared.ofImage(bytes);
      }
    }
    const png = await convertPng(io, bytes);
    if (png === null) {
      return SharePrepared.fail(IMAGE_BAD);
    }
    return png.length > max ? SharePrepared.fail(imageTooLarge(maxMb)) : SharePrepared.ofImage(png);
  } catch (e) {
    return SharePrepared.fail(e instanceof ShareOutOfMemory ? IMAGE_OOM : IMAGE_READ);
  }
}

/**
 * 准备一个任意文件：普通文件直接交描述符；管道之类先流式拷进临时文件（封顶单文件上限）再交。
 * 名字取提供方的显示名，大小普通文件取描述符实际长度、否则取提供方给的
 */
export async function prepareFile(io: ShareIO, item: ShareItem, maxMb: number,
  cancelled: () => boolean = (): boolean => false): Promise<SharePrepared> {
  const max = maxFileBytes(maxMb);
  const meta = await metaOf(io, item);
  const name = fileName(meta.name, lastSegmentOf(item.uri));
  if (meta.size !== null && meta.size > max) {
    return SharePrepared.fail(fileTooLarge(maxMb));
  }
  let opened: ShareOpened | null = null;
  try {
    opened = await io.openFile(item.uri);
  } catch (e) {
    opened = null;
  }
  if (opened === null) {
    return SharePrepared.fail(FILE_READ);
  }
  const size = fileSize(meta.size, opened.size, opened.regular);
  switch (fileStep(opened.regular, size, max)) {
    case FileStep.TOO_LARGE:
      io.closeFd(opened.fd);
      return SharePrepared.fail(fileTooLarge(maxMb));
    case FileStep.DIRECT:
      return SharePrepared.ofFile(new ShareFile(opened.fd, name, size));
    default:
      return copyToTemp(io, opened.fd, name, size, maxMb, cancelled);
  }
}

/** 提供方查得到的优先，查不到用分享记录里带的 */
async function metaOf(io: ShareIO, item: ShareItem): Promise<ShareMeta> {
  let name: string | null = null;
  let size: number | null = null;
  try {
    const m = await io.queryMeta(item.uri);
    name = m.name;
    size = m.size;
  } catch (e) {
    // 查不到按没有处理
  }
  const out: ShareMeta = {
    name: name !== null && name.trim().length > 0 ? name : item.name,
    size: size !== null && size >= 0 ? size : (item.size >= 0 ? item.size : null),
  };
  return out;
}

/** 不是普通文件：拷进私有临时文件，打开后删掉路径（描述符关闭时空间即释放）。fd 在这里关 */
async function copyToTemp(io: ShareIO, fd: number, name: string, size: number, maxMb: number,
  cancelled: () => boolean): Promise<SharePrepared> {
  const src = io.sourceOf(fd);
  let tmp: ShareTemp | null = null;
  try {
    if (!TransferTemp.enoughSpace(await io.tempFree(), size)) {
      return SharePrepared.fail(NO_SPACE);
    }
    tmp = await io.createTemp();
    const copied = await copyCapped(src, tmp, maxFileBytes(maxMb), cancelled);
    if (copied.end === CopyEnd.TOO_LARGE) {
      return SharePrepared.fail(fileTooLarge(maxMb));
    }
    if (copied.end === CopyEnd.CANCELLED) {
      return SharePrepared.fail(SHARE_INTERRUPTED);
    }
    return SharePrepared.ofFile(new ShareFile(await tmp.open(), name, copied.bytes));
  } catch (e) {
    return SharePrepared.fail(FILE_READ);
  } finally {
    src.close();
    if (tmp !== null) {
      tmp.remove();
    }
  }
}

// ── 页面状态 ──

export enum SharePhase { LOADING, PICK, SENDING, FAILED, SENT, REJECTED }

export interface ShareUiInit {
  phase?: SharePhase;
  message?: string;
  peers?: SharePeer[];
  emptyHint?: string;
  autoCloseMs?: number;
  cancellable?: boolean;
  progress?: number;
  transferId?: string;
}

/** 分享页显示的内容；不就地修改，变化时整个换新 */
export class ShareUi {
  readonly phase: SharePhase;
  /** 选设备时的说明 / 发送中、失败、完成、拒绝的文案 */
  readonly message: string;
  readonly peers: SharePeer[];
  /** 设备列表为空时的原因 / 等待提示；有设备但都不可用时的说明 */
  readonly emptyHint: string;
  /** 完成后多久自动关页面（毫秒）；0 = 不自动关 */
  readonly autoCloseMs: number;
  /** 此刻能取消（读取 / 转码准备中；已交给引擎发送后取消不了） */
  readonly cancellable: boolean;
  /** 文件发送的进度 0..1；-1 为不定（准备中、等对方确认） */
  readonly progress: number;
  /** 正在发的文件的传输编号；非空时「取消」是取消这次传输（对方随之得知），空串为没有 */
  readonly transferId: string;

  constructor(init: ShareUiInit = {}, base: ShareUi | null = null) {
    this.phase = init.phase ?? (base !== null ? base.phase : SharePhase.LOADING);
    this.message = init.message ?? (base !== null ? base.message : SHARE_LOADING);
    this.peers = init.peers ?? (base !== null ? base.peers : []);
    this.emptyHint = init.emptyHint ?? (base !== null ? base.emptyHint : '');
    this.autoCloseMs = init.autoCloseMs ?? (base !== null ? base.autoCloseMs : 0);
    this.cancellable = init.cancellable ?? (base !== null ? base.cancellable : true);
    this.progress = init.progress ?? (base !== null ? base.progress : -1);
    this.transferId = init.transferId ?? (base !== null ? base.transferId : '');
  }

  copy(init: ShareUiInit): ShareUi {
    return new ShareUi(init, this);
  }

  /** 点卡片外面能关页面：读取与发送中不能 */
  get dismissible(): boolean {
    return this.phase !== SharePhase.LOADING && this.phase !== SharePhase.SENDING;
  }

  /** 选设备时列表位置上的一句：没有设备时必有，有设备时只在都不可用时有 */
  get hint(): string {
    return this.peers.length === 0 && this.emptyHint.length === 0 ? SHARE_SEARCHING : this.emptyHint;
  }
}

/** 设备行可点 */
export function sharePeerUsable(p: SharePeer): boolean {
  return PeerState.usable(p.files, p.compat);
}

/** 设备行的旁注（不可用的原因）；可用为 null */
export function sharePeerNote(p: SharePeer): string | null {
  return PeerState.note(PeerState.of(p.files, p.compat));
}

export class ShareModel {
  private hub: ShareHub;
  private io: ShareIO;
  private ownPackage: string;
  private anyFile: boolean;

  ui: ShareUi = new ShareUi();

  private inited: boolean = false;
  private cleared: boolean = false;
  private shown: boolean = false;
  /** 每次准备一个编号：取消或换了一轮后，旧的准备结果不算数 */
  private prepSeq: number = 0;
  private prepCancelled: boolean = false;

  /** 图片与单文件上限（MB），读设置后缓存 */
  private maxMb: number = CLIP_IMAGE_DEFAULT_MB;
  private fileMaxMb: number = TRANSFER_FILE_MAX_DEFAULT_MB;

  private text: string | null = null;
  private images: ShareItem[] = [];
  private files: ShareItem[] = [];

  /** 正在等结局的那份文件传输 */
  private watchingId: string = '';
  private boardObserver: (() => void) | null = null;
  /** 文件发送被核心回 notRunning 后已重试过一次（描述符已交出，重试要重新准备） */
  private fileRetried: boolean = false;
  private idx: number = 0;
  private target: SharePeer | null = null;

  /** 本轮会话开始的时刻（判「一直没有设备」）、上次续租的时刻 */
  private sessionAt: number = 0;
  private leaseAt: number = 0;
  private pollGen: number = 0;
  private pollTimer: number = -1;

  constructor(hub: ShareHub, io: ShareIO, ownPackage: string, anyFile: boolean = true) {
    this.hub = hub;
    this.io = io;
    this.ownPackage = ownPackage;
    this.anyFile = anyFile;
  }

  // ── 分享来的内容 ──

  /** 分享来的内容只解析一次；上限读到后才进选设备 */
  init(items: ShareItem[]): void {
    if (this.inited) {
      return;
    }
    this.inited = true;
    this.ui = this.ui.copy({ message: SHARE_LOADING });
    const r = planItems(items, this.ownPackage, this.anyFile);
    if (r.plan instanceof PlanReject) {
      this.reject(shareRejectText((r.plan as PlanReject).reason));
      return;
    }
    this.hub.clipSettings().catch((): SyncClip => new SyncClip()).then((c: SyncClip): void => {
      if (this.cleared) {
        return;
      }
      this.maxMb = clampImageMb(c.imageMaxMb);
      this.fileMaxMb = c.fileMaxMb;
      if (r.plan instanceof PlanText) {
        this.text = (r.plan as PlanText).text;
        this.ready('选择要发送文字的设备');
      } else if (r.plan instanceof PlanImages) {
        this.images = r.files;
        this.ready(r.files.length === 1 ? '选择要发送图片的设备' : '选择要发送 ' + r.files.length + ' 张图片的设备');
        this.preflight(r.files, maxImageBytes(this.maxMb), imageTooLarge(this.maxMb));
      } else if (r.plan instanceof PlanFiles) {
        this.files = r.files;
        this.ready(r.files.length === 1 ? '选择要发送文件的设备' : '选择要发送 ' + r.files.length + ' 个文件的设备');
        this.preflight(r.files, maxFileBytes(this.fileMaxMb), fileTooLarge(this.fileMaxMb));
      }
    });
  }

  private ready(message: string): void {
    this.ui = this.ui.copy({ phase: SharePhase.PICK, message: message, cancellable: false });
    if (this.shown) {
      this.startSession();
    }
  }

  private reject(msg: string): void {
    this.ui = this.ui.copy({
      phase: SharePhase.REJECTED,
      message: msg,
      peers: [],
      emptyHint: '',
      cancellable: false,
    });
    this.stopPoll();
    this.hub.sessionEnd();
  }

  /** 点选设备之前先看一遍声明的大小：明显超限的当场拒绝，不等到发送时才报 */
  private async preflight(items: ShareItem[], max: number, why: string): Promise<void> {
    for (let i = 0; i < items.length; i++) {
      const m = await metaOf(this.io, items[i]);
      if (m.size !== null && m.size > max) {
        if (!this.cleared && this.ui.phase === SharePhase.PICK) {
          this.reject(why);
        }
        return;
      }
    }
  }

  // ── 会话与设备列表 ──

  /** 页面到前台 */
  onShown(): void {
    this.shown = true;
    if (this.ui.phase === SharePhase.PICK) {
      this.startSession();
    }
  }

  /** 页面离开前台：只在前台期间起过会话时才收，可重复调 */
  onHidden(): void {
    if (!this.shown) {
      return;
    }
    this.shown = false;
    this.stopPoll();
    this.hub.sessionEnd();
  }

  /** 页面销毁。发出去的文件照常传完，这里只是不再盯着 */
  dispose(): void {
    this.cleared = true;
    this.unwatch();
    this.stopPoll();
    this.onHidden();
  }

  private startSession(): void {
    this.hub.sessionStart();
    this.sessionAt = this.io.nowMs();
    this.leaseAt = this.sessionAt;
    this.stopPoll();
    this.poll();
  }

  private stopPoll(): void {
    this.pollGen++;
    if (this.pollTimer >= 0) {
      clearTimeout(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  private async poll(): Promise<void> {
    if (this.cleared || !this.shown || this.ui.phase !== SharePhase.PICK) {
      return;
    }
    const gen = this.pollGen;
    const now = this.io.nowMs();
    // 会话最长租期 5 分钟：停留久了续一次
    if (now - this.leaseAt > SHARE_LEASE_RENEW_MS) {
      this.leaseAt = now;
      this.hub.sessionStart();
    }
    const list = await this.hub.peers().catch((): SharePeer[] => []);
    if (this.stale(gen)) {
      return;
    }
    const online = list.filter((p: SharePeer): boolean => p.online);
    if (online.length > 0) {
      const hint = PeerState.allUnusableHint(online.map((p: SharePeer): PeerUsability =>
        PeerState.of(p.files, p.compat)));
      this.ui = this.ui.copy({ peers: online, emptyHint: hint ?? '' });
    } else {
      const reason = await this.hub.status().catch((): ShareReason => ShareReason.NotRunning);
      if (this.stale(gen)) {
        return;
      }
      this.ui = this.ui.copy({ peers: [], emptyHint: shareEmptyHint(reason, this.io.nowMs() - this.sessionAt) });
    }
    if (this.shown) {
      this.pollTimer = setTimeout((): void => {
        this.pollTimer = -1;
        this.poll();
      }, SHARE_POLL_MS);
    }
  }

  private stale(gen: number): boolean {
    return this.cleared || gen !== this.pollGen || this.ui.phase !== SharePhase.PICK;
  }

  // ── 发送 ──

  onPeerClick(peer: SharePeer): void {
    if (this.ui.phase !== SharePhase.PICK || this.hub.busy() || !sharePeerUsable(peer)) {
      return;
    }
    this.target = peer;
    this.stopPoll();
    this.step();
  }

  private total(): number {
    if (this.text !== null) {
      return 1;
    }
    return this.files.length > 0 ? this.files.length : this.images.length;
  }

  /** 发 idx 指的这一项；发完（或失败）再回到这里 / 收尾。多份逐个顺序发 */
  private step(): void {
    const peer = this.target;
    if (peer === null || this.cleared) {
      return;
    }
    const total = this.total();
    if (this.idx >= total) {
      this.done(peer);
      return;
    }
    const t = this.text;
    this.ui = this.ui.copy({
      phase: SharePhase.SENDING,
      message: total > 1 ? '正在发给 ' + peer.name + '（' + (this.idx + 1) + '/' + total + '）' :
        '正在发给 ' + peer.name + '…',
      // 图片与文件要先读取，这段能取消；交给引擎后就取消不了了
      cancellable: t === null,
      progress: -1,
      transferId: '',
    });
    if (t !== null) {
      this.dispatch(peer, new ShareContent(t));
      return;
    }
    // 多份：准备期间让会话续租（收尾可能已把会话收了，这里重新拉起）
    if (this.idx > 0) {
      this.hub.sessionStart();
    }
    this.prepare(peer);
  }

  private async prepare(peer: SharePeer): Promise<void> {
    this.prepCancelled = false;
    const seq = ++this.prepSeq;
    const dropped = (): boolean => this.cleared || this.prepCancelled || seq !== this.prepSeq;
    const isFile = this.files.length > 0;
    const p = isFile ? await prepareFile(this.io, this.files[this.idx], this.fileMaxMb, dropped) :
      await prepareImage(this.io, this.images[this.idx].uri, this.maxMb, dropped);
    if (dropped()) {
      if (p.file !== null) {
        this.io.closeFd(p.file.fd);
      }
      return;
    }
    this.ui = this.ui.copy({ cancellable: false });
    if (p.file !== null) {
      this.dispatchFile(peer, p.file);
    } else if (p.image !== null) {
      this.dispatch(peer, new ShareContent('', p.image));
    } else {
      this.fail(p.error);
    }
  }

  /** 取消读取 / 转码准备（界面随后关闭页面）；已交给引擎的发送取消不了 */
  cancelPrepare(): void {
    if (this.ui.cancellable) {
      this.prepCancelled = true;
    }
  }

  /**
   * 发一项。会话不在（两份之间收尾结束收掉了）或引擎还没起（notRunning）时不立即报中断：
   * 先拉起会话，等就绪（最多 RETRY_WAIT_MS）后重发一次
   */
  private async dispatch(peer: SharePeer, what: ShareContent, retried: boolean = false): Promise<void> {
    const failed: ShareResult = { kind: 'failed', limit: 0 };
    const r = await this.hub.sendTo(peer.key, what).catch((): ShareResult => failed);
    if (this.cleared) {
      // 页面已关：不再发下一张，只把完成的结果告诉用户
      if (r !== null && r.kind === 'ok' && this.idx + 1 >= this.total()) {
        this.io.toast('已发给 ' + peer.name);
      }
      return;
    }
    if (r === null || r.kind === 'notRunning') {
      if (retried) {
        this.fail(r === null ? SHARE_INTERRUPTED : shareResultText(r));
      } else if (await this.awaitReady()) {
        this.dispatch(peer, what, true);
      } else if (!this.cleared) {
        this.fail(SHARE_INTERRUPTED);
      }
      return;
    }
    if (r.kind === 'ok') {
      this.idx++;
      this.step();
    } else {
      this.fail(shareResultText(r));
    }
  }

  /** 拉起会话并等就绪；等到上限仍没就绪、或页面已关为 false */
  private async awaitReady(): Promise<boolean> {
    this.hub.sessionStart();
    const t0 = this.io.nowMs();
    while (!this.cleared) {
      const ok = await this.hub.ready().catch((): boolean => false);
      if (this.cleared) {
        return false;
      }
      const d = retryDecision(this.io.nowMs() - t0, ok);
      if (d !== ShareRetry.WAIT) {
        return d === ShareRetry.SEND;
      }
      await new Promise<void>((resolve: () => void): void => {
        setTimeout((): void => resolve(), RETRY_POLL_MS);
      });
    }
    return false;
  }

  // ── 任意文件：逐个准备、交给核心，等对方收完再发下一个 ──

  /** 没被收下时描述符还归这里：等会话就绪重发；核心回 notRunning 时描述符已被收走，重新准备 */
  private async dispatchFile(peer: SharePeer, f: ShareFile, retried: boolean = false): Promise<void> {
    const broken: ShareSent = { id: '', result: { kind: 'failed', limit: 0 } };
    const r = await this.hub.sendFile(peer.key, peer.name, f).catch((): ShareSent => broken);
    if (r === null) {
      if (!retried && !this.cleared && await this.awaitReady()) {
        this.dispatchFile(peer, f, true);
        return;
      }
      this.io.closeFd(f.fd);
      if (!this.cleared) {
        this.fail(SHARE_INTERRUPTED);
      }
      return;
    }
    if (this.cleared) {
      return;
    }
    if (r.result.kind === 'ok') {
      this.fileRetried = false;
      this.watch(r.id);
    } else if (r.result.kind === 'notRunning' && !this.fileRetried) {
      this.fileRetried = true;
      this.hub.sessionStart();
      setTimeout((): void => {
        if (!this.cleared) {
          this.step();
        }
      }, RETRY_WAIT_MS / 2);
    } else {
      this.fail(fileResultText(r.result));
    }
  }

  /** 盯着这份传输的进度与结局：收完发下一个，被拒 / 取消 / 失败则停 */
  private watch(id: string): void {
    this.watchingId = id;
    this.ui = this.ui.copy({ transferId: id, cancellable: false });
    const cb = (): void => this.onBoard();
    this.boardObserver = cb;
    this.hub.observeTransfers(cb);
    this.onBoard();
  }

  private unwatch(): void {
    this.watchingId = '';
    if (this.boardObserver !== null) {
      this.hub.unobserveTransfers(this.boardObserver);
      this.boardObserver = null;
    }
  }

  private onBoard(): void {
    const peer = this.target;
    if (this.watchingId.length === 0 || this.cleared || peer === null) {
      return;
    }
    const item = this.hub.getTransfer(this.watchingId);
    if (item === null) {
      return;
    }
    const total = this.total();
    const suffix = total > 1 ? '（' + (this.idx + 1) + '/' + total + '）' : '';
    switch (item.state) {
      case TransferState.PENDING:
        this.ui = this.ui.copy({ message: '等待 ' + peer.name + ' 接收…' + suffix, progress: -1 });
        break;
      case TransferState.ACTIVE: {
        const pct = TransferPolicy.percent(item.done, item.size);
        this.ui = this.ui.copy({
          message: '正在发给 ' + peer.name + '：' + item.name + '（' + pct + '%）' + suffix,
          progress: pct / 100,
        });
        break;
      }
      case TransferState.DONE:
        this.unwatch();
        this.idx++;
        this.step();
        break;
      default:
        this.unwatch();
        this.fail(stateFailText(item));
        break;
    }
  }

  /** 取消正在发的文件（对方随之得知）；结局随核心报来 */
  cancelTransfer(): void {
    const id = this.ui.transferId;
    if (id.length === 0) {
      return;
    }
    this.ui = this.ui.copy({ message: SHARE_CANCELLING });
    this.hub.cancelTransfer(id).then((err: string | null): void => {
      if (err !== null && !this.cleared) {
        this.io.toast('操作失败：' + err);
      }
    }).catch((): void => {});
  }

  private fail(reason: string): void {
    const total = this.total();
    const unit = this.files.length > 0 ? ' 个文件后中断：' : ' 张后中断：';
    this.ui = this.ui.copy({
      phase: SharePhase.FAILED,
      message: total > 1 && this.idx > 0 ? '已发 ' + this.idx + '/' + total + unit + reason : reason,
      progress: -1,
      transferId: '',
    });
  }

  private done(peer: SharePeer): void {
    const total = this.total();
    let msg = '已发给 ' + peer.name;
    if (total > 1) {
      msg += this.files.length > 0 ? '（共 ' + total + ' 个文件）' : '（共 ' + total + ' 张）';
    }
    this.ui = this.ui.copy({
      phase: SharePhase.SENT,
      message: msg,
      autoCloseMs: this.text === null ? 2500 : 1200,
      progress: -1,
      transferId: '',
    });
  }

  /** 失败后重试：失败时会话已结束，必须重新起会话；多份从失败的那份接着发 */
  retry(): void {
    if (this.ui.phase !== SharePhase.FAILED) {
      return;
    }
    this.ui = this.ui.copy({ phase: SharePhase.PICK, peers: [], emptyHint: SHARE_SEARCHING });
    if (this.shown) {
      this.startSession();
    }
  }
}

function fileResultText(r: ShareResult): string {
  if (r.kind === 'tooLarge') {
    return fileTooLarge(r.limit);
  }
  return r.kind === 'empty' ? FILE_EMPTY : shareResultText(r);
}

function stateFailText(item: TransferItem): string {
  let base = '失败';
  if (item.state === TransferState.REJECTED) {
    base = '已拒绝';
  } else if (item.state === TransferState.CANCELLED) {
    base = '已取消';
  }
  return item.reason.trim().length === 0 ? base : base + '：' + item.reason;
}
