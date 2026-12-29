// 「发送到」分享入口的纯判定（移植自安卓 settings/ShareInput.kt）：分享来的是文本还是图片、文本能不能发、
// 图片原样发还是转 PNG、解码时缩多少。上限与核心一致：文本 16 KB（UTF-8 字节），图片随设置的 `image_max_mb`。
//
// 与安卓的差异：流 URI 收 file://（带来源标识），安卓收 content://；自家来源按本应用包名判。
// 系统分享面板给的是一条条记录而不是「意图类型 + 文字 + 流」，由 planItems 换算后走同一套判定。

/** 核心单条文本上限（字节，与引擎 `MAX_TEXT` 一致；超了核心也会拒） */
export const MAX_TEXT_BYTES = 16 * 1024;

/** 解码后像素上限（ARGB 约 48 MB），超了按 2 的幂缩小采样 */
export const MAX_DECODE_PIXELS = 12000000;

/** 声明单边超过此值直接不解（畸形文件可声明巨大尺寸） */
export const REJECT_SIDE = 65536;

/** 一次最多发多少张图片（超出整体拒绝） */
export const MAX_IMAGES = 20;

/** 单个文件的上限（与核心 `MAX_FILE` 一致：2 GiB） */
export const MAX_FILE_BYTES = 2 * 1024 * 1024 * 1024;

/** 发送被拒（会话不在 / 引擎还没起）后等就绪的最长时间与查询间隔 */
export const RETRY_WAIT_MS = 5000;
export const RETRY_POLL_MS = 200;

export enum ShareKind { TEXT, IMAGE, OTHER }

export enum ShareReject { EMPTY, TEXT_TOO_LONG, UNSUPPORTED, TOO_MANY }

/** 分享来的一个流 URI 的出处（只取判定要用的两段） */
export class StreamRef {
  readonly scheme: string | null;
  readonly authority: string | null;

  constructor(scheme: string | null, authority: string | null) {
    this.scheme = scheme;
    this.authority = authority;
  }

  /** 从 URI 取出两段；authority 里的百分号编码先解开，免得编码写法绕过自家判定 */
  static of(uri: string): StreamRef {
    const m = /^([A-Za-z][A-Za-z0-9+.\-]*):(?:\/\/([^\/?#]*))?/.exec(uri.trim());
    if (m === null) {
      return new StreamRef(null, null);
    }
    const raw: string | undefined = m[2];
    return new StreamRef(m[1], raw === undefined ? null : decode(raw));
  }
}

function decode(s: string): string {
  try {
    return decodeURIComponent(s);
  } catch (e) {
    return s;
  }
}

/** screen 的结果：keep 是留下的下标；reject 非空时整体拒绝 */
export class ScreenResult {
  readonly keep: number[];
  readonly reject: ShareReject | null;

  constructor(keep: number[], reject: ShareReject | null) {
    this.keep = keep;
    this.reject = reject;
  }
}

/**
 * authority 是不是本应用自己（`file://<包名>/…` 指向本应用沙箱）。取最后一个 `@` 之后的部分，
 * 大小写不敏感地归一，并去掉分身前缀（`+clone-N+`）、端口与结尾点，免得伪装写法绕过
 */
export function isOwnAuthority(authority: string | null, ownPackage: string): boolean {
  if (authority === null || authority.trim().length === 0) {
    return false;
  }
  const a = authority.trim();
  let host = a.substring(a.lastIndexOf('@') + 1);
  const colon = host.indexOf(':');
  if (colon >= 0) {
    host = host.substring(0, colon);
  }
  host = host.trim().replace(/\.+$/, '').toLowerCase().replace(/^\+clone-\d+\+/, '');
  return host === ownPackage.toLowerCase();
}

/**
 * 过滤分享来的流：数量超限整体拒绝；只留带来源标识的 file://；任一条指向本应用自己整体拒绝
 * （否则分享页会替别的应用读本应用私有文件）
 */
export function screen(refs: StreamRef[], ownPackage: string): ScreenResult {
  if (refs.length > MAX_IMAGES) {
    return new ScreenResult([], ShareReject.TOO_MANY);
  }
  const keep: number[] = [];
  for (let i = 0; i < refs.length; i++) {
    const r = refs[i];
    if (r.scheme === null || r.scheme.toLowerCase() !== 'file' || r.authority === null || r.authority.trim().length === 0) {
      continue;
    }
    if (isOwnAuthority(r.authority, ownPackage)) {
      return new ScreenResult([], ShareReject.UNSUPPORTED);
    }
    keep.push(i);
  }
  return new ScreenResult(keep, null);
}

/** 本次要发什么 */
export abstract class SharePlan {
  readonly kind: string;

  constructor(kind: string) {
    this.kind = kind;
  }
}

export class PlanText extends SharePlan {
  readonly text: string;

  constructor(text: string) {
    super('text');
    this.text = text;
  }
}

export class PlanImages extends SharePlan {
  readonly count: number;

  constructor(count: number) {
    super('images');
    this.count = count;
  }
}

/** 任意文件逐个原样发 */
export class PlanFiles extends SharePlan {
  readonly count: number;

  constructor(count: number) {
    super('files');
    this.count = count;
  }
}

export class PlanReject extends SharePlan {
  readonly reason: ShareReject;

  constructor(reason: ShareReject) {
    super('reject');
    this.reason = reason;
  }
}

export function kindOf(mime: string | null): ShareKind {
  if (mime === null) {
    return ShareKind.OTHER;
  }
  const m = mime.split(';')[0].trim().toLowerCase();
  if (m.startsWith('image/')) {
    return ShareKind.IMAGE;
  }
  return m === 'text/plain' ? ShareKind.TEXT : ShareKind.OTHER;
}

/**
 * 由总类型、文字与各个流的类型（取不到为 null）定本次要发什么。
 * 图片优先于文本（图片分享常附带标题 / 链接文字）；流里有明确的非图片类型就整体拒绝。
 * anyFile：有流且不全是图片时按文件原样发；全是图片仍走图片（认得的原样发，其余转 PNG）
 */
export function plan(mime: string | null, text: string | null, streamMimes: (string | null)[],
  anyFile: boolean = false): SharePlan {
  if (anyFile && streamMimes.length > 0) {
    if (streamMimes.length > MAX_IMAGES) {
      return new PlanReject(ShareReject.TOO_MANY);
    }
    if (kindOf(mime) !== ShareKind.IMAGE || !imagesOrUnknown(streamMimes)) {
      return new PlanFiles(streamMimes.length);
    }
  }
  switch (kindOf(mime)) {
    case ShareKind.TEXT:
      return textPlan(text);
    case ShareKind.IMAGE:
      if (streamMimes.length === 0) {
        return new PlanReject(ShareReject.EMPTY);
      }
      if (streamMimes.length > MAX_IMAGES) {
        return new PlanReject(ShareReject.TOO_MANY);
      }
      return imagesOrUnknown(streamMimes) ? new PlanImages(streamMimes.length) :
        new PlanReject(ShareReject.UNSUPPORTED);
    default:
      return new PlanReject(ShareReject.UNSUPPORTED);
  }
}

function imagesOrUnknown(mimes: (string | null)[]): boolean {
  return mimes.every((m: string | null): boolean => m === null || kindOf(m) === ShareKind.IMAGE);
}

function textPlan(text: string | null): SharePlan {
  if (text === null || text.trim().length === 0) {
    return new PlanReject(ShareReject.EMPTY);
  }
  return utf8Length(text) > MAX_TEXT_BYTES ? new PlanReject(ShareReject.TEXT_TOO_LONG) : new PlanText(text);
}

/** UTF-8 字节数；落单的代理项按替换字符算 3 字节 */
export function utf8Length(s: string): number {
  let n = 0;
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    if (c < 0x80) {
      n += 1;
    } else if (c < 0x800) {
      n += 2;
    } else if (c >= 0xD800 && c < 0xDC00 && i + 1 < s.length && (s.charCodeAt(i + 1) & 0xFC00) === 0xDC00) {
      n += 4;
      i++;
    } else {
      n += 3;
    }
  }
  return n;
}

// ── 系统分享面板的记录 ──

/** 分享来的一条：文字在 text；文件在 uri，类型给 mime 或 utd（都没有为空串），name / size 取不到为空串 / -1 */
export interface ShareItem {
  text: string;
  uri: string;
  mime: string;
  utd: string;
  name: string;
  size: number;
}

/** 常见 UTD → MIME。笼统的类型（general.file 等）为 null（未知），其余不认识的按非图片文件算 */
export function mimeOfUtd(utd: string): string | null {
  switch (utd.trim().toLowerCase()) {
    case '':
    case 'general.entity':
    case 'general.object':
    case 'general.file':
    case 'general.media':
      return null;
    case 'general.image':
    case 'general.raw-image':
      return 'image/*';
    case 'general.jpeg':
      return 'image/jpeg';
    case 'general.png':
      return 'image/png';
    case 'general.gif':
      return 'image/gif';
    case 'general.webp':
      return 'image/webp';
    case 'general.bmp':
      return 'image/bmp';
    case 'general.heic':
      return 'image/heic';
    case 'general.heif':
      return 'image/heif';
    case 'general.tiff':
      return 'image/tiff';
    case 'general.svg-image':
      return 'image/svg+xml';
    case 'general.plain-text':
      return 'text/plain';
    default:
      return 'application/octet-stream';
  }
}

/** 一条的类型：给了 mime 用 mime，否则由 utd 换算；都没有为 null */
export function itemMime(it: ShareItem): string | null {
  return it.mime.trim().length > 0 ? it.mime : mimeOfUtd(it.utd);
}

/** 分享记录的判定结果；files 是留下的文件条目，与 plan 的张数 / 个数对应 */
export class ItemsPlan {
  readonly plan: SharePlan;
  readonly files: ShareItem[];

  constructor(plan: SharePlan, files: ShareItem[]) {
    this.plan = plan;
    this.files = files;
  }
}

/**
 * 分享记录 → 本次要发什么。有文件就以文件为准（文字多是附带的标题 / 链接），先过 screen；
 * 多条文字按行拼起来；什么都没有按「没有可发送的内容」
 */
export function planItems(items: ShareItem[], ownPackage: string, anyFile: boolean = true): ItemsPlan {
  const files = items.filter((i: ShareItem): boolean => i.uri.trim().length > 0);
  if (files.length > 0) {
    const s = screen(files.map((i: ShareItem): StreamRef => StreamRef.of(i.uri)), ownPackage);
    if (s.reject !== null) {
      return new ItemsPlan(new PlanReject(s.reject), []);
    }
    const kept = s.keep.map((i: number): ShareItem => files[i]);
    if (kept.length > 0) {
      const mimes = kept.map((i: ShareItem): string | null => itemMime(i));
      const anyImage = mimes.some((m: string | null): boolean => kindOf(m) === ShareKind.IMAGE);
      const p = plan(anyImage && imagesOrUnknown(mimes) ? 'image/*' : '*/*', null, mimes, anyFile);
      return new ItemsPlan(p, p instanceof PlanReject ? [] : kept);
    }
  }
  const texts = items.filter((i: ShareItem): boolean => i.uri.trim().length === 0 && i.text.trim().length > 0)
    .map((i: ShareItem): string => i.text);
  if (texts.length === 0) {
    // 只剩来源不认的流：说明不支持，不说「没有内容」
    return new ItemsPlan(new PlanReject(files.length > 0 ? ShareReject.UNSUPPORTED : ShareReject.EMPTY), []);
  }
  return new ItemsPlan(plan('text/plain', texts.join('\n'), []), []);
}

// ── 图片 ──

/** 逐张图片的处理决定：PASS 原样发，CONVERT 解码转 PNG */
export enum ImageStep { PASS, CONVERT, TOO_LARGE }

function bytesAt(head: Uint8Array, at: number, want: number[]): boolean {
  if (head.length < at + want.length) {
    return false;
  }
  for (let i = 0; i < want.length; i++) {
    if (head[at + i] !== want[i]) {
      return false;
    }
  }
  return true;
}

/** 按魔数认对端能直接收的格式（与核心 `sniff_image_mime` 一致）：PNG / JPEG / GIF / WebP / BMP，其余 null */
export function sniffImageMime(head: Uint8Array): string | null {
  if (bytesAt(head, 0, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
    return 'image/png';
  }
  if (bytesAt(head, 0, [0xFF, 0xD8, 0xFF])) {
    return 'image/jpeg';
  }
  if (bytesAt(head, 0, [0x47, 0x49, 0x46, 0x38, 0x37, 0x61]) || bytesAt(head, 0, [0x47, 0x49, 0x46, 0x38, 0x39, 0x61])) {
    return 'image/gif';
  }
  if (bytesAt(head, 0, [0x52, 0x49, 0x46, 0x46]) && bytesAt(head, 8, [0x57, 0x45, 0x42, 0x50])) {
    return 'image/webp';
  }
  return bytesAt(head, 0, [0x42, 0x4D]) ? 'image/bmp' : null;
}

/**
 * 读到图片字节后：认得的格式（sniffImageMime）原样发，其余（HEIC 等）解码转 PNG；超限拒绝。size 未知传 -1。
 * 要转码的源文件本身已超限时，转出来的 PNG 只会更大，同样拒绝
 */
export function imageStep(mime: string | null, size: number, maxBytes: number): ImageStep {
  if (size > maxBytes) {
    return ImageStep.TOO_LARGE;
  }
  return mime !== null ? ImageStep.PASS : ImageStep.CONVERT;
}

/** 图片上限（MB）换成字节 */
export function maxImageBytes(mb: number): number {
  return mb * 1024 * 1024;
}

/** 能否原样直通：像素数在解码预算内（超了走转码缩小，对端才解得动） */
export function passThrough(w: number, h: number): boolean {
  return w > 0 && h > 0 && w * h <= MAX_DECODE_PIXELS;
}

/** 按只读出的尺寸定缩小倍数（2 的幂，使像素数不超预算）；尺寸不可信返回 null（不解码） */
export function sampleSize(w: number, h: number): number | null {
  if (w <= 0 || h <= 0 || w > REJECT_SIDE || h > REJECT_SIDE) {
    return null;
  }
  let s = 1;
  while (Math.floor(w / s) * Math.floor(h / s) > MAX_DECODE_PIXELS) {
    s *= 2;
  }
  return s;
}

// ── 任意文件 ──

/** 设置里的单文件上限（MB）换成字节，封顶 MAX_FILE_BYTES */
export function maxFileBytes(mb: number): number {
  return Math.min(Math.max(mb, 1) * 1024 * 1024, MAX_FILE_BYTES);
}

/** 发出去用的文件名：提供方给的显示名，没有就用 URI 最后一段，再没有叫 file（核心还会再清洗） */
export function fileName(display: string | null, lastSegment: string | null): string {
  if (display !== null && display.trim().length > 0) {
    return display.trim();
  }
  if (lastSegment !== null) {
    const s = lastSegment.substring(lastSegment.lastIndexOf('/') + 1).trim();
    if (s.length > 0) {
      return s;
    }
  }
  return 'file';
}

/** URI 路径的最后一段（解开百分号编码）；没有为 null */
export function lastSegmentOf(uri: string): string | null {
  const path = uri.replace(/[?#].*$/, '').replace(/^[A-Za-z][A-Za-z0-9+.\-]*:\/\/[^\/]*/, '').replace(/\/+$/, '');
  const s = path.substring(path.lastIndexOf('/') + 1);
  return s.length > 0 ? decode(s) : null;
}

/** 文件大小：普通文件以描述符的实际长度为准；不是（管道等）就只能信提供方给的大小；都没有为 -1 */
export function fileSize(column: number | null, fstat: number | null, regular: boolean): number {
  if (regular && fstat !== null && fstat >= 0) {
    return fstat;
  }
  return column !== null && column >= 0 ? column : -1;
}

/** 一个文件怎么交给核心：普通文件直接交描述符；管道之类先拷成私有临时文件（核心要随机读）；超限拒绝 */
export enum FileStep { DIRECT, COPY, TOO_LARGE }

export function fileStep(regular: boolean, size: number, maxBytes: number): FileStep {
  if (size > maxBytes) {
    return FileStep.TOO_LARGE;
  }
  return regular ? FileStep.DIRECT : FileStep.COPY;
}

export enum CopyEnd { OK, TOO_LARGE, CANCELLED }

export class CopyResult {
  readonly end: CopyEnd;
  /** OK 时拷了多少字节 */
  readonly bytes: number;

  constructor(end: CopyEnd, bytes: number = 0) {
    this.end = end;
    this.bytes = bytes;
  }
}

/** 顺序读一块；读完返回长度 0 的块 */
export interface ByteSource {
  read(): Promise<Uint8Array>;
}

export interface ByteSink {
  write(chunk: Uint8Array): Promise<void>;
}

/** 流式拷贝，最多 max 字节（多一个字节即超限，不往下读）；每块之间查 cancelled */
export async function copyCapped(src: ByteSource, out: ByteSink, max: number,
  cancelled: () => boolean = (): boolean => false): Promise<CopyResult> {
  let total = 0;
  while (true) {
    if (cancelled()) {
      return new CopyResult(CopyEnd.CANCELLED);
    }
    const chunk = await src.read();
    if (chunk.length === 0) {
      return new CopyResult(CopyEnd.OK, total);
    }
    total += chunk.length;
    if (total > max) {
      return new CopyResult(CopyEnd.TOO_LARGE);
    }
    await out.write(chunk);
  }
}

export enum ShareRetry { SEND, WAIT, GIVE_UP }

/** 已等 elapsedMs、此刻会话与引擎就绪与否：就绪即重发；没就绪等到上限才放弃 */
export function retryDecision(elapsedMs: number, ready: boolean): ShareRetry {
  if (ready) {
    return ShareRetry.SEND;
  }
  return elapsedMs >= RETRY_WAIT_MS ? ShareRetry.GIVE_UP : ShareRetry.WAIT;
}

/** 取分享内容：任何一步抛异常（坏包裹、类型不符）都当没有可分享内容 */
export function readItems(read: () => ShareItem[]): ShareItem[] {
  try {
    return read();
  } catch (e) {
    return [];
  }
}
