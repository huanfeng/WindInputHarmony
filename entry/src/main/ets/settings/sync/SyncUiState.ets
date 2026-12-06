// 数据同步页的界面状态（移植自安卓 settings/SyncSection.kt 的 SyncUiState / execute / StepsResult）。
//
// 安卓里它和 Compose 界面写在同一个文件；这里拆成不依赖平台的纯逻辑（host 上可测），平台能力经三个口注入：
// - SyncCaller：同步句柄（输入法进程里的 WindSync，经 RPC 的 RpcSyncClient；测试里用假实现）；
// - SyncNavPort：设置页路由（子页压栈 / 替换 / 出栈），当前子页由本类记着（activeFlow）；
// - SyncPlatform：Toast、剪贴板、打开授权页（系统浏览器）、本机资源体量、时钟。
// 界面层（settings/ui/SyncScreens.ets）用 @Observed 子类包一层，字段变化即重绘。
//
// 与安卓的差别：
// - 命令在输入法进程里执行（安卓在本进程 IO 线程），这里每一步是一次 RPC，结果回到 UI 线程；
// - 安卓的 confirmKey（Compose 里状态驱动的确认框）在这里由界面直接弹 AlertDialog，不进状态；
// - 子页离开的通知（安卓 SyncHolder.onRoute → flowLeft）：经本类的 open / up 走的同步发生，系统返回手势与标题栏
//   返回由子页组件的 aboutToDisappear 调 flowLeftBy 补上。
// 机密（存储密码、Secret、同步密钥、配置文本）只在字段里，提交后立刻清空，不写日志。

import { jsonBool, jsonInt, jsonString, parseJsonObject } from '../../common/Json';
import { callbackDelivery, Delivery, OAuthCallback } from './OAuthCallbackGate';
import {
  BackendKind, backStep, bindSteps, canRefreshUsage, canRetryTest, checkGroupName, checkWizardStorage,
  CLEAR_UNKNOWN, clearConfigSteps, clearFailure, CommandStep, connectionText, contentSwitchSteps, doneText,
  exportCopiedText, exportLinkSteps, exportReply, failureText, GroupChange, groupChangeCommands, GroupJoin,
  GroupNewGroup, GroupRename, hasResidue, IdentityChoice, identityCommands, identityOptions, identityPick,
  IdentityView, identityView, importConfirmText, importLinkFailure, importLinkSteps, inspectLinkSteps, intervalChange, clampInterval,
  joinableGroups, KEY_ACK, keyErrorText, keyFromReply, LINK_SWITCH_ACCOUNT, LinkInspect, LinkInspectBad,
  LinkInspectNeedPassphrase, LinkInspectOk, linkNeedsPassphrase, linkSwitchesAccount, LocalSizes, loginErrorHint,
  LoginEvent, loginEvent, LoginEventFailed, LoginEventOk, LoginPhase, LOGIN_TIMED_OUT, loginStartSteps,
  masterSwitchSteps, nextStep, PageMode, pageMode, parseDevices, parseForm, parseInspect, parseStatus, PlanInvalid,
  PlanRun, purgeFailure, purgeSteps, REMOTE_EMPTY, REMOTE_TAKEN, REMOTE_TAKEN_MSG, removeDeviceArgs,
  renameFailure, renameSteps, resetArgs, resetWordOk, SetSettingsStep, SyncContent, SyncDevice, SyncFlow, SyncForm,
  SyncGroup, SyncLogin, SyncPair, SyncPlan, SyncStatus, SyncStep, WizStep, wizardForm, wizardKeySteps, wizardTestSteps,
  cloudContentLine, browserOpenFailed, purgeSummary,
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

/** 设置页路由里同步子页的进出 */
export interface SyncNavPort {
  /** 从同步主页面打开子页 */
  push(f: SyncFlow): void;
  /** 子页换成另一个子页（安卓同一层的路由替换：导入配置文本之后接着确认身份） */
  replace(f: SyncFlow): void;
  /** 关子页回主页面 */
  pop(): void;
}

/** 平台能力 */
export interface SyncPlatform {
  toast(text: string): void;
  /** sensitive：标记敏感（同步密钥、配置文本），剪贴板预览与跨设备剪贴板不带它 */
  copy(label: string, text: string, sensitive: boolean): void;
  /** 打开授权页（只开 http / https）；打开了 resolve null，打不开 resolve 原因 */
  openAuthPage(url: string): Promise<string | null>;
  /** 本机用户目录里方案 / 皮肤 / 扩展的体量 */
  localSizes(): Promise<LocalSizes>;
  nowMs(): number;
  /** 确认框：取消 / confirmText；点框外或取消走 onDismiss */
  confirm(title: string, text: string, confirmText: string, onConfirm: () => void, onDismiss: () => void): void;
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
export class SyncUiState {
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
  /** import_link 在途：可能要几分钟，期间不许关流程 */
  importing: boolean = false;

  // 本机身份（向导第 4 步与确认身份共用）
  idView: IdentityView = new IdentityView();
  idLoaded: boolean = false;
  idMode: number = 0;
  idDevPick: number = 0;
  idGroupPick: number = 0;
  idErr: string = '';

  // 改号
  renameId: string = '';
  renameName: string = '';
  renameErr: string = '';

  // 换组：0 加入已有组 / 1 新建独立组 / 2 重命名本组
  groupMode: number = 0;
  groupChoices: SyncPair<string, string>[] = [];
  groupPick: number = 0;
  /** 加入时：0 用组内设置替换本机 / 1 用本机设置替换组内 */
  groupMine: number = 0;
  groupNewName: string = '';
  groupRename: string = '';
  groupErr: string = '';

  // 官方同步登录（向导登录步、导入官方账号的配置文本共用）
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
  /** 这次登录属于导入配置文本：成功后接着导入，不存设置 */
  private linkMode: boolean = false;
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

  constructor(api: SyncCaller, nav: SyncNavPort, platform: SyncPlatform) {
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
    if (OAuthCallback.gate.register(this.gateOwner)) {
      this.sendLoginCancel();
      this.showMessage('登录已中断，请重新登录', true);
    }
  }

  /** 离开同步页或设置页销毁：取消进行中的登录并注销，之后的回跳不再转交给本界面状态 */
  dispose(): void {
    this.disposed = true;
    this.stopPolling();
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
    yieldsKey: boolean = false): boolean {
    if (this.busy) {
      return false;
    }
    this.busy = true;
    this.keyPending = yieldsKey;
    executeSteps(this.api, steps).then((r: StepsResult): void => {
      this.busy = false;
      this.keyPending = false;
      done(r);
      if (refresh) {
        this.refreshAll();
      }
    });
    return true;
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

  saveInterval(text: string): void {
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

  confirmMassDelete(): void {
    this.runSimple('确认删除', [new CommandStep('confirm_mass_delete')], '已确认，将把这些删除同步到所有设备');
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

  private clearSecrets(): void {
    this.secret = '';
    this.importKey = '';
    this.linkText = '';
    this.linkPass = '';
  }

  private clearNewKey(): void {
    this.newKey = '';
    this.keyAck = false;
  }

  /** 子页现在关不得：导入、生成密钥在途，新密钥没确认保存，重置在途（新密钥还没回来，回来没处显示） */
  get closeBlocked(): boolean {
    return this.importing || this.keyPending || this.keyUnacked() || (this.flow === SyncFlow.RESET && this.busy);
  }

  /** 关子页（取消、完成）回主页面；关不得时说明原因 */
  closeFlow(): void {
    if (this.importing) {
      this.showMessage('正在导入配置文本，请稍候');
      return;
    }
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

  /** 回主页面：先做离开子页的收尾（同安卓 go() 里的 onRoute），再出栈 */
  private up(): void {
    if (this.activeFlow !== null) {
      this.flowLeft();
      this.activeFlow = null;
    }
    this.nav.pop();
  }

  /** 子页组件消失（系统返回手势、标题栏返回）：还记着它就补做离开的收尾 */
  flowLeftBy(f: SyncFlow): void {
    if (this.activeFlow === f) {
      this.flowLeft();
      this.activeFlow = null;
    }
  }

  /** 离开了某个子页：已完成的步骤不回滚，输入的机密与读到的密钥清掉 */
  private flowLeft(): void {
    this.message = null;
    this.cancelLogin();
    this.clearSecrets();
    this.clearNewKey();
    this.linkPreview = null;
    this.linkNeedPass = false;
    this.linkErr = '';
    this.exportErr = '';
    this.exportedKey = '';
    this.resetTyped = '';
    this.resetStorageForm();
  }

  private open(f: SyncFlow): void {
    this.message = null;
    const from = this.activeFlow;
    if (from === f) {
      return;
    }
    if (from !== null) {
      this.flowLeft();
    }
    this.activeFlow = f;
    if (from === null) {
      this.nav.push(f);
    } else {
      this.nav.replace(f);
    }
  }

  /** 开始配置 / 重新配置：同一个向导，表单预填已保存的存储 */
  openWizard(): void {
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

  openRename(): void {
    this.renameId = this.status.device;
    this.renameName = this.saved.deviceName;
    this.renameErr = '';
    this.open(SyncFlow.RENAME);
  }

  /** 列出同类设备所在的其他组；没有可加入的就默认「新建独立组」 */
  openGroup(): void {
    this.groupChoices = joinableGroups(this.status.group, this.devices)
      .map((g: SyncGroup): SyncPair<string, string> => new SyncPair<string, string>(g.id,
        g.name + ' · ' + g.devices.length + ' 台'));
    this.groupMode = this.groupChoices.length === 0 ? 1 : 0;
    this.groupPick = 0;
    this.groupMine = 0;
    this.groupNewName = '';
    this.groupRename = this.status.groupName;
    this.groupErr = '';
    this.open(SyncFlow.GROUP);
  }

  /** 先进页（显示「正在读取…」），密钥回来再填进去；失败就退回 */
  openKeyView(): void {
    this.exportedKey = '';
    this.open(SyncFlow.KEY_VIEW);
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

  openReset(): void {
    this.resetTyped = '';
    this.clearNewKey();
    this.open(SyncFlow.RESET);
  }

  confirmReset(): void {
    if (!resetWordOk(this.resetTyped)) {
      return;
    }
    this.run([new CommandStep('reset_remote', resetArgs())], (r: StepsResult): void => {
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
    });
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

  /** 「导入」：先 inspect_link 只解析不连接；要口令就显示口令框，解析成功弹确认框（显示存储与账号） */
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
    }, false);
  }

  /** 解析成功：弹确认框显示存储与账号（安卓 LinkImportFlow 里的 ConfirmDialog） */
  private showLinkPreview(p: LinkInspectOk): void {
    this.linkPreview = p;
    const configured = this.mode === PageMode.CONFIGURED;
    const official = p.backendKind === BackendKind.OFFICIAL;
    const label = official ? '登录并导入' : configured ? '替换并导入' : '导入';
    this.platform.confirm('导入这个存储？', importConfirmText(p, configured), label,
      (): void => this.importLink(), (): void => this.dismissLinkPreview());
  }

  /** 确认框关掉（不导入） */
  dismissLinkPreview(): void {
    this.linkPreview = null;
  }

  /** 确认导入：官方账号的配置文本先登录这个账号（见 bindLogin），其余直接导入 */
  importLink(): void {
    const p = this.linkPreview;
    if (p === null || this.busy) {
      return;
    }
    this.linkPreview = null;
    this.linkErr = '';
    if (p.backendKind === BackendKind.OFFICIAL) {
      this.resetLogin();
      this.linkMode = true;
      const id = p.accountId.trim();
      this.loginExpect = id.length > 0 ? id : null;
      this.startLogin('app');
    } else {
      this.sendImportLink();
    }
  }

  /** 导入（可能较久）：期间不能关流程；结果未知时提示刷新，不算失败。要确认身份就接着打开确认身份 */
  private sendImportLink(): void {
    if (this.busy) {
      return;
    }
    this.linkErr = '';
    this.importing = true;
    const pass = this.linkPassVisible ? this.linkPass : '';
    this.run(importLinkSteps(this.linkText, pass), (r: StepsResult): void => {
      this.importing = false;
      if (this.flow !== SyncFlow.LINK_IMPORT) {
        return;
      }
      if (r.ok) {
        const st = parseStatus(r.replies[r.replies.length - 1]);
        this.status = st;
        if (st.needsIdentity) {
          this.openIdentity();
        } else {
          this.up();
          this.toast('已导入配置文本，同步会在后台开始');
        }
      } else {
        const f = importLinkFailure(r.error);
        if (f.second) {
          this.showMessage(f.first);
        } else {
          this.linkErr = f.first;
        }
      }
    });
  }

  // ── 改号与换组 ──

  saveRename(): void {
    if (this.busy) {
      return;
    }
    if (this.status.device.length === 0) {
      this.renameErr = '还没读到本机设备号，请稍后再试';
      return;
    }
    const p = renameSteps(this.status.device, this.renameId, this.saved, this.renameName);
    if (p instanceof PlanInvalid) {
      this.renameErr = (p as PlanInvalid).reason;
      return;
    }
    const steps = (p as PlanRun).steps;
    if (steps.length === 0) {
      this.up();
      return;
    }
    this.renameErr = '';
    this.run(steps, (r: StepsResult): void => {
      if (r.ok) {
        if (this.flow === SyncFlow.RENAME) {
          this.up();
        }
        this.toast('修改设备信息成功');
      } else {
        const t = failureText('修改设备信息', renameFailure(r.at, r.error)).first;
        if (this.flow === SyncFlow.RENAME) {
          this.renameErr = t;
        } else {
          this.showMessage(t, true);
        }
      }
    });
  }

  private groupChange(): SyncPair<GroupChange | null, string | null> {
    if (this.groupMode === 0) {
      if (this.groupPick >= 0 && this.groupPick < this.groupChoices.length) {
        return new SyncPair<GroupChange | null, string | null>(
          new GroupJoin(this.groupChoices[this.groupPick].first, this.groupMine === 0), null);
      }
      return new SyncPair<GroupChange | null, string | null>(null, '没有可加入的组');
    }
    if (this.groupMode === 1) {
      const c = checkGroupName(this.groupNewName, false);
      return new SyncPair<GroupChange | null, string | null>(c.second === null ? new GroupNewGroup(c.first) : null,
        c.second);
    }
    const c = checkGroupName(this.groupRename, true);
    return new SyncPair<GroupChange | null, string | null>(c.second === null ? new GroupRename(c.first) : null,
      c.second);
  }

  saveGroup(): void {
    if (this.busy) {
      return;
    }
    const gc = this.groupChange();
    const change = gc.first;
    if (change === null) {
      this.groupErr = gc.second ?? '';
      return;
    }
    this.groupErr = '';
    this.run(groupChangeCommands(change), (r: StepsResult): void => {
      if (r.ok) {
        if (this.flow === SyncFlow.GROUP) {
          this.up();
        }
        this.toast('修改同步组成功');
      } else {
        const t = failureText('修改同步组', r.error).first;
        if (this.flow === SyncFlow.GROUP) {
          this.groupErr = t;
        } else {
          this.showMessage(t, true);
        }
      }
    });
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
      this.clearSecrets();
      this.go(nextStep(WizStep.STORAGE, false, 'official', false), WizStep.STORAGE, '');
      this.startLogin('app');
      return;
    }
    // wizardTestSteps 里 set_secret 紧跟在写设置之后
    const steps = wizardTestSteps(form, s);
    this.wizSentForm = form;
    this.wizSentSecretStep = s.length > 0 ? 1 : null;
    this.clearSecrets();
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
    });
  }

  private wizardKeyNext(): void {
    // 已生成同步密钥：勾了「我已保存」才完成
    if (this.newKey.length > 0) {
      if (this.keyAck) {
        this.go(WizStep.DONE, WizStep.KEY, 'init');
      }
      return;
    }
    const p = wizardKeySteps(this.wizRemoteInit, this.importKey);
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
    this.importKey = '';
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
    });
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
    }, true, true);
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
    });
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

  /** 切到粘贴（join）或生成形态，并说明原因；粘贴框清空 */
  private keyForm(join: boolean, why: string): void {
    this.importKey = '';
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
    this.linkMode = false;
  }

  /** `login_start` 在途或等授权 */
  get loginWaiting(): boolean {
    return this.loginPhase === LoginPhase.STARTING || this.loginPhase === LoginPhase.WAITING;
  }

  /** 导入流程里正在走登录 */
  get linkLoggingIn(): boolean {
    return this.linkMode && this.loginPhase !== LoginPhase.IDLE;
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
    if (l === null || this.flow !== (this.linkMode ? SyncFlow.LINK_IMPORT : SyncFlow.WIZARD)) {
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
      this.loginHint = loginErrorHint(this.saved, err, this.linkMode);
      this.settleLogin(LoginPhase.FAILED);
    } else if (e.kind === 'expired') {
      this.sendLoginCancel();
      this.loginErr = LOGIN_TIMED_OUT;
      this.loginHint = '';
      this.settleLogin(LoginPhase.FAILED);
    }
  }

  /** 登录成功之后：导入流程接着导入配置文本；向导存设置（切到这个账号）并测试连接，之后同测试连接通过 */
  private bindLogin(): void {
    const id = this.loginAccountId;
    if (id === null) {
      return;
    }
    const account = this.loginAccount;
    this.loginErr = '';
    this.loginHint = '';
    if (this.linkMode) {
      this.settleLogin(LoginPhase.IDLE);
      this.sendImportLink();
      return;
    }
    this.settleLogin(LoginPhase.BINDING);
    const keepOff = this.reloginKeepOff;
    const relogin = this.loginExpect !== null;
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
    });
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
    });
  }

  // ── 界面用的小判据 ──

  /** 清除已移除设备的数据：主页面那一行的标题（空 = 不显示） */
  purgeLine(): string {
    return purgeSummary(this.status.removedWithData);
  }

  /** 向导主按钮可点 */
  wizPrimaryEnabled(): boolean {
    switch (this.wizStep) {
      case WizStep.TEST:
        return this.wizTestOk;
      case WizStep.LOGIN:
        return false;
      // 远端为空：用正文的「生成同步密钥」，生成后勾了「我已保存」才能下一步
      case WizStep.KEY:
        return this.wizRemoteInit || (this.newKey.length > 0 && this.keyAck);
      case WizStep.IDENTITY:
        return this.idLoaded;
      default:
        return true;
    }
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

/** 向导主按钮的文字 */
export function wizPrimary(step: WizStep): string {
  if (step === WizStep.IDENTITY) {
    return '确定';
  }
  if (step === WizStep.DONE) {
    return '完成';
  }
  return '下一步';
}

/** 向导开头的说明：首次配置与重新配置是同一个向导 */
export const WIZARD_LEAD_FIRST = '按 5 步完成配置：连接存储、测试连接、选择同步内容、设置同步密钥、确认本机身份。';
export const WIZARD_LEAD_RECONFIGURE =
  '重新走一遍配置，用来修改存储地址、账号密码或换到另一个存储。表单已填入当前存储，密码留空则沿用；点「下一步」即保存存储设置。';
