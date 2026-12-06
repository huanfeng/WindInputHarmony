// 移植自安卓 app/src/test/.../core/LogLevelTest.kt（用例一一对应）
import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { LogLevel } from '../../../entry/src/main/ets/core/LogLevel';
import { tomlPath } from '../../../entry/src/main/ets/common/Toml';
import { parseToml } from '../_support/toml';

describe('LogLevel', () => {
  it('userLayerWinsOverFactory', () => {
    expect(LogLevel.resolve('debug', 'warn')).toBe('debug');
  });

  it('factoryUsedWhenUserUnset', () => {
    expect(LogLevel.resolve(null, 'error')).toBe('error');
  });

  it('unknownValuesFallBackToWarn', () => {
    expect(LogLevel.resolve('verbose', 'loud')).toBe('warn');
    expect(LogLevel.resolve(null, null)).toBe('warn');
  });

  it('onlyDebugAndTraceAreVerbose', () => {
    expect(LogLevel.verbose('debug')).toBe(true);
    expect(LogLevel.verbose('trace')).toBe(true);
    expect(LogLevel.verbose('info')).toBe(false);
    expect(LogLevel.verbose('warn')).toBe(false);
  });

  /** 出厂 config.toml 必须是 warn：核心 debug 日志里有用户文字（隐私） */
  it('bundledFactoryLevelIsWarn', () => {
    // 安卓读 assets/data/config.toml、用户层不存在；这里读鸿蒙随包的出厂 config.toml，
    // 用户层缺省（null），经 resolve 求级别。
    const text = readFileSync(new URL('../../../entry/src/main/resources/rawfile/data/config.toml', import.meta.url), 'utf8');
    const v = tomlPath(parseToml(text), LogLevel.KEY);
    expect(LogLevel.resolve(null, typeof v === 'string' ? v : null)).toBe('warn');
  });
});
