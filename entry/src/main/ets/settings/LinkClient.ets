// 设置进程一侧的设备互联调用（`link.*`，见 docs/ipc.md）与文件搬运。
//
// 引擎在输入法进程，文件要在两个沙箱之间搬：有共享目录（签名 Profile 带 data-group-ids）时经它拷一次；
// 没有时经 RPC 分段传，约每秒 2 MB。
import { common } from '@kit.AbilityKit';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { ReceiveStore } from '../core/ReceiveStore';
import { TransferItem } from '../core/TransferBoard';
import { ReceivedFile, TransferList } from '../ipc/LinkHub';
import { RpcClient } from '../ipc/RpcClient';
import { LINK_OUT_DIR, ROOT_GROUP, ROOT_RECEIVE, ROOT_TMP } from '../ipc/RpcMethods';

class IdArg {
  id: string;

  constructor(id: string) {
    this.id = id;
  }
}

class SavedArg {
  id: string;
  uri: string;

  constructor(id: string, uri: string) {
    this.id = id;
    this.uri = uri;
  }
}

/** 暂存到输入法进程够得着的地方的一份 */
export class LinkUpload {
  readonly root: string;
  readonly path: string;

  constructor(root: string, path: string) {
    this.root = root;
    this.path = path;
  }
}

/** JSON 还原的只是普通对象，补成带方法的 */
function reviveItem(o: TransferItem): TransferItem {
  const c = new TransferItem(o.id, o.name, o.size, o.peer, o.outgoing, o.state);
  c.reason = o.reason;
  c.done = o.done;
  c.expiresAtMs = o.expiresAtMs;
  c.risky = o.risky;
  c.touchedAt = o.touchedAt;
  c.endedAt = o.endedAt;
  c.openUri = o.openUri;
  c.openMime = o.openMime;
  return c;
}

export class LinkClient {
  private static seq: number = 0;
  private rpc: RpcClient = RpcClient.get();

  call<T>(op: string, args: Object | null = null): Promise<T> {
    return this.rpc.call('link.' + op, args === null ? '{}' : JSON.stringify(args))
      .then((t: string): T => JSON.parse(t) as T);
  }

  /** 接收页开着时每秒取一次：引擎靠它知道页面还在 */
  transfers(): Promise<TransferList> {
    return this.call<TransferList>('transfers').then((l: TransferList): TransferList => {
      l.items = l.items.map((o: TransferItem): TransferItem => reviveItem(o));
      return l;
    });
  }

  transfer(id: string): Promise<TransferItem | null> {
    return this.call<TransferItem | null>('transfer', new IdArg(id))
      .then((o: TransferItem | null): TransferItem | null => o === null ? null : reviveItem(o));
  }

  /** accept / reject / cancel：resolve 失败原因，成功为 null */
  op(op: string, id: string): Promise<string | null> {
    return this.call<string | null>(op, new IdArg(id));
  }

  discard(id: string): Promise<void> {
    return this.call<Object | null>('discard', new IdArg(id)).then((): void => {
    });
  }

  private outPath(): string {
    LinkClient.seq++;
    return LINK_OUT_DIR + '/' + Date.now() + '-' + LinkClient.seq;
  }

  /** 把描述符里的内容放到输入法进程能打开的地方；onProgress 返回 false 即放弃，resolve null */
  async uploadFd(ctx: common.Context, fd: number, size: number,
    onProgress: (done: number) => boolean): Promise<LinkUpload | null> {
    const rel = this.outPath();
    const group = await this.rpc.groupDir(ctx);
    if (group !== null) {
      const dir = group + '/' + LINK_OUT_DIR;
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir, true);
      }
      await fs.copyFile(fd, group + '/' + rel);
      return new LinkUpload(ROOT_GROUP, rel);
    }
    if (await this.rpc.uploadFd(fd, size, ROOT_TMP, rel, onProgress)) {
      return new LinkUpload(ROOT_TMP, rel);
    }
    this.rpc.remove(ROOT_TMP, rel).catch((): boolean => false);
    return null;
  }

  async uploadBytes(bytes: Uint8Array): Promise<LinkUpload> {
    const rel = this.outPath();
    await this.rpc.upload(bytes, ROOT_TMP, rel);
    return new LinkUpload(ROOT_TMP, rel);
  }

  /**
   * 把收到的一份存进公共下载目录（系统给每个应用一个子目录，不弹文件列表），存好后输入法进程删掉私有的那份。
   * resolve 实际的文件名；失败 reject
   */
  async save(ctx: common.UIAbilityContext, f: ReceivedFile, onProgress: (pct: number) => void): Promise<string> {
    const opts = new picker.DocumentSaveOptions();
    opts.pickerMode = picker.DocumentPickerMode.DOWNLOAD;
    const dirs = await new picker.DocumentViewPicker(ctx).save(opts);
    if (dirs.length === 0) {
      throw new Error('没有保存');
    }
    const dir = new fileUri.FileUri(dirs[0]).path;
    const name = ReceiveStore.uniqueName(f.name, (n: string): boolean => fs.accessSync(dir + '/' + n));
    const path = dir + '/' + name;
    try {
      const rel = await this.call<string | null>('export', new IdArg(f.id));
      const group = rel === null ? null : await this.rpc.groupDir(ctx);
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      try {
        if (rel !== null && group !== null) {
          await fs.copyFile(group + '/' + rel, file.fd);
          fs.unlinkSync(group + '/' + rel);
        } else {
          await this.rpc.downloadFd(ROOT_RECEIVE, f.file, file.fd, (done: number, total: number): void =>
            onProgress(total <= 0 ? 0 : Math.floor(done * 100 / total)));
        }
      } finally {
        fs.closeSync(file);
      }
    } catch (e) {
      // 半截的不留在下载目录里
      try {
        fs.unlinkSync(path);
      } catch (e2) {
        // 还没建出来
      }
      throw e as Error;
    }
    await this.call<Object | null>('saved', new SavedArg(f.id, fileUri.getUriFromPath(path)));
    return name;
  }
}
