// 移植自安卓 app/src/test/.../core/CoreGuardTest.kt（用例一一对应）
import { beforeEach, describe, expect, it } from 'vitest';
import { CoreFatalError, CoreGuard } from '../../../entry/src/main/ets/core/CoreGuard';

describe('CoreGuard', () => {
  let calls: Array<[string, boolean]>;
  let guard: CoreGuard;
  beforeEach(() => {
    calls = [];
    guard = new CoreGuard((what: string, _e: Error, first: boolean) => { calls.push([what, first]); });
  });

  it('passesThroughResultWhenNothingThrows', () => {
    expect(guard.run('ok', 0, () => 42)).toBe(42);
    expect(calls).toEqual([]);
  });

  /** 核心抛异常：返回兜底值、记一笔；只有第一次算「首次」（提示只弹一次） */
  it('exceptionFallsBackAndOnlyFirstIsFirst', () => {
    expect(guard.run('keyDown', false, () => { throw new Error('panic'); })).toBe(false);
    expect(guard.run('select', -1, () => { throw new Error(); })).toBe(-1);
    expect(calls).toEqual([['keyDown', true], ['select', false]]);
  });

  /** Error（内存不足等）不吞：那不是「核心这一下出错」能糊过去的。JVM 的 Error 对应 CoreFatalError */
  it('errorsAreNotSwallowed', () => {
    expect(() => guard.run('big', 0, () => { throw new CoreFatalError(); })).toThrow(CoreFatalError);
    expect(calls).toEqual([]);
  });
});
