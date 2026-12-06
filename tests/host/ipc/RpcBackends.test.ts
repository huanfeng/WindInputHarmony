// RpcBackends：设置纯逻辑的同步接口经「先拉快照、写时异步提交」接到 RPC（安卓无对应：安卓同进程直调核心）
import { describe, expect, it, vi } from 'vitest';
import { parseToml } from '../_support/toml';
import {
  RpcCaller, RpcConfigBackend, RpcSchemeFormIo, RpcSyncClient, RpcTextFile, setDotted,
} from '../../../entry/src/main/ets/ipc/RpcBackends';
import { RpcError } from '../../../entry/src/main/ets/ipc/RpcProtocol';
import { ConfigValue } from '../../../entry/src/main/ets/settings/ItemValues';
import { SettingsValues } from '../../../entry/src/main/ets/settings/SettingsValues';
import { SchemeFormSet, SchemeFormValues } from '../../../entry/src/main/ets/settings/SchemeFormValues';
import { SettingItem, SettingSource } from '../../../entry/src/main/ets/settings/SettingsManifest';
import { UserConfig } from '../../../entry/src/main/ets/core/UserConfig';
import { MemTextFile } from '../_support/memfile';

const flush = () => new Promise((r) => setTimeout(r, 0));

/** 假输入法进程：一份配置（TOML 文本）+ 一个文件表；calls 记方法名 */
class FakeIme implements RpcCaller {
  config: Record<string, unknown> = { input: { fuzzy: { enabled: false } }, ui: { theme: 'light' } };
  files = new Map<string, { text: string; mtime: number }>();
  calls: string[] = [];
  clock = 1000;
  rejectKey: string | null = null;

  private toml(): string {
    const fz = (this.config.input as any).fuzzy.enabled;
    return `[input.fuzzy]\nenabled = ${fz}\n[ui]\ntheme = "${(this.config.ui as any).theme}"\n`;
  }

  async call(method: string, argsJson: string): Promise<string> {
    this.calls.push(method);
    const args = JSON.parse(argsJson);
    switch (method) {
      case 'core.configRegistry':
        return JSON.stringify([{ key: 'input.fuzzy.enabled', ty: 'bool' }, { key: 'ui.theme', ty: 'str' }]);
      case 'core.configSnapshot':
        return JSON.stringify(this.toml());
      case 'core.configDefaults':
        return JSON.stringify('[input.fuzzy]\nenabled = false\n[ui]\ntheme = "light"\n');
      case 'core.configSet': {
        if (args[0] === this.rejectKey) throw new RpcError('failed', '取值超出范围');
        if (args[0] === 'input.fuzzy.enabled') (this.config.input as any).fuzzy.enabled = args[1].b;
        if (args[0] === 'ui.theme') (this.config.ui as any).theme = args[1].s;
        return 'null';
      }
      case 'core.runCommand':
        return 'true';
      case 'core.schemeForm':
        return JSON.stringify({
          effective: '"schema.pinyin.single_char" = false\n',
          defaultValues: '"schema.pinyin.single_char" = false\n',
          builtin: '',
          members: [],
        });
      case 'core.applySchemeForm':
        return 'null';
      case 'file.read': {
        const f = this.files.get(args.path);
        return JSON.stringify({
          text: f ? f.text : '',
          stat: { exists: !!f, dir: false, size: f ? f.text.length : 0, mtime: f ? f.mtime : 0 },
        });
      }
      case 'file.write': {
        const f = this.files.get(args.path);
        const cur = f ? f.mtime : 0;
        if (args.ifMtime >= 0 && args.ifMtime !== cur) throw new RpcError('conflict', '文件已被输入法改过');
        const mtime = ++this.clock;
        this.files.set(args.path, { text: args.text, mtime });
        return JSON.stringify({ exists: true, dir: false, size: args.text.length, mtime });
      }
      case 'sync.status':
        return JSON.stringify('{"state":"idle"}');
      default:
        throw new RpcError('no_method', method);
    }
  }
}

function engineItem(key: string, def: unknown): SettingItem {
  const it = new SettingItem();
  it.key = key;
  it.source = SettingSource.ENGINE;
  it.defaultValue = def as any;
  return it;
}

describe('setDotted', () => {
  it('逐级建表 / 改值 / 删键，不改原表', () => {
    const t = { a: { b: 1 } } as any;
    const t2 = setDotted(t, 'a.c.d', 2);
    expect(t2).toEqual({ a: { b: 1, c: { d: 2 } } });
    expect(t).toEqual({ a: { b: 1 } });
    expect(setDotted(t2, 'a.b', null)).toEqual({ a: { c: { d: 2 } } });
    expect(setDotted(t, 'x.y', null)).toEqual(t);
  });

  it('带点的顶层键直接改它', () => {
    expect(setDotted({ 'schema.x': 1 } as any, 'schema.x', 2)).toEqual({ 'schema.x': 2 });
  });
});

describe('RpcConfigBackend + SettingsValues', () => {
  function setup() {
    const ime = new FakeIme();
    const backend = new RpcConfigBackend(ime, parseToml);
    const values = new SettingsValues(new UserConfig(new MemTextFile(), parseToml), backend);
    return { ime, backend, values };
  }

  it('refresh 之前引擎项不可用；refresh 后读到输入法进程的值', async () => {
    const { backend, values } = setup();
    const item = engineItem('input.fuzzy.enabled', false);
    values.load();
    expect(values.available(item)).toBe(false);
    await backend.refresh();
    values.load();
    expect(values.available(item)).toBe(true);
    expect(values.bool(item)).toBe(false);
  });

  it('写入：本地立即反映，按序提交 configSet → ReloadConfig → 重拉快照', async () => {
    const { ime, backend, values } = setup();
    await backend.refresh();
    values.load();
    const item = engineItem('input.fuzzy.enabled', false);
    const resync = vi.fn(() => values.load());
    backend.onResync = resync;
    ime.calls.length = 0;
    expect(values.set(item, true)).toBeNull();
    expect(values.bool(item)).toBe(true);
    expect(await backend.flush()).toBeNull();
    expect(ime.calls).toEqual(['core.configSet', 'core.runCommand', 'core.configSnapshot']);
    expect((ime.config.input as any).fuzzy.enabled).toBe(true);
    expect(resync).toHaveBeenCalled();
    expect(values.bool(item)).toBe(true);
  });

  it('核心拒绝：onError 报原因，快照重拉回输入法进程的值', async () => {
    const { ime, backend, values } = setup();
    await backend.refresh();
    values.load();
    ime.rejectKey = 'ui.theme';
    const errors: string[] = [];
    backend.onError = (m) => errors.push(m);
    backend.onResync = () => values.load();
    const item = engineItem('ui.theme', 'light');
    values.set(item, 'dark');
    expect(values.text(item)).toBe('dark');
    expect(await backend.flush()).toBe('取值超出范围');
    expect(errors).toEqual(['取值超出范围']);
    expect(values.text(item)).toBe('light');
    expect(await backend.flush()).toBeNull();
  });
});

describe('RpcSchemeFormIo + SchemeFormValues', () => {
  it('prefetch 前 load 报错；apply 乐观改生效值并提交', async () => {
    const ime = new FakeIme();
    const io = new RpcSchemeFormIo(ime, parseToml);
    const v = new SchemeFormValues('pinyin', io, () => 'bool', null);
    expect(v.load()).toMatch(/尚未读取/);
    await io.prefetch('pinyin');
    expect(v.load()).toBeNull();
    const item = engineItem('schema.pinyin.single_char', false);
    item.source = SettingSource.ENGINE;
    expect(v.bool(item)).toBe(false);
    io.apply('pinyin', [new SchemeFormSet('schema.pinyin.single_char', ConfigValue.bool(true))], []);
    v.load();
    expect(v.bool(item)).toBe(true);
    ime.calls.length = 0;
    expect(await io.flush()).toBeNull();
    expect(ime.calls).toEqual(['core.applySchemeForm', 'core.schemeForm']);
  });

  it('恢复默认：生效值回到方案默认', async () => {
    const ime = new FakeIme();
    const io = new RpcSchemeFormIo(ime, parseToml);
    await io.prefetch('pinyin');
    io.apply('pinyin', [new SchemeFormSet('schema.pinyin.single_char', ConfigValue.bool(true))], []);
    io.apply('pinyin', [], ['schema.pinyin.single_char']);
    const eff = io.load('pinyin').effective as any;
    expect(eff['schema.pinyin.single_char']).toBe(false);
  });
});

describe('RpcTextFile + UserConfig', () => {
  it('load 后同步读；put 改本地并带 ifMtime 提交', async () => {
    const ime = new FakeIme();
    ime.files.set('keyboard.toml', { text: '[ui.android]\none_hand = "off"\n', mtime: 5 });
    const f = new RpcTextFile(ime, 'mobile', 'keyboard.toml');
    await f.load();
    const cfg = new UserConfig(f, parseToml);
    expect(cfg.getString('ui.android.one_hand', '?')).toBe('off');
    cfg.put('ui.android.one_hand', 'left');
    expect(cfg.getString('ui.android.one_hand', '?')).toBe('left');
    cfg.put('ui.android.row_height_portrait', 56);
    expect(await f.flush()).toBeNull();
    const text = ime.files.get('keyboard.toml')!.text;
    expect(text).toContain('one_hand = "left"');
    expect(text).toContain('row_height_portrait = 56');
  });

  it('输入法进程期间改过文件：报冲突、重拉，不覆盖', async () => {
    const ime = new FakeIme();
    ime.files.set('keyboard.toml', { text: '[ui.android]\none_hand = "off"\n', mtime: 5 });
    const f = new RpcTextFile(ime, 'mobile', 'keyboard.toml');
    await f.load();
    const cfg = new UserConfig(f, parseToml);
    // 键盘里切了单手（输入法进程写文件）
    ime.files.set('keyboard.toml', { text: '[ui.android]\none_hand = "right"\n', mtime: 9 });
    const resync = vi.fn();
    f.onResync = resync;
    cfg.put('ui.android.auto_space', false);
    expect(await f.flush()).toMatch(/改过/);
    expect(ime.files.get('keyboard.toml')!.text).toContain('"right"');
    expect(resync).toHaveBeenCalled();
    expect(cfg.getString('ui.android.one_hand', '?')).toBe('right');
  });

  it('文件不存在：isFile=false，首次写要求仍不存在（ifMtime=0）', async () => {
    const ime = new FakeIme();
    const f = new RpcTextFile(ime, 'mobile', 'keymap_editor.toml');
    await f.load();
    expect(f.isFile()).toBe(false);
    f.writeText('a = 1\n');
    expect(f.isFile()).toBe(true);
    expect(await f.flush()).toBeNull();
    expect(ime.files.get('keymap_editor.toml')!.text).toBe('a = 1\n');
  });
});

describe('RpcSyncClient', () => {
  it('sync.* 的结果是 JSON 文本里再包一层字符串', async () => {
    const ime = new FakeIme();
    expect(await new RpcSyncClient(ime).status()).toBe('{"state":"idle"}');
  });
});

describe('提交链', () => {
  it('输入法没了（调用失败）：报错，后续写入照常排队', async () => {
    const ime = new FakeIme();
    const backend = new RpcConfigBackend(ime, parseToml);
    await backend.refresh();
    const orig = ime.call.bind(ime);
    let down = true;
    ime.call = async (m: string, a: string) => {
      if (down) throw new RpcError('not_running', '清风输入法未运行');
      return orig(m, a);
    };
    backend.configSet('ui.theme', ConfigValue.str('dark'));
    expect(await backend.flush()).toBe('清风输入法未运行');
    down = false;
    backend.configSet('ui.theme', ConfigValue.str('dark'));
    expect(await backend.flush()).toBeNull();
    await flush();
    expect((ime.config.ui as any).theme).toBe('dark');
  });
});
