// 同步与互联页的状态持有与平台口（安卓 settings/SyncSection.kt 的 SyncHolder / SyncNav 与平台调用部分）：
// - 同步句柄：输入法进程里的 WindSync，经 RpcSyncClient（设置 App 不持核心，见 docs/ipc.md）；
// - 路由：整页登记（SlotKey.wholePage(PAGE_SYNC)），主页面 route.sub 为空，子页见 SyncNavImpl；
// - 剪贴板：@kit.BasicServicesKit pasteboard，同步密钥与配置文本只留在本机（不进跨设备剪贴板）；
// - 授权页：系统浏览器（安卓优先 Custom Tab，鸿蒙没有对应物，openLink 交给系统默认浏览器）；
// - 局域网、读剪贴板的权限、通知授权：设置进程里直接查。
//
// 与安卓的差别：安卓页面开着就一直轮询；这里应用退到后台（去浏览器授权）时暂停，回到前台立即读一次。
import { abilityAccessCtrl, ApplicationStateChangeCallback, Want } from '@kit.AbilityKit';
import { KeyboardAvoidMode } from '@kit.ArkUI';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { connection } from '@kit.NetworkKit';
import { notificationManager } from '@kit.NotificationKit';
import { jsonBool, parseJsonObject } from '../../common/Json';
import { CLIP_SENSITIVE_TAG } from '../../core/ClipboardStore';
import { NotifyGate } from '../../core/NotifyGate';
import { RpcSyncClient } from '../../ipc/RpcBackends';
import { FileEntry, ROOT_USER } from '../../ipc/RpcMethods';
import { PAGE_SYNC } from '../SettingsScreens';
import { ClipUiState } from '../sync/ClipUiState';
import { KeyUiState } from '../sync/KeyUiState';
import { Delivery } from '../sync/OAuthCallbackGate';
import { isHttpsUrl, isOAuthCallback, LocalSizes, SyncFlow } from '../sync/SyncModel';
import { SyncCaller, SyncNavPort, SyncPlatform, SyncUiState } from '../sync/SyncUiState';
import { whenImeReady } from './DictScreens';
import { DEST_NAME, Route, SettingsNav } from './SettingsNav';
import { SettingsSession, slog } from './SettingsSession';

// ───────────────────────────── 状态的持有与平台口 ─────────────────────────────

// 字段变了即重绘：@Observed 包一层纯逻辑状态。嵌套的 clip / key 变了不会通知外层，所以各组件把要用的那个
// 单独放进自己的 @State（同一个实例），不经 ui.clip / ui.key 读
@Observed
export class ObservedSyncUi extends SyncUiState {
}

@Observed
export class ObservedClipUi extends ClipUiState {
}

@Observed
export class ObservedKeyUi extends KeyUiState {
}

/** 输入法进程里的同步句柄（经 RPC）；ArkTS 不认结构类型，显式实现 SyncCaller */
class RpcSyncCaller implements SyncCaller {
  private c: RpcSyncClient = new RpcSyncClient(SettingsSession.get().rpc);

  getSettings(): Promise<string> {
    return this.c.getSettings();
  }

  setSettings(json: string): Promise<string> {
    return this.c.setSettings(json);
  }

  status(): Promise<string> {
    return this.c.status();
  }

  command(op: string, argsJson: string): Promise<string> {
    return this.c.command(op, argsJson);
  }
}

/** 同步页的路由：一级子页在 route.sub，二级子页在 route.detail（sub 是它的上级） */
class SyncNavImpl implements SyncNavPort {
  push(f: SyncFlow): void {
    const p = f.parent;
    if (p === null) {
      SettingsNav.openSub(new Route(PAGE_SYNC, null, null, ''), f.title);
    } else {
      SettingsNav.openDetail(new Route(PAGE_SYNC, p.title, null, ''), f.title);
    }
  }

  replace(f: SyncFlow): void {
    const at = SyncFlow.openFrom(f);
    SettingsSession.get().nav.replacePath({
      name: DEST_NAME,
      param: new Route(PAGE_SYNC, at.first, at.second, f.title),
    });
  }

  pop(): void {
    SettingsNav.back();
  }
}

/** 剪贴板、浏览器、确认框等平台能力；uiCtx 由当前显示的同步页组件填上 */
class SyncPlatformImpl implements SyncPlatform {
  uiCtx: UIContext | null = null;

  toast(text: string): void {
    SettingsSession.get().toast(text);
  }

  copy(label: string, text: string, sensitive: boolean): void {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      if (sensitive) {
        // 同步密钥、配置文本：只留在本机，不进跨设备剪贴板（安卓标 IS_SENSITIVE，系统预览不显示内容）
        const prop = data.getProperty();
        prop.shareOption = pasteboard.ShareOption.LOCALDEVICE;
        // 清风自己的剪贴板历史据此跳过（鸿蒙无通用敏感标记，见 ClipboardStore.CLIP_SENSITIVE_TAG）
        prop.tag = CLIP_SENSITIVE_TAG;
        data.setProperty(prop);
      }
      pasteboard.getSystemPasteboard().setDataSync(data);
    } catch (e) {
      this.toast('复制失败：' + (e as BusinessError).message);
    }
  }

  async openAuthPage(url: string): Promise<string | null> {
    // http 只为用 WIND_SYNC_API 指向本机假服务端测试时可用；正式服务端的授权页是 https
    const t = url.trim().toLowerCase();
    if (!t.startsWith('http://') && !t.startsWith('https://')) {
      return '授权页地址不是网页';
    }
    return openInBrowser(url.trim());
  }

  async localSizes(): Promise<LocalSizes> {
    const rpc = SettingsSession.get().rpc;
    const size = async (rel: string, depth: number): Promise<number> => {
      let list: FileEntry[] = [];
      try {
        list = await rpc.list(ROOT_USER, rel);
      } catch (e) {
        return 0;
      }
      let sum = 0;
      for (const f of list) {
        if (f.dir) {
          sum += depth < 8 ? await size(rel + '/' + f.name, depth + 1) : 0;
        } else {
          sum += f.size;
        }
      }
      return sum;
    };
    // 同 SyncModel.localSizes：皮肤在 themes/ 与 mobile/skins/
    return new LocalSizes(await size('schemas', 0), await size('themes', 0) + await size('mobile/skins', 0),
      await size('extensions', 0));
  }

  nowMs(): number {
    return Date.now();
  }

  confirm(title: string, text: string, confirmText: string, danger: boolean, onConfirm: () => void,
    onDismiss: () => void): void {
    const ui = this.uiCtx;
    if (ui === null) {
      onDismiss();
      return;
    }
    ui.showAlertDialog({
      title: title,
      message: text,
      autoCancel: true,
      alignment: DialogAlignment.Center,
      cancel: onDismiss,
      primaryButton: { value: '取消', action: onDismiss },
      secondaryButton: {
        value: confirmText,
        fontColor: danger ? $r('app.color.s_error') : $r('app.color.s_primary'),
        action: onConfirm,
      },
    });
  }

  /** 任一网络走 Wi-Fi 或以太网即算有局域网；查不出来当作有，由配对命令自己报错 */
  lanAvailable(): boolean {
    try {
      for (const net of connection.getAllNetsSync()) {
        const types = connection.getNetCapabilitiesSync(net).bearerTypes;
        if (types.includes(connection.NetBearType.BEARER_WIFI) ||
          types.includes(connection.NetBearType.BEARER_ETHERNET)) {
          return true;
        }
      }
      return false;
    } catch (e) {
      return true;
    }
  }

  /** 鸿蒙没有公开的组播锁接口（安卓 MulticastLock），不用也不能持有 */
  holdMulticast(on: boolean): void {
  }

  canReadClipboard(): boolean {
    const ctx = SettingsSession.get().ctx;
    if (ctx === null) {
      return false;
    }
    try {
      return abilityAccessCtrl.createAtManager()
        .checkAccessTokenSync(ctx.applicationInfo.accessTokenId, 'ohos.permission.READ_PASTEBOARD') ===
        abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
    } catch (e) {
      return false;
    }
  }
}

/** 交给系统浏览器：openLink 不行再退回 viewData；打不开返回原因 */
async function openInBrowser(url: string): Promise<string | null> {
  const ctx = SettingsSession.get().ctx;
  if (ctx === null) {
    return '设置页还没准备好';
  }
  try {
    await ctx.openLink(url, { appLinkingOnly: false });
    return null;
  } catch (e) {
    try {
      const want: Want = { action: 'ohos.want.action.viewData', entities: ['entity.system.browsable'], uri: url };
      await ctx.startAbility(want);
      return null;
    } catch (e2) {
      const m = (e2 as BusinessError).message;
      return m !== undefined && m.length > 0 ? m : '没有可用的浏览器';
    }
  }
}

/** 外部打开 https 网址（账号中心、验证码页）；别的协议一律不开 */
export function openHttps(url: string): void {
  if (!isHttpsUrl(url)) {
    return;
  }
  openInBrowser(url.trim()).then((why: string | null): void => {
    if (why !== null) {
      SettingsSession.get().toast('没有可打开网页的应用');
    }
  });
}

class AppStateWatch extends ApplicationStateChangeCallback {
  onApplicationForeground(): void {
    SyncHolder.foreground(true);
  }

  onApplicationBackground(): void {
    SyncHolder.foreground(false);
  }
}

/**
 * 同步页的界面状态跨主页面与各子页共用（安卓 SyncHolder）：第一个同步页组件出现时建、最后一个消失时丢。
 * 主页面总在子页下面（子页从主页面压栈，直达子页也先压主页面），所以实际是「进同步页建、离开同步页丢」。
 */
export class SyncHolder {
  private static ui: ObservedSyncUi | null = null;
  private static refs: number = 0;
  private static platform: SyncPlatformImpl = new SyncPlatformImpl();
  private static watch: AppStateWatch | null = null;
  private static flowSeq: number = 0;
  private static flowPages: number = 0;
  private static flowIds: Map<string, number> = new Map<string, number>();

  /** 主页面、子页用：占一个引用，消失时要 release */
  static obtain(): ObservedSyncUi {
    SyncHolder.refs++;
    return SyncHolder.current();
  }

  /** 页内的小组件、对话框用：不占引用（它们总在某个同步页之内） */
  static current(): ObservedSyncUi {
    let ui = SyncHolder.ui;
    if (ui === null) {
      ui = new ObservedSyncUi(new RpcSyncCaller(), new SyncNavImpl(), SyncHolder.platform, new ObservedClipUi(),
        new ObservedKeyUi());
      ui.attach();
      SyncHolder.ui = ui;
      SyncHolder.watchApp();
      // 去浏览器授权期间设置页在后台：别放开输入法绑定，否则进程被回收、登录丢失
      SettingsSession.get().keepBinding = (): boolean => SyncHolder.ui !== null && SyncHolder.ui.loginWaiting;
      const started = ui;
      // 页面刚打开 / 直达时连接还在进行：等连上再读，免得第一次读撞上「输入法未运行」超时
      whenImeReady().then((): void => {
        if (SyncHolder.ui === started) {
          started.startPolling();
        }
      });
    }
    return ui;
  }

  static currentClip(): ObservedClipUi {
    return SyncHolder.current().clip as ObservedClipUi;
  }

  static currentKey(): ObservedKeyUi {
    return SyncHolder.current().key as ObservedKeyUi;
  }

  /**
   * 子页组件出现：记下编号，并让页面在键盘弹起时让出高度（底部按钮栏停在键盘上沿，同安卓）。
   * 清栈重进同一子页时新页先出现、旧页后消失，靠编号认出旧页，不让它把新页的状态收掉
   */
  static enterFlow(title: string, uiCtx: UIContext): number {
    SyncHolder.flowSeq++;
    SyncHolder.flowIds.set(title, SyncHolder.flowSeq);
    SyncHolder.flowPages++;
    uiCtx.setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    return SyncHolder.flowSeq;
  }

  /** 子页组件消失：返回它是否仍是这个子页最新的那个 */
  static leaveFlow(title: string, id: number, uiCtx: UIContext): boolean {
    SyncHolder.flowPages--;
    if (SyncHolder.flowPages <= 0) {
      SyncHolder.flowPages = 0;
      uiCtx.setKeyboardAvoidMode(KeyboardAvoidMode.OFFSET);
    }
    if (SyncHolder.flowIds.get(title) !== id) {
      return false;
    }
    SyncHolder.flowIds.delete(title);
    return true;
  }

  /** 当前显示的同步页组件的 UIContext（弹确认框用） */
  static bindUi(uiCtx: UIContext): void {
    SyncHolder.platform.uiCtx = uiCtx;
  }

  static release(): void {
    SyncHolder.refs--;
    if (SyncHolder.refs > 0) {
      return;
    }
    SyncHolder.refs = 0;
    const ui = SyncHolder.ui;
    SyncHolder.ui = null;
    SettingsSession.get().keepBinding = null;
    if (ui !== null) {
      ui.dispose();
    }
  }

  /** 应用退到后台（去浏览器授权）暂停轮询，回到前台立即读一次（回跳后的登录结果就在状态里） */
  static foreground(on: boolean): void {
    const ui = SyncHolder.ui;
    if (ui === null) {
      return;
    }
    if (on) {
      ui.startPolling();
    } else {
      ui.stopPolling();
    }
  }

  private static watchApp(): void {
    const ctx = SettingsSession.get().ctx;
    if (SyncHolder.watch !== null || ctx === null) {
      return;
    }
    try {
      const w = new AppStateWatch();
      ctx.getApplicationContext().on('applicationStateChange', w);
      SyncHolder.watch = w;
    } catch (e) {
      slog('同步页：监听前后台失败 ' + (e as Error).message);
    }
  }
}

/**
 * 授权回跳（EntryAbility 收到 want.uri）：门禁放行才交给输入法进程里的核心（`login_callback`）。
 * 不是回跳返回 false（调用方照常处理这个 Want）。回跳地址带授权码，不写日志
 */
export function deliverOAuthCallback(uri: string | undefined): boolean {
  if (uri === undefined || uri.length === 0 || !isOAuthCallback(uri)) {
    return false;
  }
  const d = SyncUiState.deliverCallback(uri, new RpcSyncCaller());
  slog('授权回跳：' + (d === Delivery.DELIVER ? '转交' : d === Delivery.INTERRUPTED ? '会话已中断' : '没有等回跳的登录'));
  return true;
}

// ───────────────────────────── 通知与网络状态 ─────────────────────────────

/** 现在能不能发「收到文件」通知；查不出来当作能，不误报 */
export async function transferNotifyOk(): Promise<boolean> {
  try {
    return NotifyGate.allowed(await notificationManager.isNotificationEnabled());
  } catch (e) {
    return true;
  }
}

/** 打开文件互传时：没授权就弹系统授权框（输入法进程弹不了，在设置页申请）；完成后返回现在能不能发 */
export async function askTransferNotify(): Promise<boolean> {
  const ctx = SettingsSession.get().ctx;
  if (ctx !== null && NotifyGate.shouldAskPermission(await transferNotifyOk())) {
    try {
      await notificationManager.requestEnableNotification(ctx);
    } catch (e) {
      // 用户拒绝，或以前拒绝过、系统不再弹框：卡里的「通知已关闭」行可去系统设置打开
      slog('同步页：申请通知授权未成 ' + (e as BusinessError).code);
    }
  }
  return transferNotifyOk();
}

/** 打开本应用的系统通知设置 */
export function openNotifySettings(): void {
  const ctx = SettingsSession.get().ctx;
  if (ctx === null) {
    return;
  }
  notificationManager.openNotificationSettings(ctx).catch((e: BusinessError): void => {
    slog('同步页：打开通知设置失败 ' + e.code);
    SettingsSession.get().toast('打不开通知设置，请在系统设置里为清风打开通知');
  });
}

export const BASIC_MODE_NOTE: string = '输入法处于基础访问模式，系统可能不允许联网；' +
  '同步与互联不可用时，请到系统设置的输入法页为清风开启完整访问';

/** 输入法是否处于基础访问模式（RPC link.status）；问不到当作不是 */
export async function imeBasicMode(): Promise<boolean> {
  await whenImeReady();
  try {
    const o = parseJsonObject(await SettingsSession.get().rpc.call('link.status', '{}'));
    return o !== null && jsonBool(o, 'basicMode');
  } catch (e) {
    return false;
  }
}
