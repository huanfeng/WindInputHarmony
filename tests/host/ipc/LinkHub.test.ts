// LinkHub：引擎启停的接线、`link.*` 分派、收件登记。安卓 SyncHub 的互联部分没有单测（平台代码混在一起），
// 这里平台经接口注入，直接测接线；判定本身见 core/ClipGate.test.ts、core/TransferBoard.test.ts。
import { describe, expect, it } from 'vitest';
import {
  CLIP_IMAGE_OFFERED, CLIP_RECEIVED, CLIP_TRANSFER_DONE, CLIP_TRANSFER_PENDING, CLIP_TRANSFER_STATE, CLIP_WRITE_TEXT,
  LINK_LEASE_MS, LinkEvent, LinkHandle, LinkHost, LinkHub, LinkPlatform, LinkStatus, ReceivedFile, TransferList,
} from '../../../entry/src/main/ets/ipc/LinkHub';
import { ClipNet, ShareReason } from '../../../entry/src/main/ets/core/ClipGate';
import { TransferItem, TransferState } from '../../../entry/src/main/ets/core/TransferBoard';
import { SharePeer, ShareResult, ShareSent } from '../../../entry/src/main/ets/settings/sync/ShareModel';
import { RpcError } from '../../../entry/src/main/ets/ipc/RpcProtocol';

const OK: ShareResult = { kind: 'ok', limit: 0 };

class FakeHandle implements LinkHandle {
  log: string[] = [];
  enabled = true;
  pending = 0;
  result: ShareResult = OK;
  listener: ((e: LinkEvent) => void) | null = null;
  getSettings(): string {
    return JSON.stringify({ settings: { clip: { enabled: this.enabled, images: true } } });
  }
  status(): string {
    return '{"has_key":true,"key_state":"circle"}';
  }
  setClipListener(l: (e: LinkEvent) => void): void {
    this.log.push('listen');
    this.listener = l;
  }
  clipReply(ask: number, ok: boolean): void {
    this.log.push(`reply ${ask} ${ok}`);
  }
  clipStart(): void {
    this.log.push('start');
  }
  clipStop(): void {
    this.log.push('stop');
  }
  clipShareSessionStart(): void {
    this.log.push('share+');
  }
  clipShareSessionEnd(): void {
    this.log.push('share-');
  }
  clipSharePeers(): SharePeer[] {
    return [{ key: 'k', name: '书房', online: true, files: true, compat: true }];
  }
  clipSharePending(): Promise<number> {
    return Promise.resolve(this.pending);
  }
  clipSendText(key: string, text: string): Promise<ShareResult> {
    this.log.push(`text ${key} ${text}`);
    return Promise.resolve(this.result);
  }
  clipSendImage(key: string, path: string): Promise<ShareResult> {
    this.log.push(`image ${key} ${path}`);
    return Promise.resolve(this.result);
  }
  clipSendFile(key: string, path: string, name: string): Promise<ShareSent> {
    this.log.push(`file ${key} ${path} ${name}`);
    return Promise.resolve({ id: 'out1', result: this.result });
  }
  transferAccept(id: string): Promise<void> {
    this.log.push(`accept ${id}`);
    return Promise.resolve();
  }
  transferReject(): Promise<void> {
    return Promise.reject(new Error('已过期'));
  }
  transferCancel(): Promise<void> {
    return Promise.resolve();
  }
  onLocalCopy(text: string, excluded: boolean): void {
    this.log.push(`copy ${text} ${excluded}`);
  }
  onLocalImageCopy(): void {
    this.log.push('imagecopy');
  }
  fetchImage(id: string): Promise<void> {
    return id === 'gone' ? Promise.reject(new Error('来源设备不在线')) : Promise.resolve();
  }
}

class FakePlatform implements LinkPlatform {
  now = 1000;
  timers: { id: number; at: number; fn: () => void }[] = [];
  seq = 0;
  settings = true;
  net = ClipNet.LAN;
  watching = 0;
  onNet: ((n: ClipNet) => void) | null = null;
  files = new Set<string>();
  removed: string[] = [];
  saved: string | null = null;
  notify = true;
  notified: string[] = [];
  uptimeMs(): number {
    return this.now;
  }
  nowMs(): number {
    return this.now;
  }
  setTimer(fn: () => void, ms: number): number {
    this.seq++;
    this.timers.push({ id: this.seq, at: this.now + ms, fn });
    return this.seq;
  }
  clearTimer(id: number): void {
    this.timers = this.timers.filter((t) => t.id !== id);
  }
  settingsExists(): boolean {
    return this.settings;
  }
  interactive(): boolean {
    return true;
  }
  queryNet(): Promise<ClipNet> {
    return Promise.resolve(this.net);
  }
  watch(onNet: (n: ClipNet) => void): void {
    this.watching++;
    this.onNet = onNet;
  }
  unwatch(): void {
    this.onNet = null;
  }
  receiveDir(): string {
    return '/recv';
  }
  fileExists(p: string): boolean {
    return this.files.has(p);
  }
  removeFile(p: string): void {
    this.files.delete(p);
    this.removed.push(p);
  }
  exportShared(): Promise<string | null> {
    return Promise.resolve(null);
  }
  loadReceived(): string | null {
    return this.saved;
  }
  saveReceived(t: string): void {
    this.saved = t;
  }
  notifyPending(i: TransferItem): Promise<boolean> {
    this.notified.push('pending ' + i.id);
    return Promise.resolve(this.notify);
  }
  notifyReceived(f: ReceivedFile): Promise<boolean> {
    this.notified.push('received ' + f.id);
    return Promise.resolve(this.notify);
  }
  cancelPending(id: string): void {
    this.notified.push('-pending ' + id);
  }
  cancelReceived(id: string): void {
    this.notified.push('-received ' + id);
  }
  status(): LinkStatus {
    return { basicMode: false, groupDir: false, readClipboard: false };
  }
  log(): void {}
}

function ev(kind: number, o: Partial<LinkEvent>): LinkEvent {
  return {
    kind, id: '', from: '', text: '', name: '', size: 0, done: 0, expiresAtMs: 0, code: 0, flag: false, outgoing: false,
    ask: 0, data: new Uint8Array(0), ...o,
  };
}

const flush = async (): Promise<void> => {
  for (let i = 0; i < 40; i++) await Promise.resolve();
};

function setup(prep: (h: FakeHandle, io: FakePlatform) => void = () => {}, made = false) {
  const h = new FakeHandle();
  const io = new FakePlatform();
  prep(h, io);
  const said: string[] = [];
  const host: LinkHost = {
    onClipReceived: (_id, from, text) => said.push(`clip ${from} ${text}`),
    writeClipboard: (t) => (t === 'bad' ? Promise.reject(new Error('x')) : Promise.resolve(true)),
    onImageOffered: (id) => said.push('image ' + id),
    writeImage: () => Promise.resolve(true),
    onNotice: (t) => said.push(t),
    onClipDisabled: () => said.push('disabled'),
  };
  let cur: LinkHandle | null = made ? h : null;
  const hub = new LinkHub(() => {
    cur = h;
    return Promise.resolve(h);
  }, () => cur, io, host);
  const pass = async (ms: number): Promise<void> => {
    const end = io.now + ms;
    for (;;) {
      const next = io.timers.filter((t) => t.at <= end).sort((a, b) => a.at - b.at)[0];
      if (next === undefined) break;
      io.now = next.at;
      io.clearTimer(next.id);
      next.fn();
      await flush();
    }
    io.now = end;
  };
  return { h, io, hub, said, pass };
}

describe('键盘一路', () => {
  it('弹出起引擎，收起 15 秒后停', async () => {
    const { h, hub, pass } = setup();
    hub.keyboardShown();
    await flush();
    expect(h.log).toEqual(['listen', 'start']);
    hub.keyboardHidden();
    await pass(14000);
    expect(h.log).not.toContain('stop');
    await pass(2000);
    expect(h.log).toEqual(['listen', 'start', 'stop']);
  });

  it('从没设过同步：不建句柄、不查网络', async () => {
    const { h, io, hub } = setup((_h, p) => (p.settings = false));
    hub.keyboardShown();
    await flush();
    expect(h.log).toEqual([]);
    expect(io.watching).toBe(0);
  });

  it('没有局域网不起；连上后起，断开立即停', async () => {
    const { h, io, hub } = setup((_h, p) => (p.net = ClipNet.NO_LAN));
    hub.keyboardShown();
    await flush();
    expect(h.log).toEqual([]);
    io.onNet!(ClipNet.LAN);
    await flush();
    expect(h.log).toEqual(['listen', 'start']);
    io.onNet!(ClipNet.NO_LAN);
    await flush();
    expect(h.log).toEqual(['listen', 'start', 'stop']);
  });

  it('查网络期间键盘收起就不起', async () => {
    const { h, hub } = setup();
    hub.keyboardShown();
    hub.keyboardHidden();
    await flush();
    expect(h.log).toEqual([]);
  });

  it('设备互联关掉后再弹出：停引擎、清同步来的条目', async () => {
    const { h, hub, said } = setup();
    hub.keyboardShown();
    await flush();
    h.enabled = false;
    hub.keyboardShown();
    await flush();
    expect(h.log).toEqual(['listen', 'start', 'stop']);
    expect(said).toEqual(['disabled']);
  });

  it('输入法退出时停掉，之后的事件不理', async () => {
    const { h, io, hub, said } = setup();
    hub.keyboardShown();
    await flush();
    hub.destroy();
    await flush();
    expect(h.log).toContain('stop');
    expect(io.timers).toEqual([]);
    h.listener!(ev(CLIP_RECEIVED, { text: 'a' }));
    expect(said).toEqual([]);
  });
});

describe('互传记录页', () => {
  it('取列表即开着，停止来取后自动收', async () => {
    const { h, hub, pass } = setup();
    const l = (await hub.call('transfers', {}, '')) as TransferList;
    expect(l.items).toEqual([]);
    await flush();
    expect(h.log).toContain('share+');
    for (let i = 0; i < 20; i++) {
      await pass(1000);
      await hub.call('transfers', {}, '');
    }
    expect(h.log).not.toContain('share-');
    await pass(LINK_LEASE_MS + 1);
    expect(h.log).toContain('share-');
  });

  it('互联没开时说明原因、不起；打开后下次来取就起', async () => {
    const { h, hub } = setup((f) => (f.enabled = false));
    const l = (await hub.call('transfers', {}, '')) as TransferList;
    expect(l.reason).toBe(ShareReason.SyncClipDisabled);
    await flush();
    expect(h.log).toEqual([]);
    h.enabled = true;
    await hub.call('transfers', {}, '');
    await flush();
    expect(h.log).toContain('share+');
  });

  it('待确认：发通知、保着引擎；接受与拒绝的结果带回', async () => {
    const { h, io, hub, pass } = setup();
    hub.keyboardShown();
    await flush();
    h.listener!(ev(CLIP_TRANSFER_PENDING, { id: 't', from: '书房', name: 'a.zip', size: 9, expiresAtMs: io.now + 60000 }));
    await flush();
    expect(io.notified).toEqual(['pending t']);
    hub.keyboardHidden();
    await pass(20000);
    expect(h.log).toContain('share+');
    expect(h.log).not.toContain('share-');
    expect(await hub.call('accept', { id: 't' }, '')).toBeNull();
    expect(await hub.call('reject', { id: 't' }, '')).toBe('已过期');
    h.listener!(ev(CLIP_TRANSFER_STATE, { id: 't', code: TransferState.REJECTED, name: 'a.zip', size: 9, from: '书房' }));
    await flush();
    expect(io.notified).toContain('-pending t');
    expect(h.log).toContain('share-');
  });

  it('核心一直没报结局：定时兜底收掉，不再占着引擎', async () => {
    const { h, io, hub, pass } = setup();
    hub.keyboardShown();
    await flush();
    h.listener!(ev(CLIP_TRANSFER_PENDING, { id: 't', name: 'a', expiresAtMs: io.now + 1000 }));
    hub.keyboardHidden();
    await pass(200000);
    expect(hub.board.holdsEngine()).toBe(false);
    expect(h.log).toContain('share-');
  });

  it('通知发不出去时改在键盘上说', async () => {
    const { h, said, hub, io } = setup((_h, p) => (p.notify = false));
    hub.keyboardShown();
    await flush();
    h.listener!(ev(CLIP_TRANSFER_PENDING, { id: 't', from: '书房', name: 'a.zip', size: 9, expiresAtMs: io.now + 9 }));
    await flush();
    expect(said[0]).toContain('书房 要发送 a.zip');
  });
});

describe('收到的文件', () => {
  const done = (id: string, file: string): LinkEvent =>
    ev(CLIP_TRANSFER_DONE, { id, from: '书房', name: 'a.png', size: 3, code: 1, text: '/recv/' + file });

  it('登记落盘，进程重启后还在；保存后删掉私有的那份并可打开', async () => {
    const first = setup((_h, p) => p.files.add('/recv/f1'));
    first.hub.keyboardShown();
    await flush();
    first.h.listener!(done('t', 'f1'));
    await flush();
    expect(first.io.notified).toContain('received t');
    const again = setup((_h, p) => {
      p.files.add('/recv/f1');
      p.saved = first.io.saved;
    });
    const l = (await again.hub.call('transfers', {}, '')) as TransferList;
    expect(l.received.map((r) => [r.id, r.name, r.mime, r.file])).toEqual([['t', 'a.png', 'image/png', 'f1']]);
    expect(again.hub.pendingFiles()).toEqual(['f1']);
    await again.hub.call('saved', { id: 't', uri: 'file://x/a.png' }, '');
    expect(again.io.removed).toEqual(['/recv/f1']);
    expect(JSON.parse(again.io.saved!)).toEqual([]);
  });

  it('不在接收目录里的不认；文件已没了的登记丢掉；登记坏了当没有', async () => {
    const { h, hub, io } = setup((_h, p) => {
      p.files.add('/etc/x');
      p.saved = '[{"id":"g","name":"n","file":"gone"},{"id":"b","name":"n","file":"../b"}]';
    });
    expect(hub.pendingFiles()).toEqual([]);
    hub.keyboardShown();
    await flush();
    h.listener!(ev(CLIP_TRANSFER_DONE, { id: 't', name: 'x', text: '/etc/x' }));
    expect(hub.pendingFiles()).toEqual([]);
    expect(io.notified).toEqual([]);
    expect(setup((_h, p) => (p.saved = '{坏')).hub.pendingFiles()).toEqual([]);
  });

  it('短文本已写进剪贴板：只提示，不登记', async () => {
    const { h, hub, said } = setup();
    hub.keyboardShown();
    await flush();
    h.listener!(ev(CLIP_TRANSFER_DONE, { id: 't', flag: true, code: 2 }));
    expect(said).toEqual(['已收到文本，已放入剪贴板']);
    expect(hub.pendingFiles()).toEqual([]);
  });
});

describe('发送到', () => {
  it('会话不在时不收，文件留着重发；会话在时发完删暂存、记一条', async () => {
    const { h, io, hub } = setup();
    const args = { key: 'k', peer: '书房', name: 'a.zip', size: 9 };
    expect(await hub.call('sendFile', args, '/tmp/x')).toBeNull();
    expect(io.removed).toEqual([]);
    await hub.call('shareStart', {}, '');
    await flush();
    expect(await hub.call('shareReady', {}, '')).toBe(true);
    expect(((await hub.call('peers', {}, '')) as SharePeer[]).length).toBe(1);
    expect(await hub.call('sendFile', args, '/tmp/x')).toEqual({ id: 'out1', result: OK });
    expect(io.removed).toEqual(['/tmp/x']);
    expect(h.log).toContain('file k /tmp/x a.zip');
    expect(((await hub.call('transfer', { id: 'out1' }, '')) as TransferItem).peer).toBe('书房');
  });

  it('发成功后页面关了，等对方取完才停', async () => {
    const { h, hub, pass } = setup();
    await hub.call('shareStart', {}, '');
    await flush();
    h.pending = 1;
    await hub.call('sendText', { key: 'k', text: '你好' }, '');
    await hub.call('shareEnd', {}, '');
    await pass(5000);
    expect(h.log).not.toContain('share-');
    h.pending = 0;
    await pass(4000);
    expect(h.log).toContain('share-');
  });

  it('参数不对与未知方法报错', async () => {
    const { hub } = setup();
    expect(() => hub.call('sendText', { key: 'k' }, '')).toThrow(RpcError);
    await expect(hub.call('nope', {}, '')).rejects.toBeInstanceOf(RpcError);
  });
});

describe('剪贴板', () => {
  it('收到、写入、图片各到各处；写失败如实应答', async () => {
    const { h, hub, said } = setup();
    hub.keyboardShown();
    await flush();
    h.listener!(ev(CLIP_RECEIVED, { id: '1', from: '书房', text: '甲' }));
    h.listener!(ev(CLIP_IMAGE_OFFERED, { id: 'i' }));
    h.listener!(ev(CLIP_WRITE_TEXT, { ask: 7, text: '甲' }));
    h.listener!(ev(CLIP_WRITE_TEXT, { ask: 8, text: 'bad' }));
    await flush();
    expect(said).toEqual(['clip 书房 甲', 'image i']);
    expect(h.log).toContain('reply 7 true');
    expect(h.log).toContain('reply 8 false');
    hub.onLocalCopy('乙', false);
    expect(h.log).toContain('copy 乙 false');
    expect(await hub.fetchImage('gone')).toBe('来源设备不在线');
    expect(await hub.fetchImage('i')).toBeNull();
  });

  it('没有句柄时本机复制与取图都不报错', async () => {
    const { h, hub } = setup();
    hub.onLocalCopy('乙', false);
    expect(h.log).toEqual([]);
    expect(await hub.fetchImage('i')).toBe('剪贴板同步没有运行');
  });
});
