// 设置页纯逻辑的注入接口 → RPC 实现（纯逻辑，host 上用假 RpcCaller 测试）。
// 对应安卓：settings/CoreAccess.kt（设置页直接拿进程内核心）——鸿蒙上核心只在输入法进程，见 docs/ipc.md。
//
// 已移植的设置纯逻辑（SettingsValues / SchemeFormValues / UserConfig）对后端的接口是**同步**的
// （安卓同进程直调核心）。这里不改那些接口，用「先拉快照、写时异步提交」适配：
// - 页面打开时 `await refresh()/prefetch()/load()` 把要读的东西拉到本地缓存，之后同步 getter 读缓存；
// - 写入先改本地缓存（界面立即反映），再按序异步提交给输入法进程；
// - 提交失败（核心拒绝 / 文件冲突 / 输入法没了）经 onError 报告，并重新拉取，onResync 通知界面重读
//   （SettingsValues.load() / SchemeFormValues.load()）。flush() 等全部提交做完，取回这期间的首个错误。
// 与安卓的差异：核心拒绝写入时安卓在 set() 里同步拿到 ConfigException，这里晚一拍经 onError 到达。

import { TomlTable } from '../common/Toml';
import { TextFile, TomlParser } from '../core/UserConfig';
import { ConfigException, ConfigValue, ConfigValueKind } from '../settings/ItemValues';
import { ConfigBackend, ConfigFieldInfo } from '../settings/SettingsValues';
import { SchemeFormData, SchemeFormIo, SchemeFormSet } from '../settings/SchemeFormValues';
import { flattenConfig } from '../settings/ConfigSnapshot';
import { utf8Length, ERR_CONFLICT, RpcError } from './RpcProtocol';
import { FileStat, FileText, M_FILE_READ, M_FILE_WRITE } from './RpcMethods';

/** 发一次 RPC：resolve 结果 JSON 文本，失败 reject RpcError（设置 App 侧由 RpcClient 实现） */
export interface RpcCaller {
  call(method: string, argsJson: string): Promise<string>;
}

/** core.<name>(...args) */
export function callCore(caller: RpcCaller, name: string, args: Object[]): Promise<string> {
  return caller.call('core.' + name, JSON.stringify(args));
}

/** 引擎命令 kind 5 = ReloadConfig（同 index.d.ts EngineCommand） */
const CMD_RELOAD_CONFIG: number = 5;

class EngineCmd {
  kind: number;
  index: number = 0;
  id: string = '';

  constructor(kind: number) {
    this.kind = kind;
  }
}

function errText(e: Error): string {
  return e.message !== undefined && e.message.length > 0 ? e.message : String(e);
}

/** ConfigValue → TOML 解析后的原值（与 tomlToJson 的形态一致） */
export function rawOfConfigValue(v: ConfigValue): Object {
  switch (v.kind) {
    case ConfigValueKind.BOOL:
      return v.b;
    case ConfigValueKind.INT:
      return v.i;
    case ConfigValueKind.FLOAT:
      return v.f;
    case ConfigValueKind.STR:
      return v.s;
    default:
      return v.list;
  }
}

function isTable(v: Object | undefined): boolean {
  return v !== undefined && v !== null && typeof v === 'object' && !Array.isArray(v);
}

/** 浅拷一张表，可去掉一个键（ArkTS 不支持 delete 运算符） */
function copyTable(t: TomlTable, without: string | null): TomlTable {
  const out: TomlTable = {};
  for (const k of Object.keys(t)) {
    if (k !== without) {
      out[k] = t[k];
    }
  }
  return out;
}

function setPath(t: TomlTable, segs: string[], i: number, value: Object | null): TomlTable {
  const k = segs[i];
  if (i === segs.length - 1) {
    const out = copyTable(t, value === null ? k : null);
    if (value !== null) {
      out[k] = value;
    }
    return out;
  }
  const next: Object | undefined = t[k];
  if (!isTable(next) && value === null) {
    return t;
  }
  const out = copyTable(t, null);
  out[k] = setPath(isTable(next) ? next as TomlTable : {}, segs, i + 1, value);
  return out;
}

/**
 * 按点分键改 TomlTable，返回新表（沿路径拷贝，不改原表）：表里正好有这个（带点的）顶层键就改它，
 * 否则逐级进子表（缺的建出来）。value 为 null 时删键。
 */
export function setDotted(table: TomlTable, key: string, value: Object | null): TomlTable {
  if (Object.keys(table).indexOf(key) >= 0) {
    return setPath(table, [key], 0, value);
  }
  return setPath(table, key.split('.'), 0, value);
}

/** 提交队列：按序做、记首个错误 */
class CommitChain {
  private tail: Promise<void> = Promise.resolve();
  private firstError: string | null = null;
  onError: ((msg: string) => void) | null = null;

  /** work 失败时记下并回调 onError；recover 在失败后执行（重新拉取） */
  push(work: () => Promise<void>, recover: (() => Promise<void>) | null): void {
    this.tail = this.tail.then(work).catch(async (e: Error): Promise<void> => {
      const msg = errText(e);
      if (this.firstError === null) {
        this.firstError = msg;
      }
      if (this.onError !== null) {
        this.onError(msg);
      }
      if (recover !== null) {
        try {
          await recover();
        } catch (e2) {
          // 拉取也失败（输入法没了）：缓存留着乐观值，下次打开页面重拉
        }
      }
    });
  }

  /** 等目前排着的提交全部做完，返回这期间的首个错误（并清掉） */
  flush(): Promise<string | null> {
    return this.tail.then((): string | null => {
      const e = this.firstError;
      this.firstError = null;
      return e;
    });
  }
}

class ConfigFieldJson {
  key: string = '';
  ty: string = '';
}

/**
 * ConfigBackend 的 RPC 实现（SettingsValues 用）。用法：
 *   await backend.refresh(); values.load();          // 打开页面
 *   values.set(item, v);                             // 乐观写入，后台提交
 *   backend.onResync = () => values.load();          // 提交失败 / 重载后以输入法进程为准
 */
export class RpcConfigBackend implements ConfigBackend {
  private caller: RpcCaller;
  private parse: TomlParser;
  private chain: CommitChain = new CommitChain();
  private registry: ConfigFieldInfo[] = [];
  private snapshot: TomlTable = {};
  private defaults: TomlTable = {};
  /** 缓存重拉之后（以输入法进程为准）通知界面重读 */
  onResync: (() => void) | null = null;

  constructor(caller: RpcCaller, parse: TomlParser) {
    this.caller = caller;
    this.parse = parse;
  }

  set onError(cb: ((msg: string) => void) | null) {
    this.chain.onError = cb;
  }

  get loaded(): boolean {
    return this.registry.length > 0;
  }

  /** 拉注册表、生效快照、出厂默认（三次调用并发发出） */
  refresh(): Promise<void> {
    const reg = callCore(this.caller, 'configRegistry', []);
    const snap = callCore(this.caller, 'configSnapshot', []);
    const defs = callCore(this.caller, 'configDefaults', []);
    return Promise.all([reg, snap, defs]).then((r: string[]): void => {
      const fields = JSON.parse(r[0]) as ConfigFieldJson[];
      const out: ConfigFieldInfo[] = [];
      for (const f of fields) {
        out.push(new ConfigFieldInfo(f.key, f.ty));
      }
      this.snapshot = this.parse(JSON.parse(r[1]) as string);
      this.defaults = this.parse(JSON.parse(r[2]) as string);
      this.registry = out;
    });
  }

  private refreshSnapshot(): Promise<void> {
    return callCore(this.caller, 'configSnapshot', []).then((t: string): void => {
      this.snapshot = this.parse(JSON.parse(t) as string);
      if (this.onResync !== null) {
        this.onResync();
      }
    });
  }

  configRegistry(): ConfigFieldInfo[] {
    return this.registry;
  }

  configSnapshot(): TomlTable {
    return this.snapshot;
  }

  configDefaults(): TomlTable {
    return this.defaults;
  }

  configSet(key: string, value: ConfigValue): void {
    this.snapshot = setDotted(this.snapshot, key, rawOfConfigValue(value));
    const args: Object[] = [key, value];
    this.chain.push((): Promise<void> => callCore(this.caller, 'configSet', args).then((): void => {
    }), (): Promise<void> => this.refreshSnapshot());
  }

  /** ReloadConfig 做完后重拉快照（核心可能规整了写入值），并通知界面 */
  reloadConfig(): void {
    const args: Object[] = [new EngineCmd(CMD_RELOAD_CONFIG)];
    this.chain.push((): Promise<void> => callCore(this.caller, 'runCommand', args)
      .then((): Promise<void> => this.refreshSnapshot()), (): Promise<void> => this.refreshSnapshot());
  }

  flush(): Promise<string | null> {
    return this.chain.flush();
  }
}

class SchemeFormJson {
  effective: string = '';
  defaultValues: string = '';
  builtin: string = '';
  members: string[] = [];
}

/** SchemeFormIo 的 RPC 实现：prefetch(id) 后 load(id) 同步读缓存；apply 乐观改缓存并后台提交 */
export class RpcSchemeFormIo implements SchemeFormIo {
  private caller: RpcCaller;
  private parse: TomlParser;
  private chain: CommitChain = new CommitChain();
  private cache: Map<string, SchemeFormData> = new Map<string, SchemeFormData>();
  onResync: ((id: string) => void) | null = null;

  constructor(caller: RpcCaller, parse: TomlParser) {
    this.caller = caller;
    this.parse = parse;
  }

  set onError(cb: ((msg: string) => void) | null) {
    this.chain.onError = cb;
  }

  prefetch(id: string): Promise<void> {
    const args: Object[] = [id];
    return callCore(this.caller, 'schemeForm', args).then((t: string): void => {
      const f = JSON.parse(t) as SchemeFormJson;
      this.cache.set(id, new SchemeFormData(this.parse(f.effective), this.parse(f.defaultValues),
        this.parse(f.builtin), f.members));
    });
  }

  load(id: string): SchemeFormData {
    const f = this.cache.get(id);
    if (f === undefined) {
      throw new ConfigException('方案 ' + id + ' 的设置尚未读取');
    }
    return f;
  }

  apply(id: string, sets: SchemeFormSet[], resets: string[]): void {
    const f = this.cache.get(id);
    if (f !== undefined) {
      for (const s of sets) {
        f.effective = setDotted(f.effective, s.key, rawOfConfigValue(s.value));
      }
      if (resets.length > 0) {
        const defs = flattenConfig(f.defaultValues);
        for (const k of resets) {
          const d = defs.get(k);
          f.effective = setDotted(f.effective, k, d === undefined ? null : d);
        }
      }
    }
    const args: Object[] = [id, sets, resets];
    const resync = (): Promise<void> => this.prefetch(id).then((): void => {
      if (this.onResync !== null) {
        this.onResync(id);
      }
    });
    this.chain.push((): Promise<void> => callCore(this.caller, 'applySchemeForm', args)
      .then((): Promise<void> => resync()), resync);
  }

  flush(): Promise<string | null> {
    return this.chain.flush();
  }
}

class FileTextJson {
  text: string = '';
  stat: FileStat = new FileStat(false, false, 0, 0);
}

class FileWriteArgs {
  root: string;
  path: string;
  text: string;
  ifMtime: number;

  constructor(root: string, path: string, text: string, ifMtime: number) {
    this.root = root;
    this.path = path;
    this.text = text;
    this.ifMtime = ifMtime;
  }
}

class FileReadArgs {
  root: string;
  path: string;

  constructor(root: string, path: string) {
    this.root = root;
    this.path = path;
  }
}

/**
 * 输入法沙箱里的一个文本文件（keyboard.toml、keymap_editor.toml…）→ TextFile（UserConfig 用）。
 * load() 拉一次；writeText 改缓存并后台提交，提交带 ifMtime（乐观并发）：输入法进程这期间改过这个文件
 * （如键盘里切了单手模式写 keyboard.toml）就报冲突、重拉，不盲目覆盖。
 */
export class RpcTextFile implements TextFile {
  path: string;
  private caller: RpcCaller;
  private root: string;
  private rel: string;
  private chain: CommitChain = new CommitChain();
  private text: string = '';
  private exists: boolean = false;
  private modified: number = 0;
  /** 输入法进程那边这个文件的 mtime（写回时作 ifMtime）；0 = 不存在 */
  private serverMtime: number = 0;
  onResync: (() => void) | null = null;

  constructor(caller: RpcCaller, root: string, rel: string) {
    this.caller = caller;
    this.root = root;
    this.rel = rel;
    // 缓存键与本地文件区分开（UserConfig 按 path 进程内共享解析结果）
    this.path = 'rpc:' + root + '/' + rel;
  }

  set onError(cb: ((msg: string) => void) | null) {
    this.chain.onError = cb;
  }

  load(): Promise<void> {
    return this.caller.call(M_FILE_READ, JSON.stringify(new FileReadArgs(this.root, this.rel)))
      .then((t: string): void => {
        const r = JSON.parse(t) as FileTextJson;
        const st = r.stat;
        this.exists = st.exists && !st.dir;
        this.text = this.exists ? r.text : '';
        this.serverMtime = this.exists ? st.mtime : 0;
        // 本地戳只增不减：UserConfig 拿它判断缓存是否过期
        this.modified = Math.max(this.modified + 1, st.mtime);
      });
  }

  isFile(): boolean {
    return this.exists;
  }

  lastModified(): number {
    return this.modified;
  }

  length(): number {
    return utf8Length(this.text);
  }

  readText(): string {
    return this.text;
  }

  writeText(text: string): void {
    this.text = text;
    this.exists = true;
    this.modified = Math.max(this.modified + 1, Date.now());
    const resync = (): Promise<void> => this.load().then((): void => {
      if (this.onResync !== null) {
        this.onResync();
      }
    });
    this.chain.push((): Promise<void> => {
      const args = new FileWriteArgs(this.root, this.rel, text, this.serverMtime);
      return this.caller.call(M_FILE_WRITE, JSON.stringify(args)).then((t: string): void => {
        this.serverMtime = (JSON.parse(t) as FileStat).mtime;
      });
    }, resync);
  }

  flush(): Promise<string | null> {
    return this.chain.flush();
  }
}

/** 是否为「文件被输入法进程改过」的冲突错误 */
export function isConflict(e: Error): boolean {
  return e instanceof RpcError && (e as RpcError).code === ERR_CONFLICT;
}

/**
 * 同步句柄（绑定层 WindSync，与核心同在输入法进程）的异步代理。SyncModel 纯逻辑里的 SyncBackend 是同步接口，
 * 但其唯一调用点 SyncHub.kickSyncIfDue 本就该在后台做；Stage 8 的界面层直接用本类的 Promise 版。
 * command 在输入法进程那边会阻塞到有回执（≤ 60 秒）：调用方给长超时。
 */
export class RpcSyncClient {
  private caller: RpcCaller;

  constructor(caller: RpcCaller) {
    this.caller = caller;
  }

  private sync(op: string, args: Object[]): Promise<string> {
    return this.caller.call('sync.' + op, JSON.stringify(args));
  }

  private text(op: string, args: Object[]): Promise<string> {
    return this.sync(op, args).then((t: string): string => JSON.parse(t) as string);
  }

  getSettings(): Promise<string> {
    return this.text('getSettings', []);
  }

  setSettings(json: string): Promise<string> {
    return this.text('setSettings', [json]);
  }

  status(): Promise<string> {
    return this.text('status', []);
  }

  command(op: string, argsJson: string): Promise<string> {
    return this.text('command', [op, argsJson]);
  }

  syncIfDue(minIntervalSecs: number): Promise<boolean> {
    return this.sync('syncIfDue', [minIntervalSecs]).then((t: string): boolean => JSON.parse(t) as boolean);
  }
}
