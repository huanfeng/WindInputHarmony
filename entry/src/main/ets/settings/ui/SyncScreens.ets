// 数据同步页（移植自安卓 settings/SyncSection.kt 的界面部分：MainPage、ServerCard、各子页 SyncFlowScreen 与小部件）。
// 界面状态与命令流程在纯逻辑 settings/sync/SyncUiState.ets，这里只管画、把平台能力接给它：
// - 同步句柄：输入法进程里的 WindSync，经 RpcSyncClient（设置 App 不持核心，见 docs/ipc.md）；
// - 路由：整页登记（SlotKey.wholePage(PAGE_SYNC)），主页面 route.sub 为空，子页 route.sub = SyncFlow.title；
// - 剪贴板：@kit.BasicServicesKit pasteboard，同步密钥与配置文本只留在本机（不进跨设备剪贴板）；
// - 授权页：系统浏览器（安卓优先 Custom Tab，鸿蒙没有对应物，openLink 交给系统默认浏览器）。
//
// 与安卓的差别：
// - 子页「关不得」时拦返回：经 ScreenChrome.backGuard（标题栏返回与 NavDestination.onBackPressed 都先问它），
//   同安卓 BackHandler(enabled = closeBlocked)。离开子页时照安卓 flowLeft 收尾（取消等待中的登录、清机密）。
// - 安卓页面开着就一直轮询；这里应用退到后台（去浏览器授权）时暂停，回到前台立即读一次。
import { ApplicationStateChangeCallback, common, Want } from '@kit.AbilityKit';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { CLIP_SENSITIVE_TAG } from '../../core/ClipboardStore';
import { RpcSyncClient } from '../../ipc/RpcBackends';
import { FileEntry, ROOT_USER } from '../../ipc/RpcMethods';
import { PAGE_SYNC } from '../SettingsScreens';
import {
  BackendKind, backStep, canRefreshUsage, canSyncNow, CLEAR_KEEP, CLEAR_WHAT, displayName, ErrorKind, groupDevices, groupLine,
  INTERVAL_DESC, INTRO, isHttpsUrl, KEY_ACK, KEY_PLACEHOLDER, KEY_SAVED_HINT, keyLines, LINK_EXPORT_LEAD,
  LINK_IMPORT_LEAD, LINK_NEED_LOGIN, LINK_PASS_HINT, LINK_WARN, LocalSizes, LOGIN_BROWSER_HINT, LOGIN_DEVICE_HINT,
  LoginPhase, maskKey, MASS_DELETE_WARN, needsLogin, OFFICIAL_LEAD, OFFICIAL_USAGE_NONE, officialUsageDesc,
  officialUsageLine, officialUsageRows, officialUsageWarns, officialWritable, PageMode, pendingText, PURGE_WARN,
  RELOCATED_HINT, RELOCATED_PLACEHOLDER, relocatedWithoutSecret, backendLocationChanged, RELOGIN_DESC,
  REMOVE_DEVICE_WARN, RESET_CONFIRM_WORD, RESET_DESC, RESET_READ_ONLY, RESET_WARN, resetWordOk, residueText,
  resourceDesc, RESOURCE_OFF_HINT, hasResidue, ROW_RELOGIN, SCHEMAS_DESC, secretPlaceholder, serverSubtitle,
  serverTitle, SKIP_CERT_LABEL, SKIP_CERT_WARN, statusValue, SyncContent, SyncDevice, SyncFlow, SyncForm, SyncGroup,
  SyncPair, THEMES_DESC, UNKNOWN_BACKEND_HINT, usageDesc, usageLine, usageRows, USAGE_NOTE, WizStep, wizStepNumber,
  lastOkText, joinConfirmText, isOAuthCallback,
} from '../sync/SyncModel';
import { Delivery } from '../sync/OAuthCallbackGate';
import {
  SyncCaller, SyncNavPort, SyncPlatform, SyncUiState, WIZARD_LEAD_FIRST, WIZARD_LEAD_RECONFIGURE, wizPrimary,
} from '../sync/SyncUiState';
import { whenImeReady } from './DictScreens';
import { ImeStatusNote, ScreenChrome } from './ManifestScreens';
import {
  DISABLED_ALPHA, NavRow, ROW_PAD, SCard, SmallTitle, SUMMARY_FP, TITLE_FP, TitleSummary, ToggleLine, showConfirmDialog,
} from './SettingsChrome';
import { DEST_NAME, Route, SettingsNav } from './SettingsNav';
import { ImeLink, SettingsSession, SettingsState, slog } from './SettingsSession';
import { SettingsSymbols } from './SettingsSymbols';

// ───────────────────────────── 状态的持有与平台口 ─────────────────────────────

/** 字段变了即重绘：@Observed 包一层纯逻辑状态 */
@Observed
export class ObservedSyncUi extends SyncUiState {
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

/** 同步页的路由：子页一律是同步页下的二级页（安卓 SyncFlow.openFrom / up 也只有一层） */
class SyncNavImpl implements SyncNavPort {
  push(f: SyncFlow): void {
    SettingsNav.openSub(new Route(PAGE_SYNC, null, null, ''), f.title);
  }

  replace(f: SyncFlow): void {
    SettingsSession.get().nav.replacePath({ name: DEST_NAME, param: new Route(PAGE_SYNC, f.title, null, f.title) });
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

  confirm(title: string, text: string, confirmText: string, onConfirm: () => void, onDismiss: () => void): void {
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
      secondaryButton: { value: confirmText, fontColor: $r('app.color.s_primary'), action: onConfirm },
    });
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
function openHttps(url: string): void {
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

  static obtain(): ObservedSyncUi {
    SyncHolder.refs++;
    let ui = SyncHolder.ui;
    if (ui === null) {
      ui = new ObservedSyncUi(new RpcSyncCaller(), new SyncNavImpl(), SyncHolder.platform);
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

// ───────────────────────────── 小部件 ─────────────────────────────

/** 说明文字（淡色） */
@Component
struct Muted {
  @Prop text: string = '';

  build() {
    Text(this.text).fontSize(SUMMARY_FP).fontColor($r('app.color.s_summary')).width('100%')
  }
}

/** 子页卡片顶上的标题与一句说明 */
@Component
struct Head {
  @Prop title: string = '';
  @Prop lead: string = '';

  build() {
    Column({ space: 4 }) {
      Text(this.title).fontSize(TITLE_FP).fontWeight(FontWeight.Medium).fontColor($r('app.color.s_title')).width('100%')
      Muted({ text: this.lead })
    }
    .width('100%')
  }
}

/** 错误（警示色）；空串不占位 */
@Component
struct ErrLine {
  @Prop text: string = '';
  @Prop pad: boolean = false;

  build() {
    if (this.text.length > 0) {
      Text(this.text)
        .fontSize(SUMMARY_FP)
        .fontColor($r('app.color.s_error'))
        .width('100%')
        .padding({ left: this.pad ? ROW_PAD : 0, right: this.pad ? ROW_PAD : 0, top: this.pad ? 8 : 0 })
    }
  }
}

/** 强调色的一句（测试连接成功等） */
@Component
struct PrimaryLine {
  @Prop text: string = '';

  build() {
    Text(this.text).fontSize(SUMMARY_FP).fontColor($r('app.color.s_primary')).width('100%')
  }
}

/** 行尾、标题旁的小按钮：直接执行，不进子页 */
@Component
struct MiniButton {
  @Prop text: string = '';
  @Prop enabledBtn: boolean = true;
  @Prop danger: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Text(this.text)
      .fontSize(14)
      .fontColor(this.danger ? $r('app.color.s_error') : $r('app.color.s_primary'))
      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
      .borderRadius(16)
      .backgroundColor($r('app.color.s_chip_bg'))
      .opacity(this.enabledBtn ? 1 : DISABLED_ALPHA)
      .id('sync-btn:' + this.text)
      .onClick((): void => {
        if (this.enabledBtn) {
          this.onTap();
        }
      })
  }
}

/** 本身不可点的一行，行尾放直接执行的小按钮 */
@Component
struct InfoRow {
  @Prop title: string = '';
  @Prop summary: string = '';
  @BuilderParam actions: () => void;

  build() {
    Row() {
      TitleSummary({ title: this.title, summary: this.summary }).layoutWeight(1)
      Row({ space: 8 }) {
        this.actions()
      }
      .margin({ left: 8 })
    }
    .width('100%')
    .padding(ROW_PAD)
  }
}

/** 点开对话框改值的一行：右侧写当前值，不带箭头（箭头只给进子页的行） */
@Component
struct ValueRow {
  @Prop title: string = '';
  @Prop value: string = '';
  @Prop enabledRow: boolean = true;
  onTap: () => void = (): void => {};

  build() {
    Row() {
      Text(this.title).fontSize(TITLE_FP).fontWeight(FontWeight.Medium).fontColor($r('app.color.s_title'))
        .layoutWeight(1)
      Text(this.value).fontSize(SUMMARY_FP).fontColor($r('app.color.s_summary'))
    }
    .width('100%')
    .padding(ROW_PAD)
    .opacity(this.enabledRow ? 1 : DISABLED_ALPHA)
    .onClick((): void => {
      if (this.enabledRow) {
        this.onTap();
      }
    })
  }
}

/** 危险操作的一行：图标与标题用警示色。点了弹确认框，所以不带箭头 */
@Component
struct DangerRow {
  @Prop title: string = '';
  @Prop summary: string = '';
  onTap: () => void = (): void => {};

  build() {
    Row() {
      SymbolGlyph(SettingsSymbols.clear).fontSize(24).fontColor([$r('app.color.s_error')]).margin({ right: 14 })
      Column() {
        Text(this.title).fontSize(TITLE_FP).fontWeight(FontWeight.Medium).fontColor($r('app.color.s_error'))
        if (this.summary.length > 0) {
          Text(this.summary).fontSize(SUMMARY_FP).fontColor($r('app.color.s_summary')).margin({ top: 2 })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding(ROW_PAD)
    .onClick((): void => this.onTap())
  }
}

/** 单选的一行：选中项右侧打勾（安卓 RadioButtonPreference，按钮在行尾） */
@Component
struct Choice {
  @Prop title: string = '';
  @Prop summary: string = '';
  @Prop selected: boolean = false;
  @Prop indent: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Row() {
      TitleSummary({ title: this.title, summary: this.summary }).layoutWeight(1)
      Radio({ value: this.title, group: 'sync-choice-' + this.title })
        .checked(this.selected)
        .hitTestBehavior(HitTestMode.None)
        .margin({ left: 12 })
    }
    .width('100%')
    .padding({ left: this.indent ? ROW_PAD + 24 : ROW_PAD, right: ROW_PAD, top: 12, bottom: 12 })
    .id('sync-choice:' + this.title)
    .onClick((): void => this.onTap())
  }
}

/** 带标签的输入框；secret 用密码框（输入法按密码框处理，不学习、不进联想） */
@Component
struct Field {
  @Prop label: string = '';
  @Prop value: string = '';
  @Prop secret: boolean = false;
  @Prop fieldId: string = '';
  onChange: (v: string) => void = (): void => {};

  build() {
    Column({ space: 4 }) {
      Text(this.label).fontSize(13).fontColor($r('app.color.s_summary')).width('100%')
      if (this.secret) {
        TextInput({ text: this.value })
          .type(InputType.Password)
          .fontSize(16)
          .backgroundColor($r('app.color.s_field_bg'))
          .borderRadius(12)
          .width('100%')
          .id(this.fieldId)
          .onChange((v: string): void => this.onChange(v))
      } else {
        TextInput({ text: this.value })
          .fontSize(16)
          .backgroundColor($r('app.color.s_field_bg'))
          .borderRadius(12)
          .width('100%')
          .id(this.fieldId)
          .onChange((v: string): void => this.onChange(v))
      }
    }
    .width('100%')
  }
}

/** 多行明文框（粘贴配置文本、同步密钥，便于核对） */
@Component
struct AreaField {
  @Prop label: string = '';
  @Prop value: string = '';
  @Prop fieldId: string = '';
  onChange: (v: string) => void = (): void => {};

  build() {
    TextArea({ text: this.value, placeholder: this.label })
      .fontSize(15)
      .fontFamily('monospace')
      .backgroundColor($r('app.color.s_field_bg'))
      .borderRadius(12)
      .width('100%')
      .constraintSize({ minHeight: 96 })
      .enableAutoFill(false)
      .id(this.fieldId)
      .onChange((v: string): void => this.onChange(v))
  }
}

/** 页底的按钮（等分一行） */
@Component
struct Btn {
  @Prop text: string = '';
  @Prop enabledBtn: boolean = true;
  @Prop primary: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Button(this.text, { type: ButtonType.Capsule })
      .fontColor(this.primary ? $r('app.color.s_on_primary') : $r('app.color.s_primary'))
      .backgroundColor(this.primary ? $r('app.color.s_primary') : $r('app.color.s_chip_bg'))
      .width('100%')
      .enabled(this.enabledBtn)
      .opacity(this.enabledBtn ? 1 : DISABLED_ALPHA)
      .id('sync-btn:' + this.text)
      .onClick((): void => this.onTap())
  }
}

/** 页内的操作结果提示 */
@Component
struct MessageLine {
  @Prop message: string = '';
  @Prop isError: boolean = false;

  build() {
    if (this.message.length > 0) {
      Text(this.message)
        .fontSize(SUMMARY_FP)
        .fontColor(this.isError ? $r('app.color.s_error') : $r('app.color.s_summary'))
        .padding({ left: ROW_PAD, right: ROW_PAD })
        .width('100%')
        .id('sync-message')
    }
  }
}

/** 区块标题，右侧带一个小按钮（如「设备」旁的「刷新」） */
@Component
struct TitleWithAction {
  @Prop title: string = '';
  @Prop action: string = '';
  onTap: () => void = (): void => {};

  build() {
    Row() {
      SmallTitle({ text: this.title }).layoutWeight(1)
      MiniButton({ text: this.action, onTap: (): void => this.onTap() })
    }
    .width('100%')
  }
}

/** 同步间隔对话框：一个数字框 + 范围说明 */
@CustomDialog
struct IntervalDialog {
  controller?: CustomDialogController;
  @Link text: string;
  onSave: (text: string) => void = (): void => {};

  build() {
    Column({ space: 12 }) {
      Text('同步间隔').fontSize(18).fontWeight(FontWeight.Bold).width('100%')
      Field({ label: '分钟', value: this.text, fieldId: 'sync-interval', onChange: (v: string): void => {
        this.text = v;
      } })
      Muted({ text: INTERVAL_DESC })
      Row({ space: 8 }) {
        Btn({ text: '取消', onTap: (): void => this.controller?.close() }).layoutWeight(1)
        Btn({ text: '保存', primary: true, onTap: (): void => {
          this.controller?.close();
          this.onSave(this.text);
        } }).layoutWeight(1)
      }
    }
    .padding(20)
  }
}

function contentOf(c: SyncContent, which: string, on: boolean): SyncContent {
  switch (which) {
    case 'learned':
      return c.copy({ learned: on });
    case 'completion':
      return c.copy({ completion: on });
    case 'stats':
      return c.copy({ stats: on });
    case 'schemas':
      return c.copy({ schemas: on });
    default:
      return c.copy({ themes: on });
  }
}

/** 同步内容五个开关（主页面的内容卡与向导内容步共用） */
@Component
struct ContentSwitches {
  @Prop content: SyncContent = new SyncContent();
  @Prop sizes: LocalSizes = new LocalSizes();
  @Prop enabledRows: boolean = true;
  onChange: (c: SyncContent) => void = (): void => {};

  build() {
    Column() {
      ToggleLine({ title: '学习数据', summary: '临时词、选词计数、联想历史', checked: this.content.learned,
        enabledRow: this.enabledRows,
        onChange: (on: boolean): void => this.onChange(contentOf(this.content, 'learned', on)) })
      ToggleLine({ title: '补全历史', summary: '邮箱后缀、网址、快捷输入历史', checked: this.content.completion,
        enabledRow: this.enabledRows,
        onChange: (on: boolean): void => this.onChange(contentOf(this.content, 'completion', on)) })
      ToggleLine({ title: '打字统计', summary: '本机统计上传、其他设备统计下载', checked: this.content.stats,
        enabledRow: this.enabledRows,
        onChange: (on: boolean): void => this.onChange(contentOf(this.content, 'stats', on)) })
      ToggleLine({ title: '方案', summary: resourceDesc(SCHEMAS_DESC, this.sizes.schemas), checked: this.content.schemas,
        enabledRow: this.enabledRows,
        onChange: (on: boolean): void => this.onChange(contentOf(this.content, 'schemas', on)) })
      ToggleLine({ title: '皮肤', summary: resourceDesc(THEMES_DESC, this.sizes.themes), checked: this.content.themes,
        enabledRow: this.enabledRows,
        onChange: (on: boolean): void => this.onChange(contentOf(this.content, 'themes', on)) })
    }
  }
}

/** 显示同步密钥：等宽两行 + 「复制」（复制的是原串）；masked 时默认遮住，眼睛切换 */
@Component
struct KeyBox {
  @Prop keyText: string = '';
  @Prop masked: boolean = false;
  @State shown: boolean = false;
  onCopy: () => void = (): void => {};

  build() {
    Column({ space: 8 }) {
      Text(!this.masked || this.shown ? keyLines(this.keyText) : maskKey(this.keyText))
        .fontFamily('monospace')
        .fontSize(16)
        .fontColor($r('app.color.s_title'))
        .width('100%')
        .id('sync-key-text')
      Row({ space: 8 }) {
        if (this.masked) {
          // 安卓是眼睛图标；这里用文字小按钮，读屏同样念「显示 / 隐藏同步密钥」
          MiniButton({ text: this.shown ? '隐藏' : '显示', onTap: (): void => {
            this.shown = !this.shown;
          } })
            .accessibilityText(this.shown ? '隐藏同步密钥' : '显示同步密钥')
        }
        Btn({ text: '复制', onTap: (): void => this.onCopy() }).layoutWeight(1)
      }
      .width('100%')
    }
  }
}

// ───────────────────────────── 入口 ─────────────────────────────

/** 整页登记的入口：主页面或某个子页 */
@Component
export struct SyncPage {
  route: Route = new Route(PAGE_SYNC, null, null, '');

  build() {
    if (this.route.sub === null) {
      SyncMain()
    } else {
      SyncFlowPage({ flowTitle: this.route.sub })
    }
  }
}

// ───────────────────────────── 主页面 ─────────────────────────────

/**
 * 数据同步页：与电脑版「数据同步」同一套流程与文案，纯逻辑在 SyncModel / SyncUiState。
 * - 未加入同步库：只有配置区（「开始配置」「从配置文本导入」）；
 * - 已加入：服务器卡，另有状态、本机、设备、同步内容、安全几个区块。
 * 行尾箭头只给进子页的行；弹对话框的行右侧写当前值，直接执行的用行尾小按钮。
 */
@Component
struct SyncMain {
  @Consume('settings') st: SettingsState;
  @State ui: ObservedSyncUi = SyncHolder.obtain();
  @State intervalText: string = '';
  private intervalDlg: CustomDialogController = new CustomDialogController({
    builder: IntervalDialog({
      text: $intervalText,
      onSave: (t: string): void => this.ui.saveInterval(t),
    }),
    autoCancel: true,
  });

  aboutToAppear(): void {
    SyncHolder.bindUi(this.getUIContext());
  }

  aboutToDisappear(): void {
    SyncHolder.release();
  }

  private openInterval(): void {
    if (this.ui.busy) {
      return;
    }
    this.intervalText = String(this.ui.saved.intervalMin);
    this.intervalDlg.open();
  }

  private confirmClear(): void {
    if (this.ui.busy) {
      return;
    }
    showConfirmDialog(this.getUIContext(), '清除同步配置', CLEAR_WHAT + '\n\n' + CLEAR_KEEP, '清除',
      (): void => this.ui.clearConfig());
  }

  private confirmMass(): void {
    if (this.ui.busy) {
      return;
    }
    showConfirmDialog(this.getUIContext(), '确认删除并同步', MASS_DELETE_WARN, '删除并同步',
      (): void => this.ui.confirmMassDelete());
  }

  private confirmRemove(id: string): void {
    showConfirmDialog(this.getUIContext(), '移除设备', '移除「' + this.ui.deviceTitle(id) + '」。' + REMOVE_DEVICE_WARN,
      '移除', (): void => this.ui.removeDevice(id));
  }

  @Builder
  clearRow() {
    DangerRow({ title: '清除同步配置…', summary: '本机回到未配置；不动词库与远端数据',
      onTap: (): void => this.confirmClear() })
  }

  @Builder
  setupCards() {
    // 没加入但留有配置（向导中途放弃、清除没清完、远端被重置）：也给清除
    SmallTitle({ text: '服务器' })
    SCard() {
      NavRow({
        title: '开始配置',
        summary: hasResidue(this.ui.status.hasSecret, this.ui.saved) ? residueText(this.ui.saved) : INTRO,
        icon: SettingsSymbols.backup,
        onTap: (): void => {
          if (!this.ui.busy) {
            this.ui.openWizard();
          }
        },
      })
      NavRow({
        title: '从配置文本导入',
        summary: '粘贴另一台设备复制的配置文本，存储与同步密钥一次填好',
        icon: SettingsSymbols.importFile,
        onTap: (): void => {
          if (!this.ui.busy) {
            this.ui.openLinkImport();
          }
        },
      })
      if (hasResidue(this.ui.status.hasSecret, this.ui.saved)) {
        this.clearRow()
      }
    }
  }

  @Builder
  unknownBackendCards() {
    // 已保存的是更新版本才有的存储类型（只读）：只能重新配置或清除
    SmallTitle({ text: '服务器' })
    SCard() {
      NavRow({ title: '需要更新版本', summary: UNKNOWN_BACKEND_HINT, highlight: true })
      NavRow({
        title: '重新配置',
        summary: '改用官方同步、WebDAV 或 S3 兼容存储',
        icon: SettingsSymbols.backup,
        onTap: (): void => {
          if (!this.ui.busy) {
            this.ui.openWizard();
          }
        },
      })
      this.clearRow()
    }
  }

  private usageText(): SyncPair<string, string> {
    const st = this.ui.status;
    const today = this.ui.devicesToday();
    if (this.ui.saved.kind !== BackendKind.OFFICIAL) {
      return new SyncPair<string, string>(usageLine(st), usageDesc(st, today));
    }
    const o = st.official;
    // 重启后首轮之前还没取到账号状态
    if (o === null) {
      return new SyncPair<string, string>(OFFICIAL_USAGE_NONE, '');
    }
    return new SyncPair<string, string>(officialUsageLine(o), officialUsageDesc(o, today));
  }

  private usageWarns(): boolean {
    const o = this.ui.status.official;
    return this.ui.saved.kind === BackendKind.OFFICIAL && o !== null && officialUsageWarns(o);
  }

  private usageSummary(): string {
    const u = this.usageText();
    const parts: string[] = [u.first];
    if (!this.usageWarns() && u.second.length > 0) {
      parts.push(u.second);
    }
    return parts.filter((p: string): boolean => p.length > 0).join('\n');
  }

  private manageUrl(): string {
    const o = this.ui.status.official;
    return o !== null ? o.manageUrl : '';
  }

  /**
   * 服务器卡（已配置）：标题行给存储类型与信息，右侧「账号中心」（官方、只开 https）与「重新配置…」；
   * 官方登录失效给「重新登录」；其后是已用空间（满额与只读用警示色）、同步密钥，底部是配置文本导入导出与清除。
   */
  @Builder
  serverCard() {
    SmallTitle({ text: '服务器' })
    SCard() {
      InfoRow({ title: serverTitle(this.ui.saved), summary: serverSubtitle(this.ui.saved) }) {
        if (this.ui.saved.kind === BackendKind.OFFICIAL && isHttpsUrl(this.manageUrl())) {
          MiniButton({ text: '账号中心', onTap: (): void => openHttps(this.manageUrl()) })
        }
        MiniButton({ text: '重新配置…', enabledBtn: !this.ui.busy, onTap: (): void => this.ui.openWizard() })
      }
      if (needsLogin(this.ui.saved, this.ui.status)) {
        InfoRow({ title: ROW_RELOGIN, summary: RELOGIN_DESC }) {
          MiniButton({ text: '重新登录', enabledBtn: !this.ui.busy, onTap: (): void => this.ui.openRelogin() })
        }
      }
      InfoRow({ title: '已用空间', summary: this.usageSummary() }) {
        MiniButton({ text: '刷新', enabledBtn: canRefreshUsage(this.ui.status, this.ui.busy),
          onTap: (): void => this.ui.refreshUsage() })
        if (this.ui.status.usage !== null) {
          MiniButton({ text: '明细', onTap: (): void => this.ui.openUsage() })
        }
      }
      if (this.usageWarns() && this.usageText().second.length > 0) {
        Column() {
          ErrLine({ text: this.usageText().second })
        }
        .padding({ left: ROW_PAD, right: ROW_PAD, bottom: 12 })
      }
      NavRow({
        title: SyncFlow.KEY_VIEW.title,
        summary: '其他设备加入时要粘贴它；请离线保存',
        icon: SettingsSymbols.privacy,
        onTap: (): void => {
          if (!this.ui.busy) {
            this.ui.openKeyView();
          }
        },
      })
      NavRow({
        title: SyncFlow.LINK_EXPORT.title,
        summary: '其他设备导入后即可加入同步',
        icon: SettingsSymbols.exportFile,
        onTap: (): void => {
          if (!this.ui.busy) {
            this.ui.openLinkExport();
          }
        },
      })
      NavRow({
        title: SyncFlow.LINK_IMPORT.title,
        summary: '换成另一台设备的存储与同步密钥',
        icon: SettingsSymbols.importFile,
        onTap: (): void => {
          if (!this.ui.busy) {
            this.ui.openLinkImport();
          }
        },
      })
      this.clearRow()
    }
  }

  @Builder
  statusCard() {
    SmallTitle({ text: '状态' })
    SCard() {
      ToggleLine({
        title: '数据同步',
        summary: '关闭后暂停同步，配置都保留',
        checked: this.ui.status.enabled,
        onChange: (on: boolean): void => this.ui.setMaster(on),
      })
      InfoRow({
        title: '同步状态',
        summary: statusValue(this.ui.status) + ' · ' + pendingText(this.ui.status) + '\n上次成功：' +
        lastOkText(this.ui.status.lastOk),
      }) {
        MiniButton({ text: '立即同步', enabledBtn: canSyncNow(this.ui.status) && !this.ui.busy,
          onTap: (): void => this.ui.syncNow() })
      }
      ValueRow({ title: '同步间隔', value: this.ui.saved.intervalMin + ' 分钟', enabledRow: !this.ui.busy,
        onTap: (): void => this.openInterval() })
      if (this.ui.status.needsIdentity) {
        NavRow({ title: '需要确认本机身份', summary: '确认之前本机不会同步', highlight: true, onTap: (): void => {
          if (!this.ui.busy) {
            this.ui.openIdentity();
          }
        } })
      }
      if (this.ui.status.errorKind === ErrorKind.DANGER) {
        NavRow({ title: '出错', summary: this.ui.status.lastError, highlight: true })
        if (this.ui.status.duplicateDevice) {
          NavRow({ title: '给本机改号', summary: '另一台设备在用本机的设备号', onTap: (): void => this.ui.openRename() })
        }
      } else if (this.ui.status.errorKind === ErrorKind.NOTICE) {
        NavRow({ title: '提示', summary: this.ui.status.lastError + '。会自动重试，无需处理' })
      } else if (this.ui.status.errorKind === ErrorKind.UPDATE) {
        NavRow({ title: '提示', summary: this.ui.status.updateNotice })
      } else if (this.ui.status.errorKind === ErrorKind.MASS_DELETE) {
        NavRow({ title: '同步已暂停', summary: this.ui.status.lastError, highlight: true })
        DangerRow({ title: '确认删除…', summary: MASS_DELETE_WARN, onTap: (): void => this.confirmMass() })
      }
      if (this.ui.status.conflicts > 0) {
        NavRow({
          title: '冲突',
          summary: '有 ' + this.ui.status.conflicts +
            ' 个冲突副本：两台设备改了同一个文件，另一份已另存为文件名含 .conflict- 的副本，请比对后手动保留需要的一份并删除另一份',
        })
      }
    }
  }

  @Builder
  selfCard() {
    SmallTitle({ text: '本机' })
    SCard() {
      NavRow({
        title: SyncFlow.RENAME.title,
        summary: displayName(this.ui.status, this.ui.saved) + ' · ' +
          (this.ui.status.device.length > 0 ? this.ui.status.device : '读取中…'),
        onTap: (): void => {
          if (!this.ui.busy) {
            this.ui.openRename();
          }
        },
      })
      if (this.ui.status.needsIdentity) {
        // 身份未确认时核心拒绝换组
        NavRow({
          title: '同步组',
          summary: groupLine(this.ui.status.group, this.ui.status.groupName, this.ui.devices) + '（确认本机身份后可修改）',
        })
      } else {
        NavRow({
          title: '同步组',
          summary: groupLine(this.ui.status.group, this.ui.status.groupName, this.ui.devices),
          onTap: (): void => {
            if (!this.ui.busy) {
              this.ui.openGroup();
            }
          },
        })
      }
    }
  }

  @Builder
  devicesCard() {
    TitleWithAction({ title: '设备', action: '刷新', onTap: (): void => this.ui.loadDevices() })
    SCard() {
      if (this.ui.devicesErr.length > 0) {
        NavRow({ title: '读取设备列表失败', summary: this.ui.devicesErr, highlight: true })
      }
      ForEach(groupDevices(this.ui.devices, this.ui.status.group), (g: SyncGroup) => {
        Text(g.name + ' · ' + g.devices.length + ' 台')
          .fontSize(SUMMARY_FP)
          .fontColor($r('app.color.s_summary'))
          .padding({ left: ROW_PAD, right: ROW_PAD, top: 12 })
          .width('100%')
        ForEach(g.devices, (d: SyncDevice) => {
          if (!d.removable) {
            // 本机看 is_self；与本机同号的他机（未确认身份时）也不可移除
            NavRow({ title: d.isSelf ? d.title + '（本机）' : d.title, summary: d.detail(this.ui.devicesToday()) })
          } else {
            InfoRow({ title: d.title, summary: d.detail(this.ui.devicesToday()) }) {
              MiniButton({ text: '移除', enabledBtn: !this.ui.busy, danger: true,
                onTap: (): void => this.confirmRemove(d.id) })
            }
          }
        }, (d: SyncDevice): string => d.id + '|' + d.title + '|' + d.lastSeen + '|' + d.removable + '|' + d.group)
      }, (g: SyncGroup): string => g.id + '|' + g.name + '|' + g.devices.length + '|' + g.devices.map(
        (d: SyncDevice): string => d.id).join(','))
      if (this.ui.purgeLine().length > 0) {
        NavRow({
          title: this.ui.purgeLine(),
          summary: '清除它们留在存储里的数据',
          icon: SettingsSymbols.clear,
          onTap: (): void => {
            if (!this.ui.busy) {
              this.ui.openPurge();
            }
          },
        })
      }
    }
  }

  @Builder
  contentCard() {
    SmallTitle({ text: '同步内容' })
    SCard() {
      ContentSwitches({
        content: this.ui.saved.content,
        sizes: this.ui.localSizes,
        enabledRows: !this.ui.busy,
        onChange: (c: SyncContent): void => this.ui.setContent(c),
      })
      if (!this.ui.saved.content.schemas || !this.ui.saved.content.themes) {
        Column() {
          Muted({ text: RESOURCE_OFF_HINT })
        }
        .padding(12)
      }
    }
  }

  private resetWritable(): boolean {
    // 官方同步云端只读、已删除或未开通时不能重置
    const o = this.ui.status.official;
    return this.ui.saved.kind !== BackendKind.OFFICIAL || o === null || officialWritable(o);
  }

  @Builder
  securityCard() {
    SmallTitle({ text: '安全' })
    SCard() {
      if (this.resetWritable()) {
        NavRow({ title: SyncFlow.RESET.title, summary: RESET_DESC, icon: SettingsSymbols.clear, onTap: (): void => {
          if (!this.ui.busy) {
            this.ui.openReset();
          }
        } })
      } else {
        NavRow({ title: SyncFlow.RESET.title, summary: RESET_READ_ONLY, icon: SettingsSymbols.clear })
      }
    }
  }

  build() {
    Column({ space: 12 }) {
      if (!this.ui.loaded) {
        if (this.st.link !== ImeLink.READY) {
          ImeStatusNote()
        } else {
          Column() {
            Muted({ text: '读取中…' })
          }
          .padding({ left: ROW_PAD, right: ROW_PAD })
        }
        MessageLine({ message: this.ui.message ?? '', isError: this.ui.messageError })
      } else if (this.ui.mode === PageMode.UNKNOWN_BACKEND) {
        this.unknownBackendCards()
        MessageLine({ message: this.ui.message ?? '', isError: this.ui.messageError })
      } else if (this.ui.mode === PageMode.SETUP) {
        this.setupCards()
        MessageLine({ message: this.ui.message ?? '', isError: this.ui.messageError })
      } else {
        this.serverCard()
        this.statusCard()
        MessageLine({ message: this.ui.message ?? '', isError: this.ui.messageError })
        this.selfCard()
        this.devicesCard()
        this.contentCard()
        this.securityCard()
      }
    }
    .width('100%')
  }
}

// ───────────────────────────── 子页 ─────────────────────────────

/** 同步页的子页（安卓 SyncFlowScreen）：配置向导、配置文本导入导出、确认身份、改号、换组、密钥、重置、清除、明细 */
@Component
struct SyncFlowPage {
  @Prop flowTitle: string = '';
  @State ui: ObservedSyncUi = SyncHolder.obtain();
  @Consume('screenChrome') chrome: ScreenChrome;

  aboutToAppear(): void {
    SyncHolder.bindUi(this.getUIContext());
    // 关不得时拦下返回并说明原因（安卓 BackHandler(enabled = ui.closeBlocked) { ui.closeFlow() }）
    this.chrome.backGuard = (): boolean => {
      if (this.ui.closeBlocked) {
        this.ui.closeFlow();
        return true;
      }
      return false;
    };
    const f = SyncFlow.of(this.flowTitle);
    // 子页的草稿不跨重建：直达或恢复到子页（不是从主页面打开的）时回到同步页主页面（同安卓）
    if (f === null || this.ui.activeFlow !== f) {
      setTimeout((): void => SettingsNav.back(), 0);
    }
  }

  aboutToDisappear(): void {
    this.chrome.backGuard = null;
    const f = SyncFlow.of(this.flowTitle);
    if (f !== null) {
      this.ui.flowLeftBy(f);
    }
    SyncHolder.release();
  }

  private flow(): SyncFlow | null {
    return SyncFlow.of(this.flowTitle);
  }

  build() {
    Column({ space: 12 }) {
      if (this.flow() === SyncFlow.WIZARD) {
        this.wizardFlow()
      } else if (this.flow() === SyncFlow.LINK_IMPORT) {
        this.linkImportFlow()
      } else if (this.flow() === SyncFlow.LINK_EXPORT) {
        this.linkExportFlow()
      } else if (this.flow() === SyncFlow.IDENTITY) {
        this.identityFlow()
      } else if (this.flow() === SyncFlow.RENAME) {
        this.renameFlow()
      } else if (this.flow() === SyncFlow.GROUP) {
        this.groupFlow()
      } else if (this.flow() === SyncFlow.KEY_VIEW) {
        this.keyViewFlow()
      } else if (this.flow() === SyncFlow.RESET) {
        this.resetFlow()
      } else if (this.flow() === SyncFlow.PURGE) {
        this.purgeFlow()
      } else if (this.flow() === SyncFlow.USAGE) {
        this.usageFlow()
      }
      MessageLine({ message: this.ui.message ?? '', isError: this.ui.messageError })
    }
    .width('100%')
  }

  // ── 向导 ──

  private stepNo(): string {
    const n = wizStepNumber(this.ui.wizStep, this.ui.wizContentFirst);
    return n === null ? '' : '（' + n + ' / 5）';
  }

  /** 设置数据同步：存储 → 测试连接 → 同步密钥与同步内容（云端为空时先选内容） → 本机身份 → 完成 */
  @Builder
  wizardFlow() {
    if (this.ui.wizStep === WizStep.STORAGE) {
      // 先说明这一页是什么：首次配置与重新配置是同一个向导
      Text(this.ui.mode === PageMode.CONFIGURED ? WIZARD_LEAD_RECONFIGURE : WIZARD_LEAD_FIRST)
        .fontSize(SUMMARY_FP).fontColor($r('app.color.s_summary')).padding({ left: ROW_PAD, right: ROW_PAD })
        .width('100%')
    }
    SCard() {
      Column({ space: 8 }) {
        if (this.ui.wizStep === WizStep.STORAGE) {
          Head({ title: '连接存储' + this.stepNo(), lead: '同步数据在本机加密后，存放到你选的存储里。' })
        } else if (this.ui.wizStep === WizStep.LOGIN) {
          Head({ title: '登录清风账号' + this.stepNo(), lead: '官方同步用清风账号登录，同步数据仍在本机加密后才上传。' })
          this.loginBlock()
        } else if (this.ui.wizStep === WizStep.TEST) {
          Head({ title: '测试连接' + this.stepNo(), lead: '保存存储设置，并检查能否连上、存储里有没有同步数据。' })
          if (this.ui.busy) {
            Muted({ text: '正在连接…' })
          } else if (this.ui.wizTestOk) {
            PrimaryLine({ text: this.ui.wizTestText })
          } else {
            Muted({ text: '连不上时点「上一步」检查地址与密码，或稍后重试。' })
            if (this.ui.wizCanRetry) {
              Btn({ text: '重试', onTap: (): void => this.ui.retryTest() })
            }
          }
        } else if (this.ui.wizStep === WizStep.CONTENT) {
          Head({ title: '同步内容' + this.stepNo(), lead: '词库、短语和设置始终同步。' })
          if (this.ui.wizContentHint.length > 0) {
            PrimaryLine({ text: this.ui.wizContentHint })
          }
        } else if (this.ui.wizStep === WizStep.KEY) {
          if (!this.ui.wizRemoteInit) {
            Head({ title: '生成同步密钥' + this.stepNo(), lead: '同步数据在本机用同步密钥加密后才上传，存储服务看不到内容。' })
            if (this.ui.newKey.length === 0) {
              Muted({ text: '存储里还没有同步库。生成同步密钥后，本机就是第一台设备；其他设备加入时粘贴这串密钥。' })
              Btn({ text: '生成同步密钥', enabledBtn: !this.ui.busy, onTap: (): void => this.ui.wizardNext() })
            }
          } else {
            Head({ title: '加入同步库' + this.stepNo(), lead: '存储里已有同步库。粘贴在其他设备上看到的同步密钥（「服务器」→「同步密钥」）。' })
            AreaField({ label: KEY_PLACEHOLDER, value: this.ui.importKey, fieldId: 'sync-import-key',
              onChange: (v: string): void => {
                this.ui.importKey = v;
              } })
          }
        } else if (this.ui.wizStep === WizStep.IDENTITY) {
          Head({ title: '本机身份' + this.stepNo(), lead: '存储里已有设备。选择本机以什么身份加入；确认之前本机不会同步。' })
        } else {
          Head({ title: '设置完成', lead: this.ui.wizDone })
        }
      }
      .padding(12)

      if (this.ui.wizStep === WizStep.CONTENT) {
        ContentSwitches({
          content: this.ui.wizContent,
          sizes: this.ui.localSizes,
          onChange: (c: SyncContent): void => {
            this.ui.wizContent = c;
          },
        })
      }
      if (this.ui.wizStep === WizStep.STORAGE) {
        this.kindChoices()
        Column({ space: 8 }) {
          if (this.ui.edit.kind === BackendKind.OFFICIAL) {
            Muted({ text: OFFICIAL_LEAD })
          } else {
            this.storageFields()
          }
        }
        .padding(12)
      }
      if (this.ui.wizStep === WizStep.KEY && !this.ui.wizRemoteInit && this.ui.newKey.length > 0) {
        this.newKeyBlock()
      }
      if (this.ui.wizStep === WizStep.IDENTITY) {
        this.identityOptions()
      }
    }
    // 错误紧贴按钮栏：第 1 步表单很长，放在表单里会被滚出视野，看起来像点了没反应
    ErrLine({ text: this.ui.wizErr, pad: true })
    Row({ space: 8 }) {
      if (this.ui.wizStep !== WizStep.DONE && this.ui.newKey.length === 0) {
        Btn({ text: '取消', enabledBtn: !this.ui.keyPending, onTap: (): void => this.ui.closeFlow() }).layoutWeight(1)
      }
      if (backStep(this.ui.wizStep) !== null && this.ui.newKey.length === 0) {
        Btn({ text: '上一步', enabledBtn: !this.ui.busy, onTap: (): void => this.ui.wizardBack() }).layoutWeight(1)
      }
      // 登录步成功后自动往下走，没有手动的下一步
      if (this.ui.wizStep !== WizStep.LOGIN) {
        Btn({
          text: wizPrimary(this.ui.wizStep),
          primary: true,
          enabledBtn: !this.ui.busy && this.ui.wizPrimaryEnabled(),
          onTap: (): void => this.ui.wizardNext(),
        }).layoutWeight(1)
      }
    }
    .width('100%')
  }

  /** 向导第 1 步的存储类型：纵向单选，每项一行说明 */
  @Builder
  kindChoices() {
    ForEach(BackendKind.selectable, (k: BackendKind) => {
      Choice({
        title: k.label,
        summary: k.desc,
        selected: this.ui.edit.kind === k,
        onTap: (): void => this.ui.editStorage(this.ui.edit.copy({ kind: k })),
      })
    }, (k: BackendKind): string => k.type)
  }

  private secretHint(): string {
    if (backendLocationChanged(this.ui.saved, this.ui.edit)) {
      return RELOCATED_PLACEHOLDER;
    }
    return secretPlaceholder(this.ui.status.hasSecret, !this.ui.saved.backendBlank);
  }

  private editForm(f: SyncForm): void {
    this.ui.editStorage(f);
  }

  /** 向导第 1 步的存储参数。改了已保存的存储位置又没填密码时，密码框下就地提示 */
  @Builder
  storageFields() {
    if (this.ui.edit.s3) {
      Field({ label: 'Endpoint（如 https://s3.example.com）', value: this.ui.edit.s3Endpoint, fieldId: 'sync-s3-endpoint',
        onChange: (v: string): void => this.editForm(this.ui.edit.copy({ s3Endpoint: v })) })
      Field({ label: 'Bucket', value: this.ui.edit.s3Bucket, fieldId: 'sync-s3-bucket',
        onChange: (v: string): void => this.editForm(this.ui.edit.copy({ s3Bucket: v })) })
      Field({ label: 'Region（如 auto，可留空）', value: this.ui.edit.s3Region, fieldId: 'sync-s3-region',
        onChange: (v: string): void => this.editForm(this.ui.edit.copy({ s3Region: v })) })
      Field({ label: 'Access Key ID', value: this.ui.edit.s3AccessKeyId, fieldId: 'sync-s3-akid',
        onChange: (v: string): void => this.editForm(this.ui.edit.copy({ s3AccessKeyId: v })) })
      Field({ label: 'Secret（' + this.secretHint() + '）', value: this.ui.secret, secret: true, fieldId: 'sync-secret',
        onChange: (v: string): void => this.ui.editSecret(v) })
      if (relocatedWithoutSecret(this.ui.saved, this.ui.edit, this.ui.secret)) {
        ErrLine({ text: RELOCATED_HINT })
      }
      Field({ label: '路径前缀（可留空）', value: this.ui.edit.s3Prefix, fieldId: 'sync-s3-prefix',
        onChange: (v: string): void => this.editForm(this.ui.edit.copy({ s3Prefix: v })) })
    } else {
      Field({ label: 'WebDAV 地址（如 https://dav.example.com/dav/）', value: this.ui.edit.wdUrl, fieldId: 'sync-wd-url',
        onChange: (v: string): void => this.editForm(this.ui.edit.copy({ wdUrl: v })) })
      Field({ label: '用户名', value: this.ui.edit.wdUser, fieldId: 'sync-wd-user',
        onChange: (v: string): void => this.editForm(this.ui.edit.copy({ wdUser: v })) })
      Field({ label: '密码（' + this.secretHint() + '）', value: this.ui.secret, secret: true, fieldId: 'sync-secret',
        onChange: (v: string): void => this.ui.editSecret(v) })
      if (relocatedWithoutSecret(this.ui.saved, this.ui.edit, this.ui.secret)) {
        ErrLine({ text: RELOCATED_HINT })
      }
    }
    if (this.ui.edit.s3) {
      ToggleLine({ title: 'Path-style 寻址', summary: 'MinIO 等自建服务通常要开', checked: this.ui.edit.s3PathStyle,
        onChange: (on: boolean): void => this.editForm(this.ui.edit.copy({ s3PathStyle: on })) })
    }
    ToggleLine({ title: SKIP_CERT_LABEL, checked: this.ui.edit.skipCertVerify,
      onChange: (on: boolean): void => this.editForm(this.ui.edit.copy({ skipCertVerify: on })) })
    if (this.ui.edit.skipCertVerify) {
      ErrLine({ text: SKIP_CERT_WARN })
    }
  }

  /** 刚生成的同步密钥：密钥 + 提示 + 「我已保存同步密钥」 */
  @Builder
  newKeyBlock() {
    Column({ space: 8 }) {
      KeyBox({ keyText: this.ui.newKey, onCopy: (): void => this.ui.copyKey(this.ui.newKey) })
      ErrLine({ text: KEY_SAVED_HINT })
    }
    .padding(12)
    ToggleLine({ title: KEY_ACK, checked: this.ui.keyAck, onChange: (on: boolean): void => {
      this.ui.keyAck = on;
    } })
  }

  /**
   * 官方同步的登录进度（向导登录步、导入官方账号的配置文本共用）：回跳方式提示回到这里，可重新打开或改用验证码；
   * 验证码方式显示码与输入页。失败给「重试」
   */
  @Builder
  loginBlock() {
    if (this.ui.loginPhase === LoginPhase.STARTING && this.ui.loginMethod !== 'device') {
      Muted({ text: '正在打开授权页…' })
    } else if (this.ui.loginMethod === 'device' && (this.ui.loginPhase === LoginPhase.STARTING ||
      (this.ui.loginPhase === LoginPhase.WAITING && this.ui.loginCode.length === 0))) {
      Muted({ text: '正在获取验证码…' })
    } else if (this.ui.loginPhase === LoginPhase.WAITING && this.ui.loginMethod !== 'device') {
      Muted({ text: LOGIN_BROWSER_HINT })
      Row({ space: 8 }) {
        Btn({ text: '重新打开', enabledBtn: this.ui.loginUrl.length > 0, onTap: (): void => this.ui.reopenAuthPage() })
          .layoutWeight(1)
        Btn({ text: '用验证码登录', enabledBtn: !this.ui.busy, onTap: (): void => this.ui.startLogin('device') })
          .layoutWeight(1)
      }
      .width('100%')
    } else if (this.ui.loginPhase === LoginPhase.WAITING) {
      Muted({ text: LOGIN_DEVICE_HINT })
      Row({ space: 12 }) {
        Text(this.ui.loginCode).fontFamily('monospace').fontSize(26).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.s_title'))
        MiniButton({ text: '复制', onTap: (): void => this.ui.copyLoginCode() })
      }
      if (isHttpsUrl(this.ui.loginUri)) {
        Text(this.ui.loginUri).fontSize(SUMMARY_FP).fontColor($r('app.color.s_primary')).width('100%')
          .onClick((): void => openHttps(this.ui.loginUri))
      } else {
        Text(this.ui.loginUri).fontSize(SUMMARY_FP).fontColor($r('app.color.s_title')).width('100%')
      }
    } else if (this.ui.loginPhase === LoginPhase.BINDING) {
      Muted({ text: '登录成功，正在连接…' })
    }
    ErrLine({ text: this.ui.loginErr })
    if (this.ui.loginPhase === LoginPhase.FAILED) {
      Btn({ text: '重试', enabledBtn: !this.ui.busy, onTap: (): void => this.ui.retryLogin() })
    }
    if (this.ui.loginHint.length > 0) {
      Muted({ text: this.ui.loginHint })
    }
  }

  // ── 配置文本 ──

  /** 从配置文本导入：粘贴 → 核对存储确认 → 导入；要确认身份时接着打开确认身份 */
  @Builder
  linkImportFlow() {
    SCard() {
      Column({ space: 8 }) {
        Muted({ text: LINK_IMPORT_LEAD })
        // 多行明文框；不读剪贴板，只收用户粘贴的
        AreaField({ label: '粘贴配置文本', value: this.ui.linkText, fieldId: 'sync-link-text',
          onChange: (v: string): void => this.ui.editLinkText(v) })
        if (this.ui.linkPassVisible) {
          Field({ label: '口令', value: this.ui.linkPass, secret: true, fieldId: 'sync-link-pass',
            onChange: (v: string): void => {
              this.ui.linkPass = v;
            } })
        }
        if (this.ui.importing) {
          Muted({ text: '正在连接存储并导入，可能要一两分钟…' })
        }
      }
      .padding(12)
    }
    // 官方账号的配置文本：先登录这个账号，成功后接着导入
    if (this.ui.linkLoggingIn) {
      SCard() {
        Column({ space: 8 }) {
          Head({ title: '登录清风账号', lead: LINK_NEED_LOGIN })
          this.loginBlock()
        }
        .padding(12)
      }
    }
    ErrLine({ text: this.ui.linkErr, pad: true })
    Row({ space: 8 }) {
      Btn({ text: '取消', enabledBtn: !this.ui.importing, onTap: (): void => this.ui.closeFlow() }).layoutWeight(1)
      Btn({ text: '导入', primary: true, enabledBtn: !this.ui.busy && !this.ui.loginWaiting,
        onTap: (): void => this.ui.inspectLink() }).layoutWeight(1)
    }
    .width('100%')
  }

  /** 导出配置文本：填口令（可空）后复制 */
  @Builder
  linkExportFlow() {
    SCard() {
      Column({ space: 8 }) {
        Muted({ text: LINK_EXPORT_LEAD })
        Field({ label: LINK_PASS_HINT, value: this.ui.linkPass, secret: true, fieldId: 'sync-export-pass',
          onChange: (v: string): void => {
            this.ui.linkPass = v;
            this.ui.exportErr = '';
          } })
        ErrLine({ text: LINK_WARN })
      }
      .padding(12)
    }
    ErrLine({ text: this.ui.exportErr, pad: true })
    Row({ space: 8 }) {
      Btn({ text: '关闭', onTap: (): void => this.ui.closeFlow() }).layoutWeight(1)
      Btn({ text: '复制配置文本', primary: true, enabledBtn: !this.ui.busy, onTap: (): void => this.ui.copyLink() })
        .layoutWeight(1)
    }
    .width('100%')
  }

  // ── 本机身份、改号、换组 ──

  /** 状态区「需要确认本机身份」打开：内容同向导第 4 步 */
  @Builder
  identityFlow() {
    SCard() {
      Column() {
        Muted({ text: '本机已加入同步，但还没确认身份，确认之前不会同步。选择本机以什么身份加入：' })
      }
      .padding(12)
      this.identityOptions()
    }
    Row({ space: 8 }) {
      Btn({ text: '取消', onTap: (): void => this.ui.closeFlow() }).layoutWeight(1)
      Btn({ text: '确定', primary: true, enabledBtn: !this.ui.busy && this.ui.idLoaded,
        onTap: (): void => this.ui.confirmIdentity() }).layoutWeight(1)
    }
    .width('100%')
  }

  /** 身份选项（向导第 4 步与确认身份共用） */
  @Builder
  identityOptions() {
    if (!this.ui.idLoaded) {
      Column({ space: 8 }) {
        if (this.ui.busy) {
          Muted({ text: '正在读取设备列表…' })
        }
        ErrLine({ text: this.ui.idErr })
        if (!this.ui.busy) {
          Btn({ text: '重新读取', onTap: (): void => this.ui.loadIdentity() })
        }
      }
      .padding(12)
    } else {
      if (this.ui.idView.mine.length > 0) {
        Choice({ title: this.ui.idView.mine, summary: '沿用这台设备原来的设备号和同步组，用组内设置替换本机',
          selected: this.ui.idMode === 0, onTap: (): void => {
            this.ui.idMode = 0;
          } })
        Choice({ title: '作为新设备', summary: '本机改用新的设备号（如 ' + this.ui.idView.myId + '-2），单独成组',
          selected: this.ui.idMode === 1, onTap: (): void => {
            this.ui.idMode = 1;
          } })
      } else {
        if (this.ui.idView.devices.length > 0) {
          Choice({ title: '恢复为已有设备', summary: '沿用它的设备号和同步组，用组内设置替换本机',
            selected: this.ui.idMode === 0, onTap: (): void => {
              this.ui.idMode = 0;
            } })
          if (this.ui.idMode === 0) {
            ForEach(this.ui.idView.devices, (p: SyncPair<string, string>, i: number) => {
              Choice({ title: p.second, selected: this.ui.idDevPick === i, indent: true, onTap: (): void => {
                this.ui.idDevPick = i;
              } })
            }, (p: SyncPair<string, string>): string => p.first)
          }
        }
        if (this.ui.idView.groups.length > 0) {
          Choice({ title: '加入已有组', summary: '用组内设置替换本机', selected: this.ui.idMode === 1,
            onTap: (): void => {
              this.ui.idMode = 1;
            } })
          if (this.ui.idMode === 1) {
            ForEach(this.ui.idView.groups, (p: SyncPair<string, string>, i: number) => {
              Choice({ title: p.second, selected: this.ui.idGroupPick === i, indent: true, onTap: (): void => {
                this.ui.idGroupPick = i;
              } })
            }, (p: SyncPair<string, string>): string => p.first)
          }
        }
        Choice({ title: '新建独立组', summary: '本机单独成组，保留本机设置', selected: this.ui.idMode === 2,
          onTap: (): void => {
            this.ui.idMode = 2;
          } })
      }
      if (this.ui.idErr.length > 0) {
        Column() {
          ErrLine({ text: this.ui.idErr })
        }
        .padding(12)
      }
    }
  }

  @Builder
  renameFlow() {
    SCard() {
      Column({ space: 8 }) {
        Field({ label: '设备号（小写字母、数字、短横线，最长 24 个字符）', value: this.ui.renameId, fieldId: 'sync-rename-id',
          onChange: (v: string): void => {
            this.ui.renameId = v;
          } })
        Muted({ text: '设备号用来区分同一存储里的各台设备；与另一台设备撞号时，给本机换一个就行。' })
        Field({ label: '显示名称（其他设备上看到的名字；留空用系统设备名）', value: this.ui.renameName,
          fieldId: 'sync-rename-name', onChange: (v: string): void => {
            this.ui.renameName = v;
          } })
        ErrLine({ text: this.ui.renameErr })
      }
      .padding(12)
    }
    Row({ space: 8 }) {
      Btn({ text: '取消', onTap: (): void => this.ui.closeFlow() }).layoutWeight(1)
      Btn({ text: '保存', primary: true, enabledBtn: !this.ui.busy, onTap: (): void => this.ui.saveRename() })
        .layoutWeight(1)
    }
    .width('100%')
  }

  /** 修改同步组：加入已有组（带替换方向与确认文案）/ 新建独立组 / 重命名本组 */
  @Builder
  groupFlow() {
    SCard() {
      Choice({ title: '加入已有组', selected: this.ui.groupMode === 0, onTap: (): void => {
        this.ui.groupMode = 0;
      } })
      if (this.ui.groupMode === 0) {
        if (this.ui.groupChoices.length === 0) {
          Column() {
            Muted({ text: '没有可加入的其他组' })
          }
          .padding(12)
        } else {
          ForEach(this.ui.groupChoices, (p: SyncPair<string, string>, i: number) => {
            Choice({ title: p.second, selected: this.ui.groupPick === i, indent: true, onTap: (): void => {
              this.ui.groupPick = i;
            } })
          }, (p: SyncPair<string, string>): string => p.first)
          Column() {
            Muted({ text: '以哪边的设置为准' })
          }
          .padding({ left: 12, right: 12, top: 8 })
          Choice({ title: '用组内设置替换本机', selected: this.ui.groupMine === 0, onTap: (): void => {
            this.ui.groupMine = 0;
          } })
          Choice({ title: '用本机设置替换组内', selected: this.ui.groupMine === 1, onTap: (): void => {
            this.ui.groupMine = 1;
          } })
          Column() {
            ErrLine({ text: joinConfirmText(this.ui.groupMine === 0) })
          }
          .padding(12)
        }
      }
      Choice({ title: '新建独立组', summary: '本机退出当前组，单独成组', selected: this.ui.groupMode === 1,
        onTap: (): void => {
          this.ui.groupMode = 1;
        } })
      if (this.ui.groupMode === 1) {
        Column() {
          Field({ label: '组名（可不填）', value: this.ui.groupNewName, fieldId: 'sync-group-new',
            onChange: (v: string): void => {
              this.ui.groupNewName = v;
            } })
        }
        .padding(12)
      }
      Choice({ title: '重命名本组', summary: '只改组的显示名，组内设备不变', selected: this.ui.groupMode === 2,
        onTap: (): void => {
          this.ui.groupMode = 2;
        } })
      if (this.ui.groupMode === 2) {
        Column() {
          Field({ label: '新的组名', value: this.ui.groupRename, fieldId: 'sync-group-rename',
            onChange: (v: string): void => {
              this.ui.groupRename = v;
            } })
        }
        .padding(12)
      }
      if (this.ui.groupErr.length > 0) {
        Column() {
          ErrLine({ text: this.ui.groupErr })
        }
        .padding(12)
      }
    }
    Row({ space: 8 }) {
      Btn({ text: '取消', onTap: (): void => this.ui.closeFlow() }).layoutWeight(1)
      Btn({ text: '确定', primary: true, enabledBtn: !this.ui.busy, onTap: (): void => this.ui.saveGroup() })
        .layoutWeight(1)
    }
    .width('100%')
  }

  // ── 密钥、重置、清除、明细 ──

  /** 查看同步密钥：默认遮住，点眼睛显示；回来前显示「正在读取…」，关闭即清掉 */
  @Builder
  keyViewFlow() {
    SCard() {
      Column({ space: 8 }) {
        Muted({ text: '其他设备加入同步时粘贴这串同步密钥。它能解开全部同步数据。' })
        if (this.ui.exportedKey.length === 0) {
          Muted({ text: '正在读取…' })
        } else {
          KeyBox({ keyText: this.ui.exportedKey, masked: true, onCopy: (): void => this.ui.copyKey(this.ui.exportedKey) })
        }
        ErrLine({
          text: '同步数据只有用这串密钥才能解开。请离线保存（如密码管理器），不要发给他人或存到网盘；丢失后已同步的数据将无法解开。',
        })
      }
      .padding(12)
    }
    Btn({ text: '完成', primary: true, onTap: (): void => this.ui.closeFlow() })
  }

  /** 重置远端：先确认后果；成功后在同一页显示新的同步密钥，勾选已保存才能关 */
  @Builder
  resetFlow() {
    SCard() {
      if (this.ui.newKey.length === 0) {
        Column({ space: 8 }) {
          ErrLine({ text: RESET_WARN })
          Field({ label: '请输入「' + RESET_CONFIRM_WORD + '」以确认', value: this.ui.resetTyped, fieldId: 'sync-reset-word',
            onChange: (v: string): void => {
              this.ui.resetTyped = v;
            } })
        }
        .padding(12)
      } else {
        Column() {
          PrimaryLine({ text: '远端已重置，将以本机数据为准重新上传。新的同步密钥：' })
        }
        .padding(12)
        this.newKeyBlock()
      }
    }
    Row({ space: 8 }) {
      if (this.ui.newKey.length === 0) {
        Btn({ text: '取消', enabledBtn: !this.ui.busy, onTap: (): void => this.ui.closeFlow() }).layoutWeight(1)
        Btn({ text: '重置远端', primary: true, enabledBtn: resetWordOk(this.ui.resetTyped) && !this.ui.busy,
          onTap: (): void => this.ui.confirmReset() }).layoutWeight(1)
      } else {
        Btn({ text: '完成', primary: true, enabledBtn: this.ui.keyAck, onTap: (): void => this.ui.closeFlow() })
          .layoutWeight(1)
      }
    }
    .width('100%')
  }

  /** 清除已移除设备的数据：列出设备号与后果，确认后逐个清除 */
  @Builder
  purgeFlow() {
    SCard() {
      Column({ space: 8 }) {
        Text('设备：' + this.ui.status.removedWithData.join('、')).fontSize(SUMMARY_FP)
          .fontColor($r('app.color.s_title')).width('100%')
        ErrLine({ text: PURGE_WARN })
      }
      .padding(12)
    }
    Row({ space: 8 }) {
      Btn({ text: '取消', enabledBtn: !this.ui.busy, onTap: (): void => this.ui.closeFlow() }).layoutWeight(1)
      Btn({ text: '清除', primary: true, enabledBtn: !this.ui.busy && this.ui.status.removedWithData.length > 0,
        onTap: (): void => this.ui.confirmPurge() }).layoutWeight(1)
    }
    .width('100%')
  }

  private usageRowsNow(): SyncPair<string, string>[] {
    const u = this.ui.status.usage;
    if (u === null) {
      return [];
    }
    const o = this.ui.status.official;
    if (o !== null && this.ui.saved.kind === BackendKind.OFFICIAL) {
      return officialUsageRows(o);
    }
    return usageRows(u, this.ui.devices);
  }

  /** 空间占用明细：分类、各设备、存储服务给出的用量 */
  @Builder
  usageFlow() {
    SCard() {
      if (this.ui.status.usage === null) {
        Column() {
          Muted({ text: '未统计' })
        }
        .padding(12)
      } else {
        ForEach(this.usageRowsNow(), (p: SyncPair<string, string>) => {
          NavRow({ title: p.first, summary: p.second })
        }, (p: SyncPair<string, string>, i: number): string => i + p.first + p.second)
        Column({ space: 8 }) {
          if (usageDesc(this.ui.status, this.ui.devicesToday()).length > 0) {
            Muted({ text: usageDesc(this.ui.status, this.ui.devicesToday()) })
          }
          Muted({ text: USAGE_NOTE })
        }
        .padding(12)
      }
    }
    Btn({ text: '关闭', primary: true, onTap: (): void => this.ui.closeFlow() })
  }
}
