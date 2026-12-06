// 设置 App ↔ 输入法进程的 RPC 协议（纯逻辑，host 上 vitest 覆盖）。安卓无对应文件：安卓两者同进程，
// 设置页直接调核心（settings/CoreAccess.kt）；这里对应 PC 端 wind-setting → 服务进程的 JSON-RPC。
//
// # 为什么要自己分片
// 传输是本包限定的 CommonEvent（发布带 bundleName、订阅带 publisherBundleName），实测
// （docs/architecture.md §3）：data 超过 64 KB **不报错、被静默截断到 65535**；进程不在时事件直接丢。
// 所以：
// - 一条消息（请求 / 应答的 JSON 文本）按 UTF-8 字节切成 ≤ FRAME_MAX_BYTES 的帧，每帧自带
//   id、序号、总片数、本片长度，接收端按 id 重组；本片长度对不上 = 被截断，整条作废；
// - 乱序照收、重复丢弃、缺片超时清掉；请求一律带超时（输入法进程不在时等不到应答）。
//
// # 帧格式（纯文本，不嵌套 JSON，免得转义把长度撑大）
//   W1|<kind>|<id>|<seq>|<total>|<sliceLen>|<payload 片段>
// kind：Q 请求 / A 应答；sliceLen 是片段的 UTF-16 长度。片段只在码点边界切开——落到 C++ 侧转 UTF-8
// 时，被切开的代理对会变成替换字符。
// 消息本体是 JSON（RpcRequest / RpcResponse），JSON.stringify 会转义控制字符，帧里不会出现 NUL。

/** 收发双方都是本包 */
export const RPC_BUNDLE: string = 'com.windinput.ime';
/** 设置 App → 输入法进程 */
export const EVENT_REQUEST: string = 'com.windinput.ime.rpc.request';
/** 输入法进程 → 设置 App */
export const EVENT_RESPONSE: string = 'com.windinput.ime.rpc.response';

/** 每帧（含帧头）的 UTF-8 字节上限：实测截断点 65535，留 5 KB 余量 */
export const FRAME_MAX_BYTES: number = 60000;
/** 一条消息最多多少片（≈ 60 MB）：挡住坏帧里的巨大 total 把内存撑爆 */
export const MAX_FRAMES: number = 1024;
/** 同时在重组的消息数上限 */
const MAX_PARTIALS: number = 64;
/** 已完成 id 记多少个（重复帧去重） */
const RECENT_IDS: number = 512;
/** 缺片的消息多久没有新片就清掉 */
export const PARTIAL_TTL_MS: number = 30000;

const MAGIC: string = 'W1';
const SEP: string = '|';
/** 帧头预留：W1|Q|<id≤64>|<seq≤4>|<total≤4>|<len≤5>| */
const HEADER_RESERVE: number = 100;

export const KIND_REQUEST: string = 'Q';
export const KIND_RESPONSE: string = 'A';

/** 错误码（应答里的 error.code 与客户端 RpcError.code 同一套） */
export const ERR_TIMEOUT: string = 'timeout';
export const ERR_NOT_RUNNING: string = 'not_running';
export const ERR_NOT_READY: string = 'not_ready';
export const ERR_NO_METHOD: string = 'no_method';
export const ERR_BAD_ARGS: string = 'bad_args';
export const ERR_FAILED: string = 'failed';
export const ERR_CONFLICT: string = 'conflict';
export const ERR_SEND: string = 'send_failed';
export const ERR_UNAVAILABLE: string = 'unavailable';

/** 给用户看的默认文案 */
export const MSG_NOT_RUNNING: string = '清风输入法未运行，请先弹出一次清风键盘再试';
export const MSG_NOT_READY: string = '输入法正在准备词库，请稍后再试';
export const MSG_TIMEOUT: string = '输入法没有响应，请稍后再试';

export class RpcError extends Error {
  code: string;

  constructor(code: string, message: string) {
    super(message);
    this.code = code;
  }
}

export class RpcErrorInfo {
  code: string;
  message: string;

  constructor(code: string, message: string) {
    this.code = code;
    this.message = message;
  }
}

/** 请求：argsJson 为参数的 JSON 文本（core.* 是位置参数数组，其余是具名参数对象） */
export class RpcRequest {
  id: string;
  method: string;
  argsJson: string;

  constructor(id: string, method: string, argsJson: string) {
    this.id = id;
    this.method = method;
    this.argsJson = argsJson;
  }
}

/** 应答：成功带 resultJson（JSON 文本，void 为 "null"），失败带 error */
export class RpcResponse {
  id: string;
  ok: boolean;
  resultJson: string;
  error: RpcErrorInfo | null;

  constructor(id: string, ok: boolean, resultJson: string, error: RpcErrorInfo | null) {
    this.id = id;
    this.ok = ok;
    this.resultJson = resultJson;
    this.error = error;
  }

  static success(id: string, resultJson: string): RpcResponse {
    return new RpcResponse(id, true, resultJson, null);
  }

  static failure(id: string, code: string, message: string): RpcResponse {
    return new RpcResponse(id, false, 'null', new RpcErrorInfo(code, message));
  }
}

function fieldOf(obj: Record<string, Object>, key: string): Object | undefined {
  return obj[key];
}

function asRecord(text: string): Record<string, Object> | null {
  try {
    const v = JSON.parse(text) as Object | null;
    if (v === null || typeof v !== 'object' || Array.isArray(v)) {
      return null;
    }
    return v as Record<string, Object>;
  } catch (e) {
    return null;
  }
}

/** 解析请求 JSON；字段缺失或类型不对返回 null */
export function parseRequest(text: string): RpcRequest | null {
  const o = asRecord(text);
  if (o === null) {
    return null;
  }
  const id = fieldOf(o, 'id');
  const method = fieldOf(o, 'method');
  const args = fieldOf(o, 'argsJson');
  if (typeof id !== 'string' || typeof method !== 'string' || typeof args !== 'string') {
    return null;
  }
  return new RpcRequest(id as string, method as string, args as string);
}

export function parseResponse(text: string): RpcResponse | null {
  const o = asRecord(text);
  if (o === null) {
    return null;
  }
  const id = fieldOf(o, 'id');
  const ok = fieldOf(o, 'ok');
  if (typeof id !== 'string' || typeof ok !== 'boolean') {
    return null;
  }
  if (ok as boolean) {
    const r = fieldOf(o, 'resultJson');
    return RpcResponse.success(id as string, typeof r === 'string' ? r as string : 'null');
  }
  const err = fieldOf(o, 'error');
  let code = ERR_FAILED;
  let message = '';
  if (err !== undefined && err !== null && typeof err === 'object') {
    const e = err as Record<string, Object>;
    const c = fieldOf(e, 'code');
    const m = fieldOf(e, 'message');
    code = typeof c === 'string' ? c as string : ERR_FAILED;
    message = typeof m === 'string' ? m as string : '';
  }
  return RpcResponse.failure(id as string, code, message);
}

// ───────────────────────────── 分片 ─────────────────────────────

/** s[i] 处一个码点的 UTF-8 字节数与 UTF-16 长度（代理对算一个码点） */
function codePointAt(s: string, i: number): number[] {
  const c = s.charCodeAt(i);
  if (c < 0x80) {
    return [1, 1];
  }
  if (c < 0x800) {
    return [2, 1];
  }
  if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length) {
    const d = s.charCodeAt(i + 1);
    if (d >= 0xDC00 && d <= 0xDFFF) {
      return [4, 2];
    }
  }
  return [3, 1];
}

export function utf8Length(s: string): number {
  let n = 0;
  let i = 0;
  while (i < s.length) {
    const cp = codePointAt(s, i);
    n += cp[0];
    i += cp[1];
  }
  return n;
}

/** 按 UTF-8 字节切片，每片 ≤ maxBytes，只在码点边界切；空串给一片空串 */
export function splitUtf8(s: string, maxBytes: number): string[] {
  const out: string[] = [];
  let start = 0;
  let bytes = 0;
  let i = 0;
  while (i < s.length) {
    const cp = codePointAt(s, i);
    if (bytes + cp[0] > maxBytes && i > start) {
      out.push(s.substring(start, i));
      start = i;
      bytes = 0;
    }
    bytes += cp[0];
    i += cp[1];
  }
  out.push(s.substring(start));
  return out;
}

function validId(id: string): boolean {
  return id.length > 0 && id.length <= 64 && id.indexOf(SEP) < 0;
}

/** 一条消息 → 帧（每帧 UTF-8 ≤ maxBytes） */
export function encodeFrames(kind: string, id: string, message: string,
  maxBytes: number = FRAME_MAX_BYTES): string[] {
  if (!validId(id)) {
    throw new RpcError(ERR_BAD_ARGS, 'RPC id 不合法：' + id);
  }
  const parts = splitUtf8(message, maxBytes - HEADER_RESERVE);
  if (parts.length > MAX_FRAMES) {
    throw new RpcError(ERR_BAD_ARGS, '消息过大（' + parts.length + ' 片），请改用分段传输');
  }
  const out: string[] = [];
  for (let i = 0; i < parts.length; i++) {
    out.push(MAGIC + SEP + kind + SEP + id + SEP + i + SEP + parts.length + SEP + parts[i].length + SEP + parts[i]);
  }
  return out;
}

export class Frame {
  kind: string;
  id: string;
  seq: number;
  total: number;
  payload: string;

  constructor(kind: string, id: string, seq: number, total: number, payload: string) {
    this.kind = kind;
    this.id = id;
    this.seq = seq;
    this.total = total;
    this.payload = payload;
  }
}

function parseIntStrict(s: string): number {
  if (s.length === 0 || s.length > 9 || !/^[0-9]+$/.test(s)) {
    return -1;
  }
  return parseInt(s, 10);
}

/** 解析帧头；格式不对、片段长度对不上（被截断）返回 null */
export function decodeFrame(frame: string): Frame | null {
  // 前 6 个分隔符之后都是片段，片段里的 '|' 不影响
  const fields: string[] = [];
  let pos = 0;
  for (let k = 0; k < 6; k++) {
    const j = frame.indexOf(SEP, pos);
    if (j < 0) {
      return null;
    }
    fields.push(frame.substring(pos, j));
    pos = j + 1;
  }
  if (fields[0] !== MAGIC || (fields[1] !== KIND_REQUEST && fields[1] !== KIND_RESPONSE) || !validId(fields[2])) {
    return null;
  }
  const seq = parseIntStrict(fields[3]);
  const total = parseIntStrict(fields[4]);
  const len = parseIntStrict(fields[5]);
  if (seq < 0 || total < 1 || total > MAX_FRAMES || seq >= total || len < 0) {
    return null;
  }
  const payload = frame.substring(pos);
  if (payload.length !== len) {
    return null;
  }
  return new Frame(fields[1], fields[2], seq, total, payload);
}

// ───────────────────────────── 重组 ─────────────────────────────

export enum AssembleStatus {
  /** 消息收齐 */
  DONE = 0,
  /** 还缺片 */
  PARTIAL = 1,
  /** 重复帧（同片收过 / 该 id 已完成），丢弃 */
  DUPLICATE = 2,
  /** 坏帧（格式错、被截断、与先前片的总数不一致），丢弃 */
  BAD = 3,
}

export class AssembleResult {
  status: AssembleStatus;
  kind: string;
  id: string;
  message: string;

  constructor(status: AssembleStatus, kind: string, id: string, message: string) {
    this.status = status;
    this.kind = kind;
    this.id = id;
    this.message = message;
  }
}

class PartialMessage {
  kind: string;
  total: number;
  parts: (string | null)[];
  count: number = 0;
  touchedAt: number;

  constructor(kind: string, total: number, now: number) {
    this.kind = kind;
    this.total = total;
    this.parts = [];
    for (let i = 0; i < total; i++) {
      this.parts.push(null);
    }
    this.touchedAt = now;
  }
}

/** 按 id 重组帧：乱序照收、重复丢弃、总数不一致作废、超时清掉 */
export class FrameAssembler {
  private partials: Map<string, PartialMessage> = new Map<string, PartialMessage>();
  private recent: Set<string> = new Set<string>();
  private recentOrder: string[] = [];
  /** 坏帧 / 作废计数（诊断用） */
  badFrames: number = 0;

  get pendingCount(): number {
    return this.partials.size;
  }

  accept(raw: string, now: number): AssembleResult {
    const f = decodeFrame(raw);
    if (f === null) {
      this.badFrames++;
      return new AssembleResult(AssembleStatus.BAD, '', '', '');
    }
    const key = f.kind + f.id;
    if (this.recent.has(key)) {
      return new AssembleResult(AssembleStatus.DUPLICATE, f.kind, f.id, '');
    }
    if (f.total === 1) {
      this.remember(key);
      return new AssembleResult(AssembleStatus.DONE, f.kind, f.id, f.payload);
    }
    let p = this.partials.get(key);
    if (p === undefined) {
      this.purge(now);
      if (this.partials.size >= MAX_PARTIALS) {
        this.dropOldest();
      }
      p = new PartialMessage(f.kind, f.total, now);
      this.partials.set(key, p);
    } else if (p.total !== f.total) {
      // 同一 id 两种总数：必有一边是坏的，整条作废（发送端超时后自会报错）
      this.partials.delete(key);
      this.badFrames++;
      return new AssembleResult(AssembleStatus.BAD, f.kind, f.id, '');
    }
    p.touchedAt = now;
    if (p.parts[f.seq] !== null) {
      return new AssembleResult(AssembleStatus.DUPLICATE, f.kind, f.id, '');
    }
    p.parts[f.seq] = f.payload;
    p.count++;
    if (p.count < p.total) {
      return new AssembleResult(AssembleStatus.PARTIAL, f.kind, f.id, '');
    }
    this.partials.delete(key);
    this.remember(key);
    return new AssembleResult(AssembleStatus.DONE, f.kind, f.id, (p.parts as string[]).join(''));
  }

  /** 清掉 ttl 内没有新片的残缺消息，返回清掉的个数 */
  purge(now: number, ttlMs: number = PARTIAL_TTL_MS): number {
    const dead: string[] = [];
    this.partials.forEach((p: PartialMessage, k: string) => {
      if (now - p.touchedAt > ttlMs) {
        dead.push(k);
      }
    });
    for (const k of dead) {
      this.partials.delete(k);
    }
    return dead.length;
  }

  private dropOldest(): void {
    let oldestKey = '';
    let oldest = Number.MAX_VALUE;
    this.partials.forEach((p: PartialMessage, k: string) => {
      if (p.touchedAt < oldest) {
        oldest = p.touchedAt;
        oldestKey = k;
      }
    });
    this.partials.delete(oldestKey);
  }

  private remember(key: string): void {
    this.recent.add(key);
    this.recentOrder.push(key);
    if (this.recentOrder.length > RECENT_IDS) {
      const old = this.recentOrder.shift() as string;
      this.recent.delete(old);
    }
  }
}

// ───────────────────────────── 发送队列 ─────────────────────────────

/** 发一帧（CommonEvent publish）；失败 reject */
export type FrameSend = (frame: string) => Promise<void>;

/** publish 回调最多等多久：发送队列是串行的，一帧卡住不回调会把之后所有消息都堵死 */
export const PUBLISH_TIMEOUT_MS: number = 5000;

/** 给一次发送加上超时（超时 reject send_failed） */
export function sendWithTimeout(p: Promise<void>, ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void, reject: (e: RpcError) => void): void => {
    const t = setTimeout((): void => {
      reject(new RpcError(ERR_SEND, '发送超时'));
    }, ms);
    p.then((): void => {
      clearTimeout(t);
      resolve();
    }, (e: Error): void => {
      clearTimeout(t);
      reject(new RpcError(ERR_SEND, e.message));
    });
  });
}

/**
 * 帧按入队顺序逐个发出（上一帧 publish 回调后才发下一帧）：
 * 给大消息一点背压，也让同一条消息的片大体按序到达（乱序接收端也能处理）。
 */
export class SendQueue {
  private send: FrameSend;
  private tail: Promise<void> = Promise.resolve();

  constructor(send: FrameSend) {
    this.send = send;
  }

  /** 整条消息的帧都发出后 resolve；任一帧失败 reject（后续帧不再发） */
  sendAll(frames: string[]): Promise<void> {
    const run = this.tail.then(async (): Promise<void> => {
      for (const f of frames) {
        await this.send(f);
      }
    });
    // 队尾不带上这次的失败：下一条消息照常发
    this.tail = run.catch((): void => {
    });
    return run;
  }
}

// ───────────────────────────── 客户端 ─────────────────────────────

class PendingCall {
  resolve: (resultJson: string) => void;
  reject: (e: RpcError) => void;
  timer: number = -1;

  constructor(resolve: (resultJson: string) => void, reject: (e: RpcError) => void) {
    this.resolve = resolve;
    this.reject = reject;
  }
}

/**
 * 客户端（设置 App 侧）的协议部分：编号、分片发送、超时、按 id 认领应答。传输由调用方注入，
 * 应答帧经 onFrame 喂进来。
 */
export class RpcClientCore {
  private queue: SendQueue;
  private nonce: string;
  private seq: number = 0;
  private pending: Map<string, PendingCall> = new Map<string, PendingCall>();
  private assembler: FrameAssembler = new FrameAssembler();
  private now: () => number;

  /** nonce：本进程这次启动的随机前缀，避免与上次运行的残余应答撞 id */
  constructor(send: FrameSend, nonce: string, now: () => number = Date.now) {
    this.queue = new SendQueue(send);
    this.nonce = nonce;
    this.now = now;
  }

  get pendingCount(): number {
    return this.pending.size;
  }

  /**
   * 发一次调用，resolve 为结果的 JSON 文本。超时从**最后一帧发出后**开始计（大文件上传的发送耗时不算）。
   * 失败 reject RpcError：timeout / send_failed / 服务端给的错误码。
   */
  call(method: string, argsJson: string, timeoutMs: number): Promise<string> {
    const id = this.nonce + '-' + (++this.seq);
    const message = JSON.stringify(new RpcRequest(id, method, argsJson));
    let frames: string[];
    try {
      frames = encodeFrames(KIND_REQUEST, id, message);
    } catch (e) {
      return Promise.reject(e as RpcError);
    }
    return new Promise<string>((resolve: (r: string) => void, reject: (e: RpcError) => void): void => {
      const call = new PendingCall(resolve, reject);
      this.pending.set(id, call);
      this.queue.sendAll(frames).then((): void => {
        if (!this.pending.has(id)) {
          return;
        }
        call.timer = setTimeout((): void => {
          if (this.pending.delete(id)) {
            reject(new RpcError(ERR_TIMEOUT, MSG_TIMEOUT));
          }
        }, timeoutMs);
      }).catch((e: Error): void => {
        if (this.pending.delete(id)) {
          reject(new RpcError(ERR_SEND, '发送失败：' + e.message));
        }
      });
    });
  }

  /** 收到一帧应答（不是应答的、不认识 id 的忽略） */
  onFrame(raw: string): void {
    const r = this.assembler.accept(raw, this.now());
    if (r.status !== AssembleStatus.DONE || r.kind !== KIND_RESPONSE) {
      return;
    }
    const resp = parseResponse(r.message);
    if (resp === null) {
      return;
    }
    const call = this.pending.get(resp.id);
    if (call === undefined) {
      return;
    }
    this.pending.delete(resp.id);
    if (call.timer >= 0) {
      clearTimeout(call.timer);
    }
    if (resp.ok) {
      call.resolve(resp.resultJson);
    } else {
      const err = resp.error;
      call.reject(new RpcError(err === null ? ERR_FAILED : err.code, err === null ? '' : err.message));
    }
  }

  /** 全部未决调用以给定错误失败（客户端关闭时） */
  failAll(code: string, message: string): void {
    const calls: PendingCall[] = [];
    this.pending.forEach((c: PendingCall) => {
      calls.push(c);
    });
    this.pending.clear();
    for (const c of calls) {
      if (c.timer >= 0) {
        clearTimeout(c.timer);
      }
      c.reject(new RpcError(code, message));
    }
  }
}

// ───────────────────────────── 服务端 ─────────────────────────────

/** 方法处理：resolve 结果 JSON 文本；reject RpcError（带码）或普通 Error（按 failed） */
export type RpcHandler = (method: string, argsJson: string) => Promise<string>;

/** 服务端（输入法进程侧）的协议部分：重组请求、调处理函数、分片回应答 */
export class RpcServerCore {
  private queue: SendQueue;
  private handler: RpcHandler;
  private assembler: FrameAssembler = new FrameAssembler();
  private now: () => number;
  /** 处理过的请求数（诊断用） */
  handled: number = 0;
  /** 应答发送失败的回调（只记日志） */
  onSendError: ((e: Error) => void) | null = null;

  constructor(send: FrameSend, handler: RpcHandler, now: () => number = Date.now) {
    this.queue = new SendQueue(send);
    this.handler = handler;
    this.now = now;
  }

  get badFrames(): number {
    return this.assembler.badFrames;
  }

  onFrame(raw: string): void {
    const r = this.assembler.accept(raw, this.now());
    if (r.status !== AssembleStatus.DONE || r.kind !== KIND_REQUEST) {
      return;
    }
    const req = parseRequest(r.message);
    if (req === null || req.id !== r.id) {
      // 连 id 都认不出来就没法回：客户端会超时
      return;
    }
    this.handled++;
    let p: Promise<string>;
    try {
      p = this.handler(req.method, req.argsJson);
    } catch (e) {
      p = Promise.reject(e as Error);
    }
    p.then((resultJson: string): void => {
      this.reply(RpcResponse.success(req.id, resultJson));
    }).catch((e: Error): void => {
      const code = e instanceof RpcError ? (e as RpcError).code : ERR_FAILED;
      const msg = e.message !== undefined && e.message.length > 0 ? e.message : String(e);
      this.reply(RpcResponse.failure(req.id, code, msg));
    });
  }

  private reply(resp: RpcResponse): void {
    let frames: string[];
    try {
      frames = encodeFrames(KIND_RESPONSE, resp.id, JSON.stringify(resp));
    } catch (e) {
      // 结果太大：改回一个错误（客户端应改用分段读取）
      frames = encodeFrames(KIND_RESPONSE, resp.id,
        JSON.stringify(RpcResponse.failure(resp.id, ERR_FAILED, (e as Error).message)));
    }
    this.queue.sendAll(frames).catch((e: Error): void => {
      if (this.onSendError !== null) {
        this.onSendError(e);
      }
    });
  }
}
