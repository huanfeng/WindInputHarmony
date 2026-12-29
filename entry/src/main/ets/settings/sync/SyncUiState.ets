// 「同步与互联」页的界面状态（移植自安卓 settings/SyncSection.kt 的 SyncUiState / execute / StepsResult / SyncHolder）。
//
// 安卓里它和 Compose 界面写在同一个文件；这里拆成不依赖平台的纯逻辑（host 上可测），平台能力经三个口注入：
// - SyncCaller：同步句柄（输入法进程里的 WindSync，经 RPC 的 RpcSyncClient；测试里用假实现）；
// - SyncNavPort：设置页路由（子页压栈 / 替换 / 出栈），当前子页由本类记着（activeFlow）；
// - SyncPlatform：Toast、剪贴板、打开授权页（系统浏览器）、本机资源体量、时钟、确认框、局域网与组播。
// 界面层用 @Observed 子类包一层，字段变化即重绘；设备互联组在 clip（ClipUiState），密钥更换在 key（KeyUiState），
// 两者也可传入 @Observed 子类的实例。各子页的标题、按钮、行文案在 SyncPageModel。
//
// 与安卓的差别：
// - 命令在输入法进程里执行（安卓在本进程 IO 线程），这里每一步是一次 RPC，结果回到 UI 线程；
// - 确认框由平台口弹（confirm），界面层不用自己画；带输入框的对话框（间隔、改名、加入组、输码、粘贴密钥）只给状态；
// - 子页离开的通知（安卓 SyncHolder.onRoute → flowLeft）：经本类进出的同步发生，系统返回手势与标题栏返回由
//   子页组件的 aboutToDisappear 调 flowLeftBy 补上；
// - 导入配置文本、带着密钥去重置远端时，先换子页（清掉上一页的输入）再预填。安卓先填后换，重置页的预填会被
//   一并清掉，向导的预填靠一个标志保住，而那个标志会让之后离开向导时少清一次机密。
// 机密（存储密码、Secret、同步密钥、配置文本）只在字段里，提交后立刻清空，不写日志。

import { jsonBool, jsonInt, jsonString, parseJsonObject } from '../../common/Json';
import { ClipHost, ClipPlatform, ClipUiState, OneDone, ReplyDone } from './ClipUiState';
import { KeyHost, KeyUiState } from './KeyUiState';
import { callbackDelivery, Delivery, OAuthCallback } from './OAuthCallbackGate';
import { CheckOk, KeyCheck, resetArgs, resetKeyCheck } from './SyncKeyModel';
import {
  BackendKind, backStep, bindSteps, browserOpenFailed, BUSY_CONNECT, BUSY_CONTENT, BUSY_CREATE, BUSY_IDENTITY,
  BUSY_INSPECT, BUSY_JOIN, BUSY_RESET, canRefreshUsage, canRetryTest, checkWizardStorage, clampInterval, CLEAR_KEEP,
  CLEAR_UNKNOWN, CLEAR_WHAT, clearConfigSteps, clearFailure, cloudContentLine, CommandStep, connectionText,
  contentSwitchSteps, doneText, EditField, exportCopiedText, exportLinkSteps, exportReply, failureText, fieldInitial,
  fieldPlan, groupChangeCommands, GroupJoin, hasResidue, IdentityChoice, identityCommands, identityOptions,
  identityPick, IdentityView, identityView, importConfirmText, importLinkFailure, inspectLinkSteps, intervalChange,
  KEY_ACK, keyErrorText, keyFromReply, KeyState, LINK_SWITCH_ACCOUNT, LinkInspect, LinkInspectBad,
  LinkInspectNeedPassphrase, LinkInspectOk, linkNeedsPassphrase, LinkStart, linkStart, linkSwitchesAccount, LocalSizes,
  loginErrorHint, LoginEvent, loginEvent, LoginEventFailed, LoginEventOk, LoginPhase, LOGIN_TIMED_OUT, loginStartSteps,
  MASS_DELETE_WARN, masterSwitchSteps, nextStep, PageMode, pageMode, parseDevices, parseForm, parseInspect,
  parseStatus, PlanInvalid, PlanRun, purgeConfirmText, purgeFailure, purgeSteps, REMOTE_EMPTY, REMOTE_TAKEN,
  REMOTE_TAKEN_MSG, REMOVE_DEVICE_WARN, removeDeviceArgs, RESET_CONFIRM_TEXT, resetReady, SetSettingsStep, SyncClip,
  SyncContent, SyncDevice, SyncFlow, SyncForm, SyncLogin, SyncPair, SyncPlan, SyncStatus, SyncStep, useOwnKey, WizStep,
  wizardForm, wizardKeySteps, wizardTestSteps,
} from './SyncModel';
import { LocalDate, SyncZone, todayIn } from './SyncTime';

/** 状态刷新间隔：同步线程在后台推进，页面开着时轮询一次状态快照（很轻） */
export const POLL_MS = 2000;

/** 清除结果未知后连设置一起轮询的次数（约 1 分钟） */
export const CLEAR_POLLS = 30;

/** 同步句柄（异步）：RpcSyncClient 即是一个实现 */
export interface SyncCaller {
  getSettings(): Promise<string>;
  setSettings(json: string): Promise<string>;
  status(): Promise<string>;
  /** 回执可能含密钥，不要记日志 */
  command(op: string, argsJson: string): Promise<string>;
}

/** 设置页路由里同步子页的进出。二级子页（f.parent 非空）只会压在它的上级之上 */
export interface SyncNavPort {
  /** 在当前页之上打开子页 */
  push(f: SyncFlow): void;
  /** 当前子页换成另一个子页（导入配置文本之后进向导、同步密钥之后进重置远端） */
  replace(f: SyncFlow): void;
  /** 出栈一层：一级子页回主页面，二级子页回上级 */
  pop(): void;
}

/** 平台能力 */
export interface SyncPlatform extends ClipPlatform {
  toast(text: string): void;
  /** sensitive：标记敏感（同步密钥、配置文本），剪贴板预览与跨设备剪贴板不带它 */
  copy(label: string, text: string, sensitive: boolean): void;
  /** 打开授权页（只开 http / https）；打开了 resolve null，打不开 resolve 原因 */
  openAuthPage(url: string): Promise<string | null>;
  /** 本机用户目录里方案 / 皮肤 / 扩展的体量 */
  localSizes(): Promise<LocalSizes>;
  nowMs(): number;
  /** 确认框：取消 / confirmText；danger 用警示色；点框外或取消走 onDismiss */
  confirm(title: string, text: string, confirmText: string, danger: boolean, onConfirm: () => void,
    onDismiss: () => void): void;
}

/** 从主页面到某个子页的路径 */
function flowPath(f: SyncFlow | null): SyncFlow[] {
  if (f === null) {
    return [];
  }
  return f.parent !== null ? [f.parent, f] : [f];
}

/** 一串步骤的执行结果：全部成功带回每一步的回执，失败带回第几步出错 */
export class StepsResult {
  readonly ok: boolean;
  readonly replies: string[];
  readonly at: number;
  readonly error: string;

  private constructor(ok: boolean, replies: string[], at: number, error: string) {
    this.ok = ok;
    this.replies = replies;
    this.at = at;
    this.error = error;
  }

  static success(replies: string[]): StepsResult {
    return new StepsResult(true, replies, -1, '');
  }

  static failed(at: number, error: string): StepsResult {
    return new StepsResult(false, [], at, error);
  }
}

function errorText(e: Object): string {
  const m = (e as Error).message;
  return m !== undefined && m !== null && m.length > 0 ? m : String(e);
}

/** 依次执行，遇错即停 */
export async function executeSteps(api: SyncCaller, steps: SyncStep[]): Promise<StepsResult> {
  const replies: string[] = [];
  for (let i = 0; i < steps.length; i++) {
    const s = steps[i];
    try {
      if (s instanceof SetSettingsStep) {
        replies.push(await api.setSettings((s as SetSettingsStep).json));
      } else if (s instanceof CommandStep) {
        const c = s as CommandStep;
        replies.push(await api.command(c.op, c.args));
      } else {
        replies.push(await api.status());
      }
    } catch (e) {
      return StepsResult.failed(i, errorText(e as Object));
    }
  }
  return StepsResult.success(replies);
}

function replyBool(reply: string, key: string): boolean {
  const o = parseJsonObject(reply);
  return o !== null && jsonBool(o, key);
}

/** 页面状态。同时只有一串命令在途（busy）；当前子页记在 activeFlow（路由的同步部分） */
export class SyncUiState implements ClipHost, KeyHost {
  private api: SyncCaller;
  private nav: SyncNavPort;
  private platform: SyncPlatform;

  status: SyncStatus = new SyncStatus();
  /** 最近一次读到 / 成功保存的设置：存储摘要、改间隔、总开关都以它为准 */
  saved: SyncForm = new SyncForm();
  devices: SyncDevice[] = [];
  devicesErr: string = '';
  busy: boolean = false;
  /** 会带回新同步密钥的命令在途（建库、建库撞库后的取回）：回执回来前不许关流程，否则密钥被丢、用户从没见过 */
  keyPending: boolean = false;
  message: string | null = null;
  messageError: boolean = false;
  /** 当前打开的子页；null = 主页面 */
  activeFlow: SyncFlow | null = null;

  /** 读到过一次设置与状态：之前不显示「开始配置…」，免得已配置的用户先看到它闪一下 */
  loaded: boolean = false;
  /** 同步间隔对话框开着 */
  intervalEditing: boolean = false;
  private devicesLoaded: boolean = false;

  // 存储表单（向导第 1 步）；机密只在 secret 里，提交即清空
  edit: SyncForm = new SyncForm();
  secret: string = '';

  // 同步密钥：粘贴的、刚生成的（向导建库、重置远端）、「查看…」读到的
  importKey: string = '';
  newKey: string = '';
  keyAck: boolean = false;
  exportedKey: string = '';
  /** 重置远端前照打的确认文字 */
  resetTyped: string = '';
  /** 重置远端时指定的新密钥（可空 = 随机） */
  resetKey: string = '';
  /** 向导建库时改用已有密钥（密钥填在 importKey） */
  wizOwnKey: boolean = false;

  // 向导
  wizStep: WizStep = WizStep.STORAGE;
  wizTestOk: boolean = false;
  wizTestText: string = '';
  wizCanRetry: boolean = false;
  /** 最近一次第 2 步发出的表单与其中 set_secret 的步号（重试用；不含机密） */
  private wizSentForm: SyncForm | null = null;
  private wizSentSecretStep: number | null = null;
  wizRemoteInit: boolean = false;
  /** 向导内容步的开关（与同步页的内容卡各自独立，向导打开时取当前配置） */
  wizContent: SyncContent = new SyncContent();
  /** 内容步排在同步密钥之前（影响标题里的步骤号）；选完内容后去的步骤 */
  wizContentFirst: boolean = false;
  private wizContentThen: WizStep | null = null;
  /** 本机各类资源的体量，说明里显示 */
  localSizes: LocalSizes = new LocalSizes();
  private wizJoined: boolean = false;
  private wizNeedsIdentity: boolean = false;
  wizErr: string = '';
  wizDone: string = '';

  // 配置文本：粘贴的原文、口令（导出与导入共用，关流程即清）
  linkText: string = '';
  linkErr: string = '';
  exportErr: string = '';
  linkPass: string = '';
  /** inspect_link 说要口令（没给或给错） */
  linkNeedPass: boolean = false;
  /** 解析成功、等用户确认的存储信息；非空时界面弹确认框 */
  linkPreview: LinkInspectOk | null = null;
  /** 向导由配置文本预填：存储、密码、密钥都已填好，仍逐步确认 */
  wizFromLink: boolean = false;
  private linkStart: LinkStart | null = null;
  /** 命令在途时显示的一句说明（配合转圈）；空串 = 不显示 */
  busyNote: string = '';

  // 本机身份（向导第 4 步与确认身份共用）
  idView: IdentityView = new IdentityView();
  idLoaded: boolean = false;
  idMode: number = 0;
  idDevPick: number = 0;
  idGroupPick: number = 0;
  idErr: string = '';

  // 点开对话框改的单个值（显示名称、设备号、新建组、重命名组）；null = 没开
  fieldEdit: EditField | null = null;
  fieldText: string = '';
  fieldErr: string = '';

  // 加入其他组：选中的组 (组号, 名称)；null = 没弹框
  joinPick: SyncPair<string, string> | null = null;
  /** true 用组内设置替换本机，false 用本机设置替换组内 */
  joinTheirs: boolean = true;
  joinErr: string = '';

  // 官方同步登录（向导登录步）
  loginPhase: LoginPhase = LoginPhase.IDLE;
  /** `app`（回跳）或 `device`（验证码） */
  loginMethod: string = '';
  loginUrl: string = '';
  loginCode: string = '';
  loginUri: string = '';
  loginErr: string = '';
  /** 错误下方的补充说明（换账号要先清除配置） */
  loginHint: string = '';
  /** 要求登录的账号号（重新登录、导入配置文本） */
  private loginExpect: string | null = null;
  /** 已登录成功的账号号与打码邮箱：存设置或测连接失败时「重试」只重做那一步 */
  private loginAccountId: string | null = null;
  private loginAccount: string = '';
  /** 重新登录而总开关是关的：登录后只写回账号，不重开同步 */
  private reloginKeepOff: boolean = false;
  /** 每收到一次 `login_start` 回执加一：回执之前开始读的状态快照里的登录进度是上一次的，不看 */
  private loginEpoch: number = 0;
  /** 本次登录的编号（`login_start` 回执的 `id`）：只认同编号的登录状态 */
  private loginId: number = 0;
  /** 界面状态已作废（离开同步页、设置页销毁）：迟到的回执不再开浏览器、不再等回跳 */
  private disposed: boolean = false;
  /** 清除结果未知后还要连设置一起轮询的次数 */
  private clearPolls: number = 0;
  private pollTimer: number = -1;
  private polling: boolean = false;

  /** 本界面状态在回跳门禁里的编号 */
  readonly gateOwner: number;

  /** 设备互联组 */
  readonly clip: ClipUiState;
  /** 同步密钥子页的更换状态 */
  readonly key: KeyUiState;

  constructor(api: SyncCaller, nav: SyncNavPort, platform: SyncPlatform, clip: ClipUiState = new ClipUiState(),
    key: KeyUiState = new KeyUiState()) {
    this.clip = clip;
    this.key = key;
    this.api = api;
    this.nav = nav;
    this.platform = platform;
    this.gateOwner = OAuthCallback.nextOwner();
  }

  /**
   * 建好后调一次（界面层在 @Observed 包装之后调，回调里的 this 才是被观察的那个）：
   * 上一个界面状态留下的应用内登录已没人接，取消并提示
   */
  attach(): void {
    this.clip.bind(this, this.platform);
    this.key.bind(this);
    if (OAuthCallback.gate.register(this.gateOwner)) {
      this.sendLoginCancel();
      this.showMessage('登录已中断，请重新登录', true);
    }
  }

  /** 离开同步页或设置页销毁：取消进行中的登录并注销，之后的回跳不再转交给本界面状态 */
  dispose(): void {
    this.disposed = true;
    this.stopPolling();
    this.clip.dispose();
    this.key.dispose();
    if (this.loginWaiting) {
      this.sendLoginCancel();
    }
    this.settleLogin(LoginPhase.IDLE);
    OAuthCallback.gate.unregister(this.gateOwner);
  }

  get flow(): SyncFlow | null {
    return this.activeFlow;
  }

  /** 主页面形态：未知存储类型压过状态里的 joined */
  get mode(): PageMode {
    return pageMode(this.status.configured, this.saved);
  }

  /** 内容步顶上一行：云端已有什么 */
  get wizContentHint(): string {
    if (this.wizContentFirst && !this.wizRemoteInit) {
      return '云端还没有数据。';
    }
    if (this.wizContentFirst) {
      const u = this.status.usage;
      return u !== null ? cloudContentLine(u, this.status.usageBusy) : '';
    }
    return cloudContentLine(this.status.usage, this.status.usageBusy);
  }

  private today(): LocalDate {
    return todayIn(SyncZone.system(), this.platform.nowMs());
  }

  // ── 读取 ──

  /** 页面开着时的轮询：首次读取失败（核心还没就绪）时接着重试；清除结果未知时连设置一起读 */
  startPolling(): void {
    if (this.polling) {
      return;
    }
    this.polling = true;
    this.clip.refreshPlatform();
    this.platform.localSizes().then((s: LocalSizes): void => {
      this.localSizes = s;
    }).catch((): void => {});
    this.pollOnce(true);
  }

  stopPolling(): void {
    this.polling = false;
    if (this.pollTimer >= 0) {
      clearTimeout(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  private pollOnce(first: boolean): void {
    const work: Promise<void> = first || !this.loaded || this.clearPending() ? this.reload() : this.refreshStatus();
    work.catch((): void => {}).finally((): void => {
      if (this.polling) {
        this.pollTimer = setTimeout((): void => this.pollOnce(false), POLL_MS);
      }
    });
  }

  /** 读设置与状态（已加入时连设备名册）。有命令在途时不读设置：读到的可能是写之前的 */
  async reload(): Promise<void> {
    const epoch = this.loginEpoch;
    let settings = '';
    let st = '';
    try {
      settings = await this.api.getSettings();
      st = await this.api.status();
    } catch (e) {
      this.showMessage('输入法核心未就绪，同步不可用：' + errorText(e as Object), true);
      return;
    }
    if (!this.loaded && this.messageError) {
      // 首次读取前的「未就绪」已过时
      this.message = null;
    }
    if (!this.busy) {
      this.applyForm(parseForm(settings));
    }
    this.applyStatus(parseStatus(st), epoch === this.loginEpoch);
    this.loaded = true;
    if (this.clearPolls > 0 && !this.busy) {
      this.clearPolls--;
      if (!this.status.configured && !hasResidue(this.status.hasSecret, this.saved)) {
        this.clearPolls = 0;
        this.afterClear();
        this.showMessage('已清除同步配置');
      }
    }
  }

  async refreshStatus(): Promise<void> {
    const epoch = this.loginEpoch;
    let s = '';
    try {
      s = await this.api.status();
    } catch (e) {
      return;
    }
    this.applyStatus(parseStatus(s), epoch === this.loginEpoch);
  }

  private applyStatus(s: SyncStatus, loginFresh: boolean): void {
    this.status = s;
    if (pageMode(s.configured, this.saved) === PageMode.CONFIGURED && !this.devicesLoaded) {
      this.devicesLoaded = true;
      this.loadDevices();
    }
    if (loginFresh) {
      this.onLoginStatus(s.login);
    }
  }

  /**
   * 已保存的设置落到界面。存储表单只在向导没打开时跟着回到已保存的样子：
   * 命令失败后的兜底刷新不能冲掉填了一半的内容（草稿保护）。
   */
  private applyForm(f: SyncForm): void {
    this.saved = f;
    if (this.flow !== SyncFlow.WIZARD) {
      this.resetStorageForm();
    }
  }

  /** 改了存储表单：上次校验的错误已过时 */
  editStorage(f: SyncForm): void {
    this.edit = f;
    this.wizErr = '';
  }

  editSecret(s: string): void {
    this.secret = s;
    this.wizErr = '';
  }

  private resetStorageForm(): void {
    this.edit = wizardForm(this.saved);
    this.secret = '';
  }

  /** 拉一次设备名册（后台，不占 busy） */
  loadDevices(): void {
    executeSteps(this.api, [new CommandStep('list_devices')]).then((r: StepsResult): void => {
      if (r.ok) {
        this.devicesErr = '';
        this.devices = parseDevices(r.replies[0]);
      } else {
        const f = failureText('读取设备列表', r.error);
        if (!f.second) {
          this.devicesErr = f.first;
        }
      }
    });
  }

  /** 命令之后：设置、状态、名册都再读一次 */
  private refreshAll(): void {
    this.reload().catch((): void => {}).finally((): void => {
      if (this.mode === PageMode.CONFIGURED) {
        this.loadDevices();
      }
    });
  }

  // ── 执行 ──

  /** 依次执行，遇错即停；结果交给 done，之后兜底刷新。返回是否发出（忙时不发） */
  private run(steps: SyncStep[], done: (r: StepsResult) => void, refresh: boolean = true,
    yieldsKey: boolean = false, note: string = ''): boolean {
    if (this.busy) {
      return false;
    }
    this.busy = true;
    this.busyNote = note;
    this.keyPending = yieldsKey;
    executeSteps(this.api, steps).then((r: StepsResult): void => {
      this.busy = false;
      this.busyNote = '';
      this.keyPending = false;
      done(r);
      if (refresh) {
        this.refreshAll();
      }
    });
    return true;
  }

  /** 设备互联与密钥页用的执行入口：占 busy、遇错即停；失败原因原样给出（那边自己翻成可操作的话） */
  runSteps(steps: SyncStep[], done: ReplyDone): void {
    this.run(steps, (r: StepsResult): void => {
      if (r.ok) {
        done(r.replies, null);
      } else {
        done(null, r.error);
      }
    });
  }

  /** 不占 busy 的单条命令（读附近设备、重读密钥）；界面作废后不再回调 */
  quietCommand(op: string, done: OneDone): void {
    this.detachedCommand(op, (reply: string | null, error: string | null): void => {
      if (!this.disposed) {
        done(reply, error);
      }
    });
  }

  /** 同上，但离开同步页后回执照样回来：配对窗口靠它收尾 */
  detachedCommand(op: string, done: OneDone): void {
    executeSteps(this.api, [new CommandStep(op)]).then((r: StepsResult): void => {
      if (r.ok) {
        done(r.replies[0], null);
      } else {
        done(null, r.error);
      }
    });
  }

  clipSaved(c: SyncClip): void {
    this.saved = this.saved.copy({ clip: c });
  }

  say(text: string, error: boolean): void {
    this.showMessage(text, error);
  }

  confirm(title: string, text: string, confirmText: string, danger: boolean, onConfirm: () => void,
    onDismiss: () => void): void {
    this.platform.confirm(title, text, confirmText, danger, onConfirm, onDismiss);
  }

  /** 危险操作的确认框：忙时不弹，取消什么都不做 */
  private askDanger(title: string, text: string, confirmText: string, onConfirm: () => void): void {
    if (!this.busy) {
      this.confirm(title, text, confirmText, true, onConfirm, (): void => {});
    }
  }

  /** 简单命令：成功 / 失败各给一句提示 */
  private runSimple(label: string, steps: SyncStep[], ok: string, onOk: ((replies: string[]) => void) | null = null): void {
    this.message = null;
    this.run(steps, (r: StepsResult): void => {
      if (r.ok) {
        if (ok.length > 0) {
          this.showMessage(ok);
        }
        if (onOk !== null) {
          onOk(r.replies);
        }
      } else {
        this.failed(label, r.error);
      }
    });
  }

  showMessage(text: string, error: boolean = false): void {
    this.message = text;
    this.messageError = error;
  }

  /** 子页做完关掉后的结果：主页面停在原来的滚动位置，页内提示可能在屏幕外，用 Toast */
  private toast(text: string): void {
    this.message = null;
    this.platform.toast(text);
  }

  private failed(label: string, e: string): void {
    const f = failureText(label, e);
    this.showMessage(f.first, !f.second);
  }

  // ── 状态区 ──

  syncNow(): void {
    this.runSimple('立即同步', [new CommandStep('sync_now')], '已开始同步');
  }

  /** 总开关：只改启用开关；忙时不发，开关仍显示已保存的状态 */
  setMaster(on: boolean): void {
    if (this.busy) {
      return;
    }
    const steps = masterSwitchSteps(this.saved, on);
    this.runSimple(on ? '启用同步' : '停用同步', steps, on ? '已启用同步' : '已停用同步', (): void => {
      this.saved = this.saved.copy({ enabled: on });
    });
  }

  openInterval(): void {
    if (!this.busy) {
      this.intervalEditing = true;
    }
  }

  closeInterval(): void {
    this.intervalEditing = false;
  }

  /** 间隔对话框「保存」：钳到范围内，没变只关框 */
  saveInterval(text: string): void {
    this.intervalEditing = false;
    const f = intervalChange(this.saved, clampInterval(text));
    if (f === null) {
      return;
    }
    this.saved = f;
    this.runSimple('保存同步间隔', [new SetSettingsStep(f.toSettingsJson())], '');
  }

  /** 同步内容开关：只改 content，改了即存；忙时不发，开关仍显示已保存的状态 */
  setContent(c: SyncContent): void {
    if (this.busy || c.equals(this.saved.content)) {
      return;
    }
    const steps = contentSwitchSteps(this.saved, c);
    this.runSimple('保存同步内容', steps, '', (): void => {
      this.saved = this.saved.copy({ content: c });
    });
  }

  /** 重算远端空间占用；核心后台进行，结果见状态里的 usage */
  refreshUsage(): void {
    if (!canRefreshUsage(this.status, this.busy)) {
      return;
    }
    this.runSimple('统计空间占用', [new CommandStep('refresh_usage')], '');
  }

  openPurge(): void {
    this.open(SyncFlow.PURGE);
  }

  openUsage(): void {
    this.open(SyncFlow.USAGE);
  }

  /** 清除已移除设备的数据页「清除」：再确认一次 */
  askPurge(): void {
    const n = this.status.removedWithData.length;
    if (n > 0) {
      this.askDanger(SyncFlow.PURGE.title, purgeConfirmText(n), '清除', (): void => this.confirmPurge());
    }
  }

  confirmPurge(): void {
    const devs = this.status.removedWithData;
    if (devs.length === 0) {
      return;
    }
    this.message = null;
    this.run(purgeSteps(devs), (r: StepsResult): void => {
      if (r.ok) {
        if (this.flow === SyncFlow.PURGE) {
          this.up();
        }
        this.toast('已清除');
      } else {
        this.failed('清除已移除设备的数据', purgeFailure(r.at, devs, r.error));
      }
    });
  }

  /** 状态卡「确认删除…」 */
  askMassDelete(): void {
    this.askDanger('确认删除并同步', MASS_DELETE_WARN, '删除并同步', (): void => this.confirmMassDelete());
  }

  confirmMassDelete(): void {
    this.runSimple('确认删除', [new CommandStep('confirm_mass_delete')], '已确认，将把这些删除同步到所有设备');
  }

  /** 设备列表里的「移除」 */
  askRemoveDevice(id: string): void {
    this.askDanger('移除设备', '移除「' + this.deviceTitle(id) + '」。' + REMOVE_DEVICE_WARN, '移除',
      (): void => this.removeDevice(id));
  }

  /** 移除按钮在设备区，页内提示在状态卡下面可能看不到：成功用 Toast */
  removeDevice(id: string): void {
    this.runSimple('移除设备', [new CommandStep('remove_device', removeDeviceArgs(id))], '', (): void => {
      this.toast('已移除该设备');
    });
  }

  /** 确认框里的设备名 */
  deviceTitle(id: string): string {
    for (const d of this.devices) {
      if (d.id === id) {
        return d.title;
      }
    }
    return id;
  }

  // ── 流程开关 ──

  /** 正显示新生成的同步密钥、还没勾「我已保存」：不让前进或关闭 */
  private keyUnacked(): boolean {
    return this.newKey.length > 0 && !this.keyAck;
  }

  private clearSecrets(keepKey: boolean = false): void {
    this.secret = '';
    if (!keepKey) {
      this.importKey = '';
    }
    this.linkText = '';
    this.linkPass = '';
  }

  private clearNewKey(): void {
    this.newKey = '';
    this.keyAck = false;
  }

  /** 子页现在关不得：生成密钥在途，新密钥没确认保存，重置在途（新密钥还没回来，回来没处显示） */
  get closeBlocked(): boolean {
    return this.keyPending || this.keyUnacked() || (this.flow === SyncFlow.RESET && this.busy);
  }

  /** 关子页（取消、完成）回上一层；关不得时说明原因 */
  closeFlow(): void {
    if (this.keyPending) {
      this.showMessage('正在生成同步密钥，请稍候');
      return;
    }
    if (this.keyUnacked()) {
      this.showMessage('请先保存同步密钥并勾选「' + KEY_ACK + '」', true);
      return;
    }
    if (this.closeBlocked) {
      return;
    }
    this.up();
  }

  /** 回上一层：二级子页回上级，一级子页回主页面 */
  private up(): void {
    if (this.activeFlow !== null) {
      this.navigate(this.activeFlow.parent);
    }
  }

  /** 到某个子页（null = 主页面）：先切当前子页并做离开的收尾，再动路由 */
  private navigate(target: SyncFlow | null): void {
    const from = flowPath(this.activeFlow);
    const to = flowPath(target);
    let same = 0;
    while (same < from.length && same < to.length && from[same] === to[same]) {
      same++;
    }
    this.setFlow(target);
    let depth = from.length;
    // 两边都有剩余的层时留一层来替换
    const keep = same < to.length && depth > same ? same + 1 : same;
    while (depth > keep) {
      this.nav.pop();
      depth--;
    }
    for (let i = same; i < to.length; i++) {
      if (i < depth) {
        this.nav.replace(to[i]);
      } else {
        this.nav.push(to[i]);
      }
    }
  }

  private setFlow(next: SyncFlow | null): void {
    const old = this.activeFlow;
    if (old === next) {
      return;
    }
    if (old !== null) {
      this.flowLeft();
    }
    this.activeFlow = next;
    // 配对页的查找与发码窗口跟着子页起停
    this.clip.onFlow(old, next);
  }

  /**
   * 子页不是经本类打开的（从通知直达、恢复）：能接上就把它记为当前子页，返回是否接上。
   * 只有互传记录没有草稿、可以直接进；其余子页由界面退回主页面
   */
  adoptFlow(f: SyncFlow): boolean {
    if (this.activeFlow !== f && f === SyncFlow.TRANSFER) {
      this.setFlow(f);
    }
    return this.activeFlow === f;
  }

  /** 子页组件消失（系统返回手势、标题栏返回）：还记着它就补做离开的收尾，回到它的上级 */
  flowLeftBy(f: SyncFlow): void {
    const cur = this.activeFlow;
    if (cur === f) {
      this.setFlow(f.parent);
    } else if (cur !== null && cur.parent === f) {
      this.setFlow(null);
    }
  }

  /** 离开了某个子页：已完成的步骤不回滚，输入的机密与读到的密钥清掉 */
  private flowLeft(): void {
    this.message = null;
    this.wizFromLink = false;
    this.linkStart = null;
    this.cancelLogin();
    this.clearSecrets();
    this.clearNewKey();
    this.linkPreview = null;
    this.linkNeedPass = false;
    this.linkErr = '';
    this.exportErr = '';
    this.exportedKey = '';
    this.resetTyped = '';
    this.resetKey = '';
    this.fieldEdit = null;
    this.joinPick = null;
    this.key.reset();
    this.resetStorageForm();
  }

  private open(f: SyncFlow): void {
    this.message = null;
    this.navigate(f);
  }

  /** 设备配对、互传记录、设备列表、同步组这类不需要准备草稿的子页 */
  openSub(f: SyncFlow): void {
    this.open(f);
  }

  /** 开始配置 / 重新配置：同一个向导，表单预填已保存的存储 */
  openWizard(): void {
    this.wizFromLink = false;
    this.linkStart = null;
    this.resetStorageForm();
    this.clearSecrets();
    this.clearNewKey();
    this.wizStep = WizStep.STORAGE;
    this.wizTestOk = false;
    this.wizTestText = '';
    this.wizCanRetry = false;
    this.wizSentForm = null;
    this.wizSentSecretStep = null;
    this.wizRemoteInit = false;
    this.wizOwnKey = false;
    this.wizContentThen = null;
    this.wizContentFirst = false;
    this.wizContent = this.saved.content;
    this.wizJoined = false;
    this.wizNeedsIdentity = false;
    this.wizErr = '';
    this.wizDone = '';
    this.resetIdentity();
    this.resetLogin();
    this.open(SyncFlow.WIZARD);
  }

  openLinkImport(): void {
    this.clearSecrets();
    this.linkErr = '';
    this.linkPreview = null;
    this.linkNeedPass = false;
    this.resetLogin();
    this.open(SyncFlow.LINK_IMPORT);
  }

  openLinkExport(): void {
    this.linkPass = '';
    this.exportErr = '';
    this.open(SyncFlow.LINK_EXPORT);
  }

  openIdentity(): void {
    this.resetIdentity();
    this.open(SyncFlow.IDENTITY);
    this.loadIdentity();
  }

  /** 打开改值对话框（显示名称、设备号、新建组、重命名组） */
  openField(f: EditField): void {
    if (this.busy) {
      return;
    }
    this.fieldText = fieldInitial(f, this.status.device, this.saved, this.status.groupName);
    this.fieldErr = '';
    this.fieldEdit = f;
  }

  editFieldText(t: string): void {
    this.fieldText = t;
    this.fieldErr = '';
  }

  closeField(): void {
    this.fieldEdit = null;
    this.fieldErr = '';
  }

  /** 对话框「确定」：校验不过在框内说；没变直接关；成功关框并提示，失败原因留在框内 */
  submitField(): void {
    const f = this.fieldEdit;
    if (f === null || this.busy) {
      return;
    }
    const p: SyncPlan = fieldPlan(f, this.fieldText, this.status.device, this.saved, this.status.groupName);
    if (p instanceof PlanInvalid) {
      this.fieldErr = (p as PlanInvalid).reason;
      return;
    }
    const steps = (p as PlanRun).steps;
    if (steps.length === 0) {
      this.closeField();
      return;
    }
    this.fieldErr = '';
    this.run(steps, (r: StepsResult): void => {
      if (r.ok) {
        if (this.fieldEdit === f) {
          this.closeField();
        }
        this.toast('已保存');
        return;
      }
      const t = failureText(f.action, r.error).first;
      if (this.fieldEdit === f) {
        this.fieldErr = t;
      } else {
        this.showMessage(t, true);
      }
    });
  }

  /** 加入其他组页点了某个组：弹框选以哪边设置为准 */
  openJoin(id: string, name: string): void {
    if (this.busy) {
      return;
    }
    this.joinTheirs = true;
    this.joinErr = '';
    this.joinPick = new SyncPair<string, string>(id, name);
  }

  closeJoin(): void {
    this.joinPick = null;
  }

  /** 加入选中的组；成功回主页面 */
  join(): void {
    const pick = this.joinPick;
    if (pick === null || this.busy) {
      return;
    }
    this.joinErr = '';
    this.run(groupChangeCommands(new GroupJoin(pick.first, this.joinTheirs)), (r: StepsResult): void => {
      if (r.ok) {
        this.joinPick = null;
        if (this.flow === SyncFlow.GROUP_JOIN || this.flow === SyncFlow.GROUP) {
          this.navigate(null);
        }
        this.toast('已加入');
        return;
      }
      const t = failureText('加入同步组', r.error).first;
      if (this.joinPick !== null) {
        this.joinErr = t;
      } else {
        this.showMessage(t, true);
      }
    });
  }

  /** 更换 / 生成密钥后重读，页面上的显示跟着变 */
  reloadKey(): void {
    this.exportedKey = '';
    this.quietCommand('export_key', (reply: string | null): void => {
      const key = reply !== null ? keyFromReply(reply) : null;
      // 等回执期间离开了密钥页：不留在内存里
      if (this.flow === SyncFlow.KEY_VIEW && key !== null) {
        this.exportedKey = key;
      }
    });
  }

  /** 先进页（显示「正在读取…」），密钥回来再填进去；失败就退回 */
  openKeyView(): void {
    this.exportedKey = '';
    this.key.reset();
    this.open(SyncFlow.KEY_VIEW);
    // 还没有密钥（只用设备互联）时没有可读的
    if (this.status.keyState === KeyState.NONE) {
      return;
    }
    this.run([new CommandStep('export_key')], (r: StepsResult): void => {
      if (this.flow !== SyncFlow.KEY_VIEW) {
        return;
      }
      const key = r.ok ? keyFromReply(r.replies[0]) : null;
      if (key !== null) {
        this.exportedKey = key;
      } else if (!r.ok) {
        this.up();
        this.failed('读取同步密钥', r.error);
      } else {
        this.up();
        this.showMessage('同步线程没有返回同步密钥', true);
      }
    }, false);
  }

  /** 重置远端；prefillKey 是从密钥页带来的指定密钥（先进页再填，见文件头） */
  openReset(prefillKey: string = ''): void {
    this.clearNewKey();
    this.open(SyncFlow.RESET);
    this.resetTyped = '';
    this.resetKey = prefillKey;
  }

  /** 重置页主按钮：再确认一次 */
  askReset(): void {
    if (resetReady(this.resetTyped, this.resetKey, this.busy)) {
      this.askDanger(SyncFlow.RESET.title, RESET_CONFIRM_TEXT, '重置', (): void => this.confirmReset());
    }
  }

  confirmReset(): void {
    if (!resetReady(this.resetTyped, this.resetKey, this.busy)) {
      return;
    }
    const chosen: KeyCheck = resetKeyCheck(this.resetKey);
    if (!(chosen instanceof CheckOk)) {
      return;
    }
    this.run([new CommandStep('reset_remote', resetArgs((chosen as CheckOk).key))], (r: StepsResult): void => {
      if (!r.ok) {
        if (this.flow === SyncFlow.RESET) {
          this.failed('重置远端', r.error);
        }
        return;
      }
      const key = keyFromReply(r.replies[0]);
      if (this.flow === SyncFlow.RESET && key !== null) {
        this.keyAck = false;
        this.newKey = key;
      } else {
        // 没拿到新密钥就不留页（可在「查看…」里看）
        if (this.flow === SyncFlow.RESET) {
          this.up();
        }
        this.toast('远端已重置，将以本机数据为准重新上传');
      }
    }, true, false, BUSY_RESET);
  }

  copyKey(key: string): void {
    this.platform.copy('sync-key', key, true);
    this.showMessage('已复制同步密钥，粘贴到别的设备后请清空剪贴板');
  }

  /** 导出配置文本并复制；口令留空不加密，非空至少 8 位。回执含全部凭据，只进剪贴板 */
  copyLink(): void {
    this.message = null;
    this.exportErr = '';
    const p: SyncPlan = exportLinkSteps(this.linkPass);
    if (p instanceof PlanInvalid) {
      this.exportErr = (p as PlanInvalid).reason;
      return;
    }
    this.run((p as PlanRun).steps, (r: StepsResult): void => {
      const got = r.ok ? exportReply(r.replies[0]) : null;
      if (got !== null) {
        this.platform.copy('sync-config', got.first, true);
        this.showMessage(exportCopiedText(got.second));
      } else if (!r.ok) {
        const f = failureText('导出配置文本', r.error);
        if (f.second || this.flow !== SyncFlow.LINK_EXPORT) {
          this.showMessage(f.first, !f.second);
        } else {
          this.exportErr = f.first;
        }
      } else {
        this.exportErr = '同步线程没有返回配置文本';
      }
    }, false);
  }

  // ── 清除同步配置 ──

  /** 「清除同步配置…」 */
  askClear(): void {
    this.askDanger('清除同步配置', CLEAR_WHAT + '\n\n' + CLEAR_KEEP, '清除', (): void => this.clearConfig());
  }

  /** 清掉本机同步配置回到未配置；不动词库、学习数据与远端。核心最长阻塞 60 秒 */
  clearConfig(): void {
    this.showMessage('正在清除同步配置…');
    this.run(clearConfigSteps(), (r: StepsResult): void => {
      if (r.ok) {
        this.afterClear();
        this.showMessage('已清除同步配置');
      } else {
        const f = clearFailure(r.error);
        this.showMessage(f.first, !f.second);
        // 结果未知：之后的轮询连设置一起读，清完了就回到未配置
        if (r.error.trim() === CLEAR_UNKNOWN) {
          this.clearPolls = CLEAR_POLLS;
        }
      }
    });
  }

  clearPending(): boolean {
    return this.clearPolls > 0;
  }

  /** 本地先回到未配置，不等刷新：期间点「开始配置…」不会预填旧存储、也不会因旧的 has_secret 免填密码 */
  private afterClear(): void {
    this.devices = [];
    this.devicesErr = '';
    this.devicesLoaded = false;
    this.status = new SyncStatus({ installed: this.status.installed });
    this.applyForm(new SyncForm());
  }

  // ── 从配置文本导入 ──

  editLinkText(t: string): void {
    this.linkText = t;
    this.linkPreview = null;
    this.linkErr = '';
  }

  get linkPassVisible(): boolean {
    return this.linkNeedPass || linkNeedsPassphrase(this.linkText);
  }

  /** 「下一步」：inspect_link（带 reveal）只解析不连接；要口令就显示口令框，解析成功弹确认框，确认后进向导 */
  inspectLink(): void {
    if (this.busy) {
      return;
    }
    const pass = this.linkPassVisible ? this.linkPass : '';
    const p = inspectLinkSteps(this.linkText, pass);
    if (p instanceof PlanInvalid) {
      this.linkErr = (p as PlanInvalid).reason;
      return;
    }
    this.linkErr = '';
    this.run((p as PlanRun).steps, (r: StepsResult): void => {
      if (this.flow !== SyncFlow.LINK_IMPORT) {
        return;
      }
      if (!r.ok) {
        this.linkErr = importLinkFailure(r.error).first;
        return;
      }
      const v: LinkInspect = parseInspect(r.replies[0]);
      if (v instanceof LinkInspectOk) {
        // 已存官方账号时换另一个官方账号：同步只认已保存的账号，不登录，直接说明
        if (linkSwitchesAccount(this.saved, v as LinkInspectOk)) {
          this.linkErr = LINK_SWITCH_ACCOUNT;
        } else {
          this.showLinkPreview(v as LinkInspectOk);
        }
      } else if (v instanceof LinkInspectNeedPassphrase) {
        this.linkNeedPass = true;
        this.linkErr = (v as LinkInspectNeedPassphrase).message;
      } else {
        this.linkErr = (v as LinkInspectBad).message;
      }
    }, false, false, BUSY_INSPECT);
  }

  /** 解析成功：弹确认框显示存储与账号 */
  private showLinkPreview(p: LinkInspectOk): void {
    this.linkPreview = p;
    this.confirm('使用这个存储？', importConfirmText(p, this.mode === PageMode.CONFIGURED), '下一步', false,
      (): void => this.importLink(), (): void => this.dismissLinkPreview());
  }

  /** 确认框关掉（不导入） */
  dismissLinkPreview(): void {
    this.linkPreview = null;
  }

  /** 确认存储位置后进向导：存储、密码、同步密钥按配置文本预填，之后每步照常可见可改 */
  importLink(): void {
    const p = this.linkPreview;
    if (p === null || this.busy) {
      return;
    }
    const start = linkStart(p, this.saved);
    this.openWizard();
    this.linkStart = start;
    this.wizFromLink = true;
    this.edit = start.form;
    this.secret = start.secret;
    this.importKey = start.key;
  }

  // ── 向导 ──

  /** 「下一步」/「确定」/「完成」：按当前步骤校验、发命令；回执到了才前进 */
  wizardNext(): void {
    if (this.busy) {
      return;
    }
    switch (this.wizStep) {
      case WizStep.STORAGE:
        this.wizardStorageNext();
        break;
      case WizStep.TEST:
        if (this.wizTestOk) {
          this.afterConnected(WizStep.TEST, this.wizJoined, this.wizNeedsIdentity, '');
        }
        break;
      case WizStep.CONTENT:
        this.wizardContentNext();
        break;
      case WizStep.LOGIN:
        // 登录成功后自动往下走
        break;
      case WizStep.KEY:
        this.wizardKeyNext();
        break;
      case WizStep.IDENTITY:
        this.confirmIdentity();
        break;
      case WizStep.DONE:
        this.closeFlow();
        break;
      default:
        break;
    }
  }

  private wizardStorageNext(): void {
    const form = this.edit;
    const s = this.secret;
    const err = checkWizardStorage(this.saved, form, this.status.hasSecret, s);
    if (err !== null) {
      this.wizErr = err;
      return;
    }
    // 官方同步：先登录，成功后才存设置、测连接
    if (form.kind === BackendKind.OFFICIAL) {
      this.wizSentForm = form;
      this.wizSentSecretStep = null;
      this.clearSecrets(this.wizFromLink);
      this.go(nextStep(WizStep.STORAGE, false, 'official', false), WizStep.STORAGE, '');
      if (this.wizFromLink) {
        this.loginExpect = this.linkStart !== null ? this.linkStart.expectAccount : null;
      }
      this.startLogin('app');
      return;
    }
    // wizardTestSteps 里 set_secret 紧跟在写设置之后
    const steps = wizardTestSteps(form, s);
    this.wizSentForm = form;
    this.wizSentSecretStep = s.length > 0 ? 1 : null;
    this.clearSecrets(this.wizFromLink);
    this.wizTestOk = false;
    this.wizTestText = '';
    this.go(WizStep.TEST, WizStep.STORAGE, '');
    this.runWizardTest(steps);
  }

  /** 选好内容：存进设置，再去内容步之后的地方（存储设置已在测试连接那步存下） */
  private wizardContentNext(): void {
    const base = this.wizSentForm ?? this.saved;
    const form = base.copy({ enabled: true, content: this.wizContent });
    this.run([new SetSettingsStep(form.toSettingsJson())], (r: StepsResult): void => {
      if (this.flow !== SyncFlow.WIZARD) {
        return;
      }
      if (r.ok) {
        const then = this.wizContentThen;
        if (then !== null) {
          this.wizContentThen = null;
          this.go(then, WizStep.CONTENT, '');
        }
      } else {
        this.wizErr = keyErrorText('保存同步内容', r.error);
      }
    }, true, false, BUSY_CONTENT);
  }

  private wizardKeyNext(): void {
    // 已生成同步密钥：勾了「我已保存」才完成
    if (this.newKey.length > 0) {
      if (this.keyAck) {
        this.go(WizStep.DONE, WizStep.KEY, 'init');
      }
      return;
    }
    const p = wizardKeySteps(this.wizRemoteInit, this.importKey,
      useOwnKey(this.wizOwnKey, this.wizFromLink, this.importKey));
    if (p instanceof PlanInvalid) {
      this.wizErr = (p as PlanInvalid).reason;
      return;
    }
    this.wizErr = '';
    if (this.wizRemoteInit) {
      this.runWizardImport((p as PlanRun).steps);
    } else {
      this.runWizardCreate((p as PlanRun).steps);
    }
  }

  /** 连接测试（或官方登录）通过之后：已加入或远端为空去内容步，否则去同步密钥步；重新登录不问内容 */
  private afterConnected(from: WizStep, joined: boolean, needs: boolean, mode: string): void {
    const next = nextStep(from, joined, this.wizRemoteInit ? '' : 'empty', needs);
    const identityOrDone = needs ? WizStep.IDENTITY : WizStep.DONE;
    if (next === WizStep.CONTENT && mode === 'relogin') {
      this.go(identityOrDone, from, mode);
    } else if (next === WizStep.CONTENT) {
      this.enterContent(joined ? identityOrDone : WizStep.KEY, from, mode, true);
    } else {
      this.go(next, from, mode);
    }
  }

  /** 进内容步：开关取当前配置；then 是选完后去的步骤；first 表示内容步排在同步密钥之前 */
  private enterContent(then: WizStep, from: WizStep, mode: string, first: boolean): void {
    this.wizContentFirst = first;
    this.wizContentThen = then;
    this.wizContent = this.saved.content;
    this.go(WizStep.CONTENT, from, mode);
    // 已加入同步库、还没选内容时统计一次云端，选择才有依据
    if (!first) {
      this.refreshUsage();
    }
  }

  /** 第 2 步「重试」：密码已存上，只重发设置与测试 */
  retryTest(): void {
    const form = this.wizSentForm;
    if (form === null) {
      return;
    }
    this.wizSentSecretStep = null;
    this.wizErr = '';
    this.wizCanRetry = false;
    this.runWizardTest(wizardTestSteps(form, ''));
  }

  /** 「上一步」：同步密钥已生成就回不去了 */
  wizardBack(): void {
    if (this.newKey.length > 0) {
      return;
    }
    const back = backStep(this.wizStep);
    if (back === null) {
      return;
    }
    if (this.wizStep === WizStep.LOGIN) {
      this.cancelLogin();
      this.loginExpect = null;
      this.reloginKeepOff = false;
    }
    if (this.wizFromLink) {
      // 回到存储步：配置文本里的密码与密钥仍在，可再改
      const st = this.linkStart;
      if (st !== null) {
        this.secret = this.secret.length > 0 ? this.secret : st.secret;
        this.importKey = this.importKey.length > 0 ? this.importKey : st.key;
      }
    } else {
      this.importKey = '';
    }
    this.go(back, this.wizStep, '');
  }

  private go(step: WizStep, from: WizStep, mode: string): void {
    this.wizErr = '';
    this.message = null;
    if (step === WizStep.DONE) {
      this.wizDone = doneText(from, mode);
    }
    this.wizStep = step;
    if (step === WizStep.IDENTITY) {
      this.resetIdentity();
      this.loadIdentity();
    }
  }

  /** 测试连接（或绑定登录）的回执：最后一步是读状态，倒数第二步是测试连接 */
  private takeTestReplies(r: StepsResult): SyncStatus {
    const reply = r.replies[r.replies.length - 2];
    const st = parseStatus(r.replies[r.replies.length - 1]);
    this.status = st;
    this.wizRemoteInit = replyBool(reply, 'remote_initialized');
    this.wizJoined = replyBool(reply, 'joined');
    this.wizNeedsIdentity = st.needsIdentity;
    return st;
  }

  private runWizardTest(steps: SyncStep[]): void {
    this.run(steps, (r: StepsResult): void => {
      if (this.flow !== SyncFlow.WIZARD) {
        return;
      }
      if (r.ok) {
        this.takeTestReplies(r);
        this.wizTestText = connectionText(r.replies[r.replies.length - 2]);
        this.wizErr = '';
        this.wizCanRetry = false;
        this.wizTestOk = true;
      } else {
        this.wizTestOk = false;
        this.wizCanRetry = canRetryTest(this.wizSentSecretStep, r.at);
        this.wizErr = keyErrorText('测试连接', r.error);
      }
    }, true, false, BUSY_CONNECT);
  }

  private runWizardCreate(steps: SyncStep[]): void {
    this.run(steps, (r: StepsResult): void => {
      if (this.flow !== SyncFlow.WIZARD) {
        return;
      }
      if (r.ok) {
        // 库已建好但没拿到密钥：直接完成，可在「服务器」里查看
        const key = keyFromReply(r.replies[0]);
        if (key !== null) {
          this.showNewKey(key);
        } else {
          this.go(WizStep.DONE, WizStep.KEY, 'init');
        }
      } else {
        this.createFailed(r.error);
      }
    }, true, true, BUSY_CREATE);
  }

  private runWizardImport(steps: SyncStep[]): void {
    this.run(steps, (r: StepsResult): void => {
      if (this.flow !== SyncFlow.WIZARD) {
        return;
      }
      if (r.ok) {
        this.status = parseStatus(r.replies[r.replies.length - 1]);
        this.clearSecrets();
        this.enterContent(WizStep.IDENTITY, WizStep.KEY, 'import', false);
      } else if (r.error.includes(REMOTE_EMPTY)) {
        // 远端其实是空的：改成生成形态
        this.keyForm(false, r.error);
      } else {
        this.wizErr = keyErrorText('加入同步库', r.error);
      }
    }, true, false, BUSY_JOIN);
  }

  /**
   * 建库时报远端已有同步库：可能是上次建库其实成功了而回执丢了。先测一次连接看本机密钥能不能解开它，
   * 能就取回同步密钥补给用户确认保存，不能就只能粘贴加入。
   */
  private createFailed(e: string): void {
    if (!e.includes(REMOTE_TAKEN)) {
      this.wizErr = keyErrorText('生成同步密钥', e);
      return;
    }
    this.run([new CommandStep('test_connection')], (r: StepsResult): void => {
      if (this.flow !== SyncFlow.WIZARD) {
        return;
      }
      const joined = r.ok && replyBool(r.replies[0], 'joined');
      if (!r.ok) {
        this.wizErr = keyErrorText('测试连接', r.error);
      } else if (!joined) {
        this.keyForm(true, REMOTE_TAKEN_MSG);
      } else {
        this.run([new CommandStep('export_key')], (x: StepsResult): void => {
          if (this.flow !== SyncFlow.WIZARD) {
            return;
          }
          const key = x.ok ? keyFromReply(x.replies[0]) : null;
          if (key !== null) {
            this.showNewKey(key);
          } else {
            this.keyForm(true, REMOTE_TAKEN_MSG);
          }
        }, true, true);
      }
    }, true, true);
  }

  /** 向导建库步「使用已有密钥」开关 */
  setOwnKey(on: boolean): void {
    this.wizOwnKey = on;
    this.importKey = '';
    this.wizErr = '';
  }

  /** 切到粘贴（join）或生成形态，并说明原因；粘贴框清空 */
  private keyForm(join: boolean, why: string): void {
    // 配置文本带来的密钥在改成生成形态时留着：就用它建库
    if (join || !this.wizFromLink) {
      this.importKey = '';
    }
    this.wizRemoteInit = join;
    this.wizErr = why;
  }

  /** 显示刚生成（或取回）的同步密钥，等用户勾选已保存 */
  private showNewKey(key: string): void {
    this.keyAck = false;
    this.newKey = key;
    this.wizErr = '';
  }

  // ── 官方同步登录 ──

  private resetLogin(): void {
    this.loginPhase = LoginPhase.IDLE;
    OAuthCallback.gate.disarm(this.gateOwner);
    this.loginMethod = '';
    this.loginUrl = '';
    this.loginCode = '';
    this.loginUri = '';
    this.loginErr = '';
    this.loginHint = '';
    this.loginExpect = null;
    this.loginAccountId = null;
    this.loginAccount = '';
    this.reloginKeepOff = false;
  }

  /** `login_start` 在途或等授权 */
  get loginWaiting(): boolean {
    return this.loginPhase === LoginPhase.STARTING || this.loginPhase === LoginPhase.WAITING;
  }

  /** 登录告一段落：之后来的回跳不再转交 */
  private settleLogin(phase: LoginPhase): void {
    this.loginPhase = phase;
    if (phase !== LoginPhase.STARTING && phase !== LoginPhase.WAITING) {
      OAuthCallback.gate.disarm(this.gateOwner);
    }
  }

  /** 开始登录（`app` / `device`），期望账号取 loginExpect */
  startLogin(method: string): void {
    if (this.busy) {
      return;
    }
    this.loginMethod = method;
    this.loginUrl = '';
    this.loginCode = '';
    this.loginUri = '';
    this.loginErr = '';
    this.loginHint = '';
    this.loginAccountId = null;
    this.loginAccount = '';
    this.loginPhase = LoginPhase.STARTING;
    // 换成验证码时，之前等的回跳作废（核心已取消那次登录）
    OAuthCallback.gate.disarm(this.gateOwner);
    this.run(loginStartSteps(this.loginExpect, method), (r: StepsResult): void => {
      // 回执前已取消（上一步、离开）或界面已作废：收回，免得核心白等；不开浏览器、不等回跳
      if (this.disposed || this.loginPhase !== LoginPhase.STARTING || this.loginMethod !== method) {
        if (r.ok) {
          this.sendLoginCancel();
        }
        return;
      }
      if (r.ok) {
        this.loginStarted(r.replies[0]);
      } else {
        this.loginErr = keyErrorText('登录', r.error);
        this.settleLogin(LoginPhase.FAILED);
      }
    }, false);
  }

  /** `login_start` 的回执：回跳方式打开授权页，验证码方式显示码 */
  private loginStarted(reply: string): void {
    this.loginEpoch++;
    this.loginPhase = LoginPhase.WAITING;
    const o = parseJsonObject(reply);
    this.loginId = o !== null ? jsonInt(o, 'id') : 0;
    const code = o !== null ? jsonString(o, 'user_code') : '';
    if (code.length > 0 && o !== null) {
      this.loginCode = code;
      this.loginUri = jsonString(o, 'verification_uri');
    }
    const url = o !== null ? jsonString(o, 'url') : '';
    if (this.loginMethod === 'app') {
      OAuthCallback.gate.arm(this.gateOwner);
    }
    if (url.length > 0) {
      this.loginUrl = url;
      this.reopenAuthPage();
    }
  }

  /** 打开（或「重新打开」）授权页；打不开时提示改用验证码 */
  reopenAuthPage(): void {
    if (this.loginUrl.length === 0) {
      return;
    }
    this.platform.openAuthPage(this.loginUrl).then((why: string | null): void => {
      if (why !== null) {
        this.loginErr = browserOpenFailed(why);
      }
    });
  }

  copyLoginCode(): void {
    this.platform.copy('login-code', this.loginCode, false);
    this.showMessage('已复制验证码');
  }

  /** 「重试」：已登录成功、只是存设置或测连接失败就重做那一步，否则重新登录 */
  retryLogin(): void {
    if (this.loginAccountId !== null) {
      this.bindLogin();
      return;
    }
    this.startLogin(this.loginMethod.length > 0 ? this.loginMethod : 'app');
  }

  /** 存储卡「重新登录」：向导直接开在登录步，要求登录当前账号；总开关关着就保持关闭 */
  openRelogin(): void {
    if (this.busy) {
      return;
    }
    this.openWizard();
    const id = this.saved.officialAccountId.trim();
    this.loginExpect = id.length > 0 ? id : null;
    this.reloginKeepOff = !this.saved.enabled;
    this.wizSentForm = this.saved;
    this.wizSentSecretStep = null;
    this.go(WizStep.LOGIN, WizStep.STORAGE, '');
    this.startLogin('app');
  }

  /** 取消进行中的登录（上一步、离开子页）；绑定在途不取消，否则令牌会被吊销。已登录但绑定失败的也取消 */
  private cancelLogin(): void {
    const unused = this.loginPhase === LoginPhase.FAILED && this.loginAccountId !== null;
    if (this.loginWaiting || unused) {
      this.sendLoginCancel();
    }
    this.settleLogin(LoginPhase.IDLE);
  }

  /** 发 `login_cancel`：不占 busy、不等结果 */
  private sendLoginCancel(): void {
    this.api.command('login_cancel', '{}').catch((): void => {});
  }

  /** 状态里的登录进度：只看本流程发起、回执已到的这次登录 */
  private onLoginStatus(l: SyncLogin | null): void {
    if (l === null || this.flow !== SyncFlow.WIZARD) {
      return;
    }
    if (this.loginPhase === LoginPhase.WAITING && l.id === this.loginId && l.state === 'waiting' &&
      l.method === this.loginMethod && l.userCode.length > 0) {
      this.loginCode = l.userCode;
      this.loginUri = l.verificationUri;
    }
    const e: LoginEvent = loginEvent(this.loginPhase, this.loginMethod, l, this.busy, this.loginId,
      Math.floor(this.platform.nowMs() / 1000));
    if (e instanceof LoginEventOk) {
      const ok = e as LoginEventOk;
      this.loginAccountId = ok.accountId;
      this.loginAccount = ok.account;
      this.bindLogin();
    } else if (e instanceof LoginEventFailed) {
      const err = (e as LoginEventFailed).error;
      this.loginErr = err;
      this.loginHint = loginErrorHint(this.saved, err, this.wizFromLink);
      this.settleLogin(LoginPhase.FAILED);
    } else if (e.kind === 'expired') {
      this.sendLoginCancel();
      this.loginErr = LOGIN_TIMED_OUT;
      this.loginHint = '';
      this.settleLogin(LoginPhase.FAILED);
    }
  }

  /** 登录成功之后：向导存设置（切到这个账号）并测试连接，之后同测试连接通过 */
  private bindLogin(): void {
    const id = this.loginAccountId;
    if (id === null) {
      return;
    }
    const account = this.loginAccount;
    this.loginErr = '';
    this.loginHint = '';
    this.settleLogin(LoginPhase.BINDING);
    const keepOff = this.reloginKeepOff;
    const relogin = this.loginExpect !== null && !this.wizFromLink;
    const form = this.wizSentForm ?? this.saved;
    // 总开关关着时只写回设置；run 结束后的兜底刷新会重读设置与状态
    this.run(bindSteps(form, id, account, keepOff), (r: StepsResult): void => {
      if (this.flow !== SyncFlow.WIZARD || this.loginPhase !== LoginPhase.BINDING) {
        return;
      }
      if (r.ok) {
        this.settleLogin(LoginPhase.IDLE);
        if (keepOff) {
          this.go(WizStep.DONE, WizStep.LOGIN, 'relogin_off');
        } else {
          const st = this.takeTestReplies(r);
          this.afterConnected(WizStep.LOGIN, this.wizJoined, st.needsIdentity, relogin ? 'relogin' : '');
        }
      } else {
        this.loginErr = keyErrorText('测试连接', r.error);
        this.settleLogin(LoginPhase.FAILED);
      }
    }, true, false, BUSY_CONNECT);
  }

  /**
   * 授权回跳（EntryAbility 收到 com.windinput.ime:/oauth/callback）：门禁放行才把地址交给核心。
   * 返回门禁的判定；不是回跳返回 null。回跳地址带授权码，不写日志
   */
  static deliverCallback(url: string | null, api: SyncCaller): Delivery | null {
    if (url === null) {
      return null;
    }
    const d = callbackDeliveryOf(url);
    if (d === Delivery.DELIVER) {
      const args = new UrlArgs(url);
      api.command('login_callback', JSON.stringify(args)).catch((): void => {
        // 登录已结束或被取消：核心会在状态里给出结果，这里无事可做
      });
    }
    return d;
  }

  // ── 本机身份 ──

  private resetIdentity(): void {
    this.idView = new IdentityView();
    this.idLoaded = false;
    this.idMode = 0;
    this.idDevPick = 0;
    this.idGroupPick = 0;
    this.idErr = '';
  }

  loadIdentity(): void {
    this.idLoaded = false;
    this.idErr = '';
    this.run([new CommandStep('list_devices')], (r: StepsResult): void => {
      if (this.flow !== SyncFlow.WIZARD && this.flow !== SyncFlow.IDENTITY) {
        return;
      }
      if (r.ok) {
        const devs = parseDevices(r.replies[0]);
        const my = this.status.device;
        const opts: SyncPair<IdentityChoice[], IdentityChoice> = identityOptions(my, devs, this.status.sameIdDefault);
        const v = identityView(opts.first, opts.second, my, devs, this.today());
        this.idMode = v.defaultMode;
        this.idDevPick = v.defaultSub;
        this.idGroupPick = v.defaultSub;
        this.idView = v;
        this.idErr = '';
        this.idLoaded = true;
      } else {
        this.idErr = keyErrorText('读取设备列表', r.error);
      }
    }, false);
  }

  confirmIdentity(): void {
    if (this.busy || !this.idLoaded) {
      return;
    }
    const pick = identityPick(this.idView, this.idMode, this.idDevPick, this.idGroupPick);
    if (pick === null) {
      this.idErr = '请选择一项';
      return;
    }
    this.idErr = '';
    this.run(identityCommands(pick), (r: StepsResult): void => {
      if (this.flow !== SyncFlow.WIZARD && this.flow !== SyncFlow.IDENTITY) {
        return;
      }
      if (r.ok) {
        if (this.flow === SyncFlow.WIZARD) {
          this.go(WizStep.DONE, WizStep.IDENTITY, '');
        } else {
          this.up();
          this.toast('已确认本机身份，同步会在后台开始');
        }
      } else {
        this.idErr = keyErrorText('确认身份', r.error);
      }
    }, true, false, BUSY_IDENTITY);
  }

  devicesToday(): LocalDate {
    return this.today();
  }
}

/** login_callback 的参数 */
class UrlArgs {
  url: string;

  constructor(url: string) {
    this.url = url;
  }
}

/** 门禁判定：回跳地址合格时才 take（一次性） */
function callbackDeliveryOf(url: string): Delivery | null {
  return callbackDelivery(url, (): Delivery => OAuthCallback.gate.take());
}
