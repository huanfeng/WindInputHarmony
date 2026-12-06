// 统计页设备下拉（移植自安卓 settings/StatsDevices.kt）。规则同电脑版统计页
// （`wind-setting/src/pages/stats/data.rs` 的 `device_options`）。
//
// 安卓入参是同步模块的 SyncModel.Device；同步模块属于另一个区，这里用只含统计页要用的三个字段的
// 本地类 StatsRosterDevice 顶上，接线时由同步名册转进来。

/** 同步设备名册里的一台设备（只含统计页用到的字段） */
export class StatsRosterDevice {
  id: string;
  name: string;
  /** false = 设备信息解不开（别的密钥写的或已损坏），名称为空 */
  readable: boolean;

  constructor(id: string, name: string = '', readable: boolean = true) {
    this.id = id;
    this.name = name;
    this.readable = readable;
  }
}

/** 统计页设备下拉的一项：value 是核心认的 `all` / `self` / 设备号，label 是显示名 */
export class StatsDeviceOption {
  value: string;
  label: string;

  constructor(value: string, label: string) {
    this.value = value;
    this.label = label;
  }
}

export const STATS_DEVICE_ALL: string = 'all';
export const STATS_DEVICE_SELF: string = 'self';

function compareStr(a: string, b: string): number {
  return a < b ? -1 : (a > b ? 1 : 0);
}

/**
 * 设备下拉：全部设备、本机，其余他机按显示名排序。没有他机统计时为空（不显示下拉）。
 * roster 是同步设备名册：没取到（null 或空）时显示设备号；取到但没有该设备号的标为已移除。
 */
export function statsDeviceOptions(ids: string[], roster: StatsRosterDevice[] | null): StatsDeviceOption[] {
  if (ids.length === 0) {
    return [];
  }
  const peers = ids.map((id: string) => new StatsDeviceOption(id, statsDeviceLabel(id, roster)));
  peers.sort((a: StatsDeviceOption, b: StatsDeviceOption) => {
    const c = compareStr(a.label, b.label);
    return c !== 0 ? c : compareStr(a.value, b.value);
  });
  const out: StatsDeviceOption[] = [
    new StatsDeviceOption(STATS_DEVICE_ALL, '全部设备'),
    new StatsDeviceOption(STATS_DEVICE_SELF, '本机'),
  ];
  return out.concat(peers);
}

export function statsDeviceLabel(id: string, roster: StatsRosterDevice[] | null): string {
  // 空名册等同没取到：否则每台设备都会被标成已移除
  if (roster === null || roster.length === 0) {
    return id;
  }
  let d: StatsRosterDevice | null = null;
  for (const x of roster) {
    if (x.id === id) {
      d = x;
      break;
    }
  }
  if (d === null) {
    return '已移除的设备（' + id + '）';
  }
  return d.readable && d.name.trim().length > 0 ? d.name : id;
}

/** 选中的设备不在下拉里（被清除了）就回到「全部设备」 */
export function statsDeviceOrAll(current: string, options: StatsDeviceOption[]): string {
  return options.some((o: StatsDeviceOption) => o.value === current) ? current : STATS_DEVICE_ALL;
}
