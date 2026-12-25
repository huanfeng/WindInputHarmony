// DeferredSession 语义（安卓 core/DeferredSession.kt 没有单测，这里按其注释与实现逐条立用例）
import { describe, expect, it, vi } from 'vitest';
import {
  BypassReason, CMD_RELOAD_CONFIG, CMD_SELECT_SCHEMA, CMD_TOGGLE_PUNCT, DeferredSession, DeferredSessionHooks,
} from '../../../entry/src/main/ets/core/DeferredSession';

type Rec = string[];

function emptyResult(): any {
  return { consumed: true, ops: [], modeChanged: false };
}

/** 假核心：记录调用顺序；runCommandAsync 的完成时机由测试控制 */
function fakeCore(log: Rec) {
  const gates: Array<() => void> = [];
  const core: any = new Proxy({}, {
    get(_t, name: string) {
      if (name === 'then') return undefined; // 别被当成 thenable
      if (name === 'runCommandAsync') {
        return (cmd: any) => {
          log.push('async:' + cmd.kind);
          return new Promise<boolean>((resolve) => gates.push(() => resolve(true)));
        };
      }
      if (name === 'schemas') return () => { log.push('schemas'); return [{ id: 'wubi86' }]; };
      if (name === 'separatorKey') return () => "'";
      if (name === 'candidates' || name === 'candidatesWithComments') {
        return (o: number, l: number) => { log.push(name); return { items: ['a'], offset: o, total: 1 }; };
      }
      return (...args: unknown[]) => {
        log.push(name + (args.length ? '(' + args.map((a) => JSON.stringify(a)).join(',') + ')' : ''));
        return emptyResult();
      };
    },
  });
  return { core, release: () => gates.shift()!() };
}

function setup() {
  const log: Rec = [];
  const { core, release } = fakeCore(log);
  let resolveCreate!: (c: any) => void;
  const hooks: DeferredSessionHooks = {
    create: () => new Promise((r) => { resolveCreate = r; }),
    onReady: vi.fn(),
    onBusyChanged: vi.fn(),
    onBypass: vi.fn(),
    deliver: vi.fn(),
    onError: vi.fn(),
  };
  const s = new DeferredSession(hooks);
  return { s, hooks, log, core, release, ready: async () => { s.start(); resolveCreate(core); await flush(); } };
}

const flush = () => new Promise((r) => setTimeout(r, 0));
const key = { kind: 0, ch: 'a', shifted: false };

describe('DeferredSession', () => {
  it('未就绪时按键交还宿主并记一笔，查询给空值', () => {
    const { s, hooks } = setup();
    expect(s.press(key, 0)).toBeNull();
    expect(hooks.onBypass).toHaveBeenCalledWith(BypassReason.NOT_READY);
    expect(s.candidateWindow(0, 24)).toBeNull();
    expect(s.schemas()).toEqual([]);
    expect(s.separatorKey()).toBeNull();
    expect(s.ready).toBe(false);
  });

  it('未就绪时记下的开关在就绪时补设，其余调用丢弃', async () => {
    const { s, log, ready, hooks } = setup();
    s.setLearningSuspended(true);
    s.setAutoSpace(false);
    s.setTouchQuickTrigger(true);
    s.setTouchKeyBindings(',=select:2');
    s.setKeypad(true);
    s.focusGained(); // 未就绪：丢弃
    await ready();
    expect(log).toEqual([
      'setLearningSuspended(true)', 'setAutoSpace(false)', 'setTouchQuickTrigger(true)',
      'setTouchKeyBindings(",=select:2")', 'setKeypad(true)', 'setKeyGeometry([])',
    ]);
    expect(hooks.onReady).toHaveBeenCalledTimes(1);
    expect(s.ready).toBe(true);
  });

  it('start 幂等', async () => {
    const { s, hooks, ready } = setup();
    await ready();
    s.start();
    await flush();
    expect(hooks.onReady).toHaveBeenCalledTimes(1);
  });

  it('切方案入队到工作线程：忙时按键交还宿主、查询给空、schemas 给缓存', async () => {
    const { s, hooks, log, ready, release } = setup();
    await ready();
    expect(s.schemas()).toEqual([{ id: 'wubi86' }]); // 建立缓存
    s.runCommand({ kind: CMD_SELECT_SCHEMA, index: 1, id: '' });
    await flush();
    expect(s.busy).toBe(true);
    expect(hooks.onBusyChanged).toHaveBeenLastCalledWith(true);
    expect(log).toContain('async:' + CMD_SELECT_SCHEMA);
    expect(s.press(key, 0)).toBeNull();
    expect(hooks.onBypass).toHaveBeenLastCalledWith(BypassReason.BUSY);
    expect(s.candidateWindow(0, 24)).toBeNull();
    const n = log.filter((x) => x === 'schemas').length;
    expect(s.schemas()).toEqual([{ id: 'wubi86' }]);
    expect(log.filter((x) => x === 'schemas').length).toBe(n); // 忙时不碰核心
    release();
    await flush();
    await flush();
    expect(s.busy).toBe(false);
    expect(hooks.onBusyChanged).toHaveBeenLastCalledWith(false);
  });

  it('忙时不取返回值的调用排队，按提交顺序在命令之后执行', async () => {
    const { s, log, ready, release } = setup();
    await ready();
    log.length = 0;
    s.runCommand({ kind: CMD_RELOAD_CONFIG, index: 0, id: '' });
    s.focusGained();
    s.setPrecedingText('你好');
    await flush();
    expect(log).toEqual(['async:' + CMD_RELOAD_CONFIG]);
    release();
    await flush();
    await flush();
    expect(log).toEqual(['async:' + CMD_RELOAD_CONFIG, 'focusGained', 'setPrecedingText("你好")']);
  });

  it('两条重命令串行：第二条在第一条完成后才开始，全部做完才报不忙', async () => {
    const { s, hooks, log, ready, release } = setup();
    await ready();
    log.length = 0;
    s.runCommand({ kind: CMD_SELECT_SCHEMA, index: 1, id: '' });
    s.runCommand({ kind: CMD_SELECT_SCHEMA, index: 2, id: '' });
    await flush();
    expect(log.filter((x) => x.startsWith('async')).length).toBe(1);
    release();
    await flush();
    await flush();
    expect(log.filter((x) => x.startsWith('async')).length).toBe(2);
    expect(s.busy).toBe(true);
    release();
    await flush();
    await flush();
    expect(s.busy).toBe(false);
    expect((hooks.onBusyChanged as any).mock.calls).toEqual([[true], [false]]);
  });

  it('不现编词库的命令（中英标点）不忙时直接同步执行', async () => {
    const { s, log, ready } = setup();
    await ready();
    log.length = 0;
    s.runCommand({ kind: CMD_TOGGLE_PUNCT, index: 0, id: '' });
    expect(log).toEqual(['runCommand({"kind":2,"index":0,"id":""})']);
    expect(s.busy).toBe(false);
  });

  it('reset 与 setKeypad 回的编辑指令经 deliver 派发', async () => {
    const { s, hooks, ready } = setup();
    await ready();
    s.reset();
    s.setKeypad(false);
    expect(hooks.deliver).toHaveBeenCalledTimes(2);
  });

  it('候选是否带注释决定走哪个接口', async () => {
    const { s, log, ready } = setup();
    await ready();
    s.candidateComments = true;
    s.candidateWindow(0, 24);
    s.candidateComments = false;
    s.candidateWindow(0, 24);
    expect(log.slice(-2)).toEqual(['candidatesWithComments', 'candidates']);
    s.pageCandidates();
    expect(log.slice(-1)).toEqual(['pageCandidates(false)']);
  });

  it('鼠标翻页转给核心；核心没好时不调', async () => {
    const { s, log, ready } = setup();
    s.pageClick(true);
    expect(log).not.toContain('pageClick(true)');
    await ready();
    s.pageClick(true);
    s.pageClick(false);
    expect(log.slice(-2)).toEqual(['pageClick(true)', 'pageClick(false)']);
  });

  it('构造失败：报错、保持直输', async () => {
    const hooks: DeferredSessionHooks = {
      create: () => Promise.reject(new Error('boom')),
      onReady: vi.fn(), onBusyChanged: vi.fn(), onBypass: vi.fn(), deliver: vi.fn(), onError: vi.fn(),
    };
    const s = new DeferredSession(hooks);
    s.start();
    await flush();
    expect(hooks.onError).toHaveBeenCalled();
    expect(s.ready).toBe(false);
    expect(s.press(key, 0)).toBeNull();
  });

  it('后台命令失败不打断队列', async () => {
    const log: Rec = [];
    const core: any = {
      runCommandAsync: () => Promise.reject(new Error('编译失败')),
      focusGained: () => log.push('focusGained'),
      setLearningSuspended() {}, setAutoSpace() {}, setTouchQuickTrigger() {}, setTouchKeyBindings() {}, setKeypad() {},
      setKeyGeometry() {},
    };
    const hooks: DeferredSessionHooks = {
      create: () => Promise.resolve(core),
      onReady: vi.fn(), onBusyChanged: vi.fn(), onBypass: vi.fn(), deliver: vi.fn(), onError: vi.fn(),
    };
    const s = new DeferredSession(hooks);
    s.start();
    await flush();
    s.runCommand({ kind: CMD_SELECT_SCHEMA, index: 0, id: '' });
    s.focusGained();
    await flush();
    await flush();
    await flush();
    expect(hooks.onError).toHaveBeenCalled();
    expect(log).toEqual(['focusGained']);
    expect(s.busy).toBe(false);
  });
  // ── 设置页经 RPC 的调用（submit / whenReady）──────────────────────

  it('whenReady：就绪前挂起、就绪后 resolve；已就绪立即 resolve', async () => {
    const { s, ready } = setup();
    let done = false;
    s.whenReady().then(() => { done = true; });
    await flush();
    expect(done).toBe(false);
    await ready();
    expect(done).toBe(true);
    await expect(s.whenReady()).resolves.toBeUndefined();
  });

  it('whenReady：构造失败时以该错误 reject', async () => {
    const hooks: DeferredSessionHooks = {
      create: () => Promise.reject(new Error('boom')),
      onReady: vi.fn(), onBusyChanged: vi.fn(), onBypass: vi.fn(), deliver: vi.fn(), onError: vi.fn(),
    };
    const s = new DeferredSession(hooks);
    const p = s.whenReady();
    s.start();
    await expect(p).rejects.toThrow('boom');
    await expect(s.whenReady()).rejects.toThrow('boom');
  });

  it('submit：未就绪 reject；不忙时同步执行并交回结果与异常', async () => {
    const { s, ready, hooks } = setup();
    await expect(s.submit('x', () => 1, false)).rejects.toThrow('核心未就绪');
    await ready();
    await expect(s.submit('x', (c: any) => { c.phrases(); return 42; }, false)).resolves.toBe(42);
    await expect(s.submit('x', () => { throw new Error('拒绝'); }, false)).rejects.toThrow('拒绝');
    expect(hooks.onBusyChanged).not.toHaveBeenCalled();
  });

  it('submit：忙时排到重命令之后（保序），heavy 期间算忙、做完报不忙', async () => {
    const { s, ready, log, release, hooks } = setup();
    await ready();
    log.length = 0;
    s.runCommand({ kind: CMD_SELECT_SCHEMA, index: 1, id: '' });
    const p = s.submit('q', (c: any) => { c.phrases(); return 'ok'; }, false);
    await flush();
    expect(log).toEqual(['async:1']);
    release();
    await expect(p).resolves.toBe('ok');
    expect(log).toEqual(['async:1', 'phrases']);
    const h = s.submit('reload', (c: any) => c.runCommandAsync({ kind: CMD_RELOAD_CONFIG }), true);
    expect(s.busy).toBe(true);
    await flush();
    release();
    await expect(h).resolves.toBe(true);
    await flush();
    expect(s.busy).toBe(false);
    expect(hooks.onBusyChanged).toHaveBeenLastCalledWith(false);
  });

  it('键位：未就绪时先记下，就绪后补报；之后改了直接报', async () => {
    const { s, ready, log } = setup();
    s.setKeyGeometry([{ ch: 'g', cx: 10, cy: 20, w: 30, h: 40 }]);
    await ready();
    expect(log).toContain('setKeyGeometry([{"ch":"g","cx":10,"cy":20,"w":30,"h":40}])');
    log.length = 0;
    s.setKeyGeometry([]);
    expect(log).toEqual(['setKeyGeometry([])']);
  });

  it('落点：只归紧接着的那一次触摸编码键，用过即作废', async () => {
    const { s, ready, log } = setup();
    await ready();
    log.length = 0;
    s.noteTouch(12, 34, true);
    s.press(key, 0);
    s.press(key, 0);
    expect(log).toEqual(['pressAt({"kind":0,"ch":"a","shifted":false},0,12,34)', 'press({"kind":0,"ch":"a","shifted":false},0)']);
    log.length = 0;
    // 大写、空格、物理键盘、九宫格分词键都不带落点；九宫格数字键带
    const cases: Array<[any, number, string]> = [
      [{ kind: 0, ch: 'a', shifted: true }, 0, 'press'],
      [{ kind: 1, ch: '', shifted: false }, 0, 'press'],
      [key, 1, 'press'],
      [{ kind: 4, ch: "'", shifted: false }, 0, 'press'],
      [{ kind: 4, ch: '5', shifted: false }, 0, 'pressAt'],
    ];
    for (const [k, source, want] of cases) {
      s.noteTouch(1, 2, true);
      s.press(k, source);
      expect(log.pop()!.split('(')[0]).toBe(want);
    }
    // 作废的落点不用
    s.noteTouch(1, 2, true);
    s.noteTouch(0, 0, false);
    s.press(key, 0);
    expect(log.pop()!.split('(')[0]).toBe('press');
  });

  it('submit：排队的调用失败只 reject 自己，不打断队列', async () => {
    const { s, ready, log, release } = setup();
    await ready();
    log.length = 0;
    s.runCommand({ kind: CMD_SELECT_SCHEMA, index: 1, id: '' });
    const bad = s.submit('bad', () => { throw new Error('x'); }, false);
    const good = s.submit('good', (c: any) => { c.phrases(); return 1; }, false);
    await flush();
    release();
    await expect(bad).rejects.toThrow('x');
    await expect(good).resolves.toBe(1);
    expect(log).toEqual(['async:1', 'phrases']);
  });
});
