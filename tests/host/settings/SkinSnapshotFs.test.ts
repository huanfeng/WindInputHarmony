// 设置页的皮肤快照文件系统（SkinSnapshotFs）：SkinStore 在它上面列皮肤、选皮肤、调几何，
// 写只落到 skin_prefs.toml 并经 onWrite 交出去。安卓无对应测试（安卓直接读本进程文件）。
import { describe, expect, it } from 'vitest';
import {
  SKIN_BUILTIN_DIR, SKIN_PREFS_FILE, SKIN_USER_DIR, SkinSnapshotFs, splitRootPath,
} from '../../../entry/src/main/ets/settings/SkinSnapshotFs';
import { GeometryAdjust } from '../../../entry/src/main/ets/skin/SkinPrefs';
import { SkinRuntime } from '../../../entry/src/main/ets/skin/SkinRuntime';
import { SkinStore } from '../../../entry/src/main/ets/skin/SkinStore';
import { parseToml } from '../_support/toml';

const GRAPHITE = '[meta]\nname = "石墨"\n[colors]\nbackground = "#E4E4E6"\n';
const MINE = '[meta]\nname = "我的皮肤"\n[colors]\naccent = "#FF0000"\n';

function build(): { fs: SkinSnapshotFs; store: SkinStore; writes: string[][] } {
  const writes: string[][] = [];
  const fs = new SkinSnapshotFs((p: string, t: string): void => {
    writes.push([p, t]);
  });
  fs.putDir(SKIN_BUILTIN_DIR, ['graphite.toml']);
  fs.putFile(`${SKIN_BUILTIN_DIR}/graphite.toml`, GRAPHITE, 5);
  fs.putDir(SKIN_USER_DIR, ['mine']);
  fs.putDir(`${SKIN_USER_DIR}/mine`, ['skin.toml']);
  fs.putFile(`${SKIN_USER_DIR}/mine/skin.toml`, MINE, 7);
  return { fs, store: new SkinStore(fs, parseToml, SKIN_BUILTIN_DIR, SKIN_USER_DIR, SKIN_PREFS_FILE), writes };
}

describe('SkinSnapshotFs', () => {
  it('splitRootPath', () => {
    expect(splitRootPath('mobile/skins/a/skin.toml')).toEqual(['mobile', 'skins/a/skin.toml']);
    expect(splitRootPath('mobile/skin_prefs.toml')).toEqual(['mobile', 'skin_prefs.toml']);
    expect(splitRootPath('data')).toEqual(['data', '']);
  });

  it('listsDefaultBuiltinAndUserSkins', () => {
    const { store } = build();
    const e = store.list();
    expect(e.map((x) => x.id)).toEqual(['default', 'graphite', 'mine']);
    expect(e.map((x) => x.name)).toEqual(['清风·蓝（默认）', '石墨', '我的皮肤']);
    expect(e.map((x) => x.builtin)).toEqual([true, true, false]);
  });

  it('setActiveWritesPrefsThroughOnWriteAndActivates', () => {
    const { store, writes } = build();
    store.setActive('mine');
    expect(writes.length).toBe(1);
    expect(writes[0][0]).toBe(SKIN_PREFS_FILE);
    expect(writes[0][1]).toContain('active = "mine"');
    expect(store.activeId()).toBe('mine');
    const r = store.activate(true);
    expect(r.fellBack).toBe(false);
    expect(r.id).toBe('mine');
    SkinRuntime.active = SkinRuntime.DEFAULT;
  });

  it('missingUserSkinFileFallsBackWithReason', () => {
    const { fs, store } = build();
    fs.putFile(SKIN_PREFS_FILE, 'version = 1\nactive = "ghost"\n', 1);
    const r = store.activate(true);
    expect(r.fellBack).toBe(true);
    expect(r.warnings.join('')).toContain('ghost');
    SkinRuntime.active = SkinRuntime.DEFAULT;
  });

  it('geometryAdjustKeepsActiveAndRoundTrips', () => {
    const { store, writes } = build();
    store.setActive('graphite');
    store.setGeometryAdjust(new GeometryAdjust(6, null, 12, null));
    expect(store.activeId()).toBe('graphite');
    const a = store.geometryAdjust();
    expect(a.keyGapHDp).toBe(6);
    expect(a.keyRadiusDp).toBe(12);
    expect(writes.length).toBe(2);
    store.setGeometryAdjust(new GeometryAdjust());
    expect(writes[2][1]).not.toContain('[geometry]');
  });

  it('writeBumpsMtimeAndLength', () => {
    const { fs } = build();
    expect(fs.lastModified(SKIN_PREFS_FILE)).toBe(0);
    fs.writeText(SKIN_PREFS_FILE, 'a');
    const m = fs.lastModified(SKIN_PREFS_FILE);
    expect(m).toBeGreaterThan(0);
    fs.writeText(SKIN_PREFS_FILE, '中文');
    expect(fs.lastModified(SKIN_PREFS_FILE)).toBeGreaterThan(m);
    expect(fs.length(SKIN_PREFS_FILE)).toBe(6);
  });
});
