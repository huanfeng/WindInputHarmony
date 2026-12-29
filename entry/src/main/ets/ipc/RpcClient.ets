// 设置 App 侧的 RPC 客户端（单例）：Promise API，经 CommonEvent 把请求交给输入法进程。
// 安卓无对应文件（安卓设置页经 settings/CoreAccess.kt 直接拿同进程的核心）；协议见 RpcProtocol、
// 方法表见 RpcMethods 与 docs/ipc.md。
//
// 输入法进程不在时请求会被直接丢掉（CommonEvent 没有投递失败的回执），只能靠超时发现：
// 页面打开时先 ensureImeProcess()（短超时 ping；不在就设法把它拉起来），拉不起来提示用户弹一次键盘。
import { BusinessError, commonEventManager } from '@kit.BasicServicesKit';
import { inputMethod } from '@kit.IMEKit';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  ERR_NOT_RUNNING, ERR_TIMEOUT, EVENT_REQUEST, EVENT_RESPONSE, MSG_NOT_RUNNING, PUBLISH_TIMEOUT_MS, RPC_BUNDLE, RpcClientCore, RpcError,
  sendWithTimeout,
} from './RpcProtocol';
import {
  DATA_GROUP_ID, FileEntry, FileStat, FileText, ImeStatus, M_FILE_DELETE, M_FILE_LIST, M_FILE_READ,
  M_FILE_READ_BYTES,
  M_FILE_STAT, M_FILE_WRITE, M_FILE_WRITE_BYTES, M_PING, SLOW_CORE_METHODS,
} from './RpcMethods';
import { RpcCaller } from './RpcBackends';

const DOMAIN = 0x0057;
const TAG = 'WindRpc';

/** 普通调用的超时：核心未就绪时服务端最多等 8 秒，留出往返余量 */
export const DEFAULT_TIMEOUT_MS = 12000;
/** 词库统计 / 导入导出、方案包导入这类 O(全表) 的调用 */
export const SLOW_TIMEOUT_MS = 120000;
/** 探活：进程在时往返 6–13 ms */
const PING_TIMEOUT_MS = 1500;
/** 拉起输入法进程后等它订阅好的时长（每次探活之间） */
const START_POLL_MS = 600;
const START_POLLS = 8;
/** 大文件分段：每段原始字节数（base64 后 ≈1.33 MB，按协议再切 ≈23 帧） */
export const BLOB_CHUNK_BYTES = 1024 * 1024;

/** ensureImeProcess 的结论 */
export enum ImeProcessState {
  /** 已在运行（RPC 可用） */
  RUNNING = 0,
  /** 本来不在，已拉起 */
  STARTED = 1,
  /** 清风不是当前输入法：拉不起来，提示用户先启用 / 切换 */
  NOT_CURRENT = 2,
  /** 拉不起来：提示用户先弹一次清风键盘 */
  FAILED = 3,
}

class RootPath {
  root: string;
  path: string;

  constructor(root: string, path: string) {
    this.root = root;
    this.path = path;
  }
}

class WriteTextArgs {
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

class WriteBytesArgs {
  root: string;
  path: string;
  base64: string;
  append: boolean;

  constructor(root: string, path: string, base64: string, append: boolean) {
    this.root = root;
    this.path = path;
    this.base64 = base64;
    this.append = append;
  }
}

class ReadBytesArgs {
  root: string;
  path: string;
  offset: number;
  length: number;

  constructor(root: string, path: string, offset: number, length: number) {
    this.root = root;
    this.path = path;
    this.offset = offset;
    this.length = length;
  }
}

function randomNonce(): string {
  return Math.floor(Math.random() * 0x7fffffff).toString(36) + Date.now().toString(36).slice(-4);
}

export class RpcClient implements RpcCaller {
  private static instance: RpcClient | null = null;
  private core: RpcClientCore;
  private subscribed: Promise<void> | null = null;
  private subscriber: commonEventManager.CommonEventSubscriber | null = null;
  private b64: util.Base64Helper = new util.Base64Helper();
  /** ensureImeProcess(true) 之后保持着输入客户端绑定 */
  private holding: boolean = false;
  private recovering: Promise<ImeProcessState> | null = null;

  static get(): RpcClient {
    if (RpcClient.instance === null) {
      RpcClient.instance = new RpcClient();
    }
    return RpcClient.instance;
  }

  private constructor() {
    this.core = new RpcClientCore((frame: string): Promise<void> => this.publish(frame), randomNonce());
  }

  private publish(frame: string): Promise<void> {
    return sendWithTimeout(this.publishOnce(frame), PUBLISH_TIMEOUT_MS);
  }

  private publishOnce(frame: string): Promise<void> {
    return new Promise<void>((resolve: () => void, reject: (e: Error) => void): void => {
      const data: commonEventManager.CommonEventPublishData = { bundleName: RPC_BUNDLE, data: frame };
      commonEventManager.publish(EVENT_REQUEST, data, (err: BusinessError): void => {
        if (err !== undefined && err !== null && err.code) {
          reject(new Error('publish ' + err.code + ' ' + err.message));
        } else {
          resolve();
        }
      });
    });
  }

  /** 订阅应答（首次调用前做一次） */
  private ensureSubscribed(): Promise<void> {
    if (this.subscribed !== null) {
      return this.subscribed;
    }
    const info: commonEventManager.CommonEventSubscribeInfo = {
      events: [EVENT_RESPONSE],
      publisherBundleName: RPC_BUNDLE,
    };
    this.subscribed = commonEventManager.createSubscriber(info)
      .then((sub: commonEventManager.CommonEventSubscriber): void => {
        this.subscriber = sub;
        commonEventManager.subscribe(sub, (err: BusinessError, ev: commonEventManager.CommonEventData): void => {
          if (err !== undefined && err !== null && err.code) {
            hilog.warn(DOMAIN, TAG, '收应答出错：%{public}d %{public}s', err.code, err.message);
            return;
          }
          if (ev.data !== undefined) {
            this.core.onFrame(ev.data);
          }
        });
      });
    this.subscribed.catch((e: BusinessError): void => {
      hilog.error(DOMAIN, TAG, '订阅 RPC 应答失败：%{public}s', e.message);
      this.subscribed = null;
    });
    return this.subscribed;
  }

  /** 发一次调用，resolve 结果 JSON 文本。超时报 RpcError(not_running)「清风输入法未运行…」 */
  callWithTimeout(method: string, argsJson: string, timeoutMs: number): Promise<string> {
    return this.ensureSubscribed()
      .then((): Promise<string> => this.core.call(method, argsJson, timeoutMs))
      .catch((e: Error): Promise<string> => {
        if (e instanceof RpcError && (e as RpcError).code === ERR_TIMEOUT) {
          return Promise.reject(new RpcError(ERR_NOT_RUNNING, MSG_NOT_RUNNING));
        }
        return Promise.reject(e);
      });
  }

  /**
   * RpcCaller：按方法挑默认超时。超时（not_running）时先探活：探不到说明输入法进程已被回收、请求根本没人收，
   * 这时拉起（保持原来的绑定意图）并重发一次；探得到说明只是慢，不重发（免得写操作做两遍）。
   * 实测设置页自己的输入框拿走焦点再收起键盘后，原先的 attach 绑定就没了，进程会被回收——靠这里兜住。
   */
  call(method: string, argsJson: string): Promise<string> {
    return this.callWithTimeout(method, argsJson, timeoutFor(method)).catch(async (e: Error): Promise<string> => {
      if (!(e instanceof RpcError) || (e as RpcError).code !== ERR_NOT_RUNNING || await this.pingOk()) {
        throw e;
      }
      // 并发的几个调用一起超时时共用一次拉起
      if (this.recovering === null) {
        this.recovering = this.ensureImeProcess(this.holding).finally((): void => {
          this.recovering = null;
        });
      }
      const st = await this.recovering;
      if (st !== ImeProcessState.STARTED && st !== ImeProcessState.RUNNING) {
        throw e;
      }
      return this.callWithTimeout(method, argsJson, timeoutFor(method));
    });
  }

  /** core.<name>(...args)，resolve 解析后的结果 */
  callCore<T>(name: string, args: Object[]): Promise<T> {
    return this.call('core.' + name, JSON.stringify(args)).then((t: string): T => JSON.parse(t) as T);
  }

  ping(timeoutMs: number = PING_TIMEOUT_MS): Promise<ImeStatus> {
    return this.callWithTimeout(M_PING, '{}', timeoutMs).then((t: string): ImeStatus => JSON.parse(t) as ImeStatus);
  }

  private pingOk(): Promise<boolean> {
    return this.ping().then((): boolean => true, (): boolean => false);
  }

  /**
   * 确保输入法进程在。调研结论（docs/ipc.md「拉起输入法进程」）：鸿蒙不许应用 startAbility 拉起
   * InputMethodExtensionAbility，switchInputMethod 要求调用方本身是当前输入法；可行的路子是
   * InputMethodController.attach(showKeyboard=false)：本应用作为输入客户端绑定当前输入法（= 清风），
   * 输入法框架会把输入法进程拉起来，但不弹键盘；探活成功后 detach。需要本页窗口有焦点。
   */
  async ensureImeProcess(hold: boolean = false): Promise<ImeProcessState> {
    if (await this.pingOk()) {
      if (hold && !this.holding) {
        await this.attach();
      }
      return ImeProcessState.RUNNING;
    }
    let current = '';
    try {
      current = inputMethod.getCurrentInputMethod().name;
    } catch (e) {
      current = '';
    }
    if (current !== RPC_BUNDLE) {
      hilog.info(DOMAIN, TAG, '当前输入法是 %{public}s，不拉起', current);
      return ImeProcessState.NOT_CURRENT;
    }
    // 进程不在 = 原先的绑定（若有）已失效，重新 attach
    const attached = await this.attach();
    let ok = false;
    for (let i = 0; i < START_POLLS && !ok; i++) {
      await sleep(START_POLL_MS);
      ok = await this.pingOk();
    }
    if (!hold) {
      await this.releaseImeProcess();
    }
    hilog.info(DOMAIN, TAG, 'ensureImeProcess attach=%{public}s ok=%{public}s hold=%{public}s', String(attached),
      String(ok), String(this.holding));
    return ok ? ImeProcessState.STARTED : ImeProcessState.FAILED;
  }

  /** 作为（不弹键盘的）输入客户端绑定当前输入法；绑定期间输入法框架不会回收输入法进程 */
  private async attach(): Promise<boolean> {
    try {
      const cfg: inputMethod.TextConfig = {
        inputAttribute: {
          textInputType: inputMethod.TextInputType.TEXT,
          enterKeyType: inputMethod.EnterKeyType.NONE,
        },
      };
      await inputMethod.getController().attach(false, cfg);
      this.holding = true;
      return true;
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'attach 失败：%{public}s', (e as BusinessError).message);
      return false;
    }
  }

  /** 解除 ensureImeProcess(true) 的绑定（设置页离开时） */
  async releaseImeProcess(): Promise<void> {
    if (!this.holding) {
      return;
    }
    this.holding = false;
    try {
      await inputMethod.getController().detach();
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'detach 失败：%{public}s', (e as BusinessError).message);
    }
  }

  // ── 文件（输入法沙箱） ─────────────────────────────────────────

  /**
   * 两进程共享的目录（dataGroupIds，见 docs/ipc.md「大文件」）：有则大文件（方案包、词库导入导出、诊断包）
   * 直接写在这里，输入法进程按 'group' 根读写、核心方法用 `group:<相对路径>`，不走分片上传。
   * 签名 profile 没带 data-group-ids 时为 null，退回 upload / download。
   */
  async groupDir(ctx: common.Context): Promise<string | null> {
    try {
      const dir = await ctx.getGroupDir(DATA_GROUP_ID);
      return dir !== undefined && dir !== null && dir.length > 0 ? dir : null;
    } catch (e) {
      return null;
    }
  }

  stat(root: string, path: string): Promise<FileStat> {
    return this.call(M_FILE_STAT, JSON.stringify(new RootPath(root, path)))
      .then((t: string): FileStat => JSON.parse(t) as FileStat);
  }

  readText(root: string, path: string): Promise<FileText> {
    return this.call(M_FILE_READ, JSON.stringify(new RootPath(root, path)))
      .then((t: string): FileText => JSON.parse(t) as FileText);
  }

  /** ifMtime：读时拿到的 mtime（-1 不查冲突，0 要求文件不存在） */
  writeText(root: string, path: string, text: string, ifMtime: number = -1): Promise<FileStat> {
    return this.call(M_FILE_WRITE, JSON.stringify(new WriteTextArgs(root, path, text, ifMtime)))
      .then((t: string): FileStat => JSON.parse(t) as FileStat);
  }

  list(root: string, path: string): Promise<FileEntry[]> {
    return this.call(M_FILE_LIST, JSON.stringify(new RootPath(root, path)))
      .then((t: string): FileEntry[] => JSON.parse(t) as FileEntry[]);
  }

  remove(root: string, path: string): Promise<boolean> {
    return this.call(M_FILE_DELETE, JSON.stringify(new RootPath(root, path)))
      .then((t: string): boolean => JSON.parse(t) as boolean);
  }

  /** 二进制上传（方案包、词库导入文件）：按 1 MB 分段，每段一次调用；onProgress(已发字节, 总字节) */
  async upload(bytes: Uint8Array, root: string, path: string,
    onProgress: ((sent: number, total: number) => void) | null = null): Promise<FileStat> {
    let off = 0;
    let st: FileStat = new FileStat(false, false, 0, 0);
    do {
      const end = Math.min(off + BLOB_CHUNK_BYTES, bytes.length);
      const b64 = this.b64.encodeToStringSync(bytes.subarray(off, end));
      const t = await this.call(M_FILE_WRITE_BYTES, JSON.stringify(new WriteBytesArgs(root, path, b64, off > 0)));
      st = JSON.parse(t) as FileStat;
      off = end;
      if (onProgress !== null) {
        onProgress(off, bytes.length);
      }
    } while (off < bytes.length);
    return st;
  }

  /** 二进制下载（导出文件、诊断包）：先 stat，再按 1 MB 分段读 */
  async download(root: string, path: string): Promise<Uint8Array> {
    const st = await this.stat(root, path);
    if (!st.exists || st.dir) {
      throw new RpcError('not_found', '文件不存在：' + root + '/' + path);
    }
    const out = new Uint8Array(st.size);
    let off = 0;
    while (off < st.size) {
      const t = await this.call(M_FILE_READ_BYTES,
        JSON.stringify(new ReadBytesArgs(root, path, off, BLOB_CHUNK_BYTES)));
      const part = this.b64.decodeSync(JSON.parse(t) as string);
      if (part.length === 0) {
        break;
      }
      out.set(part, off);
      off += part.length;
    }
    return off === st.size ? out : out.subarray(0, off);
  }

  /**
   * 把描述符里的 size 字节分段传到输入法沙箱（互传文件可到 2 GB，不整个读进内存）。
   * onProgress 返回 false 即放弃，回 false；读到的比 size 少时按读到的为准
   */
  async uploadFd(fd: number, size: number, root: string, path: string,
    onProgress: (done: number) => boolean): Promise<boolean> {
    const buf = new ArrayBuffer(BLOB_CHUNK_BYTES);
    let off = 0;
    do {
      const n = await fs.read(fd, buf, { offset: off, length: Math.min(BLOB_CHUNK_BYTES, Math.max(size - off, 0)) });
      const b64 = await this.b64.encodeToString(new Uint8Array(buf, 0, n));
      await this.call(M_FILE_WRITE_BYTES, JSON.stringify(new WriteBytesArgs(root, path, b64, off > 0)));
      off += n;
      if (!onProgress(off)) {
        return false;
      }
      if (n === 0) {
        break;
      }
    } while (off < size);
    return true;
  }

  /** 把输入法沙箱里的文件分段写进描述符；写不全时 reject */
  async downloadFd(root: string, path: string, fd: number, onProgress: (done: number, total: number) => void): Promise<void> {
    const st = await this.stat(root, path);
    if (!st.exists || st.dir) {
      throw new RpcError('not_found', '文件已不在');
    }
    let off = 0;
    while (off < st.size) {
      const t = await this.call(M_FILE_READ_BYTES,
        JSON.stringify(new ReadBytesArgs(root, path, off, BLOB_CHUNK_BYTES)));
      const part = await this.b64.decode(JSON.parse(t) as string);
      if (part.length === 0) {
        throw new RpcError('failed', '文件没读完整');
      }
      await fs.write(fd, part.buffer.slice(part.byteOffset, part.byteOffset + part.byteLength), { offset: off });
      off += part.length;
      onProgress(off, st.size);
    }
  }
}

function timeoutFor(method: string): number {
  if (method.startsWith('core.') && SLOW_CORE_METHODS.indexOf(method.substring(5)) >= 0) {
    return SLOW_TIMEOUT_MS;
  }
  // 发送要等对方回执（最多约 8.5 秒）；导出是整份拷贝
  if (method.startsWith('link.send')) {
    return 20000;
  }
  if (method === 'link.export') {
    return SLOW_TIMEOUT_MS;
  }
  if (method === 'sync.command') {
    return 70000;
  }
  return DEFAULT_TIMEOUT_MS;
}

function sleep(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void): void => {
    setTimeout(resolve, ms);
  });
}
