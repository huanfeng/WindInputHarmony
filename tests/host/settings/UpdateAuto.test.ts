// 移植自安卓 app/src/test/.../settings/UpdateAutoTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { parseToml } from '../_support/toml';
import { MemTextFile } from '../_support/memfile';
import { UserConfig } from '../../../entry/src/main/ets/core/UserConfig';
import {
  CHANNEL_LABELS, UPDATE_AUTO_KEY, UPDATE_LAST_CHECK_KEY, UpdateChecker, runUpdateIfDue, updateChannel, updateDue,
} from '../../../entry/src/main/ets/settings/UpdateAuto';
import { Latest, UpdateResult } from '../../../entry/src/main/ets/settings/UpdateCheck';

const day = 24 * 60 * 60;

describe('UpdateAuto', () => {
  it('offNeverDue', () => {
    expect(updateDue(false, 0, 10 * day)).toBe(false);
  });

  it('dueOnlyAfterADay', () => {
    expect(updateDue(true, 100, 100 + day - 1)).toBe(false);
    expect(updateDue(true, 100, 100 + day)).toBe(true);
    expect(updateDue(true, 0, 5 * day)).toBe(true);
  });

  it('clockWentBackwardsStillDue', () => {
    expect(updateDue(true, 1_000_000, 500)).toBe(true);
  });

  it('labelsMatchChannels', () => {
    expect(CHANNEL_LABELS.length).toBe(2);
  });

  // 鸿蒙侧新增：runIfDue 经注入的检查器跑，到点才查、查完记时间
  it('runIfDueChecksOnlyWhenDueAndRecordsTime', () => {
    const cfg = new UserConfig(new MemTextFile(), parseToml);
    const found = new Latest('0.6.0', 'https://d/a.apk', 1, '');
    let calls = 0;
    const checker: UpdateChecker = {
      check: () => { calls++; return UpdateResult.available(found); },
    };
    expect(runUpdateIfDue(cfg, '0.5.4', 5 * day, checker).ran).toBe(false);
    cfg.put(UPDATE_AUTO_KEY, true);
    const r = runUpdateIfDue(cfg, '0.5.4', 5 * day, checker);
    expect(r.ran).toBe(true);
    expect(r.found).toBe(found);
    expect(cfg.readAll().get(UPDATE_LAST_CHECK_KEY)).toBe(5 * day);
    expect(runUpdateIfDue(cfg, '0.5.4', 5 * day + 60, checker).ran).toBe(false);
    expect(calls).toBe(1);
  });

  it('channelDefaultsToBetaForPrereleaseBuilds', () => {
    const cfg = new UserConfig(new MemTextFile(), parseToml);
    expect(updateChannel(cfg, '0.5.4-dev.2')).toBe('beta');
    expect(updateChannel(cfg, '0.5.4')).toBe('stable');
  });
});
