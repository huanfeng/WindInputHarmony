// 安卓 core/SyncHub.kt 没有单元测试（句柄与线程都在平台层）；这里测抽出来的纯判据。
import { describe, expect, it } from 'vitest';
import {
  kickSyncIfDue, shouldSkipSyncKick, SyncKickGate, syncDeviceNaming, SYNC_SETTINGS_FILE,
} from '../../../../entry/src/main/ets/settings/sync/SyncHub';
import type { SyncBackend } from '../../../../entry/src/main/ets/settings/sync/SyncModel';

class FakeBackend implements SyncBackend {
  settings: string;
  lastSecs = -1;
  due = true;

  constructor(settings: string) {
    this.settings = settings;
  }

  getSettings(): string {
    return this.settings;
  }
  setSettings(_json: string): string {
    return '{}';
  }
  status(): string {
    return '{}';
  }
  command(_op: string, _argsJson: string): string {
    return '{}';
  }
  syncIfDue(minIntervalSecs: number): boolean {
    this.lastSecs = minIntervalSecs;
    return this.due;
  }
  shutdown(): void {}
}

describe('SyncHub 纯判据', () => {
  it('没有句柄也没有设置文件才跳过', () => {
    expect(shouldSkipSyncKick(false, false)).toBe(true);
    expect(shouldSkipSyncKick(true, false)).toBe(false);
    expect(shouldSkipSyncKick(false, true)).toBe(false);
    expect(SYNC_SETTINGS_FILE).toBe('sync/settings.toml');
  });

  it('间隔取设置里的分钟数换成秒，夹到 1-1440 分钟', () => {
    const b = new FakeBackend('{"settings":{"interval_min":30}}');
    expect(kickSyncIfDue(b)).toBe(true);
    expect(b.lastSecs).toBe(30 * 60);
    b.settings = '{"settings":{"interval_min":99999}}';
    kickSyncIfDue(b);
    expect(b.lastSecs).toBe(1440 * 60);
    b.settings = '不是 JSON';
    kickSyncIfDue(b);
    expect(b.lastSecs).toBe(15 * 60);
  });

  it('设备名 trim、型号不重复厂商', () => {
    const n = syncDeviceNaming(' 我的手机 ', 'Google', 'Pixel 8', 'phone');
    expect(n.name).toBe('我的手机');
    expect(n.model).toBe('Google Pixel 8');
    expect(syncDeviceNaming(null, 'Xiaomi', 'xiaomi 14', 'phone')).toEqual({ name: '', model: 'xiaomi 14', desktop: false });
  });

  it('PC / 二合一（deviceType 2in1）是电脑形态，手机、平板不是', () => {
    expect(syncDeviceNaming('', 'HUAWEI', 'MateBook Fold', '2in1').desktop).toBe(true);
    for (const t of ['phone', 'tablet', 'default', '']) {
      expect(syncDeviceNaming('', 'HUAWEI', 'X', t).desktop).toBe(false);
    }
  });

  it('同时只放行一轮', () => {
    const g = new SyncKickGate();
    expect(g.tryAcquire()).toBe(true);
    expect(g.tryAcquire()).toBe(false);
    g.release();
    expect(g.tryAcquire()).toBe(true);
  });
});
