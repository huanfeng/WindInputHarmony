// 移植自安卓 app/src/test/.../settings/StatsDevicesTest.kt（用例一一对应）
// SyncModel.Device（同步区）换成本地的 StatsRosterDevice
import { describe, expect, it } from 'vitest';
import {
  StatsDeviceOption, StatsRosterDevice, statsDeviceOptions, statsDeviceOrAll,
} from '../../../entry/src/main/ets/settings/StatsDevices';

const labels = (o: StatsDeviceOption[]) => o.map((x) => x.label);

describe('StatsDevices', () => {
  it('noPeersMeansNoDropdown', () => {
    expect(statsDeviceOptions([], [new StatsRosterDevice('a', 'Mac')])).toEqual([]);
  });

  it('namesFromRosterAndRemovedMarker', () => {
    const roster = [new StatsRosterDevice('m1', 'Mac'), new StatsRosterDevice('p1', 'Pad')];
    const o = statsDeviceOptions(['m1', 'gone'], roster);
    expect(labels(o)).toEqual(['全部设备', '本机', 'Mac', '已移除的设备（gone）']);
    expect(o.map((x) => x.value)).toEqual(['all', 'self', 'm1', 'gone']);
  });

  it('missingRosterShowsIds', () => {
    expect(labels(statsDeviceOptions(['m1'], null))).toEqual(['全部设备', '本机', 'm1']);
    expect(labels(statsDeviceOptions(['m1'], []))).toEqual(['全部设备', '本机', 'm1']);
  });

  it('unreadableOrBlankNameFallsBackToId', () => {
    const roster = [new StatsRosterDevice('a', '', true), new StatsRosterDevice('b', '', false)];
    expect(labels(statsDeviceOptions(['a', 'b'], roster))).toEqual(['全部设备', '本机', 'a', 'b']);
  });

  it('peersSortedByLabel', () => {
    const roster = [new StatsRosterDevice('x', 'Zed'), new StatsRosterDevice('y', 'Alpha')];
    expect(labels(statsDeviceOptions(['x', 'y'], roster)).slice(2)).toEqual(['Alpha', 'Zed']);
  });

  it('vanishedSelectionFallsBackToAll', () => {
    const o = statsDeviceOptions(['m1'], null);
    expect(statsDeviceOrAll('m1', o)).toBe('m1');
    expect(statsDeviceOrAll('self', o)).toBe('self');
    expect(statsDeviceOrAll('gone', o)).toBe('all');
    expect(statsDeviceOrAll('m1', [])).toBe('all');
  });
});
