// 更新检查的偏好与「打开设置时自动检查」的节流判据（移植自安卓 settings/UpdateAuto.kt）。
//
// 照电脑版设置程序：自动检查 + 更新通道（正式版 / 测试版）。与电脑版不同的一点：手机上默认**不**自动联网
// （「只在用户点了才联网」是隐私页的承诺），用户在关于页自己打开「打开设置时自动检查更新」就是明示同意。
// 打开后也只在打开设置页时查，且 24 小时内最多一次；失败也记时间，免得没网时每次打开都等超时。
//
// 「自动检查发现的新版本」这个界面状态（安卓的 found）与真正联网留给 UI 层：runIfDue 经 UpdateChecker
// 注入网络检查，返回这次是否查了、查到了什么。

import { UserConfig } from '../core/UserConfig';
import { Latest, UpdateResult, UpdateResultKind } from './UpdateCheck';

export const UPDATE_AUTO_KEY: string = 'ui.android.update_auto_check';
export const UPDATE_CHANNEL_KEY: string = 'ui.android.update_channel';
export const UPDATE_LAST_CHECK_KEY: string = 'ui.android.update_last_check';

export const CHANNEL_STABLE: string = 'stable';
export const CHANNEL_BETA: string = 'beta';
export const CHANNEL_LABELS: string[] = ['正式版', '测试版'];

const MIN_INTERVAL_SECS: number = 24 * 60 * 60;

/** 联网检查（阻塞调用，UI 层放在 IO 线程）：对应安卓的 UpdateCheck.check */
export interface UpdateChecker {
  check(currentVersion: string, includeBeta: boolean): UpdateResult;
}

/** 通道：没选过时，装的本来就是测试构建（版本号带 -）默认走测试版，否则正式版 */
export function updateChannel(config: UserConfig, versionName: string): string {
  const chosen = config.getString(UPDATE_CHANNEL_KEY, versionName.includes('-') ? CHANNEL_BETA : CHANNEL_STABLE);
  return chosen === CHANNEL_BETA ? CHANNEL_BETA : CHANNEL_STABLE;
}

export function includeBeta(config: UserConfig, versionName: string): boolean {
  return updateChannel(config, versionName) === CHANNEL_BETA;
}

/** 是否到了该自动检查的时候：开了、距上次满 24 小时；时钟回拨（now < last）也放行，免得永远卡死 */
export function updateDue(auto: boolean, lastCheckSecs: number, nowSecs: number): boolean {
  return auto && (nowSecs - lastCheckSecs >= MIN_INTERVAL_SECS || nowSecs < lastCheckSecs);
}

/** 一次自动检查的结果：ran = false 表示没到点没查；found 是发现的新版本（没发现 / 失败为 null） */
export class AutoCheckOutcome {
  ran: boolean;
  found: Latest | null;

  constructor(ran: boolean, found: Latest | null) {
    this.ran = ran;
    this.found = found;
  }
}

/** 到点才查；查完（成败都）记时间，发现新版本放进 found */
export function runUpdateIfDue(config: UserConfig, versionName: string, nowSecs: number,
  checker: UpdateChecker): AutoCheckOutcome {
  const lastRaw = config.readAll().get(UPDATE_LAST_CHECK_KEY);
  const last = typeof lastRaw === 'number' && Number.isInteger(lastRaw as number) ? (lastRaw as number) : 0;
  if (!updateDue(config.getBoolean(UPDATE_AUTO_KEY, false), last, nowSecs)) {
    return new AutoCheckOutcome(false, null);
  }
  config.put(UPDATE_LAST_CHECK_KEY, nowSecs);
  const r = checker.check(versionName, includeBeta(config, versionName));
  return new AutoCheckOutcome(true, r.kind === UpdateResultKind.AVAILABLE ? r.latest : null);
}
