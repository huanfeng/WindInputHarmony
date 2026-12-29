// 剪贴板图片同步的纯判定（移植自安卓 core/ClipImages.kt）：读不读、要不要转 PNG、能不能直接插进输入框、显示文案。
// 单张上限随设置（clip.image_max_mb，手机端 1..50 MB，出厂 50）。
import { ClipNotify } from '../settings/sync/SyncModel';
import { isBlank } from './ClipEntries';

export enum ClipImageDecision {
  SKIP,
  PNG,
  CONVERT,
  TOO_LARGE,
}

/**
 * 输入框标识：session 在每次换输入框时加一，加上包名与输入框 id。
 * 点选图片时记下，取回（可能几十秒后）时再比：不同就不插进去，免得插进用户已切换到的别的应用。
 */
export class EditorToken {
  readonly session: number;
  readonly pkg: string | null;
  readonly fieldId: number;

  constructor(session: number, pkg: string | null, fieldId: number) {
    this.session = session;
    this.pkg = pkg;
    this.fieldId = fieldId;
  }
}

export enum ClipImageReadKind {
  OK,
  /** 超过上限 */
  TOO_LARGE,
  /** 内存不够 */
  TOO_BIG,
  /** 读不了：权限被拒、来源已失效、解码失败 */
  FAILED,
}

/** 读本机剪贴板图片的结果；只有 OK 时 png 有内容 */
export class ClipImageRead {
  readonly kind: ClipImageReadKind;
  readonly png: Uint8Array;

  private constructor(kind: ClipImageReadKind, png: Uint8Array) {
    this.kind = kind;
    this.png = png;
  }

  static ok(png: Uint8Array): ClipImageRead {
    return new ClipImageRead(ClipImageReadKind.OK, png);
  }

  static tooLarge(): ClipImageRead {
    return new ClipImageRead(ClipImageReadKind.TOO_LARGE, new Uint8Array(0));
  }

  static tooBig(): ClipImageRead {
    return new ClipImageRead(ClipImageReadKind.TOO_BIG, new Uint8Array(0));
  }

  static failed(): ClipImageRead {
    return new ClipImageRead(ClipImageReadKind.FAILED, new Uint8Array(0));
  }
}

/** 顺序读的输入：读进 buf 开头，返回读到的字节数；0 或负数为读完。读不了时抛错 */
export interface ClipByteInput {
  read(buf: Uint8Array): number;
}

/** 缓存目录里一张取回的图片：文件名、写入时刻（毫秒） */
export class CachedImage {
  readonly name: string;
  readonly at: number;

  constructor(name: string, at: number) {
    this.name = name;
    this.at = at;
  }
}

const READ_CHUNK: number = 64 * 1024;

function deviceName(from: string): string {
  return isBlank(from) ? '其他设备' : from;
}

export class ClipImages {
  /** 缩略图最大边上限：超过就按 2 的幂缩小解码 */
  static readonly THUMB_MAX_SIDE: number = 1024;
  /** 缩略图尺寸大于此直接不解（对端发来的，16 KB 的 PNG 也能声明巨大尺寸） */
  static readonly THUMB_REJECT_SIDE: number = 4096;
  static readonly KEEP_IMAGES: number = 1;
  static readonly MAX_KEEP_MS: number = 2 * 60 * 1000;

  static readonly READ_FAILED: string = '读取图片失败';
  static readonly OUT_OF_MEMORY: string = '图片过大，内存不够，未同步';
  static readonly FETCHING: string = '正在取图片…';
  static readonly COMMITTED: string = '图片已插入';
  static readonly ON_CLIPBOARD: string = '图片已复制，长按输入框粘贴';

  /** 单张上限（字节） */
  static maxBytes(mb: number): number {
    return mb * 1024 * 1024;
  }

  /**
   * 本机剪贴板变了、内容可能是图片时：图片同步关着或不是图片不读；PNG 原样读，其余图片解码后转 PNG；
   * 已知大小超过上限不读、提示一次。size 取不到传 -1（读时再按上限截）。
   * 鸿蒙剪贴板的位图类型是 pixelMap（没有 image/ 前缀），按需要转 PNG 的图片算。
   */
  static readDecision(imagesOn: boolean, mimeTypes: string[], size: number, maxBytes: number): ClipImageDecision {
    if (!imagesOn) {
      return ClipImageDecision.SKIP;
    }
    const image = mimeTypes.find((m: string): boolean => m.startsWith('image/') || m === 'pixelMap');
    if (image === undefined) {
      return ClipImageDecision.SKIP;
    }
    if (size > maxBytes) {
      return ClipImageDecision.TOO_LARGE;
    }
    return image === 'image/png' ? ClipImageDecision.PNG : ClipImageDecision.CONVERT;
  }

  static sameEditor(tapped: EditorToken | null, now: EditorToken | null): boolean {
    return tapped !== null && now !== null && tapped.session === now.session && tapped.pkg === now.pkg &&
      tapped.fieldId === now.fieldId;
  }

  /** 按只读出的尺寸定解码缩放倍数（2 的幂）；null = 不解 */
  static thumbSampleSize(w: number, h: number): number | null {
    if (w <= 0 || h <= 0) {
      return null;
    }
    const side = Math.max(w, h);
    if (side > ClipImages.THUMB_REJECT_SIDE) {
      return null;
    }
    let s = 1;
    while (Math.floor(side / s) > ClipImages.THUMB_MAX_SIDE) {
      s *= 2;
    }
    return s;
  }

  /** 目标输入框声明的可接收类型里有没有 PNG（能不能直接插图） */
  static editorAcceptsPng(mimeTypes: string[] | null): boolean {
    return mimeTypes !== null &&
      mimeTypes.some((m: string): boolean => m === 'image/png' || m === 'image/*' || m === '*/*');
  }

  static label(from: string, size: number): string {
    return `[图片] 来自 ${deviceName(from)}（${ClipImages.humanSize(size)}）`;
  }

  static humanSize(n: number): string {
    if (n < 1024) {
      return `${n} B`;
    }
    if (n < 1024 * 1024) {
      return `${(n / 1024).toFixed(0)} KB`;
    }
    return `${(n / 1024 / 1024).toFixed(1)} MB`;
  }

  /** 收到图片的提示；null = 不提示。图片从不自动写入，完整提示总是指向剪贴板面板 */
  static receivedToast(from: string, notify: ClipNotify): string | null {
    if (notify === ClipNotify.OFF) {
      return null;
    }
    const head = `收到来自 ${deviceName(from)} 的图片`;
    return notify === ClipNotify.BRIEF ? head : `${head}，可在剪贴板面板取用`;
  }

  /** 键盘内提示行用的短文案；count 为合并的张数。关闭提示的不会走到这里 */
  static receivedLine(from: string, notify: ClipNotify, count: number): string {
    const head = count > 1 ? `收到 ${count} 张图片` : '收到图片';
    const tail = notify === ClipNotify.FULL ? ' · 在剪贴板面板' : '';
    return `${head} · ${deviceName(from)}${tail}`;
  }

  /**
   * 读满 input，至多 maxBytes：超过即 TOO_LARGE。已知大小（size ≥ 0）超限时一个字节都不读；
   * 已知大小时按它预分配，读完恰好写满就不再复制（50 MB 的图堆上只有一份）。
   * 分配不出内存（RangeError）报 TOO_BIG；其余读错误照抛，由调用方按 FAILED 处理。
   */
  static readAll(input: ClipByteInput, size: number, maxBytes: number): ClipImageRead {
    if (size > maxBytes) {
      return ClipImageRead.tooLarge();
    }
    try {
      let out = new Uint8Array(size > 0 ? size : READ_CHUNK);
      const buf = new Uint8Array(READ_CHUNK);
      let total = 0;
      while (true) {
        const n = input.read(buf);
        if (n <= 0) {
          break;
        }
        if (total + n > maxBytes) {
          return ClipImageRead.tooLarge();
        }
        if (total + n > out.length) {
          const grown = new Uint8Array(Math.max(out.length * 2, total + n));
          grown.set(out.subarray(0, total));
          out = grown;
        }
        out.set(buf.subarray(0, n), total);
        total += n;
      }
      return ClipImageRead.ok(total === out.length ? out : out.slice(0, total));
    } catch (e) {
      if (e instanceof RangeError) {
        return ClipImageRead.tooBig();
      }
      throw e as Error;
    }
  }

  /** 读图结果要给的提示；null 表示照常发出。只有真超限才说超限 */
  static readNotice(r: ClipImageRead, maxMb: number): string | null {
    switch (r.kind) {
      case ClipImageReadKind.OK:
        return r.png.length > ClipImages.maxBytes(maxMb) ? ClipImages.tooLarge(maxMb) : null;
      case ClipImageReadKind.TOO_LARGE:
        return ClipImages.tooLarge(maxMb);
      case ClipImageReadKind.TOO_BIG:
        return ClipImages.OUT_OF_MEMORY;
      default:
        return ClipImages.READ_FAILED;
    }
  }

  /**
   * 取回的图片在缓存目录里是明文（插图与剪贴板要能读），所以留得越短越好：至多 KEEP_IMAGES 张、
   * 至多 MAX_KEEP_MS。下一次取图前、键盘收起、进程启动时按 keep = 0 全清。回要删的文件名。
   */
  static expiredImages(files: CachedImage[], now: number, keep: number): string[] {
    return files.slice()
      .sort((a: CachedImage, b: CachedImage): number => b.at - a.at)
      .filter((f: CachedImage, i: number): boolean => i >= keep || now - f.at >= ClipImages.MAX_KEEP_MS)
      .map((f: CachedImage): string => f.name);
  }

  static tooLarge(mb: number): string {
    return `图片超过 ${mb} MB，未同步`;
  }
}
