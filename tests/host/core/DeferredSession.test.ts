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
    s.setKeypad(true);
    s.focusGained(); // 未就绪：丢弃
    await ready();
    expect(log).toEqual([
      'setLearningSuspended(true)', 'setAutoSpace(false)', 'setTouchQuickTrigger(true)', 'setKeypad(true)',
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
      setLearningSuspended() {}, setAutoSpace() {}, setTouchQuickTrigger() {}, setKeypad() {},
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
});
