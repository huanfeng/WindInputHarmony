// 分享页的平台落地：ShareHub 经 RPC 找输入法进程里的引擎，ShareIO 读分享来的文件与图片。
// 流程与文案在纯逻辑 settings/sync/ShareModel。
import { common } from '@kit.AbilityKit';
import { systemDateTime } from '@kit.BasicServicesKit';
import { fileIo as fs, fileUri, statfs } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { ShareReason } from '../core/ClipGate';
import { TransferItem } from '../core/TransferBoard';
import { TransferTemp } from '../core/TransferTemp';
import { ImeProcessState, RpcClient } from '../ipc/RpcClient';
import { RPC_BUNDLE } from '../ipc/RpcProtocol';
import { LinkClient, LinkUpload } from '../settings/LinkClient';
import { ShareItem } from '../settings/sync/ShareInput';
import {
  ShareContent, ShareFile, ShareHub, ShareImageSize, ShareIO, ShareMeta, ShareModel, ShareOpened, SharePeer,
  ShareResult, ShareSent, ShareSource, ShareTemp,
} from '../settings/sync/ShareModel';
import { parseForm, SyncClip } from '../settings/sync/SyncModel';

const READ_CHUNK = 256 * 1024;
/** 盯着自己发出的那份：多久查一次 */
const WATCH_MS = 500;
/** 搬文件久了给会话续租 */
const RENEW_MS = 60000;
const NOT_CURRENT = '清风不是当前输入法，发送要用到它，请先切换到清风';

class TextArgs {
  key: string;
  text: string;

  constructor(key: string, text: string) {
    this.key = key;
    this.text = text;
  }
}

class FileArgs {
  key: string;
  peer: string;
  root: string;
  path: string;
  name: string;
  size: number;

  constructor(key: string, peer: string, up: LinkUpload, name: string, size: number) {
    this.key = key;
    this.peer = peer;
    this.root = up.root;
    this.path = up.path;
    this.name = name;
    this.size = size;
  }
}

class LinkShareHub implements ShareHub {
  private ctx: common.Context;
  private link: LinkClient = new LinkClient();
  private sending: boolean = false;
  private observers: Set<() => void> = new Set<() => void>();
  private timer: number = -1;
  private watched: string = '';
  private last: TransferItem | null = null;
  /** 会话没就绪、没发出去的那份：重发时不必再搬一遍 */
  private staged: LinkUpload | null = null;
  private stagedFd: number = -1;
  stopped: boolean = false;

  constructor(ctx: common.Context) {
    this.ctx = ctx;
  }

  sessionStart(): void {
    this.link.call<Object | null>('shareStart').catch((): null => null);
  }

  sessionEnd(): void {
    this.link.call<Object | null>('shareEnd').catch((): null => null);
  }

  busy(): boolean {
    return this.sending;
  }

  peers(): Promise<SharePeer[]> {
    return this.link.call<SharePeer[]>('peers');
  }

  status(): Promise<ShareReason> {
    return this.link.call<ShareReason>('shareStatus');
  }

  ready(): Promise<boolean> {
    return this.link.call<boolean>('shareReady');
  }

  async sendTo(peerKey: string, what: ShareContent): Promise<ShareResult | null> {
    this.sending = true;
    try {
      if (what.image === null) {
        return await this.link.call<ShareResult | null>('sendText', new TextArgs(peerKey, what.text));
      }
      const up = await this.link.uploadBytes(what.image);
      return await this.link.call<ShareResult | null>('sendImage', new FileArgs(peerKey, '', up, '', 0));
    } finally {
      this.sending = false;
    }
  }

  async sendFile(peerKey: string, peerName: string, file: ShareFile): Promise<ShareSent | null> {
    this.sending = true;
    let closing = true;
    try {
      let up = this.stagedFd === file.fd ? this.staged : null;
      if (up === null) {
        let renewed = Date.now();
        up = await this.link.uploadFd(this.ctx, file.fd, file.size, (_done: number): boolean => {
          if (Date.now() - renewed > RENEW_MS) {
            renewed = Date.now();
            this.sessionStart();
          }
          return !this.stopped;
        });
      }
      if (up === null) {
        const broken: ShareSent = { id: '', result: { kind: 'failed', limit: 0 } };
        return broken;
      }
      const r = await this.link.call<ShareSent | null>('sendFile',
        new FileArgs(peerKey, peerName, up, file.name, file.size));
      this.staged = r === null ? up : null;
      this.stagedFd = r === null ? file.fd : -1;
      closing = r !== null;
      if (r !== null) {
        this.watched = r.id;
        this.last = null;
      }
      return r;
    } finally {
      this.sending = false;
      if (closing) {
        fdClose(file.fd);
      }
    }
  }

  async clipSettings(): Promise<SyncClip> {
    return parseForm(JSON.parse(await RpcClient.get().call('sync.getSettings', '[]')) as string).clip;
  }

  // 设置进程收不到推送：有人盯着时定时问
  observeTransfers(cb: () => void): void {
    this.observers.add(cb);
    if (this.timer < 0) {
      this.poll();
    }
  }

  unobserveTransfers(cb: () => void): void {
    this.observers.delete(cb);
  }

  private poll(): void {
    this.timer = setTimeout(async (): Promise<void> => {
      this.timer = -1;
      if (this.observers.size === 0 || this.watched.length === 0) {
        return;
      }
      try {
        this.last = await this.link.transfer(this.watched);
      } catch (e) {
        // 下一轮再问
      }
      Array.from(this.observers).forEach((cb: () => void): void => cb());
      if (this.observers.size > 0 && this.timer < 0) {
        this.poll();
      }
    }, WATCH_MS);
  }

  getTransfer(id: string): TransferItem | null {
    return this.last !== null && this.last.id === id ? this.last : null;
  }

  cancelTransfer(id: string): Promise<string | null> {
    return this.link.op('cancel', id);
  }
}

/** ArkTS 的 File 被回收时会关掉描述符：交出描述符期间留着引用 */
const openFiles: Map<number, fs.File> = new Map<number, fs.File>();

function fdOpen(path: string, mode: number): number {
  const f = fs.openSync(path, mode);
  openFiles.set(f.fd, f);
  return f.fd;
}

function fdClose(fd: number): void {
  const f = openFiles.get(fd);
  openFiles.delete(fd);
  if (f !== undefined) {
    fs.closeSync(f);
  }
}

class FdSource implements ShareSource {
  private fd: number;
  private buf: ArrayBuffer = new ArrayBuffer(READ_CHUNK);
  private closed: boolean = false;

  constructor(fd: number) {
    this.fd = fd;
  }

  async read(): Promise<Uint8Array> {
    const n = await fs.read(this.fd, this.buf);
    return new Uint8Array(this.buf.slice(0, n));
  }

  close(): void {
    if (!this.closed) {
      this.closed = true;
      fdClose(this.fd);
    }
  }
}

class CacheTemp implements ShareTemp {
  private path: string;
  private fd: number;

  constructor(path: string) {
    this.path = path;
    this.fd = fdOpen(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
  }

  async write(chunk: Uint8Array): Promise<void> {
    await fs.write(this.fd, chunk.buffer.slice(chunk.byteOffset, chunk.byteOffset + chunk.byteLength));
  }

  async open(): Promise<number> {
    return fdOpen(this.path, fs.OpenMode.READ_ONLY);
  }

  remove(): void {
    if (this.fd >= 0) {
      fdClose(this.fd);
      this.fd = -1;
      fs.unlinkSync(this.path);
    }
  }
}

function bufferOf(b: Uint8Array): ArrayBuffer {
  return b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) as ArrayBuffer;
}

class PlatformShareIO implements ShareIO {
  private ctx: common.UIAbilityContext;
  toastSink: (text: string) => void = (): void => {};

  constructor(ctx: common.UIAbilityContext) {
    this.ctx = ctx;
  }

  nowMs(): number {
    return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP);
  }

  toast(text: string): void {
    this.toastSink(text);
  }

  async queryMeta(uri: string): Promise<ShareMeta> {
    const meta: ShareMeta = { name: new fileUri.FileUri(uri).name, size: null };
    const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    try {
      const st = fs.statSync(f.fd);
      meta.size = st.isFile() ? st.size : null;
    } finally {
      fs.closeSync(f);
    }
    return meta;
  }

  async openSource(uri: string): Promise<ShareSource | null> {
    return new FdSource(fdOpen(uri, fs.OpenMode.READ_ONLY));
  }

  async openFile(uri: string): Promise<ShareOpened | null> {
    const fd = fdOpen(uri, fs.OpenMode.READ_ONLY);
    const st = fs.statSync(fd);
    const o: ShareOpened = { fd: fd, size: st.size, regular: st.isFile() };
    return o;
  }

  sourceOf(fd: number): ShareSource {
    return new FdSource(fd);
  }

  closeFd(fd: number): void {
    fdClose(fd);
  }

  tempFree(): Promise<number> {
    return statfs.getFreeSize(this.ctx.cacheDir);
  }

  async createTemp(): Promise<ShareTemp> {
    const dir = this.ctx.cacheDir + '/' + TransferTemp.DIR_NAME;
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir, true);
    }
    return new CacheTemp(dir + '/' + Date.now());
  }

  async imageBounds(bytes: Uint8Array): Promise<ShareImageSize | null> {
    const src = image.createImageSource(bufferOf(bytes));
    try {
      const info = await src.getImageInfo();
      const s: ShareImageSize = { width: info.size.width, height: info.size.height };
      return s;
    } catch (e) {
      return null;
    } finally {
      src.release();
    }
  }

  async toPng(bytes: Uint8Array, sample: number): Promise<Uint8Array | null> {
    const src = image.createImageSource(bufferOf(bytes));
    const packer = image.createImagePacker();
    try {
      const info = await src.getImageInfo();
      const map = await src.createPixelMap({
        desiredSize: { width: Math.ceil(info.size.width / sample), height: Math.ceil(info.size.height / sample) },
      });
      await orient(src, map);
      const out = await packer.packToData(map, { format: 'image/png', quality: 100 });
      map.release();
      return new Uint8Array(out);
    } finally {
      packer.release();
      src.release();
    }
  }
}

/** 按拍照方向转正：PNG 不带方向信息 */
async function orient(src: image.ImageSource, map: image.PixelMap): Promise<void> {
  let o = '';
  try {
    o = await src.getImageProperty(image.PropertyKey.ORIENTATION);
  } catch (e) {
    return;
  }
  switch (o) {
    case 'Top-right':
      await map.flip(true, false);
      break;
    case 'Bottom-right':
      await map.rotate(180);
      break;
    case 'Bottom-left':
      await map.flip(false, true);
      break;
    case 'Left-top':
      await map.rotate(90);
      await map.flip(true, false);
      break;
    case 'Right-top':
      await map.rotate(90);
      break;
    case 'Right-bottom':
      await map.rotate(270);
      await map.flip(true, false);
      break;
    case 'Left-bottom':
      await map.rotate(270);
      break;
    default:
      break;
  }
}

/** 界面跟着 ui 整个换新重绘 */
@Observed
export class ObservedShare extends ShareModel {
}

export class SharePageModel {
  readonly share: ObservedShare;
  private ctx: common.UIAbilityContext;
  private hub: LinkShareHub;
  private io: PlatformShareIO;
  private shown: boolean = false;
  private connecting: boolean = false;
  /** 输入法进程起不来的原因；页面挂上回调显示 */
  onProblem: (text: string) => void = (): void => {};

  constructor(ctx: common.UIAbilityContext) {
    this.ctx = ctx;
    this.hub = new LinkShareHub(ctx);
    this.io = new PlatformShareIO(ctx);
    this.share = new ObservedShare(this.hub, this.io, RPC_BUNDLE);
  }

  setToast(sink: (text: string) => void): void {
    this.io.toastSink = sink;
  }

  init(items: ShareItem[]): void {
    this.connect().then((): void => this.share.init(items));
  }

  onShown(): void {
    this.shown = true;
    this.share.onShown();
  }

  onFocus(): void {
    this.connect();
  }

  onHidden(): void {
    this.shown = false;
    this.share.onHidden();
    RpcClient.get().releaseImeProcess();
  }

  /** 引擎在输入法进程里：保持它活着 */
  private async connect(): Promise<void> {
    if (this.connecting) {
      return;
    }
    this.connecting = true;
    try {
      const st = await RpcClient.get().ensureImeProcess(true);
      this.onProblem(st === ImeProcessState.NOT_CURRENT ? NOT_CURRENT : '');
      if (this.shown) {
        this.hub.sessionStart();
      }
    } finally {
      this.connecting = false;
    }
  }

  close(): void {
    this.ctx.terminateSelf();
  }

  dispose(): void {
    this.hub.stopped = true;
    this.share.dispose();
  }
}
