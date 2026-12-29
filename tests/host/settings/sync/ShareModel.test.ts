// ShareModel：「发送到」分享页的流程（安卓 settings/ShareModel.kt 是 ViewModel，没有单元测试）。
// 鸿蒙把平台能力注入，这里用假的引擎口与文件口测状态流转、时序与准备阶段的判定。
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { ShareReason } from '../../../../entry/src/main/ets/core/ClipGate';
import { TransferItem, TransferState } from '../../../../entry/src/main/ets/core/TransferBoard';
import type { ShareItem } from '../../../../entry/src/main/ets/settings/sync/ShareInput';
import {
  prepareFile, prepareImage, ShareContent, ShareFile, ShareHub, ShareImageSize, ShareIO, ShareMeta, ShareModel,
  ShareOpened, ShareOutOfMemory, SharePeer, SharePhase, ShareResult, shareResultText, ShareSent, ShareSource, ShareTemp,
} from '../../../../entry/src/main/ets/settings/sync/ShareModel';
import { SyncClip } from '../../../../entry/src/main/ets/settings/sync/SyncModel';

const pkg = 'com.windinput.ime';
const MB = 1024 * 1024;
const PNG = Uint8Array.from([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1]);
const item = (init: Partial<ShareItem>): ShareItem => ({ text: '', uri: '', mime: '', utd: '', name: '', size: -1, ...init });
const image = (n: number): ShareItem => item({ uri: `file://media/${n}.png`, mime: 'image/png' });
const doc = (n: number): ShareItem => item({ uri: `file://docs/${n}.zip`, mime: 'application/zip' });
const peer = (init: Partial<SharePeer> = {}): SharePeer =>
  ({ key: 'k', name: '电脑', online: true, files: true, compat: true, ...init });
const res = (kind: string, limit: number = 0): ShareResult => ({ kind, limit });

class FakeHub implements ShareHub {
  log: string[] = [];
  list: SharePeer[] = [peer()];
  reason: ShareReason = ShareReason.Ok;
  isReady = true;
  sendResults: (ShareResult | null)[] = [];
  fileResults: (ShareSent | null)[] = [];
  sent: ShareContent[] = [];
  sentFiles: ShareFile[] = [];
  clip = new SyncClip({ enabled: true });
  observers: (() => void)[] = [];
  items = new Map<string, TransferItem>();
  sessionStart(): void {
    this.log.push('start');
  }
  sessionEnd(): void {
    this.log.push('end');
  }
  busy(): boolean {
    return false;
  }
  async peers(): Promise<SharePeer[]> {
    this.log.push('peers');
    return this.list;
  }
  async status(): Promise<ShareReason> {
    return this.reason;
  }
  async ready(): Promise<boolean> {
    return this.isReady;
  }
  async sendTo(_k: string, what: ShareContent): Promise<ShareResult | null> {
    this.sent.push(what);
    return this.sendResults.length > 0 ? this.sendResults.shift()! : res('ok');
  }
  async sendFile(_k: string, _n: string, f: ShareFile): Promise<ShareSent | null> {
    this.sentFiles.push(f);
    return this.fileResults.length > 0 ? this.fileResults.shift()! : { id: `t${this.sentFiles.length}`, result: res('ok') };
  }
  async clipSettings(): Promise<SyncClip> {
    return this.clip;
  }
  observeTransfers(cb: () => void): void {
    this.observers.push(cb);
  }
  unobserveTransfers(cb: () => void): void {
    this.observers = this.observers.filter((o) => o !== cb);
  }
  getTransfer(id: string): TransferItem | null {
    return this.items.get(id) ?? null;
  }
  async cancelTransfer(id: string): Promise<string | null> {
    this.log.push(`cancel ${id}`);
    return null;
  }
  report(id: string, state: TransferState, done: number = 0, reason: string = ''): void {
    const t = new TransferItem(id, 'a.zip', 100, '电脑', true, state);
    t.done = done;
    t.reason = reason;
    this.items.set(id, t);
    this.observers.slice().forEach((o) => o());
  }
}

class FakeIO implements ShareIO {
  toasts: string[] = [];
  closed: number[] = [];
  data: Uint8Array = PNG;
  meta: ShareMeta = { name: null, size: null };
  opened: ShareOpened | null = { fd: 7, size: 5, regular: true };
  bounds: ShareImageSize | null = { width: 10, height: 10 };
  png: Uint8Array | null = Uint8Array.from([1, 2]);
  samples: number[] = [];
  free = 1e12;
  tempRemoved = 0;
  nowMs(): number {
    return Date.now();
  }
  toast(t: string): void {
    this.toasts.push(t);
  }
  async queryMeta(): Promise<ShareMeta> {
    return this.meta;
  }
  private src(onClose: () => void): ShareSource {
    let left: Uint8Array | null = this.data;
    return {
      read: async () => {
        const c = left ?? new Uint8Array(0);
        left = null;
        return c;
      },
      close: onClose,
    };
  }
  async openSource(): Promise<ShareSource | null> {
    return this.src(() => {});
  }
  async openFile(): Promise<ShareOpened | null> {
    return this.opened;
  }
  sourceOf(fd: number): ShareSource {
    return this.src(() => this.closed.push(fd));
  }
  closeFd(fd: number): void {
    this.closed.push(fd);
  }
  async tempFree(): Promise<number> {
    return this.free;
  }
  async createTemp(): Promise<ShareTemp> {
    return { write: async () => {}, open: async () => 42, remove: () => void this.tempRemoved++ };
  }
  async imageBounds(): Promise<ShareImageSize | null> {
    return this.bounds;
  }
  async toPng(_b: Uint8Array, sample: number): Promise<Uint8Array | null> {
    this.samples.push(sample);
    return this.png;
  }
}

beforeEach(() => {
  vi.useFakeTimers();
});
afterEach(() => {
  vi.useRealTimers();
});

const flush = (ms: number = 0) => vi.advanceTimersByTimeAsync(ms);

async function setup(items: ShareItem[], tweak: (h: FakeHub, io: FakeIO) => void = () => {}) {
  const hub = new FakeHub();
  const io = new FakeIO();
  tweak(hub, io);
  const m = new ShareModel(hub, io, pkg);
  m.init(items);
  m.onShown();
  await flush();
  return { hub, io, m };
}

describe('选设备', () => {
  it('读完设置进选设备，列出在线设备，每秒刷新一次', async () => {
    const { hub, m } = await setup([item({ text: '你好' })], (h) => {
      h.list = [peer(), peer({ key: 'off', online: false })];
    });
    expect(m.ui.phase).toBe(SharePhase.PICK);
    expect(m.ui.message).toBe('选择要发送文字的设备');
    expect(m.ui.peers.map((p) => p.key)).toEqual(['k']);
    const n = hub.log.filter((x) => x === 'peers').length;
    await flush(3000);
    expect(hub.log.filter((x) => x === 'peers').length).toBe(n + 3);
    m.onHidden();
    m.onHidden();
    expect(hub.log.filter((x) => x === 'end').length).toBe(1);
    await flush(3000);
    expect(hub.log.filter((x) => x === 'peers').length).toBe(n + 3);
  });

  it('空列表：8 秒后才说没发现；引擎没跑 4 秒内不报错；别的原因直接说', async () => {
    const { hub, m } = await setup([item({ text: 'x' })], (h) => {
      h.list = [];
    });
    expect(m.ui.emptyHint).toBe('正在查找同圈设备…');
    await flush(8000);
    expect(m.ui.emptyHint).toBe('没发现同圈设备，确认在同一 Wi-Fi');
    hub.reason = ShareReason.NoKey;
    await flush(1000);
    expect(m.ui.emptyHint).toBe('还没有同步密钥，请先在设置里配对设备');

    const b = await setup([item({ text: 'x' })], (h) => {
      h.list = [];
      h.reason = ShareReason.NotRunning;
    });
    expect(b.m.ui.emptyHint).toBe('正在查找同圈设备…');
    await flush(4000);
    expect(b.m.ui.emptyHint).toBe('同步没有运行，请稍后重试');
  });

  it('都不可用时给一句说明，点了不发', async () => {
    const { hub, m } = await setup([item({ text: 'x' })], (h) => {
      h.list = [peer({ files: false })];
    });
    expect(m.ui.emptyHint).toBe('附近的设备都没有开启文件互传');
    m.onPeerClick(m.ui.peers[0]);
    await flush();
    expect(hub.sent).toEqual([]);
  });

  it('停留过 4 分钟续租一次', async () => {
    const { hub } = await setup([item({ text: 'x' })]);
    expect(hub.log.filter((x) => x === 'start').length).toBe(1);
    await flush(4 * 60 * 1000 + 2000);
    expect(hub.log.filter((x) => x === 'start').length).toBe(2);
  });

  it('不能发的当场拒绝；声明大小超限的在选设备前拒绝', async () => {
    const a = await setup([]);
    expect(a.m.ui.phase).toBe(SharePhase.REJECTED);
    expect(a.m.ui.message).toBe('没有可发送的内容');
    const b = await setup([item({ uri: 'file://docs/a.zip', mime: 'application/zip', size: 3 * MB })], (h) => {
      h.clip = new SyncClip({ fileMaxMb: 2 });
    });
    expect(b.m.ui.phase).toBe(SharePhase.REJECTED);
    expect(b.m.ui.message).toBe('文件超过 2 MB 上限');
  });
});

describe('发文字与图片', () => {
  it('文字发完自动关，1.2 秒', async () => {
    const { hub, m } = await setup([item({ text: '你好' })]);
    m.onPeerClick(peer());
    expect(m.ui.phase).toBe(SharePhase.SENDING);
    expect(m.ui.cancellable).toBe(false);
    await flush();
    expect(hub.sent).toEqual([new ShareContent('你好')]);
    expect(m.ui.phase).toBe(SharePhase.SENT);
    expect(m.ui.message).toBe('已发给 电脑');
    expect(m.ui.autoCloseMs).toBe(1200);
  });

  it('多图逐张发；中途失败说已发几张，重试从失败的那张接着发', async () => {
    const { hub, m } = await setup([image(1), image(2), image(3)], (h) => {
      h.sendResults = [res('ok'), res('offline')];
    });
    m.onPeerClick(peer());
    expect(m.ui.message).toBe('正在发给 电脑（1/3）');
    expect(m.ui.cancellable).toBe(true);
    await flush();
    expect(m.ui.phase).toBe(SharePhase.FAILED);
    expect(m.ui.message).toBe('已发 1/3 张后中断：对方不在线');
    m.retry();
    await flush();
    expect(m.ui.phase).toBe(SharePhase.PICK);
    m.onPeerClick(peer());
    await flush();
    expect(hub.sent.length).toBe(4);
    expect(m.ui.message).toBe('已发给 电脑（共 3 张）');
    expect(m.ui.autoCloseMs).toBe(2500);
  });

  it('会话不在：拉起会话等就绪后重发一次；一直不就绪 5 秒后报中断', async () => {
    const a = await setup([item({ text: 'x' })], (h) => {
      h.sendResults = [null, res('ok')];
      h.isReady = false;
    });
    a.m.onPeerClick(peer());
    await flush(1000);
    expect(a.m.ui.phase).toBe(SharePhase.SENDING);
    a.hub.isReady = true;
    await flush(200);
    expect(a.m.ui.phase).toBe(SharePhase.SENT);

    const b = await setup([item({ text: 'x' })], (h) => {
      h.sendResults = [res('notRunning')];
      h.isReady = false;
    });
    b.m.onPeerClick(peer());
    await flush(4800);
    expect(b.m.ui.phase).toBe(SharePhase.SENDING);
    await flush(400);
    expect(b.m.ui.message).toBe('发送中断，请重试');
  });

  it('准备中取消：不再发送', async () => {
    const { hub, m } = await setup([image(1)]);
    m.onPeerClick(peer());
    m.cancelPrepare();
    await flush();
    expect(hub.sent).toEqual([]);
  });

  it('页面已关：不碰界面，发成了用 Toast 说一声', async () => {
    const { io, m } = await setup([item({ text: 'x' })]);
    m.onPeerClick(peer());
    m.dispose();
    await flush();
    expect(m.ui.phase).toBe(SharePhase.SENDING);
    expect(io.toasts).toEqual(['已发给 电脑']);
  });
});

describe('发任意文件', () => {
  it('等对方接收 → 进度 → 收完发下一个 → 完成', async () => {
    const { hub, m } = await setup([doc(1), doc(2)]);
    m.onPeerClick(peer());
    await flush();
    expect(m.ui.transferId).toBe('t1');
    hub.report('t1', TransferState.PENDING);
    expect(m.ui.message).toBe('等待 电脑 接收…（1/2）');
    expect(m.ui.progress).toBe(-1);
    hub.report('t1', TransferState.ACTIVE, 42);
    expect(m.ui.message).toBe('正在发给 电脑：a.zip（42%）（1/2）');
    expect(m.ui.progress).toBe(0.42);
    hub.report('t1', TransferState.DONE);
    await flush();
    expect(m.ui.transferId).toBe('t2');
    expect(hub.observers.length).toBe(1);
    hub.report('t2', TransferState.DONE);
    await flush();
    expect(m.ui.message).toBe('已发给 电脑（共 2 个文件）');
    expect(hub.observers.length).toBe(0);
  });

  it('被拒、取消：停下并说原因', async () => {
    const { hub, m } = await setup([doc(1)]);
    m.onPeerClick(peer());
    await flush();
    m.cancelTransfer();
    expect(m.ui.message).toBe('正在取消…');
    expect(hub.log).toContain('cancel t1');
    hub.report('t1', TransferState.CANCELLED, 0, '本机取消');
    expect(m.ui.phase).toBe(SharePhase.FAILED);
    expect(m.ui.message).toBe('已取消：本机取消');
    expect(m.ui.transferId).toBe('');
  });

  it('没被收下的描述符要关；核心回没在运行时描述符已收走，2.5 秒后重新准备', async () => {
    const a = await setup([doc(1)], (h) => {
      h.fileResults = [null, null];
    });
    a.m.onPeerClick(peer());
    await flush();
    expect(a.m.ui.message).toBe('发送中断，请重试');
    expect(a.io.closed).toEqual([7]);

    const b = await setup([doc(1)], (h) => {
      h.fileResults = [{ id: '', result: res('notRunning') }];
    });
    b.m.onPeerClick(peer());
    await flush(2400);
    expect(b.hub.sentFiles.length).toBe(1);
    await flush(200);
    expect(b.hub.sentFiles.length).toBe(2);
    expect(b.io.closed).toEqual([]);
    expect(b.m.ui.transferId).toBe('t2');
  });

  it('文件的「过大」「空」用文件的说法', async () => {
    for (const [r, text] of [[res('tooLarge', 9), '文件超过 9 MB 上限'], [res('empty'), '文件是空的'],
      [res('peerNoFiles'), '对方未开启文件互传']] as [ShareResult, string][]) {
      const { m } = await setup([doc(1)], (h) => {
        h.fileResults = [{ id: '', result: r }];
      });
      m.onPeerClick(peer());
      await flush();
      expect(m.ui.message).toBe(text);
    }
    expect(shareResultText(res('tooLong', 16))).toBe('文字超过 16 KB，发不了');
    expect(shareResultText(res('没见过'))).toBe('发送失败，请重试');
  });
});

describe('准备', () => {
  it('图片：认得的原样发，像素超预算与 HEIC 转 PNG，畸形的拒绝', async () => {
    const io = new FakeIO();
    expect((await prepareImage(io, 'u', 1)).image).toEqual(PNG);
    io.bounds = { width: 8000, height: 6000 };
    expect((await prepareImage(io, 'u', 1)).image).toEqual(io.png);
    expect(io.samples).toEqual([2]);
    io.bounds = { width: 200000, height: 10 };
    expect((await prepareImage(io, 'u', 1)).error).toBe('图片尺寸太大，发不了');
    io.bounds = null;
    expect((await prepareImage(io, 'u', 1)).error).toBe('不支持的图片');
    io.data = Uint8Array.from([0, 0, 0, 0x18]);
    io.bounds = { width: 10, height: 10 };
    expect((await prepareImage(io, 'u', 1)).image).toEqual(io.png);
    io.data = new Uint8Array(MB + 1);
    expect((await prepareImage(io, 'u', 1)).error).toBe('图片超过 1 MB 上限');
  });

  it('图片：读取超时、内存不足、读不了', async () => {
    const io = new FakeIO();
    io.openSource = async () => ({
      read: async () => {
        vi.setSystemTime(Date.now() + 31000);
        return Uint8Array.from([1]);
      },
      close: () => {},
    });
    expect((await prepareImage(io, 'u', 1)).error).toBe('读取图片超时，请重试');
    const oom = new FakeIO();
    oom.data = Uint8Array.from([0]);
    oom.toPng = async () => {
      throw new ShareOutOfMemory('oom');
    };
    expect((await prepareImage(oom, 'u', 1)).error).toBe('内存不足，处理不了这张图片，换一张小一点的');
    const bad = new FakeIO();
    bad.openSource = async () => {
      throw new Error('没有权限');
    };
    expect((await prepareImage(bad, 'u', 1)).error).toBe('读不了这张图片');
  });

  it('文件：普通文件直接交描述符，超限关掉；管道先拷成临时文件', async () => {
    const io = new FakeIO();
    expect((await prepareFile(io, doc(1), 1)).file).toEqual(new ShareFile(7, '1.zip', 5));
    io.opened = { fd: 8, size: MB + 1, regular: true };
    expect((await prepareFile(io, doc(1), 1)).error).toBe('文件超过 1 MB 上限');
    expect(io.closed).toEqual([8]);
    io.opened = { fd: 9, size: 0, regular: false };
    io.meta = { name: '报告.pdf', size: null };
    expect((await prepareFile(io, doc(1), 1)).file).toEqual(new ShareFile(42, '报告.pdf', PNG.length));
    expect(io.closed).toEqual([8, 9]);
    expect(io.tempRemoved).toBe(1);
    io.free = 0;
    expect((await prepareFile(io, doc(1), 1)).error).toBe('存储空间不足，没法准备这个文件');
    io.opened = null;
    expect((await prepareFile(io, doc(1), 1)).error).toBe('读不了这个文件');
  });
});
