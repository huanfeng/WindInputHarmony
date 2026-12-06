// SyncRpc：输入法进程里的同步句柄与 sync.* 分派（安卓无对应测试：安卓设置页同进程直接调 SyncHub 的句柄，
// 键盘弹出时的 SyncHub.syncIfDue 也没有单测）。这里测分派、参数校验、句柄只建一次、错误原样带回、键盘弹出的闸门。
import { describe, expect, it } from 'vitest';
import { SyncHandleLike, SyncRpcHost } from '../../../entry/src/main/ets/ipc/SyncRpc';
import { RpcDispatcher, ImeStatus, RpcHost, RpcFileSystem } from '../../../entry/src/main/ets/ipc/RpcMethods';
import { RpcError } from '../../../entry/src/main/ets/ipc/RpcProtocol';

class FakeSync implements SyncHandleLike {
  log: string[] = [];
  settings = '{"settings":{"interval_secs":900}}';
  due = true;
  stopped = 0;
  pending: Array<(v: string) => void> = [];
  hold = false;

  getSettings(): string {
    this.log.push('getSettings');
    return this.settings;
  }
  setSettings(json: string): string {
    this.log.push('setSettings ' + json);
    if (json === 'bad') throw new Error('同步设置不合法');
    return '{"ok":true}';
  }
  status(): string {
    this.log.push('status');
    return '{"phase":"idle"}';
  }
  commandAsync(op: string, args: string): Promise<string> {
    this.log.push('command ' + op + ' ' + args);
    if (op === 'boom') return Promise.reject(new Error('同步线程没有响应'));
    if (this.hold) return new Promise<string>((r) => this.pending.push(r));
    return Promise.resolve('{"op":"' + op + '"}');
  }
  syncIfDue(secs: number): boolean {
    this.log.push('syncIfDue ' + secs);
    return this.due;
  }
  shutdown(): void {
    this.stopped++;
  }
}

function host(fake: FakeSync, delayMs = 0) {
  let made = 0;
  const h = new SyncRpcHost(() => {
    made++;
    return new Promise<SyncHandleLike>((r) => setTimeout(() => r(fake), delayMs));
  });
  return { h, made: () => made };
}

describe('sync.* 分派', () => {
  it('五个方法落到句柄上', async () => {
    const f = new FakeSync();
    const { h } = host(f);
    expect(await h.call('getSettings', [])).toBe(f.settings);
    expect(await h.call('setSettings', ['{}'])).toBe('{"ok":true}');
    expect(await h.call('status', [])).toBe('{"phase":"idle"}');
    expect(await h.call('command', ['list_devices', ''])).toBe('{"op":"list_devices"}');
    expect(await h.call('syncIfDue', [60])).toBe(true);
    expect(f.log).toEqual(['getSettings', 'setSettings {}', 'status', 'command list_devices ', 'syncIfDue 60']);
  });

  it('并发的第一次调用只建一个句柄', async () => {
    const f = new FakeSync();
    const { h, made } = host(f, 5);
    await Promise.all([h.call('status', []), h.call('getSettings', []), h.call('status', [])]);
    await h.call('status', []);
    expect(made()).toBe(1);
  });

  it('参数不对：bad_args，且不建句柄', async () => {
    const f = new FakeSync();
    const { h, made } = host(f);
    await expect(h.call('setSettings', [1])).rejects.toMatchObject({ code: 'bad_args' });
    await expect(h.call('command', ['x'])).rejects.toMatchObject({ code: 'bad_args' });
    await expect(h.call('syncIfDue', ['60'])).rejects.toMatchObject({ code: 'bad_args' });
    expect(made()).toBe(0);
  });

  it('未知方法：no_method', async () => {
    const { h } = host(new FakeSync());
    await expect(h.call('nope', [])).rejects.toMatchObject({ code: 'no_method' });
  });

  it('句柄抛的中文原因原样带回（failed）', async () => {
    const { h } = host(new FakeSync());
    await expect(h.call('setSettings', ['bad'])).rejects.toMatchObject({ code: 'failed', message: '同步设置不合法' });
    await expect(h.call('command', ['boom', '{}'])).rejects.toMatchObject({ code: 'failed', message: '同步线程没有响应' });
  });

  it('建句柄失败（核心未就绪）：错误码原样带回，下次重试', async () => {
    const f = new FakeSync();
    let fail = true;
    const h = new SyncRpcHost(() => (fail ? Promise.reject(new RpcError('not_ready', '准备中')) : Promise.resolve(f)));
    await expect(h.call('status', [])).rejects.toMatchObject({ code: 'not_ready' });
    fail = false;
    expect(await h.call('status', [])).toBe('{"phase":"idle"}');
  });

  it('命令在途时别的调用照常（command 不占住宿主）', async () => {
    const f = new FakeSync();
    f.hold = true;
    const { h } = host(f);
    const slow = h.call('command', ['login_start', '{}']);
    expect(await h.call('status', [])).toBe('{"phase":"idle"}');
    await Promise.resolve();
    f.pending[0]('{"id":1}');
    expect(await slow).toBe('{"id":1}');
  });

  it('退出后停同步线程（幂等），之后的调用回 unavailable', async () => {
    const f = new FakeSync();
    const { h } = host(f);
    await h.call('status', []);
    h.shutdown();
    h.shutdown();
    expect(f.stopped).toBe(1);
    await expect(h.call('status', [])).rejects.toMatchObject({ code: 'unavailable' });
  });
});

describe('键盘弹出时的 syncIfDue', () => {
  it('从没配置过（无句柄、无设置文件）：不建句柄', async () => {
    const f = new FakeSync();
    const { h, made } = host(f);
    expect(await h.kick(() => false)).toBeNull();
    expect(made()).toBe(0);
  });

  it('有设置文件：按设置里的间隔（秒）交给句柄', async () => {
    const f = new FakeSync();
    f.settings = '{"settings":{"interval_secs":1800}}';
    const { h } = host(f);
    expect(await h.kick(() => true)).toBe(true);
    expect(f.log[f.log.length - 1]).toMatch(/^syncIfDue \d+$/);
  });

  it('已有句柄：不再查设置文件', async () => {
    const f = new FakeSync();
    const { h } = host(f);
    await h.call('status', []);
    let asked = false;
    expect(await h.kick(() => {
      asked = true;
      return false;
    })).toBe(true);
    expect(asked).toBe(false);
  });

  it('上一次还没返回：略过本次', async () => {
    const f = new FakeSync();
    const { h } = host(f, 5);
    const first = h.kick(() => true);
    expect(await h.kick(() => true)).toBeNull();
    expect(await first).toBe(true);
    expect(await h.kick(() => true)).toBe(true);
  });

  it('建句柄失败不抛（同步失败不能影响输入）', async () => {
    const h = new SyncRpcHost(() => Promise.reject(new Error('核心坏了')));
    expect(await h.kick(() => true)).toBeNull();
  });
});

describe('经 RpcDispatcher 的 sync.*', () => {
  it('结果按 JSON 文本回（字符串回执是 JSON 字符串）', async () => {
    const f = new FakeSync();
    const { h } = host(f);
    const rpcHost = {
      syncCall: (op: string, args: Object[]) => h.call(op, args),
      status: () => new ImeStatus(1, true, false, 0, 0, 0, false),
    } as unknown as RpcHost;
    const d = new RpcDispatcher(rpcHost, {} as RpcFileSystem);
    expect(JSON.parse(await d.handle('sync.status', '[]'))).toBe('{"phase":"idle"}');
    expect(JSON.parse(await d.handle('sync.syncIfDue', '[0]'))).toBe(true);
    await expect(d.handle('sync.command', '{}')).rejects.toMatchObject({ code: 'bad_args' });
  });
});
