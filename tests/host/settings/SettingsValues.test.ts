// 鸿蒙侧新增（安卓没有 SettingsValuesTest）：用假的 ConfigBackend 覆盖引擎项 / 键盘项两条读写路径、
// 二选一、依赖显隐与恢复默认，保证 SettingsValues 的移植行为有测试兜底
import { describe, expect, it } from 'vitest';
import { parseToml } from '../_support/toml';
import { MemTextFile } from '../_support/memfile';
import { UserConfig } from '../../../entry/src/main/ets/core/UserConfig';
import { ConfigRejected, ConfigValue, ConfigValueKind } from '../../../entry/src/main/ets/settings/ItemValues';
import { SettingItem, SettingSource } from '../../../entry/src/main/ets/settings/SettingsManifest';
import { ConfigBackend, ConfigFieldInfo, HARDWARE_GATE, HARMONY_HIDDEN_KEYS, SettingsValues } from '../../../entry/src/main/ets/settings/SettingsValues';

class FakeCore implements ConfigBackend {
  user = new Map<string, string>(); // 键 → TOML 字面量
  sets: Array<[string, ConfigValue]> = [];
  reloads = 0;
  rejectKey: string | null = null;

  constructor(private factory: Record<string, string>) {}

  configRegistry(): ConfigFieldInfo[] {
    return [new ConfigFieldInfo('input.a', 'bool'), new ConfigFieldInfo('input.b', 'bool'),
      new ConfigFieldInfo('input.n', 'int'), new ConfigFieldInfo('input.keys', 'str_list')];
  }

  private render(m: Record<string, string>): ReturnType<typeof parseToml> {
    return parseToml(Object.entries(m).map(([k, v]) => `"${k}" = ${v}`).join('\n'));
  }

  configSnapshot() {
    return this.render({ ...this.factory, ...Object.fromEntries(this.user) });
  }

  configDefaults() {
    return this.render(this.factory);
  }

  configSet(key: string, value: ConfigValue): void {
    if (key === this.rejectKey) {
      throw new ConfigRejected('不接受');
    }
    this.sets.push([key, value]);
    const lit = value.kind === ConfigValueKind.BOOL ? String(value.b)
      : value.kind === ConfigValueKind.INT ? String(value.i)
        : value.kind === ConfigValueKind.STR_LIST ? JSON.stringify(value.list) : JSON.stringify(value.s);
    this.user.set(key, lit);
  }

  reloadConfig(): void {
    this.reloads++;
  }
}

function engineItem(key: string, type = 'toggle'): SettingItem {
  return new SettingItem('input', 's', key, SettingSource.ENGINE, type, key, null, null);
}

function kbItem(key: string, type: string, def: Object): SettingItem {
  return new SettingItem('keys', 's', key, SettingSource.ANDROID, type, key, null, def);
}

function make(core: FakeCore | null): { v: SettingsValues; kb: UserConfig } {
  const kb = new UserConfig(new MemTextFile(), parseToml);
  const v = new SettingsValues(kb, core);
  v.load();
  return { v, kb };
}

describe('SettingsValues', () => {
  it('engineItemsNeedTheCoreAndRegisteredKeys', () => {
    expect(make(null).v.available(engineItem('input.a'))).toBe(false);
    const { v } = make(new FakeCore({ 'input.a': 'true' }));
    expect(v.available(engineItem('input.a'))).toBe(true);
    expect(v.available(engineItem('input.unknown'))).toBe(false);
    expect(v.available(kbItem('ui.android.x', 'toggle', false))).toBe(true);
  });

  it('engineWriteGoesThroughConfigSetThenReload', () => {
    const core = new FakeCore({ 'input.n': '3' });
    const { v } = make(core);
    const n = engineItem('input.n', 'int');
    expect(v.set(n, 5)).toBeNull();
    expect(core.sets[0][1]).toEqual(ConfigValue.int(5));
    expect(core.reloads).toBe(1);
    expect(v.int(n)).toBe(5);
  });

  it('rejectedWriteReturnsReason', () => {
    const core = new FakeCore({ 'input.a': 'false' });
    core.rejectKey = 'input.a';
    const { v } = make(core);
    expect(v.set(engineItem('input.a'), true)).toBe('不接受');
    expect(core.reloads).toBe(1); // 失败也重载，界面才与文件对得上
  });

  it('exclusiveTurnsThePartnerOffFirst', () => {
    const core = new FakeCore({ 'input.a': 'true', 'input.b': 'false' });
    const { v } = make(core);
    const b = engineItem('input.b');
    b.exclusiveWith = 'input.a';
    expect(v.set(b, true)).toBeNull();
    expect(core.sets.map(([k]) => k)).toEqual(['input.a', 'input.b']);
    expect(core.reloads).toBe(1);
  });

  it('keyboardItemsStoreByDefaultValueType', () => {
    const { v, kb } = make(null);
    v.set(kbItem('ui.android.speed', 'select', 30), '40');
    v.set(kbItem('ui.android.on', 'toggle', false), 'true');
    v.set(kbItem('ui.android.mode', 'select', 'a'), 'b');
    expect(kb.getInt('ui.android.speed', 0)).toBe(40);
    expect(kb.getBoolean('ui.android.on', false)).toBe(true);
    expect(kb.getString('ui.android.mode', '')).toBe('b');
    expect(v.int(kbItem('ui.android.speed', 'select', 30))).toBe(40);
  });

  it('visibilityFollowsEnabledWhenAndHardwareGate', () => {
    const { v, kb } = make(new FakeCore({ 'input.a': 'false', 'input.n': '1' }));
    const master = engineItem('input.a');
    const dep = engineItem('input.n', 'int');
    dep.enabledWhen = 'input.a';
    const all = [master, dep];
    expect(v.visible(dep, all)).toBe(false);
    v.set(master, true);
    expect(v.visible(dep, all)).toBe(true);
    const hw = kbItem('ui.android.hw', 'toggle', false);
    hw.hardware = true;
    expect(v.visible(hw, [hw])).toBe(false);
    kb.put(HARDWARE_GATE, true);
    expect(v.visible(hw, [hw])).toBe(true);
  });

  it('desktopItemsShowOnlyOnDesktopForm', () => {
    const { v } = make(new FakeCore({ 'ui.candidate.layout': '"horizontal"' }));
    const d = engineItem('ui.candidate.layout', 'select');
    d.desktop = true;
    expect(v.visible(d, [d]), '手机形态不显示').toBe(false);
    v.desktopForm = true;
    expect(v.visible(d, [d]), '电脑形态显示').toBe(true);
  });

  // 安卓专有的设置（振动原语 / 调幅等马达调校、导航条避让）鸿蒙没有对应能力，清单共用但这边不显示
  it('androidOnlyItemsHiddenOnHarmony', () => {
    const { v } = make(null);
    for (const key of ['ui.android.haptic_mode', 'ui.android.haptic_primitive', 'ui.android.nav_avoid',
      'input.association.model']) {
      expect(HARMONY_HIDDEN_KEYS.has(key), key).toBe(true);
      const it0 = kbItem(key, 'select', 'auto');
      expect(v.visible(it0, [it0]), key).toBe(false);
    }
    const shown = kbItem('ui.android.vibrate', 'toggle', true);
    expect(v.visible(shown, [shown])).toBe(true);
  });

  it('customizedAndResetCoverBothSources', () => {
    const core = new FakeCore({ 'input.n': '3', 'input.keys': '["a","b"]' });
    const { v, kb } = make(core);
    const n = engineItem('input.n', 'int');
    const keys = engineItem('input.keys', 'select');
    const kbi = kbItem('ui.android.speed', 'int', 30);
    v.set(n, 9);
    kb.put('ui.android.speed', 31);
    expect(v.customized([n, keys, kbi])).toEqual([n, kbi]);
    expect(v.reset([n, keys, kbi])).toBeNull();
    expect(core.sets[core.sets.length - 1][1]).toEqual(ConfigValue.int(3));
    expect(kb.readAll().has('ui.android.speed')).toBe(false);
    expect(v.customized([n, keys, kbi])).toEqual([]);
    expect(v.choice(keys)).toBe('a,b');
    expect(v.text(keys)).toBe('a b');
  });
});
