// RpcProtocol：分片 / 重组 / 客户端超时与认领 / 服务端应答（安卓无对应：安卓设置页与服务同进程）
import { afterEach, describe, expect, it, vi } from 'vitest';
import {
  AssembleStatus, decodeFrame, encodeFrames, ERR_BAD_ARGS, ERR_FAILED, ERR_TIMEOUT, FRAME_MAX_BYTES, FrameAssembler,
  KIND_REQUEST, KIND_RESPONSE, parseRequest, parseResponse, RpcClientCore, RpcError, RpcRequest, RpcResponse,
  RpcServerCore, sendWithTimeout, splitUtf8, utf8Length,
} from '../../../entry/src/main/ets/ipc/RpcProtocol';

const flush = () => new Promise((r) => setTimeout(r, 0));

afterEach(() => {
  vi.useRealTimers();
});

describe('utf8 切片', () => {
  it('UTF-8 字节数：ASCII 1、汉字 3、代理对 4', () => {
    expect(utf8Length('ab')).toBe(2);
    expect(utf8Length('é')).toBe(2);
    expect(utf8Length('清风')).toBe(6);
    expect(utf8Length('😀')).toBe(4);
  });

  it('按字节上限切，拼回原文；每片不超限', () => {
    const s = '清风abc😀输入法'.repeat(50);
    const parts = splitUtf8(s, 17);
    expect(parts.join('')).toBe(s);
    for (const p of parts) {
      expect(utf8Length(p)).toBeLessThanOrEqual(17);
    }
  });

  it('不切开代理对', () => {
    const s = 'a😀😀😀';
    const parts = splitUtf8(s, 4);
    expect(parts).toEqual(['a', '😀', '😀', '😀']);
  });

  it('空串给一片空串', () => {
    expect(splitUtf8('', 10)).toEqual(['']);
  });
});

describe('帧编解码', () => {
  it('单片消息往返', () => {
    const frames = encodeFrames(KIND_REQUEST, 'n-1', '{"a":"x|y"}');
    expect(frames.length).toBe(1);
    const f = decodeFrame(frames[0])!;
    expect(f.kind).toBe('Q');
    expect(f.id).toBe('n-1');
    expect(f.seq).toBe(0);
    expect(f.total).toBe(1);
    expect(f.payload).toBe('{"a":"x|y"}');
  });

  it('大消息每帧都不超 FRAME_MAX_BYTES（汉字按 3 字节算）', () => {
    const msg = '清'.repeat(100000);
    const frames = encodeFrames(KIND_RESPONSE, 'id', msg);
    expect(frames.length).toBeGreaterThan(4);
    for (const fr of frames) {
      expect(utf8Length(fr)).toBeLessThanOrEqual(FRAME_MAX_BYTES);
    }
  });

  it('被截断的帧（片段长度对不上）判坏', () => {
    const fr = encodeFrames(KIND_REQUEST, 'id', 'x'.repeat(100))[0];
    expect(decodeFrame(fr.substring(0, fr.length - 1))).toBeNull();
  });

  it('格式错误的帧判坏', () => {
    expect(decodeFrame('hello')).toBeNull();
    expect(decodeFrame('W1|Z|id|0|1|0|')).toBeNull();
    expect(decodeFrame('W1|Q|id|1|1|0|')).toBeNull();
    expect(decodeFrame('W1|Q|id|0|0|0|')).toBeNull();
    expect(decodeFrame('W1|Q||0|1|0|')).toBeNull();
    expect(decodeFrame('W1|Q|id|0|1|0|')).not.toBeNull();
  });

  it('id 含分隔符拒绝编码', () => {
    expect(() => encodeFrames(KIND_REQUEST, 'a|b', 'x')).toThrow(RpcError);
  });
});

describe('FrameAssembler', () => {
  const msg = 'abcdefghij'.repeat(30);
  const frames = () => encodeFrames(KIND_REQUEST, 'm1', msg, 140);

  it('乱序到达照样重组', () => {
    const fs = frames();
    expect(fs.length).toBeGreaterThan(3);
    const a = new FrameAssembler();
    const order = fs.map((_, i) => i).reverse();
    let done = '';
    for (const i of order) {
      const r = a.accept(fs[i], 0);
      if (r.status === AssembleStatus.DONE) done = r.message;
    }
    expect(done).toBe(msg);
    expect(a.pendingCount).toBe(0);
  });

  it('重复帧丢弃，完成后的重复帧也丢弃（不重复派发）', () => {
    const fs = frames();
    const a = new FrameAssembler();
    expect(a.accept(fs[0], 0).status).toBe(AssembleStatus.PARTIAL);
    expect(a.accept(fs[0], 0).status).toBe(AssembleStatus.DUPLICATE);
    let last = AssembleStatus.PARTIAL;
    for (let i = 1; i < fs.length; i++) last = a.accept(fs[i], 0).status;
    expect(last).toBe(AssembleStatus.DONE);
    expect(a.accept(fs[1], 0).status).toBe(AssembleStatus.DUPLICATE);
    const single = encodeFrames(KIND_REQUEST, 's', 'x')[0];
    expect(a.accept(single, 0).status).toBe(AssembleStatus.DONE);
    expect(a.accept(single, 0).status).toBe(AssembleStatus.DUPLICATE);
  });

  it('缺片的消息超时清掉', () => {
    const fs = frames();
    const a = new FrameAssembler();
    a.accept(fs[0], 0);
    expect(a.pendingCount).toBe(1);
    expect(a.purge(1000, 30000)).toBe(0);
    expect(a.purge(40000, 30000)).toBe(1);
    expect(a.pendingCount).toBe(0);
  });

  it('同一 id 总片数不一致：整条作废', () => {
    const a = new FrameAssembler();
    a.accept('W1|Q|x|0|3|1|a', 0);
    expect(a.accept('W1|Q|x|1|2|1|b', 0).status).toBe(AssembleStatus.BAD);
    expect(a.pendingCount).toBe(0);
    expect(a.badFrames).toBe(1);
  });

  it('请求与应答同 id 不混', () => {
    const a = new FrameAssembler();
    expect(a.accept('W1|Q|x|0|1|1|a', 0).status).toBe(AssembleStatus.DONE);
    expect(a.accept('W1|A|x|0|1|1|b', 0).status).toBe(AssembleStatus.DONE);
  });
});

describe('消息体', () => {
  it('请求 / 应答 JSON 往返', () => {
    const r = parseRequest(JSON.stringify(new RpcRequest('1', 'core.phrases', '[]')))!;
    expect(r.method).toBe('core.phrases');
    const ok = parseResponse(JSON.stringify(RpcResponse.success('1', '[1]')))!;
    expect(ok.ok).toBe(true);
    expect(ok.resultJson).toBe('[1]');
    const bad = parseResponse(JSON.stringify(RpcResponse.failure('1', 'conflict', '冲突')))!;
    expect(bad.ok).toBe(false);
    expect(bad.error!.code).toBe('conflict');
    expect(parseRequest('{"id":1}')).toBeNull();
    expect(parseResponse('nope')).toBeNull();
  });
});

/** 内存里的一对端点；deliver 控制投递（乱序 / 丢弃 / 重复） */
function pair(opts: { shuffle?: boolean; dropServer?: boolean; dup?: boolean } = {}) {
  let server!: RpcServerCore;
  let client!: RpcClientCore;
  const deliver = (frames: string[], to: (f: string) => void) => {
    let list = frames.slice();
    if (opts.shuffle) list = list.reverse();
    if (opts.dup) list = list.concat(list);
    for (const f of list) to(f);
  };
  const toServer: string[] = [];
  const toClient: string[] = [];
  client = new RpcClientCore(async (f) => {
    toServer.push(f);
  }, 'c');
  const handler = vi.fn(async (method: string, args: string): Promise<string> => {
    if (method === 'echo') return args;
    if (method === 'fail') throw new RpcError('conflict', '改过了');
    if (method === 'boom') throw new Error('炸了');
    return 'null';
  });
  server = new RpcServerCore(async (f) => {
    toClient.push(f);
  }, handler);
  /** 把积压的帧送到对端，直到两边都没有新帧 */
  const pump = async () => {
    for (let round = 0; round < 10; round++) {
      await flush();
      const s = toServer.splice(0);
      if (!opts.dropServer) deliver(s, (f) => server.onFrame(f));
      await flush();
      const c = toClient.splice(0);
      deliver(c, (f) => client.onFrame(f));
      if (s.length === 0 && c.length === 0) break;
    }
  };
  return { client, server, handler, pump, toServer };
}

describe('客户端 + 服务端', () => {
  it('小请求往返', async () => {
    const { client, pump } = pair();
    const p = client.call('echo', '{"a":1}', 1000);
    await pump();
    await expect(p).resolves.toBe('{"a":1}');
    expect(client.pendingCount).toBe(0);
  });

  it('1 MB 汉字往返（多片、乱序、重复投递）', async () => {
    const { client, server, handler, pump } = pair({ shuffle: true, dup: true });
    const data = JSON.stringify('清风'.repeat(512 * 1024));
    const p = client.call('echo', data, 5000);
    await pump();
    await expect(p).resolves.toBe(data);
    expect(handler).toHaveBeenCalledTimes(1);
    expect(server.handled).toBe(1);
  });

  it('并发请求按 id 认领', async () => {
    const { client, pump } = pair({ shuffle: true });
    const ps = [1, 2, 3, 4, 5].map((i) => client.call('echo', String(i), 1000));
    await pump();
    expect(await Promise.all(ps)).toEqual(['1', '2', '3', '4', '5']);
  });

  it('服务端错误码原样带回；普通异常按 failed', async () => {
    const { client, pump } = pair();
    const a = client.call('fail', '{}', 1000).catch((e) => e);
    const b = client.call('boom', '{}', 1000).catch((e) => e);
    await pump();
    expect(await a).toMatchObject({ code: 'conflict', message: '改过了' });
    expect(await b).toMatchObject({ code: ERR_FAILED, message: '炸了' });
  });

  it('服务端不在（请求被丢）：超时报 timeout', async () => {
    vi.useFakeTimers();
    const { client } = pair({ dropServer: true });
    const p = client.call('echo', '1', 1000);
    const caught = p.catch((e) => e);
    await vi.advanceTimersByTimeAsync(999);
    expect(client.pendingCount).toBe(1);
    await vi.advanceTimersByTimeAsync(2);
    const e = await caught;
    expect(e).toBeInstanceOf(RpcError);
    expect(e.code).toBe(ERR_TIMEOUT);
    expect(client.pendingCount).toBe(0);
  });

  it('超时之后到的应答被忽略', async () => {
    vi.useFakeTimers();
    const { client, server, toServer } = pair({ dropServer: true });
    const p = client.call('echo', '1', 10).catch((e) => e.code);
    await vi.advanceTimersByTimeAsync(20);
    expect(await p).toBe(ERR_TIMEOUT);
    // 迟到的应答
    for (const f of encodeFrames(KIND_RESPONSE, 'c-1', JSON.stringify(RpcResponse.success('c-1', '1')))) {
      client.onFrame(f);
    }
    expect(client.pendingCount).toBe(0);
    expect(toServer.length).toBe(1);
    expect(server.handled).toBe(0);
  });

  it('发送失败：reject send_failed', async () => {
    const client = new RpcClientCore(async () => {
      throw new Error('publish 1500');
    }, 'c');
    await expect(client.call('x', '{}', 1000)).rejects.toMatchObject({ code: 'send_failed' });
  });

  it('超大消息（超过最大片数）直接拒绝', async () => {
    const client = new RpcClientCore(async () => {}, 'c');
    await expect(client.call('x', 'a'.repeat(70 * 1024 * 1024), 1000)).rejects.toMatchObject({ code: ERR_BAD_ARGS });
  });

  it('failAll 让全部未决调用失败', async () => {
    const client = new RpcClientCore(async () => {}, 'c');
    const p = client.call('x', '{}', 100000);
    await flush();
    client.failAll('closed', '关闭');
    await expect(p).rejects.toMatchObject({ code: 'closed' });
  });
});

describe('sendWithTimeout', () => {
  it('publish 一直不回调：超时报 send_failed，不把发送队列堵死', async () => {
    vi.useFakeTimers();
    const p = sendWithTimeout(new Promise<void>(() => {}), 5000).catch((e) => e.code);
    await vi.advanceTimersByTimeAsync(5001);
    expect(await p).toBe('send_failed');
  });

  it('按时完成照常 resolve', async () => {
    await expect(sendWithTimeout(Promise.resolve(), 5000)).resolves.toBeUndefined();
  });
});
