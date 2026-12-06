// 设置 App 的会话：一切读写经 RPC 交给输入法进程（设置页不持核心，见 docs/ipc.md、architecture.md §3）。
// 对应安卓 settings/SettingsActivity.kt 的 SettingsApp 顶层状态（session / values / schemaState）与
// CoreAccess.kt（安卓同进程直接拿核心）。
//
// 两层：
// - SettingsSession（单例，普通类）：RpcClient、清单、键盘配置文件（RpcTextFile + UserConfig）、引擎配置
//   （RpcConfigBackend + SettingsValues）、导航栈、提示口；
// - SettingsState（@Observed）：界面要随之重绘的少数字段。值变了 version 递增，各行读它重算。
//
// 生命周期：设置页可见期间 ensureImeProcess(true) 保持输入客户端绑定（输入法进程不常驻，没有绑定十几秒就被
// 回收），离开时 releaseImeProcess()。拉不起来时按返回状态提示「启用 / 切换到清风」或「请先弹出一次键盘」。
import { bundleManager, common, Want } from '@kit.AbilityKit';
import { inputMethod } from '@kit.IMEKit';
import { http } from '@kit.NetworkKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { tomlToJson } from 'libwind_harmony.so';
import { TomlTable } from '../../common/Toml';
import { UserConfig } from '../../core/UserConfig';
import { ImeProcessState, RpcClient } from '../../ipc/RpcClient';
import { RpcConfigBackend, RpcTextFile } from '../../ipc/RpcBackends';
import { ROOT_MOBILE } from '../../ipc/RpcMethods';
import { RpcError } from '../../ipc/RpcProtocol';
import { ImeSetup, imeSetupOf } from '../SettingsActivity';
import { SettingItem, SettingSource, SettingsManifestData, parseManifest } from '../SettingsManifest';
import { HomeSummaryState } from '../SettingsScreens';
import { SettingsValues } from '../SettingsValues';
import { DESKTOP_DEVICE_TYPE } from '../../desktop/DesktopCandidateLogic';
import {
  UPDATE_AUTO_KEY, UPDATE_LAST_CHECK_KEY, includeBeta, updateDue,
} from '../UpdateAuto';
import {
  UPDATE_ENDPOINT, UPDATE_FAIL_NETWORK, UPDATE_FAIL_PERMISSION, UPDATE_MAX_BYTES, UPDATE_TIMEOUT_MS, UpdateResult,
  UpdateResultKind, evaluateUpdate,
} from '../UpdateCheck';

const DOMAIN = 0x0057;
const TAG = 'WindSettings';
const BUNDLE = 'com.windinput.ime';
const MANIFEST_PATH = 'data/settings_manifest.toml';
/** 切方案超过这么久还没完才在首页写「正在切换到…」（快的切换一闪而过只会让页面跳） */
const SLOW_SWITCH_MS = 300;

export function slog(msg: string): void {
  hilog.info(DOMAIN, TAG, '%{public}s', msg);
}

export function parseToml(text: string): TomlTable {
  return JSON.parse(tomlToJson(text)) as TomlTable;
}

/** 输入法进程的连接状态（界面用）：准备中 / 已连上 / 清风不是当前输入法 / 拉不起来 */
export enum ImeLink {
  CONNECTING,
  READY,
  NOT_CURRENT,
  FAILED,
}

/** 设置页要随之重绘的状态 */
@Observed
export class SettingsState {
  /** 值变了递增（写入、重拉、恢复默认后），各行读它重算 */
  version: number = 0;
  setup: ImeSetup = ImeSetup.ENABLE;
  link: ImeLink = ImeLink.CONNECTING;
  /** 键盘配置与引擎配置都读到了：此前设置项不显示 */
  loaded: boolean = false;
  activeSchema: string | null = null;
  enabledSchemas: number = -1;
  slowSwitching: string | null = null;
  todayChars: number | null = null;
  /** 自动检查发现的新版本（关于页与首页提示）；null = 没有 */
  updateFound: UpdateResult | null = null;
}

class EngineCmdArg {
  kind: number;
  index: number = 0;
  id: string = '';

  constructor(kind: number) {
    this.kind = kind;
  }
}

class SchemaRow {
  id: string = '';
  name: string = '';
  active: boolean = false;
}

class StatsRow {
  todayChars: number = 0;
}

/** 行控件的写入口：全局设置页写 SettingsValues，方案表单页（后续）写 SchemeFormValues */
export interface ItemWriter {
  /** 写入（乐观，后台提交）；失败经提示报出 */
  write(item: SettingItem, value: Object): void;

  /** 写入并等提交做完，返回错误说明（文本框「保存」用，错误贴在框下） */
  commit(item: SettingItem, value: Object): Promise<string | null>;
}

export class SettingsSession implements ItemWriter {
  private static inst: SettingsSession | null = null;
  readonly rpc: RpcClient = RpcClient.get();
  readonly state: SettingsState = new SettingsState();
  manifest: SettingsManifestData = new SettingsManifestData([], []);
  readonly kbFile: RpcTextFile;
  readonly userConfig: UserConfig;
  readonly backend: RpcConfigBackend;
  readonly values: SettingsValues;
  versionName: string = '';
  ctx: common.UIAbilityContext | null = null;
  /** 设置页的导航栈（Navigation 用） */
  readonly nav: NavPathStack = new NavPathStack();
  /** 提示口：界面挂上 promptAction */
  toast: (msg: string) => void = (msg: string): void => slog('toast ' + msg);
  private quiet: boolean = false;
  private connecting: Promise<void> | null = null;
  private autoChecked: boolean = false;

  static get(): SettingsSession {
    if (SettingsSession.inst === null) {
      SettingsSession.inst = new SettingsSession();
    }
    return SettingsSession.inst;
  }

  private constructor() {
    this.kbFile = new RpcTextFile(this.rpc, ROOT_MOBILE, 'keyboard.toml');
    this.userConfig = new UserConfig(this.kbFile, parseToml, (m: string): void => slog(m));
    this.backend = new RpcConfigBackend(this.rpc, parseToml);
    this.values = new SettingsValues(this.userConfig, this.backend, (m: string): void => slog(m));
    // 电脑形态才列电脑候选窗的外观项（清单 desktop）
    this.values.desktopForm = (deviceInfo.deviceType ?? '') === DESKTOP_DEVICE_TYPE;
    const onError = (msg: string): void => {
      slog('提交失败：' + msg);
      if (!this.quiet) {
        this.toast(msg);
      }
    };
    this.backend.onError = onError;
    this.kbFile.onError = onError;
    // 提交失败 / 重载之后以输入法进程为准：重读并重绘
    this.backend.onResync = (): void => {
      this.values.load();
      this.bump();
    };
    this.kbFile.onResync = (): void => this.bump();
  }

  /** 进入设置时调一次：清单、版本号 */
  init(ctx: common.UIAbilityContext): void {
    if (this.ctx !== null) {
      return;
    }
    this.ctx = ctx;
    try {
      const bytes = ctx.resourceManager.getRawFileContentSync(MANIFEST_PATH);
      this.manifest = parseManifest(parseToml(util.TextDecoder.create('utf-8').decodeToString(bytes)));
    } catch (e) {
      // 清单坏了退回空清单（只剩代码画的页），同安卓 SettingsManifest.load 的兜底
      hilog.error(DOMAIN, TAG, '读设置清单失败：%{public}s', (e as Error).message);
    }
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      this.versionName = info.versionName;
    } catch (e) {
      this.versionName = '';
    }
  }

  bump(): void {
    this.state.version++;
  }

  homeSummary(): HomeSummaryState {
    const h = new HomeSummaryState();
    h.activeSchema = this.state.activeSchema;
    h.enabledSchemas = this.state.enabledSchemas;
    h.slowSwitching = this.state.slowSwitching;
    h.todayChars = this.state.todayChars;
    h.versionName = this.versionName;
    const found = this.state.updateFound;
    h.updateFound = found !== null && found.latest !== null ? found.latest.version : null;
    return h;
  }

  // ── 输入法启用状态与进程 ───────────────────────────────────────

  /** 重查「开始使用」的状态（回到本页时：去系统设置启用后返回、切换框关掉后） */
  async refreshSetup(): Promise<void> {
    let current = false;
    let enabled = false;
    try {
      current = inputMethod.getCurrentInputMethod().name === BUNDLE;
    } catch (e) {
      current = false;
    }
    try {
      const st = await inputMethod.getSetting().getInputMethodState();
      enabled = st !== inputMethod.EnabledState.DISABLED;
    } catch (e) {
      // 查询失败（老系统）：退回启用列表
      try {
        const list = await inputMethod.getSetting().getInputMethods(true);
        enabled = list.some((p: inputMethod.InputMethodProperty): boolean => p.name === BUNDLE);
      } catch (e2) {
        enabled = false;
      }
    }
    this.state.setup = imeSetupOf(enabled, current);
  }

  /**
   * 进入（或回到）设置页：保持输入法进程，连上后拉配置。并发调用共用一次。
   * attach 要求本页窗口有焦点，页面刚显示时可能还没拿到：失败重试一次。
   */
  connect(): Promise<void> {
    if (this.connecting !== null) {
      return this.connecting;
    }
    this.connecting = this.doConnect().finally((): void => {
      this.connecting = null;
    });
    return this.connecting;
  }

  private async doConnect(): Promise<void> {
    await this.refreshSetup();
    if (!this.state.loaded) {
      this.state.link = ImeLink.CONNECTING;
    }
    const t0 = Date.now();
    let st = await this.rpc.ensureImeProcess(true);
    if (st === ImeProcessState.FAILED) {
      await sleep(800);
      st = await this.rpc.ensureImeProcess(true);
    }
    slog('ensureImeProcess state=' + st + ' ms=' + (Date.now() - t0));
    if (st === ImeProcessState.NOT_CURRENT) {
      this.state.link = ImeLink.NOT_CURRENT;
      return;
    }
    if (st === ImeProcessState.FAILED) {
      this.state.link = ImeLink.FAILED;
      return;
    }
    await this.loadAll();
  }

  /** 拉键盘配置、引擎注册表 / 快照 / 默认，再拉方案与今日字数（不挡设置项显示） */
  async loadAll(): Promise<void> {
    try {
      const t0 = Date.now();
      await Promise.all([this.backend.refresh(), this.kbFile.load()]);
      this.values.load();
      this.state.loaded = true;
      this.state.link = ImeLink.READY;
      this.bump();
      slog('loaded registry=' + this.backend.configRegistry().length + ' ms=' + (Date.now() - t0));
    } catch (e) {
      slog('读配置失败：' + errText(e));
      this.state.link = ImeLink.FAILED;
      return;
    }
    this.refreshSchemas();
    this.refreshToday();
    this.autoCheckUpdate();
  }

  /**
   * 离开设置页时是否仍要保持绑定。例：同步登录去浏览器授权时设置页退到后台，若放开绑定，输入法进程
   * 可能被回收、核心里那次登录随之丢失，回跳就落空（安卓服务常驻，没有这个问题）。
   */
  keepBinding: (() => boolean) | null = null;

  /** 离开设置页：放开绑定，输入法进程交给系统回收（keepBinding 说要留着时跳过，等下次离开再放） */
  release(): void {
    const keep = this.keepBinding;
    if (keep !== null && keep()) {
      slog('离开设置页：有等待中的操作，保持输入法绑定');
      return;
    }
    this.rpc.releaseImeProcess();
  }

  // ── 读写 ──────────────────────────────────────────────────────

  write(item: SettingItem, value: Object): void {
    const err = this.values.set(item, value);
    if (err !== null) {
      this.toast(err);
    }
    this.bump();
  }

  async commit(item: SettingItem, value: Object): Promise<string | null> {
    const err = this.values.set(item, value);
    this.bump();
    if (err !== null) {
      return err;
    }
    this.quiet = true;
    try {
      return item.source === SettingSource.ENGINE ? await this.backend.flush() : await this.kbFile.flush();
    } finally {
      this.quiet = false;
    }
  }

  /** 等排着的提交做完（恢复默认这类要按序接着做的操作前） */
  async flushAll(): Promise<string | null> {
    const a = await this.backend.flush();
    const b = await this.kbFile.flush();
    return a ?? b;
  }

  callCore<T>(name: string, args: Object[]): Promise<T> {
    return this.rpc.callCore<T>(name, args);
  }

  /** 发 EngineCommand.ReloadConfig（kind 5，同 index.d.ts） */
  reloadConfig(): Promise<boolean> {
    return this.rpc.callCore<boolean>('runCommand', [new EngineCmdArg(5)]);
  }

  /** 方案摘要（首页「方案」行） */
  async refreshSchemas(): Promise<void> {
    try {
      const list = await this.callCore<SchemaRow[]>('schemas', []);
      let active: string | null = null;
      for (const s of list) {
        if (s.active) {
          active = s.name.length > 0 ? s.name : s.id;
        }
      }
      this.state.activeSchema = active;
      this.state.enabledSchemas = list.length;
    } catch (e) {
      slog('读方案失败：' + errText(e));
    }
  }

  /**
   * 切方案 / 换双拼布局（方案页用），做完回读真值。超过 300 ms 还没完才在首页写「正在切换到…」。
   * 同时只做一个：返回 false 表示有切换正在进行。
   */
  switchSchema(label: string, cmd: Object): boolean {
    if (this.switching) {
      return false;
    }
    this.switching = true;
    const timer = setTimeout((): void => {
      this.state.slowSwitching = label;
    }, SLOW_SWITCH_MS);
    this.callCore<boolean>('runCommand', [cmd]).catch((e: Error): void => {
      this.toast(errText(e));
    }).finally(async (): Promise<void> => {
      clearTimeout(timer);
      await this.refreshSchemas();
      this.switching = false;
      this.state.slowSwitching = null;
    });
    return true;
  }

  private switching: boolean = false;

  async refreshToday(): Promise<void> {
    try {
      const s = await this.callCore<StatsRow | null>('statsSummary', []);
      this.state.todayChars = s === null ? null : s.todayChars;
    } catch (e) {
      this.state.todayChars = null;
    }
  }

  // ── 外链与更新 ────────────────────────────────────────────────

  /** 交给浏览器打开（反馈问题、官网、安装包直链） */
  openUrl(url: string): void {
    const ctx = this.ctx;
    if (ctx === null) {
      return;
    }
    ctx.openLink(url, { appLinkingOnly: false }).catch((e: BusinessError): void => {
      const want: Want = { action: 'ohos.want.action.viewData', entities: ['entity.system.browsable'], uri: url };
      ctx.startAbility(want).catch((e2: BusinessError): void => {
        this.toast('无法打开链接：' + e2.message);
      });
    });
  }

  /** 联网查一次官网（GET latest-android.json，8 秒超时、64 KB 上限）；不带输入内容与设备标识 */
  async checkUpdate(beta: boolean): Promise<UpdateResult> {
    const req = http.createHttp();
    try {
      const resp = await req.request(UPDATE_ENDPOINT, {
        method: http.RequestMethod.GET,
        connectTimeout: UPDATE_TIMEOUT_MS,
        readTimeout: UPDATE_TIMEOUT_MS,
        expectDataType: http.HttpDataType.STRING,
        maxLimit: UPDATE_MAX_BYTES,
      });
      if (resp.responseCode !== 200) {
        return UpdateResult.failed(UPDATE_FAIL_NETWORK);
      }
      return evaluateUpdate(resp.result as string, this.versionName, beta);
    } catch (e) {
      const code = (e as BusinessError).code;
      // 201：没有网络权限；其余（断网、超时、DNS）一律按「网络不可用」
      return UpdateResult.failed(code === 201 ? UPDATE_FAIL_PERMISSION : UPDATE_FAIL_NETWORK);
    } finally {
      req.destroy();
    }
  }

  /**
   * 打开设置时自动检查更新（用户在关于页打开才查；24 小时内最多一次，成败都记时间）。
   * 纯逻辑 UpdateAuto.runUpdateIfDue 的检查口是同步的，这里拆开用它的判据，联网走异步。
   */
  private async autoCheckUpdate(): Promise<void> {
    if (this.autoChecked) {
      return;
    }
    this.autoChecked = true;
    const raw = this.userConfig.readAll().get(UPDATE_LAST_CHECK_KEY);
    const last = typeof raw === 'number' && Number.isInteger(raw as number) ? (raw as number) : 0;
    const now = Math.floor(Date.now() / 1000);
    if (!updateDue(this.userConfig.getBoolean(UPDATE_AUTO_KEY, false), last, now)) {
      return;
    }
    this.userConfig.put(UPDATE_LAST_CHECK_KEY, now);
    const r = await this.checkUpdate(includeBeta(this.userConfig, this.versionName));
    slog('自动检查更新：' + r.kind);
    if (r.kind === UpdateResultKind.AVAILABLE) {
      this.state.updateFound = r;
    }
  }
}

export function errText(e: Object): string {
  if (e instanceof RpcError) {
    return (e as RpcError).message;
  }
  const m = (e as Error).message;
  return m !== undefined && m.length > 0 ? m : String(e);
}

function sleep(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void): void => {
    setTimeout(resolve, ms);
  });
}
