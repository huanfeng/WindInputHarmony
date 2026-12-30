// RPC 方法表（纯逻辑，host 上用假核心 / 假文件系统测试）。安卓无对应文件：安卓设置页与服务同进程，
// 对核心、文件的调用散落在 settings/*.kt 里直接做（清单见 docs/ipc.md「方法表」）。
//
// 设计成**通用**的三类，不为每个设置项写一个方法：
// - `core.<WindCore 方法名>`：位置参数数组，原样转给输入法进程里唯一的核心（callCore 的白名单 switch）；
//   经 DeferredSession.submit 保序（核心忙着现编词库时排队，不在 JS 线程上抢锁）。
//   `core.runCommand` 单独走会话：可能现编词库的命令进工作线程，做完中枢自己重读方案与状态。
// - `file.*`：输入法沙箱里的文本 / 二进制读写、列目录、删除（keyboard.toml、keymap.toml、皮肤、符号页、
//   方案包暂存……），路径限定在几个根目录下，出厂 data/ 只读。
// - 少数专用：`rpc.ping`（进程与核心状态）、`rpc.echo`（通道自检）、`diag.info`、`sync.*`、
//   `link.*`（设备互联，见 LinkHub）。
//
// 参数：core.* 为 JSON 数组；其余为 JSON 对象（字段见各 Args 类）。结果一律 JSON 文本。

import type { ConfigValue, EngineCommand, SchemeFormSet, WindCore } from 'libwind_harmony.so';
import {
  ERR_BAD_ARGS, ERR_CONFLICT, ERR_FAILED, ERR_NO_METHOD, ERR_NOT_READY, ERR_UNAVAILABLE, MSG_NOT_READY, RpcError,
} from './RpcProtocol';

export const M_PING: string = 'rpc.ping';
export const M_ECHO: string = 'rpc.echo';
export const M_DIAG_INFO: string = 'diag.info';
export const M_FILE_READ: string = 'file.read';
export const M_FILE_WRITE: string = 'file.write';
export const M_FILE_READ_BYTES: string = 'file.readBytes';
export const M_FILE_WRITE_BYTES: string = 'file.writeBytes';
export const M_FILE_STAT: string = 'file.stat';
export const M_FILE_LIST: string = 'file.list';
export const M_FILE_DELETE: string = 'file.delete';
export const M_FILE_RESOLVE: string = 'file.resolveData';
export const CORE_PREFIX: string = 'core.';
export const SYNC_PREFIX: string = 'sync.';
export const LINK_PREFIX: string = 'link.';

/** 文件根目录（输入法沙箱里） */
export const ROOT_USER: string = 'user';
export const ROOT_MOBILE: string = 'mobile';
export const ROOT_LOCAL: string = 'local';
export const ROOT_DATA: string = 'data';
/** 临时区（方案包 / 词库导入文件的暂存，<files>/rpc-tmp）：核心的 schemePreview 等要真实路径 */
export const ROOT_TMP: string = 'tmp';
/** 互传收到、等用户保存的文件（只读；保存完由 link.saved 删） */
export const ROOT_RECEIVE: string = 'receive';
/** tmp / group 根下放要发送的文件的子目录：发完由输入法进程删，残留下次启动时清 */
export const LINK_OUT_DIR: string = 'link-out';
/** 两进程共享的目录（context.getGroupDir(DATA_GROUP_ID)）；签名 profile 没带 data-group-ids 时不存在 */
export const ROOT_GROUP: string = 'group';
export const DATA_GROUP_ID: string = 'group.1516753898738609188';

/** 一个文件 / 目录的状态；exists=false 时其余字段无意义 */
export class FileStat {
  exists: boolean;
  dir: boolean;
  size: number;
  /** 毫秒 */
  mtime: number;

  constructor(exists: boolean, dir: boolean, size: number, mtime: number) {
    this.exists = exists;
    this.dir = dir;
    this.size = size;
    this.mtime = mtime;
  }
}

export class FileEntry {
  name: string;
  dir: boolean;
  size: number;
  mtime: number;

  constructor(name: string, dir: boolean, size: number, mtime: number) {
    this.name = name;
    this.dir = dir;
    this.size = size;
    this.mtime = mtime;
  }
}

/** file.read 的结果：文本 + 状态（写回时把 mtime 作 ifMtime 带上，防止覆盖输入法进程的改动） */
export class FileText {
  text: string;
  stat: FileStat;

  constructor(text: string, stat: FileStat) {
    this.text = text;
    this.stat = stat;
  }
}

/** file.resolveData 的结果：mobile/ 覆盖优先、data/ 兜底（同 PlatformIo.MobilePaths.resolveDataFile） */
export class ResolvedData {
  /** 'mobile' / 'data' / ''（都没有） */
  root: string;
  text: string;

  constructor(root: string, text: string) {
    this.root = root;
    this.text = text;
  }
}

/** 输入法进程状态（rpc.ping） */
export class ImeStatus {
  pid: number;
  coreReady: boolean;
  coreBusy: boolean;
  /** 输入法进程起来多久了 */
  uptimeMs: number;
  /** 已处理的请求数 */
  handled: number;
  /** 收到的坏帧数（截断 / 格式错） */
  badFrames: number;
  /** 共享目录（dataGroupIds）是否可用 */
  groupDir: boolean;

  constructor(pid: number, coreReady: boolean, coreBusy: boolean, uptimeMs: number, handled: number,
    badFrames: number, groupDir: boolean) {
    this.pid = pid;
    this.coreReady = coreReady;
    this.coreBusy = coreBusy;
    this.uptimeMs = uptimeMs;
    this.handled = handled;
    this.badFrames = badFrames;
    this.groupDir = groupDir;
  }
}

/** 输入法沙箱的文件操作（真实现在 RpcServer 里用 fileIo；路径已解析为绝对路径） */
export interface RpcFileSystem {
  stat(path: string): FileStat;
  readText(path: string): string;
  /** 原子写（临时文件 + 改名），父目录自动建 */
  writeText(path: string, text: string): void;
  /** 读一段，base64；offset 超出返回空串 */
  readBase64(path: string, offset: number, length: number): string;
  /** append=false 时截断重写 */
  writeBase64(path: string, base64: string, append: boolean): void;
  list(dir: string): FileEntry[];
  /** 文件或整个目录；不存在返回 false */
  remove(path: string): boolean;
}

/** 输入法进程的宿主能力（ImeController / DeferredSession 提供） */
export interface RpcHost {
  /** 绝对路径根：user / mobile / local / data / tmp */
  rootPath(root: string): string | null;
  /** 等核心就绪（带超时），超时 reject not_ready */
  whenCoreReady(): Promise<void>;
  /** 在核心上做一次调用（经会话保序）；heavy = work 要 await 工作线程 */
  withCore(what: string, work: (core: WindCore) => Object | null | Promise<Object | null>,
    heavy: boolean): Promise<Object | null>;
  /** 引擎命令（切方案 / 重载配置…），可能现编词库的进工作线程；resolve 核心的返回值 */
  runCommand(cmd: EngineCommand): Promise<boolean>;
  status(): ImeStatus;
  /** 输入法进程侧的诊断文本 */
  diagnostics(): string;
  /** 同步句柄的一次调用；没有同步句柄时 reject unavailable */
  syncCall(op: string, args: Object[]): Promise<Object | null>;
  /** 设备互联；file 是要发送的文件的绝对路径（没有为空串） */
  linkCall(op: string, args: Record<string, Object>, file: string): Promise<Object | null>;
}

// ───────────────────────────── 参数 ─────────────────────────────

function argsObject(argsJson: string): Record<string, Object> {
  let v: Object | null = null;
  try {
    v = JSON.parse(argsJson) as Object | null;
  } catch (e) {
    throw new RpcError(ERR_BAD_ARGS, '参数不是合法 JSON');
  }
  if (v === null || typeof v !== 'object' || Array.isArray(v)) {
    throw new RpcError(ERR_BAD_ARGS, '参数应为对象');
  }
  return v as Record<string, Object>;
}

function argsArray(argsJson: string): Object[] {
  let v: Object | null = null;
  try {
    v = JSON.parse(argsJson) as Object | null;
  } catch (e) {
    throw new RpcError(ERR_BAD_ARGS, '参数不是合法 JSON');
  }
  if (v === null || !Array.isArray(v)) {
    throw new RpcError(ERR_BAD_ARGS, '参数应为数组');
  }
  return v as Object[];
}

function str(o: Record<string, Object>, key: string): string {
  const v = o[key];
  if (typeof v !== 'string') {
    throw new RpcError(ERR_BAD_ARGS, '缺少字符串参数 ' + key);
  }
  return v as string;
}

function optNum(o: Record<string, Object>, key: string, def: number): number {
  const v = o[key];
  return typeof v === 'number' ? v as number : def;
}

function optBool(o: Record<string, Object>, key: string, def: boolean): boolean {
  const v = o[key];
  return typeof v === 'boolean' ? v as boolean : def;
}

function aStr(args: Object[], i: number): string {
  const v = args[i];
  if (typeof v !== 'string') {
    throw new RpcError(ERR_BAD_ARGS, '第 ' + (i + 1) + ' 个参数应为字符串');
  }
  return v as string;
}

function aNum(args: Object[], i: number): number {
  const v = args[i];
  if (typeof v !== 'number') {
    throw new RpcError(ERR_BAD_ARGS, '第 ' + (i + 1) + ' 个参数应为数字');
  }
  return v as number;
}

function aBool(args: Object[], i: number): boolean {
  const v = args[i];
  if (typeof v !== 'boolean') {
    throw new RpcError(ERR_BAD_ARGS, '第 ' + (i + 1) + ' 个参数应为布尔');
  }
  return v as boolean;
}

function aStrList(args: Object[], i: number): string[] {
  const v = args[i];
  if (!Array.isArray(v)) {
    throw new RpcError(ERR_BAD_ARGS, '第 ' + (i + 1) + ' 个参数应为字符串数组');
  }
  const out: string[] = [];
  for (const x of v as Object[]) {
    if (typeof x !== 'string') {
      throw new RpcError(ERR_BAD_ARGS, '第 ' + (i + 1) + ' 个参数应为字符串数组');
    }
    out.push(x as string);
  }
  return out;
}

/** 对象参数原样交给绑定层（napi 按字段读：ConfigValue、SchemeFormSet[]、EngineCommand） */
function aObj<T>(args: Object[], i: number): T {
  const v = args[i];
  if (v === undefined || v === null || typeof v !== 'object') {
    throw new RpcError(ERR_BAD_ARGS, '第 ' + (i + 1) + ' 个参数应为对象');
  }
  return v as T;
}

// ───────────────────────────── 路径 ─────────────────────────────

/**
 * 相对路径校验：不许绝对路径、`..`、`.`、空段、反斜杠。返回规范化的相对路径（'' = 根本身）。
 * 设置页只能碰这几个根下面的东西，挡住写错的路径跑出沙箱子树（如误删整个 files/）。
 */
export function safeRelPath(rel: string): string {
  if (rel.length === 0) {
    return '';
  }
  if (rel.startsWith('/') || rel.indexOf('\\') >= 0 || rel.indexOf('\u0000') >= 0) {
    throw new RpcError(ERR_BAD_ARGS, '路径不合法：' + rel);
  }
  const segs = rel.split('/');
  for (const s of segs) {
    if (s.length === 0 || s === '.' || s === '..') {
      throw new RpcError(ERR_BAD_ARGS, '路径不合法：' + rel);
    }
  }
  return rel;
}

function joinPath(base: string, rel: string): string {
  return rel.length === 0 ? base : base + '/' + rel;
}

// ───────────────────────────── 核心 ─────────────────────────────

/** 会在工作线程里跑的引擎命令（同 DeferredSession.mayBuildDict 的判据，留给宿主判断） */
export function parseEngineCommand(v: Object): EngineCommand {
  if (v === null || typeof v !== 'object') {
    throw new RpcError(ERR_BAD_ARGS, '引擎命令应为对象');
  }
  const o = v as Record<string, Object>;
  const kind = o['kind'];
  if (typeof kind !== 'number') {
    throw new RpcError(ERR_BAD_ARGS, '引擎命令缺 kind');
  }
  const index = o['index'];
  const id = o['id'];
  const cmd: EngineCommand = {
    kind: kind as number,
    index: typeof index === 'number' ? index as number : 0,
    id: typeof id === 'string' ? id as string : '',
  };
  return cmd;
}

/** 很慢（O(全表) / 整包解压）的核心调用：客户端要给长超时（RpcClient 据此挑默认超时） */
export const SLOW_CORE_METHODS: string[] = [
  'dictStats', 'dictImport', 'dictExport', 'schemeImport', 'schemePreview', 'statsClear', 'userWordsClear',
];

/**
 * core.<name> 的白名单分派：设置页用得到的 WindCore 方法（输入链路的 press / candidates… 不开放——
 * 那会和键盘抢组合状态）。void 方法回 null。未知方法抛 no_method。
 */
export function callCore(core: WindCore, name: string, a: Object[]): Object | null {
  switch (name) {
    // 配置
    case 'configSnapshot':
      return core.configSnapshot();
    case 'configDefaults':
      return core.configDefaults();
    case 'configRegistry':
      return core.configRegistry();
    case 'configSet':
      core.configSet(aStr(a, 0), aObj<ConfigValue>(a, 1));
      return null;
    // 方案列表
    case 'schemas':
      return core.schemas();
    case 'installedSchemas':
      return core.installedSchemas();
    case 'setSchemaEnabled':
      core.setSchemaEnabled(aStr(a, 0), aBool(a, 1));
      return null;
    case 'setSchemaOrder':
      core.setSchemaOrder(aStrList(a, 0));
      return null;
    case 'shuangpinLayouts':
      return core.shuangpinLayouts();
    case 'keypadSupported':
      return core.keypadSupported(aStr(a, 0));
    // 方案设置与表单
    case 'schemaDicts':
      return core.schemaDicts(aStr(a, 0));
    case 'setSchemaDictEnabled':
      core.setSchemaDictEnabled(aStr(a, 0), aStr(a, 1), aBool(a, 2));
      return null;
    case 'schemaSettings':
      return core.schemaSettings(aStr(a, 0));
    case 'setSchemaSetting':
      core.setSchemaSetting(aStr(a, 0), aStr(a, 1), aStr(a, 2));
      return null;
    case 'resetSchemaSetting':
      core.resetSchemaSetting(aStr(a, 0), aStr(a, 1));
      return null;
    case 'resetSchemaSettings':
      core.resetSchemaSettings(aStr(a, 0));
      return null;
    case 'schemeForm':
      return core.schemeForm(aStr(a, 0));
    case 'applySchemeForm':
      core.applySchemeForm(aStr(a, 0), aObj<SchemeFormSet[]>(a, 1), aStrList(a, 2));
      return null;
    case 'emojiModules':
      return core.emojiModules();
    case 'setEmojiModule':
      core.setEmojiModule(aStr(a, 0), aBool(a, 1));
      return null;
    // 方案包：核心要输入法沙箱里的真实路径。客户端先 file.writeBytes 到 tmp 根，再传 tmp 下的相对路径，
    // 由 RpcDispatcher.core 改写成绝对路径
    case 'schemePreview':
      return core.schemePreview(aStr(a, 0));
    case 'schemeImport':
      return core.schemeImport(aStr(a, 0), aBool(a, 1));
    case 'schemeDelete':
      return core.schemeDelete(aStr(a, 0));
    // 候选提示 / 快捷输入来源
    case 'tooltipSections':
      return core.tooltipSections();
    case 'setTooltipSectionEnabled':
      core.setTooltipSectionEnabled(aStr(a, 0), aBool(a, 1));
      return null;
    case 'quickMixMembers':
      return core.quickMixMembers();
    case 'setQuickMixMembers':
      core.setQuickMixMembers(aStrList(a, 0));
      return null;
    // 统计
    case 'statsSummary':
      return core.statsSummary();
    case 'statsDaily':
      return core.statsDaily(aStr(a, 0), aStr(a, 1));
    case 'statsDevices':
      return core.statsDevices();
    case 'statsSummaryFor':
      return core.statsSummaryFor(aStr(a, 0));
    case 'statsDailyFor':
      return core.statsDailyFor(aStr(a, 0), aStr(a, 1), aStr(a, 2));
    case 'statsClear':
      core.statsClear();
      return null;
    // 用户词 / 短语 / 联想
    case 'userWords':
      return core.userWords(aStr(a, 0), aStr(a, 1), aNum(a, 2), aNum(a, 3));
    case 'userWordAdd':
      core.userWordAdd(aStr(a, 0), aStr(a, 1), aStr(a, 2));
      return null;
    case 'userWordRemove':
      core.userWordRemove(aStr(a, 0), aStr(a, 1), aStr(a, 2));
      return null;
    case 'userWordsClear':
      return core.userWordsClear(aStr(a, 0));
    case 'phrases':
      return core.phrases();
    case 'phraseGroups':
      return core.phraseGroups();
    case 'phraseGroupSetEnabled':
      core.phraseGroupSetEnabled(aStr(a, 0), aBool(a, 1));
      return null;
    case 'phraseLibs':
      return core.phraseLibs();
    case 'phraseLibSetEnabled':
      core.phraseLibSetEnabled(aStr(a, 0), aBool(a, 1));
      return null;
    case 'phraseLibEntries':
      return core.phraseLibEntries(aStr(a, 0));
    case 'phraseLibAdd':
      core.phraseLibAdd(aStr(a, 0), aStr(a, 1), aStr(a, 2));
      return null;
    case 'phraseLibRemove':
      core.phraseLibRemove(aStr(a, 0), aStr(a, 1), aStr(a, 2));
      return null;
    case 'phraseLibEntrySetEnabled':
      core.phraseLibEntrySetEnabled(aStr(a, 0), aStr(a, 1), aStr(a, 2), aBool(a, 3));
      return null;
    case 'phraseSetEnabled':
      core.phraseSetEnabled(aStr(a, 0), aStr(a, 1), aBool(a, 2));
      return null;
    case 'phraseAdd':
      core.phraseAdd(aStr(a, 0), aStr(a, 1));
      return null;
    case 'phraseRemove':
      core.phraseRemove(aStr(a, 0), aStr(a, 1));
      return null;
    case 'phrasesRestoreDefaults':
      return core.phrasesRestoreDefaults();
    case 'assocHistoryCount':
      return core.assocHistoryCount();
    case 'assocHistoryClear':
      return core.assocHistoryClear();
    case 'touchHabitCount':
      return core.touchHabitCount();
    case 'touchHabitClear':
      return core.touchHabitClear();
    // 词库
    case 'dictExport':
      return core.dictExport(aStr(a, 0));
    case 'dictStats':
      return core.dictStats(aStr(a, 0), aNum(a, 1), aBool(a, 2));
    case 'dictImport':
      return core.dictImport(aStr(a, 0), aStr(a, 1), aBool(a, 2));
    default:
      throw new RpcError(ERR_NO_METHOD, '没有这个核心方法：' + name);
  }
}

function json(v: Object | null): string {
  return v === undefined ? 'null' : JSON.stringify(v);
}

/** 服务端的方法分派：(method, argsJson) → 结果 JSON 文本 */
export class RpcDispatcher {
  private host: RpcHost;
  private fs: RpcFileSystem;

  constructor(host: RpcHost, fs: RpcFileSystem) {
    this.host = host;
    this.fs = fs;
  }

  handle(method: string, argsJson: string): Promise<string> {
    try {
      if (method.startsWith(CORE_PREFIX)) {
        return this.core(method.substring(CORE_PREFIX.length), argsArray(argsJson));
      }
      if (method.startsWith(SYNC_PREFIX)) {
        return this.host.syncCall(method.substring(SYNC_PREFIX.length), argsArray(argsJson))
          .then((v: Object | null): string => json(v));
      }
      if (method.startsWith(LINK_PREFIX)) {
        return this.link(method.substring(LINK_PREFIX.length), argsObject(argsJson));
      }
      return Promise.resolve(this.plain(method, argsJson));
    } catch (e) {
      return Promise.reject(e as Error);
    }
  }

  private core(name: string, args: Object[]): Promise<string> {
    if (name === 'runCommand') {
      const cmd = parseEngineCommand(args[0]);
      return this.host.whenCoreReady()
        .then((): Promise<boolean> => this.host.runCommand(cmd))
        .then((ok: boolean): string => json(ok));
    }
    if (name === 'schemePreview' || name === 'schemeImport') {
      args[0] = this.packagePath(aStr(args, 0));
    }
    return this.host.whenCoreReady()
      .then((): Promise<Object | null> => this.host.withCore(name,
        (c: WindCore): Object | null => callCore(c, name, args), false))
      .then((v: Object | null): string => json(v));
  }

  /** 要发送的文件只收 tmp / group 根下 link-out 里的：发完要删，别的路径不能给 */
  private link(op: string, a: Record<string, Object>): Promise<string> {
    let file = '';
    if (op === 'sendImage' || op === 'sendFile') {
      const root = str(a, 'root');
      if ((root !== ROOT_TMP && root !== ROOT_GROUP) || !str(a, 'path').startsWith(LINK_OUT_DIR + '/')) {
        throw new RpcError(ERR_BAD_ARGS, '要发送的文件不在暂存目录');
      }
      file = this.resolve(a, true);
    }
    return this.host.linkCall(op, a, file).then((v: Object | null): string => json(v));
  }

  /**
   * 方案包路径：客户端给 tmp 根下的相对路径（先 file.writeBytes 上传），这里改写成绝对路径——客户端不知道
   * 输入法沙箱的布局。形如 `group:<rel>` 的指共享目录（有 dataGroupIds 时客户端直接写在那里，免上传）。
   */
  private packagePath(raw: string): string {
    let root = ROOT_TMP;
    let rel = raw;
    if (raw.startsWith(ROOT_GROUP + ':')) {
      root = ROOT_GROUP;
      rel = raw.substring(ROOT_GROUP.length + 1);
    }
    const base = this.host.rootPath(root);
    if (base === null) {
      throw new RpcError(ERR_UNAVAILABLE, root === ROOT_GROUP ? '共享目录不可用' : '临时目录不可用');
    }
    return joinPath(base, safeRelPath(rel));
  }

  private resolve(o: Record<string, Object>, write: boolean): string {
    const root = str(o, 'root');
    if (write && root === ROOT_DATA) {
      throw new RpcError(ERR_BAD_ARGS, '出厂数据目录只读');
    }
    if (write && root === ROOT_RECEIVE) {
      throw new RpcError(ERR_BAD_ARGS, '接收目录只读');
    }
    const base = this.host.rootPath(root);
    if (base === null) {
      throw new RpcError(ERR_BAD_ARGS, '未知根目录：' + root);
    }
    const rel = safeRelPath(typeof o['path'] === 'string' ? o['path'] as string : '');
    if (write && rel.length === 0) {
      throw new RpcError(ERR_BAD_ARGS, '不能写根目录本身');
    }
    return joinPath(base, rel);
  }

  private plain(method: string, argsJson: string): string {
    switch (method) {
      case M_PING:
        return json(this.host.status());
      case M_ECHO:
        return json(argsObject(argsJson)['data'] as Object);
      case M_DIAG_INFO:
        return json(this.host.diagnostics());
      case M_FILE_STAT:
        return json(this.fs.stat(this.resolve(argsObject(argsJson), false)));
      case M_FILE_READ: {
        const path = this.resolve(argsObject(argsJson), false);
        const st = this.fs.stat(path);
        if (!st.exists || st.dir) {
          return json(new FileText('', st));
        }
        return json(new FileText(this.fs.readText(path), st));
      }
      case M_FILE_WRITE: {
        const o = argsObject(argsJson);
        const path = this.resolve(o, true);
        // 乐观并发：带了 ifMtime 就要求文件此刻还是那一版（-1 = 不查；0 = 要求文件不存在）
        const ifMtime = optNum(o, 'ifMtime', -1);
        if (ifMtime >= 0) {
          const cur = this.fs.stat(path);
          const curMtime = cur.exists ? cur.mtime : 0;
          if (curMtime !== ifMtime) {
            throw new RpcError(ERR_CONFLICT, '文件已被输入法改过，请重新读取');
          }
        }
        this.fs.writeText(path, str(o, 'text'));
        return json(this.fs.stat(path));
      }
      case M_FILE_READ_BYTES: {
        const o = argsObject(argsJson);
        const path = this.resolve(o, false);
        return json(this.fs.readBase64(path, optNum(o, 'offset', 0), optNum(o, 'length', 1024 * 1024)));
      }
      case M_FILE_WRITE_BYTES: {
        const o = argsObject(argsJson);
        const path = this.resolve(o, true);
        this.fs.writeBase64(path, str(o, 'base64'), optBool(o, 'append', false));
        return json(this.fs.stat(path));
      }
      case M_FILE_LIST: {
        const path = this.resolve(argsObject(argsJson), false);
        const st = this.fs.stat(path);
        return json(st.exists && st.dir ? this.fs.list(path) : []);
      }
      case M_FILE_DELETE:
        return json(this.fs.remove(this.resolve(argsObject(argsJson), true)));
      case M_FILE_RESOLVE: {
        const rel = safeRelPath(str(argsObject(argsJson), 'path'));
        if (rel.length === 0) {
          throw new RpcError(ERR_BAD_ARGS, '缺少路径');
        }
        const roots: string[] = [ROOT_MOBILE, ROOT_DATA];
        for (const r of roots) {
          const base = this.host.rootPath(r);
          if (base === null) {
            continue;
          }
          const p = joinPath(base, rel);
          const st = this.fs.stat(p);
          if (st.exists && !st.dir) {
            return json(new ResolvedData(r, this.fs.readText(p)));
          }
        }
        return json(new ResolvedData('', ''));
      }
      default:
        throw new RpcError(ERR_NO_METHOD, '没有这个方法：' + method);
    }
  }
}

/** 等核心就绪的超时包装（宿主用）：超时 reject not_ready */
export function readyWithin(ready: Promise<void>, ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void, reject: (e: RpcError) => void): void => {
    const t = setTimeout((): void => {
      reject(new RpcError(ERR_NOT_READY, MSG_NOT_READY));
    }, ms);
    ready.then((): void => {
      clearTimeout(t);
      resolve();
    }, (e: Error): void => {
      clearTimeout(t);
      reject(new RpcError(ERR_FAILED, '输入法核心启动失败：' + e.message));
    });
  });
}
