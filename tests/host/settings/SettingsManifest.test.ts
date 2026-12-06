// 移植自安卓 app/src/test/.../settings/SettingsManifestTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { parseToml } from '../_support/toml';
import {
  parseManifest, SCHEME_FORM_PAGE, SettingItem, SettingSource,
} from '../../../entry/src/main/ets/settings/SettingsManifest';
import { PAGE_ICON_NAMES, SECTION_ICON_NAMES } from '../../../entry/src/main/ets/settings/SettingsIcons';
import { snapToStep, RESERVED_SUBPAGES } from '../../../entry/src/main/ets/settings/SettingsActivity';
import { HARDWARE_GATE } from '../../../entry/src/main/ets/settings/SettingsValues';
import { bundledManifest } from './_data';

const parse = (toml: string) => parseManifest(parseToml(toml));

/** 汉字算 1，ASCII 算半个：手机一行大约放得下 20 个汉字 */
function width(s: string): number {
  let w = 0;
  for (const ch of s) {
    w += ch.charCodeAt(0) < 256 ? 0.5 : 1.0;
  }
  return w;
}

const SUMMARY_MAX = 20.0;
const DETAIL_MAX = 100.0;

describe('SettingsManifest', () => {
  const bundled = () => bundledManifest();

  it('homeHasThreeSegmentsInDesignOrder', () => {
    expect(bundled().homePages.map((p) => p.id)).toEqual(
      ['schema', 'input', 'ui', 'stats', 'dict', 'keyboard', 'keys', 'toolbar', 'advanced', 'sync', 'about']);
    expect([...new Set(bundled().homePages.map((p) => p.segment))]).toEqual(['shared', 'android', 'tail']);
  });

  // 键盘项的值只在 K 侧，没有默认值就显示成空
  it('androidItemsHaveDefaults', () => {
    const missing = bundled().items.filter((it) => it.source === SettingSource.ANDROID && it.defaultValue === null);
    expect(missing.map((it) => it.key)).toEqual([]);
  });

  // 键的命名空间决定来源：ui.android.* 只有键盘读，其余都是核心注册表里的键
  it('sourceMatchesKeyNamespace', () => {
    const wrong = bundled().items.filter(
      (it) => (it.source === SettingSource.ANDROID) !== it.key.startsWith('ui.android.'));
    expect(wrong.map((it) => it.key)).toEqual([]);
  });

  it('selectItemsHaveOptionsAndKeysAreUnique', () => {
    const noOptions = bundled().items.filter((it) => it.type === 'select' && it.options.length === 0);
    expect(noOptions.map((it) => it.key)).toEqual([]);
    const count = new Map<string, number>();
    for (const it of bundled().items) {
      count.set(it.key, (count.get(it.key) ?? 0) + 1);
    }
    const dup = [...count.entries()].filter(([, n]) => n > 1).map(([k]) => k);
    expect(dup).toEqual([]);
  });

  it('sectionsKeepFirstAppearanceOrder', () => {
    expect(bundled().sectionsOf('schema').map((s) => s.name)).toEqual(['模糊音', '临时拼音', '临时英文']);
  });

  it('itemOnUnknownPageIsRejected', () => {
    expect(() => parse(`
[[page]]
id = "a"
[[item]]
page = "b"
key = "x"
source = "engine"
`)).toThrow();
  });

  it('heightAndFontSizeItemsCarryPreview', () => {
    const previews: Record<string, string | null> = {};
    for (const it of bundled().items) {
      if (it.preview !== null) {
        previews[it.key] = it.preview;
      }
    }
    expect(previews).toEqual({
      'ui.android.candidate_text_sp': 'candidate_text',
      'ui.android.row_height_portrait': 'keyboard_rows',
      'ui.android.row_height_landscape': 'keyboard_rows',
    });
  });

  it('unknownPreviewIsRejected', () => {
    expect(() => parse(`
[[page]]
id = "a"
[[item]]
page = "a"
key = "ui.android.x"
source = "android"
type = "int"
preview = "nope"
`)).toThrow();
  });

  // 滑块的浮点值吸附到 min 起算的步长网格，且不出范围
  it('sliderSnapsToStepGrid', () => {
    expect(snapToStep(56.9, 40, 72, 2)).toBe(56);
    expect(snapToStep(57.1, 40, 72, 2)).toBe(58);
    expect(snapToStep(30, 40, 72, 2)).toBe(40);
    expect(snapToStep(80, 40, 72, 2)).toBe(72);
    expect(snapToStep(19.4, 15, 24, 1)).toBe(19);
  });

  // 简繁二选一要互相指向，否则只有一个方向会自动关掉另一个
  it('exclusivePairsPointAtEachOther', () => {
    const pairs = new Map<string, string>();
    for (const it of bundled().items) {
      if (it.exclusiveWith !== null) {
        pairs.set(it.key, it.exclusiveWith);
      }
    }
    expect(pairs.size).toBeGreaterThan(0);
    for (const [a, b] of pairs) {
      expect(pairs.get(b), `${a} ↔ ${b} 应双向`).toBe(a);
    }
  });

  it('enabledWhenMustReferToAToggle', () => {
    expect(() => parse(`
[[page]]
id = "a"
[[item]]
page = "a"
key = "input.x"
source = "engine"
type = "select"
options = [{ value = "1" }]
enabled_when = "input.no_such"
`)).toThrow();
  });

  // 每个页面都有图标，且名字在 SettingsIcons 里登记过（写错就是首页一行落回通用图标）
  it('everyPageIconResolves', () => {
    for (const p of bundled().pages) {
      expect(p.icon, `${p.id} 缺 icon`).not.toBeNull();
      expect(PAGE_ICON_NAMES.has(p.icon as string), `${p.id} 的 icon「${p.icon}」没登记`).toBe(true);
    }
  });

  // 实体键盘专属项靠「显示实体键盘设置」放出来：开关本身得在清单里、是键盘项、出厂关，且开关自己不能被藏起来
  it('hardwareItemsAreGatedByAnAndroidToggle', () => {
    const m = bundled();
    const hw = m.items.filter((it) => it.hardware).map((it) => it.key);
    for (const k of ['input.temp_english.trigger_keys', 'input.temp_pinyin.trigger_keys']) {
      expect(hw).toContain(k);
    }
    const gate = m.items.find((it) => it.key === HARDWARE_GATE);
    expect(gate, `清单里缺开关 ${HARDWARE_GATE}`).toBeDefined();
    expect(gate!.source).toBe(SettingSource.ANDROID);
    expect(gate!.type).toBe('toggle');
    expect(gate!.defaultValue).toBe(false);
    expect(gate!.hardware, '开关自己不能是实体键盘项').toBe(false);
  });

  // 电脑候选窗的项：只在电脑形态显示、是引擎项（与电脑版共用键），自成一组
  it('desktopItemsAreEngineKeysInTheirOwnSection', () => {
    const d = bundled().items.filter((it) => it.desktop);
    expect(d.map((it) => it.key)).toEqual(expect.arrayContaining([
      'ui.theme.name', 'ui.theme.style', 'ui.candidate.layout', 'ui.candidate.per_page', 'ui.candidate.font_size',
    ]));
    for (const it of d) {
      expect(it.source, it.key).toBe(SettingSource.ENGINE);
      expect(it.section, it.key).toBe('电脑候选窗');
    }
  });

  // 分二级页的页：每组都有专属图标，且至少一项（空组会是一个点进去什么都没有的入口）
  it('subpageSectionsHaveIconsAndItems', () => {
    const m = bundled();
    const subPages = m.pages.filter((p) => p.subpages);
    const ids = subPages.map((p) => p.id);
    expect(ids).toContain('schema');
    expect(ids).toContain('input');
    for (const p of subPages) {
      for (const s of m.sectionsOf(p.id)) {
        expect(s.name.length, `${p.id} 有无名 section`).toBeGreaterThan(0);
        expect(SECTION_ICON_NAMES.has(s.name), `${p.id}/${s.name} 没有专属图标`).toBe(true);
        expect(s.items.length, `${p.id}/${s.name} 是空组`).toBeGreaterThan(0);
        expect(RESERVED_SUBPAGES.has(s.name), `${p.id}/${s.name} 与代码画的二级页撞名，会被遮住`).toBe(false);
      }
    }
  });

  // 模糊音页：总开关一行，拼音对分声母 / 韵母两张网格卡；总开关关着全收起
  it('fuzzyPageSplitsIntoCards', () => {
    const items = bundled().sectionsOf('schema').find((s) => s.name === '模糊音')!.items;
    expect([...new Set(items.map((it) => it.card))]).toEqual([null, '声母', '韵母']);
    expect(items[0].key).toBe('input.fuzzy.enabled');
    expect(items.slice(1).length).toBe(13);
    expect(items.slice(1).every((it) => it.grid), '拼音对都画成网格').toBe(true);
    expect(items.slice(1).every((it) => it.enabledWhen === 'input.fuzzy.enabled'), '总开关关着时拼音对都收起').toBe(true);
  });

  // 纠错与提示页：纠错总开关一行，规则随它收起；提示来源与带声调还管注释变量 `${correct_pinyin}`，
  // 不随「显示正确拼音」收起，只有提示范围跟它走
  it('correctionPageSplitsIntoCards', () => {
    const items = bundled().sectionsOf('input').find((s) => s.name === '纠错与提示')!.items;
    expect([...new Set(items.map((it) => it.card))]).toEqual([null, '纠错规则', '正确拼音提示']);
    expect(items[0].key).toBe('input.correction.enabled');
    const rules = items.filter((it) => it.card === '纠错规则');
    expect(rules.length).toBe(8);
    expect(rules.every((it) => it.enabledWhen === 'input.correction.enabled'), '规则随纠错总开关收起').toBe(true);
    const hints = new Map<string, SettingItem>();
    for (const it of items.filter((x) => x.card === '正确拼音提示')) {
      hints.set(it.key, it);
    }
    expect(hints.get('input.correction.hint.scope')!.enabledWhen).toBe('input.correction.hint.enabled');
    const free = [...hints.keys()].filter((k) => k !== 'input.correction.hint.scope');
    expect(free.every((k) => hints.get(k)!.enabledWhen === null), '其余提示项不收起').toBe(true);
  });

  it('gridOnlyOnToggles', () => {
    expect(() => parse(`
[[page]]
id = "a"
[[item]]
page = "a"
key = "input.x"
source = "engine"
type = "select"
grid = true
options = [{ value = "1" }]
`)).toThrow();
  });

  // ── 方案设置表单（scheme_form 页）──────────────────────────────

  const schemeTypes = new Set(['pinyin', 'shuangpin', 'codetable', 'mixed', 'english']);

  it('schemeFormItemsDeclareSchemes', () => {
    const form = bundled().itemsOf(SCHEME_FORM_PAGE);
    expect(form.length, '表单页不能是空的').toBeGreaterThan(0);
    const bad = form.filter((it) => it.schemes.length === 0 || !it.schemes.every((s) => schemeTypes.has(s)));
    expect(bad.map((it) => it.key), 'schemes 缺失或取值不对').toEqual([]);
    const stray = bundled().items.filter((it) => it.page !== SCHEME_FORM_PAGE && it.schemes.length > 0);
    expect(stray.map((it) => it.key), '别的页不该写 schemes').toEqual([]);
  });

  it('schemesOutsideFormIsRejected', () => {
    expect(() => parse(`
[[page]]
id = "a"
[[item]]
page = "a"
key = "input.x"
source = "engine"
schemes = ["pinyin"]
`)).toThrow();
  });

  // 引擎项的键前缀与适用类型一致：给全拼的项就得是 schema.pinyin.*，否则核心按方案写不进去
  it('schemeFormEngineKeysMatchType', () => {
    const prefix: Record<string, string> = {
      pinyin: 'schema.pinyin.', shuangpin: 'schema.pinyin.', codetable: 'schema.codetable.',
      mixed: 'schema.mix.', english: 'schema.english.',
    };
    const bad = bundled().itemsOf(SCHEME_FORM_PAGE)
      .filter((it) => it.source === SettingSource.ENGINE)
      .filter((item) => item.schemes.some((s) => !item.key.startsWith(prefix[s])));
    expect(bad.map((it) => it.key), '键前缀与 schemes 不符').toEqual([]);
  });

  it('schemeFormHasNoAdvanced', () => {
    const adv = bundled().itemsOf(SCHEME_FORM_PAGE).filter((it) => it.advanced);
    expect(adv.map((it) => it.key), '方案表单不折叠').toEqual([]);
  });

  it('pinyinGroupsInOrder', () => {
    expect(bundled().schemeGroups('pinyin').map((g) => g.name)).toEqual(
      ['基本', '九宫格键盘', '智能组词', '词组补全', '英文候选', '调频', '自动学习', '辅助码']);
    const basic = bundled().schemeGroups('pinyin')[0].items.map((it) => it.key);
    expect(basic, '双拼专有项不进全拼').not.toContain('schema.pinyin.shuangpin.allow_full_pinyin');
    const spBasic = bundled().schemeGroups('shuangpin')[0].items.map((it) => it.key);
    expect(spBasic[0]).toBe('schema.pinyin.shuangpin.allow_full_pinyin');
  });

  it('otherTypesHaveGroups', () => {
    expect(bundled().schemeGroups('codetable').map((g) => g.name)).toEqual(
      ['上屏', '匹配', '通配与 z 键', '调频', '自动造词', '英文候选', '整句输入（实验性）']);
    expect(bundled().schemeGroups('mixed').map((g) => g.name)).toEqual(['基本', '拼音部分', '英文部分']);
    expect(bundled().schemeGroups('english').map((g) => g.name)).toEqual(['候选', '调频', '自动造词']);
  });

  it('schemaPageKeepsOnlyFuzzyAndTempModes', () => {
    // 与电脑版一致：全局的模糊音、临时拼音、临时英文在方案页（其余输入项在输入页）
    const keys = bundled().itemsOf('schema').map((it) => it.key);
    expect(keys.every((k) => k.startsWith('input.fuzzy.') || k.startsWith('input.temp_pinyin.') ||
      k.startsWith('input.temp_english.')), `方案页只放模糊音与临时拼音 / 临时英文：${keys}`).toBe(true);
  });

  // ── 文案：短说明常驻一行，长的放进 ⓘ ──────────

  it('summariesFitOneLine', () => {
    const long = bundled().items.filter((it) => (it.summary !== null ? width(it.summary) : 0) > SUMMARY_MAX);
    expect(long.map((it) => [it.key, it.summary]), `短说明超过 ${SUMMARY_MAX} 字（长的挪进 detail）`).toEqual([]);
    const period = bundled().items.filter((it) => it.summary !== null && it.summary.endsWith('。'));
    expect(period.map((it) => it.key), '短说明不加句号').toEqual([]);
  });

  it('detailsStayShortAndAddSomething', () => {
    const long = bundled().items.filter((it) => (it.detail !== null ? width(it.detail) : 0) > DETAIL_MAX);
    expect(long.map((it) => it.key), `详细说明超过 ${DETAIL_MAX} 字`).toEqual([]);
    const same = bundled().items.filter((it) => it.detail !== null && it.detail === it.summary);
    expect(same.map((it) => it.key), '详细说明与短说明重复').toEqual([]);
  });

  it('detailIsParsedAndBlankMeansNone', () => {
    const m = parse(`
[[page]]
id = "a"
[[item]]
page = "a"
key = "input.x"
source = "engine"
title = "X"
summary = "短"
detail = "长说明"
[[item]]
page = "a"
key = "input.y"
source = "engine"
title = "Y"
detail = ""
`);
    expect(m.items[0].detail).toBe('长说明');
    expect(m.items[1].detail).toBeNull();
  });

  // 核心已退役或根本没注册的键：写了也不起作用，不能出现在清单里
  it('deadEngineKeysAreGone', () => {
    const dead = new Set(['schema.pinyin.code_hint_source', 'schema.pinyin.english_merge.prefix_complete']);
    expect(bundled().items.some((it) => dead.has(it.key))).toBe(false);
  });
});
