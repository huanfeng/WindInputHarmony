// 输入法进程侧的 RPC 服务端：订阅设置 App 的请求、在唯一的核心与输入法沙箱上执行、分片回应答。
// 安卓无对应文件（安卓设置页与服务同进程直调核心，见 settings/CoreAccess.kt）；协议见 RpcProtocol，
// 方法表见 RpcMethods 与 docs/ipc.md。
//
// 生命周期跟 ImeController：onCreate 里 start()、onDestroy 里 stop()。核心未就绪时请求先等
// （DeferredSession.whenReady，最多 READY_WAIT_MS），过时回 not_ready「输入法正在准备词库」。
//
// 数据同步句柄（WindSync）也在这里：与核心同在输入法进程（核心数据与 sync/ 状态目录都在本进程沙箱），
// 第一次 `sync.*` 或键盘弹出（kickSync）时建，对应安卓 core/SyncHub.kt 的平台部分（设备名、型号、设置文件判断）。
import { BusinessError, commonEventManager, deviceInfo, settings } from '@kit.BasicServicesKit';
import { fileIo as fs, ReadOptions } from '@kit.CoreFileKit';
import { process, util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import type { ClipEvent, EngineCommand, WindCore } from 'libwind_harmony.so';
import { WindSync } from 'libwind_harmony.so';
import { DataDirs } from '../core/DataDirs';
import { DeferredSession, mayBuildDict } from '../core/DeferredSession';
import { KeyDropStats } from '../core/KeyDropStats';
import { collectExtraSections, DiagPair } from '../settings/Diagnostics';
import { SYNC_SETTINGS_FILE, SyncDeviceNaming, syncDeviceNaming } from '../settings/sync/SyncHub';
import { SharePeer, ShareResult, ShareSent } from '../settings/sync/ShareModel';
import { ReceiveStore } from '../core/ReceiveStore';
import { LinkEvent, LinkHandle, LinkHost, LinkHub } from './LinkHub';
import { LinkPlatformIo } from './LinkPlatformIo';
import { SyncHandleLike, SyncRpcHost } from './SyncRpc';
import {
  ERR_UNAVAILABLE, EVENT_REQUEST, EVENT_RESPONSE, PUBLISH_TIMEOUT_MS, RPC_BUNDLE, RpcError, RpcServerCore,
  sendWithTimeout,
} from './RpcProtocol';
import { DATA_GROUP_ID, LINK_OUT_DIR, ROOT_GROUP, ROOT_RECEIVE } from './RpcMethods';
import {
  FileEntry, FileStat, ImeStatus, readyWithin, ROOT_DATA, ROOT_LOCAL, ROOT_MOBILE, ROOT_TMP, ROOT_USER,
  RpcDispatcher, RpcFileSystem, RpcHost,
} from './RpcMethods';

const DOMAIN = 0x0057;
const TAG = 'WindRpc';
/** 核心未就绪时请求最多等多久（首装拷数据 + 编词库要几秒）；客户端默认超时比它长 */
const READY_WAIT_MS = 8000;

function statOrNull(path: string): fs.Stat | null {
  try {
    return fs.statSync(path);
  } catch (e) {
    return null;
  }
}

/** 毫秒 mtime（有纳秒字段时用它，同 PlatformIo） */
function mtimeOf(st: fs.Stat): number {
  const ns = st.mtimeNs;
  return ns !== undefined && ns > 0 ? Math.floor(Number(ns) / 1000000) : st.mtime * 1000;
}

function parentOf(path: string): string {
  const i = path.lastIndexOf('/');
  return i > 0 ? path.substring(0, i) : path;
}

function ensureDir(path: string): void {
  if (!fs.accessSync(path)) {
    fs.mkdirSync(path, true);
  }
}

/** 输入法沙箱的文件操作（fileIo 同步接口：设置页的文件都不大，大文件由客户端分段） */
class FsRpcFileSystem implements RpcFileSystem {
  private b64: util.Base64Helper = new util.Base64Helper();

  stat(path: string): FileStat {
    const st = statOrNull(path);
    if (st === null) {
      return new FileStat(false, false, 0, 0);
    }
    return new FileStat(true, st.isDirectory(), st.size, mtimeOf(st));
  }

  readText(path: string): string {
    return fs.readTextSync(path);
  }

  writeText(path: string, text: string): void {
    ensureDir(parentOf(path));
    // 先写临时文件再改名：输入法进程同时在读这个文件（键盘弹出时读 keyboard.toml）也不会读到半截
    const tmp = path + '.rpc-tmp';
    const file = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(file.fd, text);
    } finally {
      fs.closeSync(file);
    }
    fs.renameSync(tmp, path);
  }

  readBase64(path: string, offset: number, length: number): string {
    const st = statOrNull(path);
    if (st === null || !st.isFile() || offset >= st.size) {
      return '';
    }
    const n = Math.min(length, st.size - offset);
    const buf = new ArrayBuffer(n);
    const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
    try {
      const opts: ReadOptions = { offset: offset, length: n };
      const got = fs.readSync(file.fd, buf, opts);
      return this.b64.encodeToStringSync(new Uint8Array(buf, 0, got));
    } finally {
      fs.closeSync(file);
    }
  }

  writeBase64(path: string, base64: string, append: boolean): void {
    ensureDir(parentOf(path));
    const bytes = this.b64.decodeSync(base64);
    const mode = fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | (append ? fs.OpenMode.APPEND : fs.OpenMode.TRUNC);
    const file = fs.openSync(path, mode);
    try {
      fs.writeSync(file.fd, bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
    } finally {
      fs.closeSync(file);
    }
  }

  list(dir: string): FileEntry[] {
    const out: FileEntry[] = [];
    for (const name of fs.listFileSync(dir)) {
      const st = statOrNull(dir + '/' + name);
      if (st !== null) {
        out.push(new FileEntry(name, st.isDirectory(), st.size, mtimeOf(st)));
      }
    }
    return out;
  }

  remove(path: string): boolean {
    const st = statOrNull(path);
    if (st === null) {
      return false;
    }
    if (st.isDirectory()) {
      fs.rmdirSync(path);
    } else {
      fs.unlinkSync(path);
    }
    return true;
  }
}

/**
 * 传给 WindSync 的设备命名（安卓 SyncHub.get）：系统设置里的设备名（用户在「关于本机」改的名字），取不到时用
 * 市场名（安卓 Settings.Global.DEVICE_NAME 取不到时传空串，核心退回型号；鸿蒙的市场名就是用户认得的机型名）；
 * 型号为厂商 + 型号。
 */
function deviceNaming(context: common.Context): SyncDeviceNaming {
  let name = '';
  try {
    name = settings.getValueSync(context, settings.general.DEVICE_NAME, '');
  } catch (e) {
    name = '';
  }
  if (name.trim().length === 0) {
    name = deviceInfo.marketName ?? '';
  }
  return syncDeviceNaming(name, deviceInfo.manufacture ?? '', deviceInfo.productModel ?? '',
    deviceInfo.deviceType ?? '');
}

/** 绑定层 WindSync → SyncRpc / LinkHub 的句柄接口（ArkTS 不认结构类型，显式包一层） */
class WindSyncHandle implements SyncHandleLike, LinkHandle {
  private h: WindSync;

  constructor(h: WindSync) {
    this.h = h;
  }

  getSettings(): string {
    return this.h.getSettings();
  }

  setSettings(json: string): string {
    return this.h.setSettings(json);
  }

  status(): string {
    return this.h.status();
  }

  commandAsync(op: string, argsJson: string): Promise<string> {
    return this.h.commandAsync(op, argsJson);
  }

  syncIfDue(minIntervalSecs: number): boolean {
    return this.h.syncIfDue(minIntervalSecs);
  }

  shutdown(): void {
    this.h.shutdown();
  }

  setClipListener(listener: (event: LinkEvent) => void): void {
    this.h.setClipListener((ev: ClipEvent): void => listener(ev));
  }

  clipReply(ask: number, ok: boolean): void {
    this.h.clipReply(ask, ok);
  }

  clipStart(): void {
    this.h.clipStart();
  }

  clipStop(): void {
    this.h.clipStop();
  }

  clipShareSessionStart(): void {
    this.h.clipShareSessionStart();
  }

  clipShareSessionEnd(): void {
    this.h.clipShareSessionEnd();
  }

  clipSharePeers(): SharePeer[] {
    return this.h.clipSharePeers();
  }

  clipSharePending(): Promise<number> {
    return this.h.clipSharePending();
  }

  clipSendText(key: string, text: string): Promise<ShareResult> {
    return this.h.clipSendText(key, text);
  }

  clipSendImage(key: string, path: string): Promise<ShareResult> {
    return this.h.clipSendImage(key, path);
  }

  clipSendFile(key: string, path: string, name: string): Promise<ShareSent> {
    return this.h.clipSendFile(key, path, name);
  }

  transferAccept(id: string): Promise<void> {
    return this.h.transferAccept(id);
  }

  transferReject(id: string): Promise<void> {
    return this.h.transferReject(id);
  }

  transferCancel(id: string): Promise<void> {
    return this.h.transferCancel(id);
  }

  onLocalCopy(text: string, excluded: boolean): void {
    this.h.onLocalCopy(text, excluded);
  }

  onLocalImageCopy(png: Uint8Array): void {
    this.h.onLocalImageCopy(png);
  }

  fetchImage(id: string): Promise<void> {
    return this.h.fetchImage(id);
  }
}

class ImeRpcHost implements RpcHost {
  private session: DeferredSession;
  /** 数据同步句柄的持有者（RpcServer 建好后注入） */
  sync: SyncRpcHost | null = null;
  /** 设备互联（同上） */
  link: LinkHub | null = null;
  private roots: Map<string, string> = new Map<string, string>();
  private startedAt: number = Date.now();
  handledCount: () => number = (): number => 0;
  badFrameCount: () => number = (): number => 0;

  constructor(session: DeferredSession, dirs: DataDirs, filesDir: string) {
    this.session = session;
    this.roots.set(ROOT_USER, dirs.userRoot);
    this.roots.set(ROOT_MOBILE, dirs.userRoot + '/mobile');
    this.roots.set(ROOT_LOCAL, dirs.localRoot);
    this.roots.set(ROOT_DATA, dirs.dataDir);
    this.roots.set(ROOT_TMP, filesDir + '/rpc-tmp');
    this.roots.set(ROOT_RECEIVE, filesDir + '/' + ReceiveStore.PRIVATE_DIR_NAME);
  }

  /** 共享目录（dataGroupIds，签名 profile 带 data-group-ids 时才有）：两进程都能直接读写 */
  setGroupDir(dir: string): void {
    this.roots.set(ROOT_GROUP, dir);
  }

  rootPath(root: string): string | null {
    const p = this.roots.get(root);
    return p === undefined ? null : p;
  }

  whenCoreReady(): Promise<void> {
    return readyWithin(this.session.whenReady(), READY_WAIT_MS);
  }

  withCore(what: string, work: (core: WindCore) => Object | null | Promise<Object | null>,
    heavy: boolean): Promise<Object | null> {
    return this.session.submit<Object | null>(what, work, heavy);
  }

  runCommand(cmd: EngineCommand): Promise<boolean> {
    // 可能现编词库的命令进工作线程、期间算「忙」：按键直通，做完中枢 onBusyChanged 重读方案与状态
    const heavy = mayBuildDict(cmd);
    return this.session.submit<boolean>('rpc runCommand(' + cmd.kind + ')',
      (c: WindCore): boolean | Promise<boolean> => heavy ? c.runCommandAsync(cmd) : c.runCommand(cmd), heavy);
  }

  status(): ImeStatus {
    return new ImeStatus(process.pid, this.session.ready, this.session.busy, Date.now() - this.startedAt,
      this.handledCount(), this.badFrameCount(), this.roots.has(ROOT_GROUP));
  }

  diagnostics(): string {
    const lines: string[] = [];
    lines.push('输入法进程：pid ' + process.pid + '，已运行 ' + Math.round((Date.now() - this.startedAt) / 1000) + ' 秒');
    lines.push('核心：' + (this.session.ready ? (this.session.busy ? '忙（后台命令进行中）' : '就绪') : '未就绪'));
    lines.push('');
    lines.push('== 丢键统计 ==');
    lines.push(KeyDropStats.global.summary());
    const extra: DiagPair[] = collectExtraSections();
    for (const p of extra) {
      lines.push('');
      lines.push('== ' + p.first + ' ==');
      lines.push(p.second);
    }
    return lines.join('\n');
  }

  syncCall(op: string, args: Object[]): Promise<Object | null> {
    const sync = this.sync;
    if (sync === null) {
      return Promise.reject(new RpcError(ERR_UNAVAILABLE, '数据同步不可用：' + op));
    }
    return sync.call(op, args);
  }

  linkCall(op: string, args: Record<string, Object>, file: string): Promise<Object | null> {
    const link = this.link;
    if (link === null) {
      return Promise.reject(new RpcError(ERR_UNAVAILABLE, '设备互联不可用：' + op));
    }
    return link.call(op, args, file);
  }
}

export class RpcServer {
  private core: RpcServerCore;
  private host: ImeRpcHost;
  private subscriber: commonEventManager.CommonEventSubscriber | null = null;
  private stopped: boolean = false;

  private context: common.Context;
  private sync: SyncRpcHost;
  private syncSettingsPath: string;
  private linkIo: LinkPlatformIo;
  /** 设备互联：剪贴板同步、发送到、互传文件 */
  readonly link: LinkHub;

  constructor(session: DeferredSession, dirs: DataDirs, filesDir: string, context: common.Context,
    linkHost: LinkHost) {
    this.context = context;
    this.host = new ImeRpcHost(session, dirs, filesDir);
    this.syncSettingsPath = dirs.localRoot + '/' + SYNC_SETTINGS_FILE;
    const recvDir = filesDir + '/' + ReceiveStore.PRIVATE_DIR_NAME;
    this.linkIo = new LinkPlatformIo(context, recvDir, this.syncSettingsPath);
    // 同步句柄：等核心就绪后在会话上建（保序），状态目录 = 核心的 localRoot（同安卓 SyncHub）
    this.sync = new SyncRpcHost((): Promise<SyncHandleLike> => this.host.whenCoreReady()
      .then((): Promise<Object | null> => session.submit<Object | null>('sync handle', (c: WindCore): Object => {
        const n = deviceNaming(context);
        return new WindSyncHandle(new WindSync(c, dirs.userRoot, dirs.localRoot, n.name, n.model, n.desktop,
          recvDir));
      }, false))
      .then((h: Object | null): SyncHandleLike => h as WindSyncHandle));
    this.host.sync = this.sync;
    this.link = new LinkHub((): Promise<LinkHandle> => this.sync.get()
      .then((h: SyncHandleLike): LinkHandle => h as WindSyncHandle),
      (): LinkHandle | null => this.sync.current() as WindSyncHandle | null, this.linkIo, linkHost);
    this.host.link = this.link;
    const dispatcher = new RpcDispatcher(this.host, new FsRpcFileSystem());
    this.core = new RpcServerCore((frame: string): Promise<void> => this.publish(frame),
      (method: string, argsJson: string): Promise<string> => dispatcher.handle(method, argsJson));
    this.host.handledCount = (): number => this.core.handled;
    this.host.badFrameCount = (): number => this.core.badFrames;
    this.core.onSendError = (e: Error): void => {
      hilog.warn(DOMAIN, TAG, '应答发送失败：%{public}s', e.message);
    };
  }

  private publish(frame: string): Promise<void> {
    return sendWithTimeout(this.publishOnce(frame), PUBLISH_TIMEOUT_MS);
  }

  private publishOnce(frame: string): Promise<void> {
    return new Promise<void>((resolve: () => void, reject: (e: Error) => void): void => {
      const data: commonEventManager.CommonEventPublishData = { bundleName: RPC_BUNDLE, data: frame };
      commonEventManager.publish(EVENT_RESPONSE, data, (err: BusinessError): void => {
        if (err !== undefined && err !== null && err.code) {
          reject(new Error('publish ' + err.code + ' ' + err.message));
        } else {
          resolve();
        }
      });
    });
  }

  start(): void {
    this.linkIo.cleanStale(this.link.pendingFiles(), [this.context.filesDir + '/rpc-tmp/' + LINK_OUT_DIR]);
    this.context.getGroupDir(DATA_GROUP_ID).then((dir: string): void => {
      if (dir !== undefined && dir !== null && dir.length > 0) {
        this.host.setGroupDir(dir);
        this.linkIo.groupDir = dir;
        this.linkIo.cleanStale(this.link.pendingFiles(), [dir + '/' + LINK_OUT_DIR]);
        hilog.info(DOMAIN, TAG, '共享目录：%{public}s', dir);
      }
    }).catch((e: BusinessError): void => {
      hilog.info(DOMAIN, TAG, '无共享目录：%{public}s', e.message);
    });
    const info: commonEventManager.CommonEventSubscribeInfo = {
      events: [EVENT_REQUEST],
      publisherBundleName: RPC_BUNDLE,
    };
    commonEventManager.createSubscriber(info).then((sub: commonEventManager.CommonEventSubscriber): void => {
      if (this.stopped) {
        return;
      }
      this.subscriber = sub;
      commonEventManager.subscribe(sub, (err: BusinessError, ev: commonEventManager.CommonEventData): void => {
        if (err !== undefined && err !== null && err.code) {
          hilog.warn(DOMAIN, TAG, '收请求出错：%{public}d %{public}s', err.code, err.message);
          return;
        }
        if (ev.data !== undefined) {
          this.core.onFrame(ev.data);
        }
      });
      hilog.info(DOMAIN, TAG, 'RPC 服务端已订阅');
    }).catch((e: BusinessError): void => {
      hilog.error(DOMAIN, TAG, '订阅 RPC 请求失败：%{public}s', e.message);
    });
  }

  /**
   * 键盘弹出时调（安卓 WindInputImeService.onStartInputView → SyncHub.syncIfDue）：距上次满同步间隔就起一轮。
   * 不阻塞、失败不影响输入；从没配置过同步的用户（没有 sync/settings.toml）不建句柄
   */
  kickSync(): void {
    this.sync.kick((): boolean => {
      try {
        return fs.accessSync(this.syncSettingsPath);
      } catch (e) {
        return false;
      }
    });
  }

  stop(): void {
    this.stopped = true;
    this.link.destroy();
    this.sync.shutdown();
    const sub = this.subscriber;
    this.subscriber = null;
    if (sub !== null) {
      commonEventManager.unsubscribe(sub, (err: BusinessError): void => {
        if (err !== undefined && err !== null && err.code) {
          hilog.warn(DOMAIN, TAG, '退订失败：%{public}s', err.message);
        }
      });
    }
  }
}
