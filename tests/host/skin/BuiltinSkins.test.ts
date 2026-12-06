// 移植自安卓 app/src/test/.../skin/BuiltinSkinsTest.kt（用例一一对应）
//
// 内置预设（rawfile/data/skins 下各 toml）与皮肤选择 / 载入（SkinStore）。
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { contrastWarnings } from '../../../entry/src/main/ets/skin/SkinContrast';
import { parseSkinText } from '../../../entry/src/main/ets/skin/SkinParser';
import { SKIN_DEFAULT_ID } from '../../../entry/src/main/ets/skin/SkinPrefs';
import { SkinRuntime } from '../../../entry/src/main/ets/skin/SkinRuntime';
import { SkinStore } from '../../../entry/src/main/ets/skin/SkinStore';
import { NodeSkinFs } from '../_support/skinFs';
import { parseToml } from '../_support/toml';

const builtin = path.resolve(__dirname, '../../../entry/src/main/resources/rawfile/data/skins');
const builtinTomls = (): string[] => fs.readdirSync(builtin).filter((n) => n.endsWith('.toml'));

describe('BuiltinSkins', () => {
  let tmp = '';
  beforeEach(() => {
    tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'skins-'));
  });
  afterEach(() => {
    // 复位，别影响其它测试
    SkinRuntime.active = SkinRuntime.DEFAULT;
    fs.rmSync(tmp, { recursive: true, force: true });
  });

  const store = (user: string = `${tmp}/mobile/skins`) =>
    new SkinStore(new NodeSkinFs(), parseToml, builtin, user, `${tmp}/mobile/skin_prefs.toml`);

  it('atLeastThreePresetsShip', () => {
    expect(builtinTomls().length).toBeGreaterThanOrEqual(3);
  });

  it('everyPresetParsesCleanlyAndDiffersFromDefault', () => {
    for (const name of builtinTomls()) {
      const r = parseSkinText(fs.readFileSync(`${builtin}/${name}`, 'utf8'), parseToml);
      expect(r.warnings, `${name}: ${r.warnings}`).toEqual([]);
      expect(r.tooNew, `${name} tooNew`).toBe(false);
      expect(r.skin, `${name} 解析后与默认相同`).not.toBe(SkinRuntime.DEFAULT);
      expect(r.name !== null && r.name.trim().length > 0, `${name} 缺 meta.name`).toBe(true);
      const c = contrastWarnings(r.skin.light, '浅').concat(contrastWarnings(r.skin.dark, '深'));
      expect(c, `${name} 对比度：${c}`).toEqual([]);
    }
  });

  it('listPutsDefaultFirstThenBuiltinsThenUser', () => {
    const user = `${tmp}/mobile/skins/mine`;
    fs.mkdirSync(user, { recursive: true });
    fs.writeFileSync(`${user}/skin.toml`, '[meta]\nname = "我的"\n');
    const list = store().list();
    expect(list[0].id).toBe(SKIN_DEFAULT_ID);
    expect(list[0].builtin).toBe(true);
    expect(list[list.length - 1].name).toBe('我的');
    expect(list[list.length - 1].builtin).toBe(false);
    expect(list.some((e) => e.id === 'mint' && e.name === '薄荷')).toBe(true);
  });

  it('noPrefsMeansDefaultAndDefaultActivationIsTheDefaultInstance', () => {
    const s = store();
    expect(s.activeId()).toBe(SKIN_DEFAULT_ID);
    const a = s.activate();
    expect(a.skin).toBe(SkinRuntime.DEFAULT);
    expect(a.fellBack).toBe(false);
  });

  it('selectingAPresetActivatesItAndSurvivesRestart', () => {
    const s = store();
    s.setActive('mint');
    const a = s.activate();
    expect(a.id).toBe('mint');
    expect(SkinRuntime.active).toBe(a.skin);
    expect(a.skin).not.toBe(SkinRuntime.DEFAULT);
    expect(store().activeId()).toBe('mint');
  });

  it('missingSkinFallsBackToDefaultWithMessage', () => {
    const s = store();
    s.setActive('ghost');
    const a = s.activate();
    expect(a.fellBack).toBe(true);
    expect(a.skin).toBe(SkinRuntime.DEFAULT);
    expect(a.warnings.some((w) => w.includes('ghost'))).toBe(true);
  });

  it('brokenOrTooNewUserSkinFallsBack', () => {
    const user = `${tmp}/mobile/skins`;
    fs.mkdirSync(`${user}/bad`, { recursive: true });
    fs.writeFileSync(`${user}/bad/skin.toml`, 'version = = =');
    fs.mkdirSync(`${user}/future`, { recursive: true });
    fs.writeFileSync(`${user}/future/skin.toml`, 'version = 99\n');
    const s = store(user);
    for (const id of ['bad', 'future']) {
      s.setActive(id);
      const a = s.activate(true);
      expect(a.fellBack, id).toBe(true);
      expect(a.skin, id).toBe(SkinRuntime.DEFAULT);
    }
  });

  it('editingTheSkinFileIsPickedUpWithoutForce', () => {
    const user = `${tmp}/mobile/skins`;
    fs.mkdirSync(`${user}/mine`, { recursive: true });
    const f = `${user}/mine/skin.toml`;
    fs.writeFileSync(f, '[colors]\nbackground = "#101010"\n');
    const s = store(user);
    s.setActive('mine');
    const first = s.activate();
    expect(first.skin.light.background).toBe(0xFF101010);
    expect(s.activate()).toBe(first); // 没变：命中缓存
    fs.writeFileSync(f, '[colors]\nbackground = "#202020"\n# 长度变了\n');
    expect(s.activate().skin.light.background).toBe(0xFF202020);
  });

  it('userSkinCannotShadowDefaultAndBadIdsAreRejected', () => {
    const user = `${tmp}/mobile/skins`;
    fs.mkdirSync(`${user}/default`, { recursive: true });
    fs.writeFileSync(`${user}/default/skin.toml`, '[colors]\ntext = "#FF0000"\n');
    const s = store(user);
    expect(s.list().filter((e) => e.id === 'default').length).toBe(1);
    expect(s.activate().skin).toBe(SkinRuntime.DEFAULT);
    expect(() => s.setActive('../evil')).toThrow(/皮肤 id 不合法/);
  });
});
