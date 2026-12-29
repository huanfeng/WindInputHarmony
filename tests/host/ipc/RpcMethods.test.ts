// RpcMethods：核心白名单分派、文件根与路径校验、乐观并发（安卓无对应：安卓设置页同进程直调）
import { describe, expect, it, vi } from 'vitest';
import {
  callCore, FileEntry, FileStat, ImeStatus, RpcDispatcher, RpcFileSystem, RpcHost, safeRelPath,
} from '../../../entry/src/main/ets/ipc/RpcMethods';
import { RpcError } from '../../../entry/src/main/ets/ipc/RpcProtocol';

/** 假核心：记录调用，按方法名回固定值 */
function fakeCore(log: string[]): any {
  return new Proxy({}, {
    get(_t, name: string) {
      if (name === 'then') return undefined;
      return (...args: unknown[]) => {
        log.push(name + JSON.stringify(args));
        if (name === 'installedSchemas') return [{ id: 'pinyin', enabled: true }];
        if (name === 'configSnapshot') return '[input]\na = 1\n';
        if (name === 'configSet' && args[0] === 'bad') throw new Error('值不合法');
        return undefined;
      };
    },
  });
}

class MemFs implements RpcFileSystem {
  files = new Map<string, { text: string; mtime: number }>();
  clock = 100;

  stat(path: string): FileStat {
    const f = this.files.get(path);
    if (f) return new FileStat(true, false, f.text.length, f.mtime);
    const isDir = [...this.files.keys()].some((k) => k.startsWith(path + '/'));
    return new FileStat(isDir, isDir, 0, 0);
  }
  readText(path: string): string {
    return this.files.get(path)!.text;
  }
  writeText(path: string, text: string): void {
    this.files.set(path, { text, mtime: ++this.clock });
  }
  readBase64(path: string, offset: number, length: number): string {
    return Buffer.from(this.files.get(path)!.text).subarray(offset, offset + length).toString('base64');
  }
  writeBase64(path: string, b64: string, append: boolean): void {
    const prev = append && this.files.has(path) ? this.files.get(path)!.text : '';
    this.files.set(path, { text: prev + Buffer.from(b64, 'base64').toString(), mtime: ++this.clock });
  }
  list(dir: string): FileEntry[] {
    return [...this.files.keys()].filter((k) => k.startsWith(dir + '/'))
      .map((k) => new FileEntry(k.substring(dir.length + 1), false, 0, 0));
  }
  remove(path: string): boolean {
    return this.files.delete(path);
  }
}

function setup(ready = true) {
  const log: string[] = [];
  const core = fakeCore(log);
  const roots: Record<string, string> = {
    user: '/f/user', mobile: '/f/user/mobile', local: '/f/local', data: '/f/data', tmp: '/f/rpc-tmp',
  };
  const host: RpcHost = {
    rootPath: (r) => roots[r] ?? null,
    whenCoreReady: () => (ready ? Promise.resolve() : Promise.reject(new RpcError('not_ready', '准备中'))),
    withCore: vi.fn((_what, work, _heavy) => Promise.resolve(work(core))),
    runCommand: vi.fn(() => Promise.resolve(true)),
    status: () => new ImeStatus(7, true, false, 10, 0, 0, false),
    diagnostics: () => '诊断',
    syncCall: () => Promise.reject(new RpcError('unavailable', '未启用')),
    linkCall: (op, _args, file) => Promise.resolve([op, file]),
  };
  const fs = new MemFs();
  return { log, host, fs, d: new RpcDispatcher(host, fs) };
}

describe('link.*', () => {
  it('发送只收暂存目录里的文件，路径改写成绝对路径', async () => {
    const { d } = setup();
    expect(JSON.parse(await d.handle('link.status', '{}'))).toEqual(['status', '']);
    const send = (root: string, path: string) => d.handle('link.sendFile', JSON.stringify({ root, path }));
    expect(JSON.parse(await send('tmp', 'link-out/a'))).toEqual(['sendFile', '/f/rpc-tmp/link-out/a']);
    for (const [r, p] of [['user', 'link-out/a'], ['tmp', 'b'], ['tmp', 'link-out/../b'], ['group', 'link-out/a']]) {
      await expect(send(r, p)).rejects.toBeInstanceOf(RpcError);
    }
  });
});

describe('callCore 白名单', () => {
  it('按位置参数转给核心，void 回 null', () => {
    const log: string[] = [];
    const core = fakeCore(log);
    expect(callCore(core, 'setSchemaEnabled', ['wubi86', false])).toBeNull();
    expect(log).toEqual(['setSchemaEnabled["wubi86",false]']);
    expect(callCore(core, 'installedSchemas', [])).toEqual([{ id: 'pinyin', enabled: true }]);
  });

  it('参数类型不对报 bad_args', () => {
    const core = fakeCore([]);
    expect(() => callCore(core, 'setSchemaEnabled', ['wubi86', 'no'])).toThrow(/布尔/);
    expect(() => callCore(core, 'setSchemaOrder', [['a', 1]])).toThrow(/字符串数组/);
    expect(() => callCore(core, 'configSet', ['k', null])).toThrow(/对象/);
  });

  it('不开放输入链路的方法', () => {
    const core = fakeCore([]);
    expect(() => callCore(core, 'press', [])).toThrowError(expect.objectContaining({ code: 'no_method' }));
  });
});

describe('RpcDispatcher', () => {
  it('core.* 等就绪后经宿主保序调用', async () => {
    const { d, host, log } = setup();
    expect(await d.handle('core.installedSchemas', '[]')).toBe('[{"id":"pinyin","enabled":true}]');
    expect(await d.handle('core.configSet', '["k",{"kind":0,"b":true}]')).toBe('null');
    expect(log[1]).toBe('configSet["k",{"kind":0,"b":true}]');
    expect(host.withCore).toHaveBeenCalledTimes(2);
  });

  it('核心拒绝写入：错误交回', async () => {
    const { d } = setup();
    await expect(d.handle('core.configSet', '["bad",{"kind":0}]')).rejects.toThrow('值不合法');
  });

  it('核心未就绪：not_ready', async () => {
    const { d } = setup(false);
    await expect(d.handle('core.phrases', '[]')).rejects.toMatchObject({ code: 'not_ready' });
  });

  it('runCommand 走宿主的会话（不经 withCore）', async () => {
    const { d, host } = setup();
    expect(await d.handle('core.runCommand', '[{"kind":5}]')).toBe('true');
    expect(host.runCommand).toHaveBeenCalledWith({ kind: 5, index: 0, id: '' });
    expect(host.withCore).not.toHaveBeenCalled();
  });

  it('方案包路径：tmp 下相对路径改写成绝对路径，越界拒绝', async () => {
    const { d, log } = setup();
    await d.handle('core.schemeImport', '["pkg/a.wpkg",true]');
    expect(log[0]).toBe('schemeImport["/f/rpc-tmp/pkg/a.wpkg",true]');
    await expect(d.handle('core.schemePreview', '["../x"]')).rejects.toMatchObject({ code: 'bad_args' });
  });

  it('参数不是数组 / 对象', async () => {
    const { d } = setup();
    await expect(d.handle('core.phrases', '{}')).rejects.toMatchObject({ code: 'bad_args' });
    await expect(d.handle('file.read', '[]')).rejects.toMatchObject({ code: 'bad_args' });
    await expect(d.handle('nope', '{}')).rejects.toMatchObject({ code: 'no_method' });
  });

  it('ping / echo / diag / sync 未启用', async () => {
    const { d } = setup();
    expect(JSON.parse(await d.handle('rpc.ping', '{}')).pid).toBe(7);
    expect(await d.handle('rpc.echo', '{"data":"清风"}')).toBe('"清风"');
    expect(await d.handle('diag.info', '{}')).toBe('"诊断"');
    await expect(d.handle('sync.status', '[]')).rejects.toMatchObject({ code: 'unavailable' });
  });

  it('文件：写读、列目录、删除；不存在的文件读到 exists=false', async () => {
    const { d, fs } = setup();
    const st = JSON.parse(await d.handle('file.write', '{"root":"mobile","path":"keyboard.toml","text":"a = 1"}'));
    expect(st.exists).toBe(true);
    expect(fs.files.has('/f/user/mobile/keyboard.toml')).toBe(true);
    const r = JSON.parse(await d.handle('file.read', '{"root":"mobile","path":"keyboard.toml"}'));
    expect(r.text).toBe('a = 1');
    expect(r.stat.mtime).toBe(st.mtime);
    const miss = JSON.parse(await d.handle('file.read', '{"root":"mobile","path":"nope.toml"}'));
    expect(miss.stat.exists).toBe(false);
    const ls = JSON.parse(await d.handle('file.list', '{"root":"user","path":"mobile"}'));
    expect(ls.map((e: FileEntry) => e.name)).toEqual(['keyboard.toml']);
    expect(await d.handle('file.delete', '{"root":"mobile","path":"keyboard.toml"}')).toBe('true');
  });

  it('文件：ifMtime 乐观并发——版本对不上报 conflict，0 要求文件不存在', async () => {
    const { d } = setup();
    await expect(d.handle('file.write', '{"root":"mobile","path":"k.toml","text":"x","ifMtime":0}')).resolves.toBeTruthy();
    const cur = JSON.parse(await d.handle('file.stat', '{"root":"mobile","path":"k.toml"}')).mtime;
    await expect(d.handle('file.write', `{"root":"mobile","path":"k.toml","text":"y","ifMtime":${cur - 1}}`))
      .rejects.toMatchObject({ code: 'conflict' });
    await expect(d.handle('file.write', `{"root":"mobile","path":"k.toml","text":"y","ifMtime":${cur}}`))
      .resolves.toBeTruthy();
    await expect(d.handle('file.write', '{"root":"mobile","path":"k.toml","text":"z","ifMtime":0}'))
      .rejects.toMatchObject({ code: 'conflict' });
  });

  it('文件：出厂 data/ 只读、未知根、越界路径拒绝', async () => {
    const { d } = setup();
    await expect(d.handle('file.write', '{"root":"data","path":"config.toml","text":""}'))
      .rejects.toMatchObject({ code: 'bad_args' });
    await expect(d.handle('file.read', '{"root":"etc","path":"x"}')).rejects.toMatchObject({ code: 'bad_args' });
    await expect(d.handle('file.read', '{"root":"user","path":"../x"}')).rejects.toMatchObject({ code: 'bad_args' });
    await expect(d.handle('file.delete', '{"root":"user","path":""}')).rejects.toMatchObject({ code: 'bad_args' });
  });

  it('二进制分段：追加写、按偏移读', async () => {
    const { d } = setup();
    await d.handle('file.writeBytes', `{"root":"tmp","path":"b","base64":"${Buffer.from('abc').toString('base64')}"}`);
    await d.handle('file.writeBytes',
      `{"root":"tmp","path":"b","base64":"${Buffer.from('def').toString('base64')}","append":true}`);
    const part = JSON.parse(await d.handle('file.readBytes', '{"root":"tmp","path":"b","offset":2,"length":3}'));
    expect(Buffer.from(part, 'base64').toString()).toBe('cde');
  });

  it('resolveData：mobile/ 覆盖优先、data/ 兜底', async () => {
    const { d, fs } = setup();
    fs.writeText('/f/data/symbol_pages.toml', '出厂');
    expect(JSON.parse(await d.handle('file.resolveData', '{"path":"symbol_pages.toml"}')))
      .toEqual({ root: 'data', text: '出厂' });
    fs.writeText('/f/user/mobile/symbol_pages.toml', '用户');
    expect(JSON.parse(await d.handle('file.resolveData', '{"path":"symbol_pages.toml"}')))
      .toEqual({ root: 'mobile', text: '用户' });
    expect(JSON.parse(await d.handle('file.resolveData', '{"path":"none.toml"}')).root).toBe('');
  });
});

describe('safeRelPath', () => {
  it('挡住绝对路径、..、空段、反斜杠', () => {
    expect(safeRelPath('')).toBe('');
    expect(safeRelPath('skins/a/skin.toml')).toBe('skins/a/skin.toml');
    for (const bad of ['/etc', 'a/../b', '..', 'a//b', 'a/./b', 'a\\b', 'a/']) {
      expect(() => safeRelPath(bad)).toThrow(RpcError);
    }
  });
});
