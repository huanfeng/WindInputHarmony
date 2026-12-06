// 移植自安卓 app/src/test/.../settings/DiagnosticsTest.kt（用例一一对应；两个依赖 Java 异常 / CrashLog 的用例跳过）
import { describe, expect, it } from 'vitest';
import {
  DiagPair, collectExtraSections, composeDiagnostics, fullLogcatCommand, keyboardSettingsLine, logcatCommand,
  readme, readmeFull, registerExtraSection, zipLogcatCommand,
} from '../../../entry/src/main/ets/settings/Diagnostics';

describe('Diagnostics', () => {
  it('composeListsHeaderCrashAndLogs', () => {
    const text = composeDiagnostics(
      [new DiagPair('版本', '0.3.0'), new DiagPair('机型', 'Xiaomi LX04')],
      ['I/WindIme: a', 'W/RustSession: b'],
      '时间：x\njava.lang.IllegalStateException: boom\n',
    );
    expect(text).toContain('版本：0.3.0\n机型：Xiaomi LX04\n');
    expect(text).toContain('IllegalStateException: boom');
    expect(text).toContain('（INFO 及以上，2 行）');
    expect(text.endsWith('W/RustSession: b\n')).toBe(true);
  });

  it('composeMarksMissingCrashAndLogs', () => {
    const text = composeDiagnostics([], [], null);
    expect(text).toContain('── 最近一次崩溃 ──\n（无）');
    expect(text).toContain('（读不到日志）');
  });

  // 不含用户文字：只要 INFO 及以上，测试台记原文的标签整个静音，只读本进程
  it('logcatFiltersOutVerboseAndTestPad', () => {
    const cmd = logcatCommand(1234);
    expect(cmd.slice(-2)).toEqual(['WindTestPad:S', '*:I']);
    expect(cmd[cmd.indexOf('--pid') + 1]).toBe('1234');
    expect(cmd).toContain('-d');
  });

  // CrashLog.format 依赖 Java 的 Throwable 与线程名，属于 core/CrashLog（非本区），鸿蒙崩溃记录另行实现
  it.skip('crashRecordHasThreadAndStack', () => {});

  it.skip('hugeStacksAreClipped', () => {});

  // 压缩包的日志不按 pid 过滤（要带上崩溃前的旧进程），但过滤级别与静音标签不能松
  it('zipLogcatKeepsPrivacyFiltersWithoutPid', () => {
    const cmd = zipLogcatCommand(false);
    expect(cmd).not.toContain('--pid');
    expect(cmd.slice(-2)).toEqual(['WindTestPad:S', '*:I']);
    const crash = zipLogcatCommand(true);
    expect(crash.slice(crash.indexOf('-b'), crash.indexOf('-b') + 2)).toEqual(['-b', 'crash']);
  });

  it('composeAppendsExtraSectionsBeforeLogs', () => {
    const text = composeDiagnostics([], ['I/x: a'], null, [], [new DiagPair('触摸丢键统计', '取消=3\n漂出=1\n')]);
    expect(text).toContain('── 触摸丢键统计 ──\n取消=3\n漂出=1\n');
    expect(text.indexOf('触摸丢键统计')).toBeLessThan(text.indexOf('最近日志'));
  });

  it('extraSectionsSkipFailingProvidersAndReplaceSameTitle', () => {
    registerExtraSection('T1', () => 'old');
    registerExtraSection('T1', () => 'new');
    registerExtraSection('T2', () => { throw new Error('boom'); });
    const got = collectExtraSections().filter((p) => p.first.startsWith('T'));
    expect(got).toEqual([new DiagPair('T1', 'new')]);
  });

  it('keyboardSettingsLineShowsValuesAndMarksUnreadable', () => {
    const line = keyboardSettingsLine((key, def) => {
      if (key.endsWith('side_gap')) {
        return null;
      }
      return key.endsWith('bottom_gap') ? 12 : def;
    }, 'none');
    expect(line).toContain('竖屏键行高 60dp');
    expect(line).toContain('横屏键行高 44dp');
    expect(line).toContain('底部留空 12dp');
    expect(line).toContain('侧边留空 ?dp');
  });

  it('readmeCarriesVersionStepsAndPrivacyNote', () => {
    const text = readme('0.5.4-dev.2');
    expect(text).toContain('0.5.4-dev.2');
    expect(text).toContain('停留约 2 秒');
    expect(text).toContain('诊断信息 → 诊断包');
    expect(text).toContain('不含输入的文字');
  });

  it('fullLogcatIsUnfilteredAndReadmeWarnsAboutInput', () => {
    const cmd = fullLogcatCommand();
    expect(cmd).not.toContain('--pid');
    expect(cmd[cmd.length - 1]).toBe('*:V');
    expect(cmd).not.toContain('WindTestPad:S');
    expect(readmeFull('1.0')).toContain('包含你输入的文字');
  });
});
