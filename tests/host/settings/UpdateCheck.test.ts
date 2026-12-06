// 移植自安卓 app/src/test/.../settings/UpdateCheckTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import {
  UpdateResultKind, evaluateUpdate, isNewer, parseLatest, pickLatest,
} from '../../../entry/src/main/ets/settings/UpdateCheck';

describe('UpdateCheck', () => {
  it('newerPatchAndMinor', () => {
    expect(isNewer('0.5.3', '0.5.4')).toBe(true);
    expect(isNewer('0.5.9', '0.6.0')).toBe(true);
    expect(isNewer('0.5.4', '0.5.3')).toBe(false);
    expect(isNewer('0.5.3', '0.5.3')).toBe(false);
  });

  it('releaseBeatsItsOwnPrerelease', () => {
    expect(isNewer('0.5.4-dev.3', '0.5.4')).toBe(true);
    expect(isNewer('0.5.4', '0.5.4-dev.3')).toBe(false);
  });

  it('devBuildAheadOfLatestReleaseIsNotOutdated', () => {
    expect(isNewer('0.5.4-dev.3', '0.5.3')).toBe(false);
  });

  it('prereleaseCompareBySuffixNumber', () => {
    expect(isNewer('0.5.4-dev.3', '0.5.4-dev.10')).toBe(true);
    expect(isNewer('0.5.4-dev.10', '0.5.4-dev.3')).toBe(false);
  });

  it('unparsableMeansNoUpdate', () => {
    expect(isNewer('0.5.3', 'abc')).toBe(false);
    expect(isNewer('', '0.5.4')).toBe(false);
  });

  it('parseValid', () => {
    const l = parseLatest(
      '{"version":"0.5.3","apkUrl":"https://dl.windinput.com/WindInputAndroid-0.5.3.apk","size":43929240,"releaseNotesUrl":"https://github.com/x"}');
    expect(l).not.toBeNull();
    expect(l!.version).toBe('0.5.3');
    expect(l!.size).toBe(43929240);
  });

  it('parseRejectsHtmlFallbackAndNonHttps', () => {
    expect(parseLatest('<!doctype html><html></html>')).toBeNull();
    expect(parseLatest('{"version":"0.5.3","apkUrl":"http://x/a.apk"}')).toBeNull();
    expect(parseLatest('{"apkUrl":"https://x/a.apk"}')).toBeNull();
  });

  it('prereleaseLabelsOrderLikeSemver', () => {
    // 标签字典序：beta 之后是 dev、rc；与数字大小无关
    expect(isNewer('0.6.0-dev.31', '0.6.0-rc.1')).toBe(true);
    expect(isNewer('0.6.0-beta.1', '0.6.0-rc.1')).toBe(true);
    expect(isNewer('0.6.0-beta.2', '0.6.0-beta.10')).toBe(true);
    expect(isNewer('0.6.0-rc.1', '0.6.0-beta.9')).toBe(false);
    expect(isNewer('0.6.0-beta.1', '0.6.0-beta.1')).toBe(false);
    // 段多的大：beta < beta.1
    expect(isNewer('0.6.0-beta', '0.6.0-beta.1')).toBe(true);
  });

  it('buildMetadataIgnoredAndShaSuffixDoesNotBreak', () => {
    expect(isNewer('0.5.4+7', '0.5.4+9')).toBe(false);
    expect(isNewer('0.5.4-dev.1a2b3c4d', '0.5.4')).toBe(true);
    expect(isNewer('0.5.4-dev.', '0.5.4')).toBe(false);
  });

  const manifest = `
    {"version":"0.5.4","apkUrl":"https://d/a.apk",
     "beta":{"version":"0.6.0-beta.1","apkUrl":"https://d/b.apk"}}
  `;

  it('betaIsParsedAndPickedOnlyWhenOptedIn', () => {
    const l = parseLatest(manifest)!;
    expect(l.beta?.version).toBe('0.6.0-beta.1');
    expect(l.beta!.isBeta).toBe(true);
    expect(pickLatest(l, false).version).toBe('0.5.4');
    expect(pickLatest(l, true).version).toBe('0.6.0-beta.1');
  });

  it('staleBetaNeverBeatsStable', () => {
    const l = parseLatest(
      '{"version":"0.6.0","apkUrl":"https://d/a.apk","beta":{"version":"0.6.0-beta.1","apkUrl":"https://d/b.apk"}}')!;
    expect(pickLatest(l, true).version).toBe('0.6.0');
  });

  it('brokenBetaIsDroppedNotFatal', () => {
    const l = parseLatest('{"version":"0.5.4","apkUrl":"https://d/a.apk","beta":{"version":"x"}}')!;
    expect(l.beta).toBeNull();
    expect(pickLatest(l, true).version).toBe('0.5.4');
  });

  // 鸿蒙侧新增：取回正文之后的整段判定（安卓 check() 里 fetch 以后的部分）
  it('evaluateUpdateCoversAvailableUpToDateAndUnparsable', () => {
    expect(evaluateUpdate(manifest, '0.5.3', false).kind).toBe(UpdateResultKind.AVAILABLE);
    expect(evaluateUpdate(manifest, '0.5.4', false).kind).toBe(UpdateResultKind.UP_TO_DATE);
    expect(evaluateUpdate(manifest, '0.5.4', true).latest?.version).toBe('0.6.0-beta.1');
    const bad = evaluateUpdate('<html>', '0.5.4', false);
    expect(bad.kind).toBe(UpdateResultKind.FAILED);
    expect(bad.reason).toBe('官网返回的内容无法识别，稍后再试');
  });
});
