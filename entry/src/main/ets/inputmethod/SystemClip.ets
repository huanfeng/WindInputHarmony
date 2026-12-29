// 系统剪贴板的读写（安卓 core/ClipboardStore.kt 里碰 ClipboardManager 的部分与 ClipImageWriter.kt）。
// 读要 READ_PASTEBOARD 或粘贴控件的临时授权；写不要权限。
import { image } from '@kit.ImageKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { ClipByteInput, ClipImageRead, ClipImages } from '../core/ClipImages';
import { ClipImageSource } from '../core/ClipboardStore';

/** 同步来的图片写进系统剪贴板时打的标记：读回来是重新编码过的，核心认不出是自己写的，靠它挡住回弹 */
const SYNC_IMAGE_TAG = 'com.windinput.ime.sync-image';

const PNG: image.PackingOption = { format: 'image/png', quality: 100 };

/** 有没有图片；自己写进去的不算 */
export function isSyncedImage(data: pasteboard.PasteData): boolean {
  return data.getProperty().tag === SYNC_IMAGE_TAG;
}

export function hasImage(mimes: string[]): boolean {
  return mimes.some((m: string): boolean => m.startsWith('image/') || m === pasteboard.MIMETYPE_PIXELMAP);
}

export async function writeTextClip(text: string): Promise<boolean> {
  await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
  return true;
}

/** 解码后以位图放进系统剪贴板 */
export async function writePngClip(png: Uint8Array): Promise<boolean> {
  const src = image.createImageSource(bufferOf(png));
  try {
    const map = await src.createPixelMap();
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_PIXELMAP, map);
      const p = data.getProperty();
      p.tag = SYNC_IMAGE_TAG;
      data.setProperty(p);
      await pasteboard.getSystemPasteboard().setData(data);
      return true;
    } finally {
      map.release();
    }
  } finally {
    src.release();
  }
}

function bufferOf(b: Uint8Array): ArrayBuffer {
  return b.byteOffset === 0 && b.byteLength === b.buffer.byteLength ? b.buffer as ArrayBuffer :
    b.slice().buffer as ArrayBuffer;
}

async function encodePng(map: image.PixelMap): Promise<Uint8Array> {
  const packer = image.createImagePacker();
  try {
    return new Uint8Array(await packer.packToData(map, PNG));
  } finally {
    packer.release();
  }
}

class FdInput implements ClipByteInput {
  private fd: number;

  constructor(fd: number) {
    this.fd = fd;
  }

  read(buf: Uint8Array): number {
    return fs.readSync(this.fd, buf.buffer as ArrayBuffer);
  }
}

/** 剪贴板里那张图：位图直接编成 PNG，图片文件按地址读原字节 */
export class PasteImageSource implements ClipImageSource {
  private map: image.PixelMap | null;
  private uri: string;

  constructor(data: pasteboard.PasteData) {
    const map = data.getPrimaryPixelMap();
    this.map = map === undefined || map === null ? null : map;
    this.uri = data.getPrimaryUri() ?? '';
  }

  async size(): Promise<number> {
    if (this.map !== null || this.uri.length === 0) {
      return -1;
    }
    const f = fs.openSync(this.uri, fs.OpenMode.READ_ONLY);
    try {
      return fs.statSync(f.fd).size;
    } finally {
      fs.closeSync(f);
    }
  }

  async read(size: number, maxBytes: number): Promise<ClipImageRead> {
    if (this.map !== null) {
      return ClipImageRead.ok(await encodePng(this.map));
    }
    if (this.uri.length === 0) {
      return ClipImageRead.failed();
    }
    const f = fs.openSync(this.uri, fs.OpenMode.READ_ONLY);
    try {
      return ClipImages.readAll(new FdInput(f.fd), size, maxBytes);
    } finally {
      fs.closeSync(f);
    }
  }

  async toPng(bytes: Uint8Array): Promise<Uint8Array | null> {
    if (this.map !== null) {
      return bytes;
    }
    const src = image.createImageSource(bufferOf(bytes));
    try {
      const map = await src.createPixelMap();
      try {
        return await encodePng(map);
      } finally {
        map.release();
      }
    } finally {
      src.release();
    }
  }
}
