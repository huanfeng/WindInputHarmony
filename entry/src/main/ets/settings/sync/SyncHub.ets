// 数据同步句柄的纯逻辑部分（移植自安卓 core/SyncHub.kt）。
//
// 安卓的 SyncHub 是进程内唯一的 MobileSyncHandle 持有者，并在键盘弹出时起后台线程跑 syncIfDue。
// 这里只留不依赖平台的判据：何时跳过、间隔怎么取、设备名与型号怎么构造、同一时刻只放行一轮的闸门。
// 留给平台层的部分：构造 `WindSync`（取系统设备名 / 厂商 / 型号）、起 TaskPool 任务、判断设置文件是否存在、
// 取核心（CoreAccess.obtainCore）。同步的设置、状态、机密都在状态目录（localRoot）下 `sync/`。

import { deviceModel, intervalSecs, SyncBackend } from './SyncModel';

/** 同步设置文件相对状态目录（localRoot）的路径；它不存在 = 用户从没进过同步设置页 */
export const SYNC_SETTINGS_FILE = 'sync/settings.toml';

/**
 * 键盘弹出时是否直接略过同步检查：还没有句柄、也没有设置文件（从没进过同步设置页的用户）
 * —— 不建句柄、不起线程，零开销
 */
export function shouldSkipSyncKick(hasHandle: boolean, settingsFileExists: boolean): boolean {
  return !hasHandle && !settingsFileExists;
}

/** 传给 `WindSync` 构造的设备命名：设置里没填名称时，核心用它们作默认显示名并派生设备号 */
export class SyncDeviceNaming {
  /** 系统设备名（trim 后；取不到为空串） */
  name: string;
  /** 厂商 + 型号（型号已以厂商名开头时不重复） */
  model: string;
  /** 电脑形态（PC / 二合一）：名册里报 harmonyos_pc，与手机区分（同步类别仍是移动端） */
  desktop: boolean;

  constructor(name: string, model: string, desktop: boolean) {
    this.name = name;
    this.model = model;
    this.desktop = desktop;
  }
}

/** deviceInfo.deviceType 是否电脑形态：鸿蒙 PC 与二合一都报 '2in1' */
export function isDesktopDeviceType(deviceType: string): boolean {
  return deviceType === '2in1';
}

export function syncDeviceNaming(systemDeviceName: string | null, manufacturer: string, model: string,
  deviceType: string): SyncDeviceNaming {
  return new SyncDeviceNaming(systemDeviceName === null ? '' : systemDeviceName.trim(), deviceModel(manufacturer, model),
    isDesktopDeviceType(deviceType));
}

/**
 * 距上次同步满间隔（设置里的分钟数）则后台起一轮同步：取 `getSettings` 回执里的间隔换成秒交给句柄。
 * 在后台线程里调；句柄自己判断「到期」并立即返回
 */
export function kickSyncIfDue(backend: SyncBackend): boolean {
  return backend.syncIfDue(intervalSecs(backend.getSettings()));
}

/** 同时只放行一轮：上一次还没返回时直接略过（对应安卓的 AtomicBoolean kicking） */
export class SyncKickGate {
  private kicking: boolean = false;

  /** 抢到返回 true，调用方跑完后必须 release；没抢到就略过本次 */
  tryAcquire(): boolean {
    if (this.kicking) {
      return false;
    }
    this.kicking = true;
    return true;
  }

  release(): void {
    this.kicking = false;
  }
}
