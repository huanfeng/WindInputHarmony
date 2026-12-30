// LinkHub 的平台落地：网络与亮灭屏监听、通知、收到文件的登记、残留清理（安卓 core/SyncHub.kt、TransferNotify.kt、
// ReceiveStore.kt 里碰系统的部分）。都在输入法进程里跑。
import { bundleManager, common, abilityAccessCtrl, Permissions, wantAgent, WantAgent } from '@kit.AbilityKit';
import { commonEventManager, BusinessError, power, systemDateTime } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { inputMethodEngine } from '@kit.IMEKit';
import { connection } from '@kit.NetworkKit';
import { notificationManager } from '@kit.NotificationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ClipGate, ClipNet, ClipTransport } from '../core/ClipGate';
import { NotifyGate } from '../core/NotifyGate';
import { ReceiveStore } from '../core/ReceiveStore';
import { TransferItem } from '../core/TransferBoard';
import { TransferPolicy } from '../core/TransferPolicy';
import { StaleDirFs, TransferTemp } from '../core/TransferTemp';
import { javaStringHashCode } from '../service/JavaHash';
import { LinkPlatform, LinkStatus, ReceivedFile } from './LinkHub';
import { LINK_OUT_DIR } from './RpcMethods';
import { RPC_BUNDLE } from './RpcProtocol';

const DOMAIN = 0x0057;
const TAG = 'WindLink';
/** 收到未保存的文件的登记，放 filesDir 下 */
const RECEIVED_FILE = 'received.json';
const READ_PASTEBOARD: Permissions = 'ohos.permission.READ_PASTEBOARD';

/** 点通知打开设置的「互传记录」（EntryAbility 认的直达参数） */
export const TRANSFERS_PAGE = 'sync';
export const TRANSFERS_SUB = '互传记录';

/** 能不能直接读系统剪贴板：由用户在设置里允许，没允许时只能经粘贴控件读 */
export function canReadClipboard(): boolean {
  try {
    const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
    return abilityAccessCtrl.createAtManager().checkAccessTokenSync(info.appInfo.accessTokenId, READ_PASTEBOARD) ===
      abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
  } catch (e) {
    return false;
  }
}

function transportOf(t: connection.NetBearType): ClipTransport {
  switch (t) {
    case connection.NetBearType.BEARER_WIFI:
      return ClipTransport.WIFI;
    case connection.NetBearType.BEARER_ETHERNET:
      return ClipTransport.ETHERNET;
    case connection.NetBearType.BEARER_CELLULAR:
      return ClipTransport.CELLULAR;
    case connection.NetBearType.BEARER_VPN:
      return ClipTransport.VPN;
    default:
      return ClipTransport.OTHER;
  }
}

class FsStaleDir implements StaleDirFs {
  list(dir: string): string[] {
    try {
      return fs.accessSync(dir) ? fs.listFileSync(dir) : [];
    } catch (e) {
      return [];
    }
  }

  isFile(path: string): boolean {
    try {
      return fs.lstatSync(path).isFile();
    } catch (e) {
      return false;
    }
  }

  lastModified(path: string): number {
    try {
      return fs.statSync(path).mtime * 1000;
    } catch (e) {
      return 0;
    }
  }

  remove(path: string): boolean {
    try {
      fs.unlinkSync(path);
      return true;
    } catch (e) {
      return false;
    }
  }
}

/** 登记着的文件不算残留 */
class KeepingDir extends FsStaleDir {
  private keep: string[];

  constructor(keep: string[]) {
    super();
    this.keep = keep;
  }

  list(dir: string): string[] {
    return super.list(dir).filter((n: string): boolean => !this.keep.includes(n));
  }
}

export class LinkPlatformIo implements LinkPlatform {
  private context: common.Context;
  private recvDir: string;
  private settingsPath: string;
  /** 共享目录（RpcServer 查到后填）；没有为空串 */
  groupDir: string = '';
  private net: connection.NetConnection | null = null;
  private screen: commonEventManager.CommonEventSubscriber | null = null;
  /** 监听的批次：异步建好订阅时已经撤了就不再用 */
  private watchSeq: number = 0;

  constructor(context: common.Context, recvDir: string, settingsPath: string) {
    this.context = context;
    this.recvDir = recvDir;
    this.settingsPath = settingsPath;
  }

  uptimeMs(): number {
    return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP);
  }

  nowMs(): number {
    return Date.now();
  }

  setTimer(fn: () => void, ms: number): number {
    return setTimeout(fn, ms);
  }

  clearTimer(id: number): void {
    clearTimeout(id);
  }

  settingsExists(): boolean {
    return this.fileExists(this.settingsPath);
  }

  interactive(): boolean {
    try {
      return power.isActive();
    } catch (e) {
      return true;
    }
  }

  // ── 网络 ──

  /** 看不到本机开的热点（系统不给应用网卡列表），开着热点时会判成没有局域网 */
  async queryNet(): Promise<ClipNet> {
    try {
      const nets = connection.getAllNetsSync().map((h: connection.NetHandle): ClipTransport[] =>
        connection.getNetCapabilitiesSync(h).bearerTypes.map((t: connection.NetBearType): ClipTransport =>
          transportOf(t)));
      return ClipGate.netOf(nets);
    } catch (e) {
      this.log('network query failed: ' + (e as Error).message);
      return ClipNet.UNKNOWN;
    }
  }

  watch(onNet: (net: ClipNet) => void, onScreen: (on: boolean) => void): void {
    this.unwatch();
    const seq = this.watchSeq;
    const requery = (): void => {
      this.queryNet().then((net: ClipNet): void => {
        if (seq === this.watchSeq) {
          onNet(net);
        }
      });
    };
    try {
      // 不带条件只跟默认网络：插拔 Wi-Fi 都会动到它，变了就整个重查
      const net = connection.createNetConnection();
      net.on('netCapabilitiesChange', (_i: connection.NetCapabilityInfo): void => requery());
      net.on('netLost', (_h: connection.NetHandle): void => requery());
      net.on('netUnavailable', (): void => requery());
      net.register((err: BusinessError): void => {
        if (err !== undefined && err !== null && err.code) {
          this.log('network callback failed: ' + err.code);
        }
      });
      this.net = net;
    } catch (e) {
      this.log('network callback failed: ' + (e as Error).message);
    }
    const events = [commonEventManager.Support.COMMON_EVENT_SCREEN_OFF, commonEventManager.Support.COMMON_EVENT_SCREEN_ON];
    commonEventManager.createSubscriber({ events: events }).then((sub: commonEventManager.CommonEventSubscriber): void => {
      if (seq !== this.watchSeq) {
        return;
      }
      this.screen = sub;
      commonEventManager.subscribe(sub, (err: BusinessError, ev: commonEventManager.CommonEventData): void => {
        if (seq === this.watchSeq && !(err !== undefined && err !== null && err.code)) {
          onScreen(ev.event === commonEventManager.Support.COMMON_EVENT_SCREEN_ON);
        }
      });
    }).catch((e: BusinessError): void => this.log('screen subscribe failed: ' + e.message));
  }

  unwatch(): void {
    this.watchSeq++;
    const net = this.net;
    this.net = null;
    if (net !== null) {
      net.unregister((_e: BusinessError): void => {
      });
    }
    const sub = this.screen;
    this.screen = null;
    if (sub !== null) {
      commonEventManager.unsubscribe(sub, (_e: BusinessError): void => {
      });
    }
  }

  // ── 文件 ──

  receiveDir(): string {
    return this.recvDir;
  }

  fileExists(path: string): boolean {
    try {
      return fs.accessSync(path);
    } catch (e) {
      return false;
    }
  }

  removeFile(path: string): void {
    new FsStaleDir().remove(path);
  }

  async exportShared(path: string): Promise<string | null> {
    if (this.groupDir.length === 0) {
      return null;
    }
    const rel = LINK_OUT_DIR + '/' + path.substring(path.lastIndexOf('/') + 1);
    const dir = this.groupDir + '/' + LINK_OUT_DIR;
    try {
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir, true);
      }
      await fs.copyFile(path, this.groupDir + '/' + rel);
      return rel;
    } catch (e) {
      // 基础访问模式下输入法对共享目录只读：返回 null，设置页改走分片下载
      this.log('export to group failed: ' + (e as BusinessError).code);
      new FsStaleDir().remove(this.groupDir + '/' + rel);
      return null;
    }
  }

  private receivedPath(): string {
    return this.context.filesDir + '/' + RECEIVED_FILE;
  }

  loadReceived(): string | null {
    try {
      return this.fileExists(this.receivedPath()) ? fs.readTextSync(this.receivedPath()) : null;
    } catch (e) {
      return null;
    }
  }

  saveReceived(text: string): void {
    // 先写临时文件再改名：写到一半被杀不会丢掉登记
    const tmp = this.receivedPath() + '.tmp';
    const f = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(f.fd, text);
    } finally {
      fs.closeSync(f);
    }
    fs.renameSync(tmp, this.receivedPath());
  }

  /** 清掉没写完的、没登记的收件残留（keep 是登记着的文件名）与没发出去的暂存 */
  cleanStale(keep: string[], outDirs: string[]): void {
    const now = Date.now();
    ReceiveStore.cleanStale(this.recvDir, now, new KeepingDir(keep));
    for (const d of outDirs) {
      TransferTemp.cleanStale(d, now, new FsStaleDir());
    }
  }

  // ── 通知 ──

  async notifyPending(item: TransferItem): Promise<boolean> {
    const peer = item.peer.trim().length > 0 ? item.peer : '对方设备';
    const text = item.name + '（' + TransferPolicy.sizeText(item.size) + '）' +
      (item.risky ? '，可能是可执行文件，请确认来源' : '');
    return this.publish(TransferPolicy.pendingNotificationId(item.id), peer + ' 要发送文件', text, item.expiresAtMs);
  }

  async notifyReceived(f: ReceivedFile): Promise<boolean> {
    const from = f.from.trim().length > 0 ? f.from : '对方设备';
    return this.publish(javaStringHashCode(f.id), '已收到 ' + f.name, '来自 ' + from + '，点此保存', 0);
  }

  cancelPending(id: string): void {
    this.cancel(TransferPolicy.pendingNotificationId(id));
  }

  cancelReceived(id: string): void {
    this.cancel(javaStringHashCode(id));
  }

  private cancel(id: number): void {
    notificationManager.cancel(id).catch((_e: BusinessError): void => {
      // 没发过或已被划掉
    });
  }

  private async publish(id: number, title: string, text: string, expiresAtMs: number): Promise<boolean> {
    try {
      if (!NotifyGate.allowed(notificationManager.isNotificationEnabledSync())) {
        return false;
      }
      const params: Record<string, Object> = {};
      params['settings_page'] = TRANSFERS_PAGE;
      params['settings_sub'] = TRANSFERS_SUB;
      const agent: WantAgent = await wantAgent.getWantAgent({
        wants: [{ bundleName: RPC_BUNDLE, abilityName: 'EntryAbility', parameters: params }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: id,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG],
      });
      const req: notificationManager.NotificationRequest = {
        id: id,
        notificationSlotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: { title: title, text: text },
        },
        wantAgent: agent,
        tapDismissed: true,
      };
      if (expiresAtMs > 0) {
        req.autoDeletedTime = expiresAtMs;
      }
      await notificationManager.publish(req);
      return true;
    } catch (e) {
      this.log('notify failed: ' + (e as Error).message);
      return false;
    }
  }

  // ── 现状 ──

  status(): LinkStatus {
    let basic = false;
    try {
      basic = inputMethodEngine.getInputMethodAbility().getSecurityMode() === inputMethodEngine.SecurityMode.BASIC;
    } catch (e) {
      // 查不出来不误报受限
    }
    const st: LinkStatus = { basicMode: basic, groupDir: this.groupDir.length > 0, readClipboard: canReadClipboard() };
    return st;
  }

  log(text: string): void {
    hilog.info(DOMAIN, TAG, '%{public}s', text);
  }
}
