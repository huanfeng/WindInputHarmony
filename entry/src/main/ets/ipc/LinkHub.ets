// 设备互联的引擎侧：局域网剪贴板、发送到、互传文件（移植自安卓 core/SyncHub.kt 的互联部分，纯逻辑，host 可测）。
// 平台能力（计时、网络与亮灭屏、通知、文件）经 LinkPlatform 注入，键盘一侧（面板、系统剪贴板、提示）经 LinkHost。
//
// 与安卓的差异（docs/architecture.md §6）：
// - 页面在设置进程里，经 `link.*` RPC 来；页面进程可能随时没了，接收页的会话靠它持续来取列表续命（LINK_LEASE_MS）；
// - 没有前台服务：键盘收起且没有页面开着时进程会被系统回收，传输随之中断；
// - 收到的文件只能由设置页写进公共目录，所以先登记（ReceivedFile，落盘），等用户在「互传记录」里保存。

import type { ClipEvent } from 'libwind_harmony.so';
import { ClipEffect, ClipEffectKind, ClipGate, ClipNet, ClipWants, ShareReason } from '../core/ClipGate';
import { ReceiveStore } from '../core/ReceiveStore';
import { TransferBoard, TransferItem, TransferState, transferStateOf } from '../core/TransferBoard';
import { TransferPolicy } from '../core/TransferPolicy';
import { SharePeer, ShareResult, ShareSent } from '../settings/sync/ShareModel';
import { KeyState, parseForm, parseStatus, SyncClip, SyncStatus } from '../settings/sync/SyncModel';
import { ERR_BAD_ARGS, ERR_NO_METHOD, RpcError } from './RpcProtocol';

/** 接收页多久没来取列表就当它关了 */
export const LINK_LEASE_MS = 8000;
const SWEEP_MS = 30000;

export const CLIP_RECEIVED = 0;
export const CLIP_WRITE_TEXT = 1;
export const CLIP_IMAGE_OFFERED = 2;
export const CLIP_WRITE_IMAGE = 3;
export const CLIP_NOTICE = 4;
export const CLIP_TRANSFER_DONE = 5;
export const CLIP_TRANSFER_FAILED = 6;
export const CLIP_TRANSFER_PENDING = 7;
export const CLIP_TRANSFER_PROGRESS = 8;
export const CLIP_TRANSFER_STATE = 9;

const PEER_UNKNOWN = '对方设备';
const NOT_RUNNING = '同步没有运行';

/** 绑定层来的一条事件 */
export type LinkEvent = ClipEvent;

/** 绑定层 WindSync 里互联用到的部分 */
export interface LinkHandle {
  getSettings(): string;
  status(): string;
  setClipListener(listener: (event: LinkEvent) => void): void;
  clipReply(ask: number, ok: boolean): void;
  clipStart(): void;
  clipStop(): void;
  clipShareSessionStart(): void;
  clipShareSessionEnd(): void;
  clipSharePeers(): SharePeer[];
  clipSharePending(): Promise<number>;
  clipSendText(key: string, text: string): Promise<ShareResult>;
  clipSendImage(key: string, path: string): Promise<ShareResult>;
  clipSendFile(key: string, path: string, name: string): Promise<ShareSent>;
  transferAccept(id: string): Promise<void>;
  transferReject(id: string): Promise<void>;
  transferCancel(id: string): Promise<void>;
  onLocalCopy(text: string, excluded: boolean): void;
  onLocalImageCopy(png: Uint8Array): void;
  fetchImage(id: string): Promise<void>;
}

/** 键盘一侧 */
export interface LinkHost {
  /** 收到一条同步来的剪贴板；notify 为该不该提示，提示不得带正文 */
  onClipReceived: (id: string, from: string, text: string, notify: boolean) => void;
  /** 「自动写入剪贴板」：返回是否写成 */
  writeClipboard: (text: string) => Promise<boolean>;
  /** 收到一张图片的预告：只有缩略图，点选后再 fetchImage */
  onImageOffered: (id: string, from: string, size: number, thumb: Uint8Array, notify: boolean) => void;
  /** 点选的图片取回来了 */
  writeImage: (png: Uint8Array) => Promise<boolean>;
  /** 一句提示，不含内容；problem 决定键盘开着时怎么显示 */
  onNotice: (text: string, problem: boolean) => void;
  /** 「设备互联」已关：清掉同步来的条目 */
  onClipDisabled: () => void;
}

/** 收到、还没保存到公共目录的一份 */
export interface ReceivedFile {
  id: string;
  name: string;
  from: string;
  mime: string;
  size: number;
  /** unix 毫秒 */
  at: number;
  /** 私有接收目录里的文件名 */
  file: string;
}

/** 平台一侧 */
export interface LinkPlatform {
  /** 单调毫秒 */
  uptimeMs(): number;
  /** unix 毫秒 */
  nowMs(): number;
  setTimer(fn: () => void, ms: number): number;
  clearTimer(id: number): void;
  /** 有同步设置文件（没有就是从没开过：不建句柄） */
  settingsExists(): boolean;
  /** 屏幕是否可交互 */
  interactive(): boolean;
  queryNet(): Promise<ClipNet>;
  /** 挂上网络与亮灭屏监听；重复调先撤旧的 */
  watch(onNet: (net: ClipNet) => void, onScreen: (on: boolean) => void): void;
  unwatch(): void;
  /** 私有接收目录（与传给核心的是同一个） */
  receiveDir(): string;
  fileExists(path: string): boolean;
  removeFile(path: string): void;
  /** 拷一份到共享目录，resolve 其中的相对路径；没有共享目录为 null */
  exportShared(path: string): Promise<string | null>;
  loadReceived(): string | null;
  saveReceived(text: string): void;
  /** 待确认 / 已收到的通知；发不出去（没授权）resolve false */
  notifyPending(item: TransferItem): Promise<boolean>;
  notifyReceived(file: ReceivedFile): Promise<boolean>;
  cancelPending(id: string): void;
  cancelReceived(id: string): void;
  /** 平台现状，`link.status` 原样带回 */
  status(): LinkStatus;
  log(text: string): void;
}

/** `link.status` */
export interface LinkStatus {
  /** 系统把输入法限制在基础访问模式（联网可能受限） */
  basicMode: boolean;
  /** 两进程共享目录可用 */
  groupDir: boolean;
  /** 能不能直接读系统剪贴板 */
  readClipboard: boolean;
}

/** `link.transfers` */
export interface TransferList {
  items: TransferItem[];
  /** 收到、等用户保存的，新的在前 */
  received: ReceivedFile[];
  /** ShareReason：引擎没起来的原因 */
  reason: number;
}

function reasonOf(e: Object): string {
  const m = (e as Error).message;
  return m !== undefined && m.length > 0 ? m : '未知错误';
}

function parseReceived(text: string | null): ReceivedFile[] {
  if (text === null) {
    return [];
  }
  try {
    const v = JSON.parse(text) as Object;
    if (!Array.isArray(v)) {
      return [];
    }
    return (v as ReceivedFile[]).filter((r: ReceivedFile): boolean =>
      typeof r.id === 'string' && typeof r.name === 'string' && typeof r.file === 'string' &&
        r.file.length > 0 && r.file.indexOf('/') < 0);
  } catch (e) {
    return [];
  }
}

export class LinkHub {
  readonly board: TransferBoard = new TransferBoard();
  private obtain: () => Promise<LinkHandle>;
  private current: () => LinkHandle | null;
  private io: LinkPlatform;
  private host: LinkHost;
  private gate: ClipGate;
  private listening: LinkHandle | null = null;

  /** 引擎启停排成一条队：快速弹出收起时先后不乱 */
  private queue: Promise<void> = Promise.resolve();
  private lastWants: ClipWants = new ClipWants(false, false);
  private coreKb: boolean = false;
  private coreShare: boolean = false;

  private stopTimer: number = -1;
  private leaseTimer: number = -1;
  private drainTimer: number = -1;
  private sweepTimer: number = -1;
  private pageTimer: number = -1;

  /** 查网络期间键盘收起、页面关了就不再起 */
  private keyboardUp: boolean = false;
  private shareWanted: boolean = false;
  private pageWanted: boolean = false;
  private stopped: boolean = false;

  private received: ReceivedFile[];

  /** @param obtain 取句柄（没有就建）；current 只取已建好的 */
  constructor(obtain: () => Promise<LinkHandle>, current: () => LinkHandle | null, io: LinkPlatform, host: LinkHost) {
    this.obtain = obtain;
    this.current = current;
    this.io = io;
    this.host = host;
    this.gate = new ClipGate((): number => io.uptimeMs());
    this.received = parseReceived(io.loadReceived())
      .filter((r: ReceivedFile): boolean => io.fileExists(io.receiveDir() + '/' + r.file));
  }

  // ── 键盘 ──

  /** 键盘弹出：开着「设备互联」且网络合适时起引擎。从没进过同步设置页的用户零开销 */
  keyboardShown(): void {
    const h = this.current();
    if (h === null && !this.io.settingsExists()) {
      return;
    }
    if (h !== null && !this.clipSettings().enabled) {
      this.disableAll();
      return;
    }
    this.keyboardUp = true;
    if (this.gate.watching) {
      // 监听挂着：网络状态由它保持最新
      this.apply(this.gate.onShown(this.io.interactive()));
      return;
    }
    this.io.queryNet().then((net: ClipNet): void => {
      this.apply(this.gate.onNetwork(net));
      if (this.keyboardUp) {
        this.apply(this.gate.onShown(this.io.interactive()));
      }
    });
  }

  keyboardHidden(): void {
    this.keyboardUp = false;
    this.apply(this.gate.onHidden());
  }

  /** 输入法服务销毁：全部停掉 */
  destroy(): void {
    this.keyboardUp = false;
    this.shareWanted = false;
    this.pageWanted = false;
    this.apply(this.gate.onDisabled());
    this.stopped = true;
    for (const t of [this.stopTimer, this.leaseTimer, this.drainTimer, this.sweepTimer, this.pageTimer]) {
      if (t >= 0) {
        this.io.clearTimer(t);
      }
    }
    this.io.unwatch();
  }

  /** 剪贴板同步设置（核心里的内存副本）；没有句柄或读不出为缺省（关） */
  clipSettings(): SyncClip {
    const h = this.current();
    if (h === null) {
      return new SyncClip();
    }
    try {
      return parseForm(h.getSettings()).clip;
    } catch (e) {
      return new SyncClip();
    }
  }

  onLocalCopy(text: string, sensitive: boolean): void {
    this.quiet('copy', (h: LinkHandle): void => h.onLocalCopy(text, sensitive));
  }

  onLocalImage(png: Uint8Array): void {
    this.quiet('image copy', (h: LinkHandle): void => h.onLocalImageCopy(png));
  }

  /** 剪贴板同步出错不能影响输入 */
  private quiet(what: string, work: (h: LinkHandle) => void): void {
    const h = this.current();
    if (h === null) {
      return;
    }
    try {
      work(h);
    } catch (e) {
      this.io.log(what + ' failed: ' + reasonOf(e as Object));
    }
  }

  /** 点选了同步来的图片：取原图，成功后经 LinkHost.writeImage 交回。resolve 失败原因或 null */
  fetchImage(id: string): Promise<string | null> {
    const h = this.current();
    return h === null ? Promise.resolve('剪贴板同步没有运行') : this.outcome(h.fetchImage(id));
  }

  private outcome(p: Promise<void>): Promise<string | null> {
    return p.then((): string | null => null, (e: Object): string | null => reasonOf(e));
  }

  // ── `link.*` ──

  /** file：sendImage / sendFile 要发的文件的绝对路径（分派处已校验），其余为空串。发完即删 */
  call(op: string, a: Record<string, Object>, file: string): Promise<Object | null> {
    switch (op) {
      case 'status':
        return Promise.resolve(this.io.status());
      case 'peers':
        return Promise.resolve(this.peers());
      case 'shareStart':
        return this.shareStart().then((): null => null);
      case 'shareEnd':
        this.shareWanted = false;
        this.apply(this.gate.onShareEnd());
        return Promise.resolve(null);
      case 'shareStatus':
        return this.shareReason();
      case 'shareReady':
        return this.shareReason().then((r: ShareReason): boolean => r === ShareReason.Ok && this.gate.shareSession);
      case 'sendText': {
        const text = str(a, 'text');
        return this.send(str(a, 'key'), (h: LinkHandle, key: string): Promise<ShareResult> =>
          h.clipSendText(key, text));
      }
      case 'sendImage':
        return this.send(str(a, 'key'), (h: LinkHandle, key: string): Promise<ShareResult> =>
          h.clipSendImage(key, file)).finally((): void => this.io.removeFile(file));
      case 'sendFile':
        return this.sendFile(str(a, 'key'), str(a, 'peer'), file, str(a, 'name'), num(a, 'size'));
      case 'transfers':
        this.pageTouch();
        return this.transfers();
      case 'transfer':
        // 分享页盯着自己发出的那份
        return Promise.resolve(this.board.get(str(a, 'id')));
      case 'pageClose':
        this.pageClosed();
        return Promise.resolve(null);
      case 'accept':
        return this.transferOp(str(a, 'id'), (h: LinkHandle, id: string): Promise<void> => h.transferAccept(id));
      case 'reject':
        return this.transferOp(str(a, 'id'), (h: LinkHandle, id: string): Promise<void> => h.transferReject(id));
      case 'cancel':
        return this.transferOp(str(a, 'id'), (h: LinkHandle, id: string): Promise<void> => h.transferCancel(id));
      case 'clearEnded':
        return Promise.resolve(this.board.clearEnded());
      case 'export': {
        const f = this.received.find((r: ReceivedFile): boolean => r.id === a['id']);
        return f === undefined ? Promise.resolve(null) : this.io.exportShared(this.io.receiveDir() + '/' + f.file);
      }
      case 'saved':
        this.settleReceived(str(a, 'id'), str(a, 'uri'));
        return Promise.resolve(null);
      case 'discard':
        this.settleReceived(str(a, 'id'), '');
        return Promise.resolve(null);
      default:
        return Promise.reject(new RpcError(ERR_NO_METHOD, '没有这个互联方法：' + op));
    }
  }

  private peers(): SharePeer[] {
    const h = this.current();
    if (h === null) {
      return [];
    }
    try {
      return h.clipSharePeers();
    } catch (e) {
      this.io.log('peers failed: ' + reasonOf(e as Object));
      return [];
    }
  }

  /** 分享页打开 / 续租。设备互联没开时不起（页面用 shareStatus 解释原因） */
  private async shareStart(): Promise<void> {
    this.shareWanted = true;
    if (await this.off()) {
      if (this.shareWanted) {
        this.disableAll();
      }
      return;
    }
    const net = await this.io.queryNet();
    if (this.shareWanted && !this.stopped) {
      this.apply(this.gate.onNetwork(net));
      this.apply(this.gate.onShareStart(this.io.interactive()));
    }
  }

  /** 设备互联关着（从没设过也算）。页面来问时句柄可能还没建，等它建好 */
  private async off(): Promise<boolean> {
    if (this.current() === null) {
      if (!this.io.settingsExists()) {
        return true;
      }
      await this.obtain();
    }
    return !this.clipSettings().enabled;
  }

  /** 设备列表为空的原因；读不出来报 NotRunning，不误报「已关闭」 */
  private async shareReason(): Promise<ShareReason> {
    if (this.current() === null && !this.io.settingsExists()) {
      return this.gate.shareReason(false, false);
    }
    try {
      const h = await this.obtain();
      const enabled = parseForm(h.getSettings()).clip.enabled;
      const st: SyncStatus = parseStatus(h.status());
      // 排在引擎对齐之后答
      await this.queue;
      return this.gate.shareReason(enabled, st.hasKey || st.keyState !== KeyState.NONE);
    } catch (e) {
      this.io.log('share status failed: ' + reasonOf(e as Object));
      return ShareReason.NotRunning;
    }
  }

  /** 会话不在或正在发时 resolve null */
  private async send(key: string,
    work: (h: LinkHandle, key: string) => Promise<ShareResult>): Promise<ShareResult | null> {
    const token = this.gate.tryBeginSend();
    if (token === null) {
      return null;
    }
    const h = this.current();
    let r: ShareResult = { kind: h === null ? 'notRunning' : 'failed', limit: 0 };
    if (h !== null) {
      try {
        r = await work(h, key);
      } catch (e) {
        this.io.log('send failed: ' + reasonOf(e as Object));
      }
    }
    this.apply(this.gate.onSendDone(token, r.kind === 'ok'));
    return r;
  }

  private async sendFile(key: string, peer: string, file: string, name: string,
    size: number): Promise<ShareSent | null> {
    let id = '';
    const result = await this.send(key, async (h: LinkHandle, k: string): Promise<ShareResult> => {
      const sent = await h.clipSendFile(k, file, name);
      if (sent.result.kind === 'ok') {
        id = sent.id;
        this.board.onSent(id, name, size, peer, this.io.nowMs());
        this.boardChanged();
      }
      return sent.result;
    });
    if (result === null) {
      // 没收下：文件留着，页面等会话就绪后再发
      return null;
    }
    // 核心持着打开的描述符，路径可以删了
    this.io.removeFile(file);
    const out: ShareSent = { id: id, result: result };
    return out;
  }

  private async transferOp(id: string,
    work: (h: LinkHandle, id: string) => Promise<void>): Promise<string | null> {
    const h = this.current();
    return h === null ? NOT_RUNNING : this.outcome(work(h, id));
  }

  // ── 接收页 ──

  private async transfers(): Promise<TransferList> {
    const list: TransferList = {
      items: this.board.items(),
      received: this.received.slice(),
      reason: await this.shareReason(),
    };
    return list;
  }

  /** 接收页还开着：没起引擎就起（设备互联没开时不起） */
  private pageTouch(): void {
    if (this.stopped) {
      return;
    }
    if (this.pageTimer >= 0) {
      this.io.clearTimer(this.pageTimer);
    }
    this.pageTimer = this.io.setTimer((): void => {
      this.pageTimer = -1;
      this.pageClosed();
    }, LINK_LEASE_MS);
    if (this.pageWanted) {
      return;
    }
    this.pageWanted = true;
    this.openPage();
  }

  private async openPage(): Promise<void> {
    try {
      if (await this.off()) {
        // 用户可能马上去打开开关：下次来取时再看
        this.pageWanted = false;
        return;
      }
      const net = await this.io.queryNet();
      if (this.pageWanted && !this.stopped) {
        this.apply(this.gate.onNetwork(net));
        this.apply(this.gate.onTransferPage(true, this.io.interactive()));
      }
    } catch (e) {
      this.pageWanted = false;
      this.io.log('open page failed: ' + reasonOf(e as Object));
    }
  }

  private pageClosed(): void {
    if (this.pageTimer >= 0) {
      this.io.clearTimer(this.pageTimer);
      this.pageTimer = -1;
    }
    this.pageWanted = false;
    this.apply(this.gate.onTransferPage(false));
  }

  // ── 核心来的事件 ──

  private listen(h: LinkHandle): void {
    if (this.listening !== h) {
      this.listening = h;
      h.setClipListener((ev: LinkEvent): void => this.onEvent(h, ev));
    }
  }

  private onEvent(h: LinkHandle, ev: LinkEvent): void {
    if (this.stopped) {
      return;
    }
    const now = this.io.nowMs();
    switch (ev.kind) {
      case CLIP_RECEIVED:
        this.host.onClipReceived(ev.id, ev.from, ev.text, ev.flag);
        break;
      case CLIP_WRITE_TEXT:
        this.answer(h, ev.ask, this.host.writeClipboard(ev.text));
        break;
      case CLIP_IMAGE_OFFERED:
        this.host.onImageOffered(ev.id, ev.from, ev.size, ev.data, ev.flag);
        break;
      case CLIP_WRITE_IMAGE:
        this.answer(h, ev.ask, this.host.writeImage(ev.data));
        break;
      case CLIP_NOTICE:
        this.host.onNotice(ev.text, true);
        break;
      case CLIP_TRANSFER_DONE:
        if (ev.flag) {
          this.host.onNotice('已收到文本，已放入剪贴板', false);
        } else {
          this.onReceived(ev, now);
        }
        break;
      case CLIP_TRANSFER_FAILED:
        this.host.onNotice('接收失败：' + ev.text, true);
        break;
      case CLIP_TRANSFER_PENDING:
        if (this.board.onPending(ev.id, ev.from, ev.name, ev.size, ev.expiresAtMs, ev.flag, now)) {
          this.promptPending(ev.id);
          this.boardChanged();
        }
        break;
      case CLIP_TRANSFER_PROGRESS:
        if (this.board.onProgress(ev.id, ev.done, ev.size, now)) {
          this.boardChanged();
        }
        break;
      case CLIP_TRANSFER_STATE: {
        const st = transferStateOf(ev.code);
        if (st !== null && this.board.onState(ev.id, st, ev.text, ev.name, ev.size, ev.from, ev.outgoing, now)) {
          if (st !== TransferState.PENDING) {
            this.io.cancelPending(ev.id);
          }
          this.boardChanged();
        }
        break;
      }
      default:
        break;
    }
  }

  private answer(h: LinkHandle, ask: number, done: Promise<boolean>): void {
    done.catch((e: Object): boolean => {
      this.io.log('clipboard write failed: ' + reasonOf(e));
      return false;
    }).then((ok: boolean): void => h.clipReply(ask, ok));
  }

  private promptPending(id: string): void {
    const item = this.board.get(id);
    if (item === null) {
      return;
    }
    this.io.notifyPending(item).then((ok: boolean): void => {
      if (!ok) {
        const peer = item.peer.trim().length > 0 ? item.peer : PEER_UNKNOWN;
        this.host.onNotice(peer + ' 要发送 ' + item.name + '（' + TransferPolicy.sizeText(item.size) +
          '），请在设置的「互传记录」里确认', true);
      }
    });
  }

  /** 收妥：登记下来等用户保存（进程随时可能被回收，不能只记在内存里） */
  private onReceived(ev: LinkEvent, now: number): void {
    if (!ReceiveStore.isInside(this.io.receiveDir(), ev.text) || !this.io.fileExists(ev.text)) {
      this.io.log('transfer ' + ev.id + ': file not in receive dir');
      return;
    }
    const f: ReceivedFile = {
      id: ev.id,
      name: ev.name,
      from: ev.from,
      mime: ReceiveStore.mimeFor(ev.name, ev.code),
      size: ev.size,
      at: now,
      file: ev.text.substring(ev.text.lastIndexOf('/') + 1),
    };
    this.received = [f].concat(this.received.filter((r: ReceivedFile): boolean => r.id !== f.id));
    this.saveReceived();
    this.io.notifyReceived(f).then((ok: boolean): void => {
      if (!ok) {
        this.host.onNotice('已收到 ' + f.name + '，在设置的「互传记录」里保存', false);
      }
    });
  }

  private saveReceived(): void {
    try {
      this.io.saveReceived(JSON.stringify(this.received));
    } catch (e) {
      this.io.log('save received failed: ' + reasonOf(e as Object));
    }
  }

  /** 保存好了（uri 非空）或不要了：删掉私有的那份、从登记里去掉 */
  private settleReceived(id: string, uri: string): void {
    const f = this.received.find((r: ReceivedFile): boolean => r.id === id);
    if (f === undefined) {
      return;
    }
    this.received = this.received.filter((r: ReceivedFile): boolean => r.id !== id);
    this.saveReceived();
    this.io.removeFile(this.io.receiveDir() + '/' + f.file);
    this.io.cancelReceived(id);
    if (uri.length > 0) {
      this.board.setOpen(id, uri, f.mime);
    }
  }

  /** 登记着、还没保存的文件名：清残留时跳过 */
  pendingFiles(): string[] {
    return this.received.map((r: ReceivedFile): string => r.file);
  }

  /** 列表变了：引擎保活、兜底扫描 */
  private boardChanged(): void {
    const holds = this.board.holdsEngine();
    this.apply(this.gate.onTransferHold(holds));
    if (this.sweepTimer >= 0) {
      this.io.clearTimer(this.sweepTimer);
      this.sweepTimer = -1;
    }
    if (holds && !this.stopped) {
      this.sweepTimer = this.io.setTimer((): void => {
        this.sweepTimer = -1;
        this.board.sweep(this.io.nowMs());
        this.boardChanged();
      }, SWEEP_MS);
    }
  }

  // ── 引擎启停：判定在 ClipGate ──

  private apply(effects: ClipEffect[]): void {
    if (this.stopped) {
      return;
    }
    for (const e of effects) {
      switch (e.kind) {
        case ClipEffectKind.START:
          this.io.log('clip engine start');
          break;
        case ClipEffectKind.STOP:
          this.io.log('clip engine stop');
          break;
        case ClipEffectKind.SCHEDULE_STOP:
          this.stopTimer = this.rearm(this.stopTimer, e.delayMs, (): void => {
            this.stopTimer = -1;
            this.apply(this.gate.onStopTimer());
          });
          break;
        case ClipEffectKind.CANCEL_STOP:
          this.stopTimer = this.disarm(this.stopTimer);
          break;
        case ClipEffectKind.WATCH:
          if (e.on) {
            this.io.watch((net: ClipNet): void => this.apply(this.gate.onNetwork(net)),
              (on: boolean): void => this.apply(this.gate.onScreen(on)));
          } else {
            this.io.unwatch();
          }
          break;
        case ClipEffectKind.SCHEDULE_LEASE:
          this.leaseTimer = this.rearm(this.leaseTimer, e.delayMs, (): void => {
            this.leaseTimer = -1;
            this.apply(this.gate.onShareLeaseTimer());
          });
          break;
        case ClipEffectKind.CANCEL_LEASE:
          this.leaseTimer = this.disarm(this.leaseTimer);
          break;
        case ClipEffectKind.SCHEDULE_DRAIN:
          this.drainTimer = this.rearm(this.drainTimer, e.delayMs, (): void => {
            this.drainTimer = -1;
            this.drain(e.seq);
          });
          break;
        case ClipEffectKind.CANCEL_DRAIN:
          this.drainTimer = this.disarm(this.drainTimer);
          break;
        default:
          break;
      }
    }
    // 核心一侧的「键盘」与「分享会话」两路各自对齐到闸门现状
    const w = this.gate.wants();
    if (w.kb !== this.lastWants.kb || w.share !== this.lastWants.share) {
      this.lastWants = w;
      this.queue = this.queue.then((): Promise<void> => this.reconcile(w));
    }
  }

  private rearm(old: number, ms: number, fn: () => void): number {
    this.disarm(old);
    return this.io.setTimer(fn, ms);
  }

  private disarm(id: number): number {
    if (id >= 0) {
      this.io.clearTimer(id);
    }
    return -1;
  }

  /** 查在途份数：没有句柄才是真 0；答不上来为 null，闸门当作仍有在途 */
  private async drain(seq: number): Promise<void> {
    const h = this.current();
    let n: number | null = 0;
    if (h !== null) {
      try {
        const got = await h.clipSharePending();
        n = got < 0 ? null : got;
      } catch (e) {
        n = null;
      }
    }
    this.apply(this.gate.onShareDrainTimer(seq, n));
  }

  /** 先起后停，避免交接时引擎被拆掉重建 */
  private async reconcile(w: ClipWants): Promise<void> {
    if (ClipGate.reconcileNoop(w, this.coreKb, this.coreShare, false)) {
      return;
    }
    try {
      if (w.kb || w.share) {
        const h = await this.obtain();
        if (!parseForm(h.getSettings()).clip.enabled) {
          this.disableAll();
          return;
        }
        this.listen(h);
        if (w.kb && !this.coreKb) {
          h.clipStart();
          this.coreKb = true;
        }
        if (w.share && !this.coreShare) {
          h.clipShareSessionStart();
          this.coreShare = true;
        }
      }
      if (!w.kb && this.coreKb) {
        this.coreKb = false;
        this.current()?.clipStop();
      }
      if (!w.share && this.coreShare) {
        this.coreShare = false;
        this.current()?.clipShareSessionEnd();
      }
    } catch (e) {
      // 剪贴板同步失败不能影响输入
      this.io.log('clip engine reconcile failed: ' + reasonOf(e as Object));
    }
  }

  /** 设备互联已关：键盘、分享会话、接收页一起收，清掉同步来的条目 */
  private disableAll(): void {
    this.shareWanted = false;
    this.pageWanted = false;
    this.apply(this.gate.onDisabled());
    this.host.onClipDisabled();
  }
}

function str(o: Record<string, Object>, key: string): string {
  const v = o[key];
  if (typeof v !== 'string') {
    throw new RpcError(ERR_BAD_ARGS, '缺少字符串参数 ' + key);
  }
  return v as string;
}

function num(o: Record<string, Object>, key: string): number {
  const v = o[key];
  if (typeof v !== 'number') {
    throw new RpcError(ERR_BAD_ARGS, '缺少数字参数 ' + key);
  }
  return v as number;
}
