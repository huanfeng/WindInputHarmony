// 移植自安卓 app/src/test/.../settings/MoreSettingsTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { moreDetail, moreSectionOf, moreSummary, schemeIdOf } from '../../../entry/src/main/ets/settings/SettingsActivity';
import { bundledManifest } from './_data';

describe('MoreSettings', () => {
  it('routeRoundTrip', () => {
    expect(moreSectionOf(moreDetail('临时英文'))).toBe('临时英文');
    expect(moreSectionOf('其它')).toBeNull();
    expect(moreSectionOf(null)).toBeNull();
  });

  it('summaryListsFirstTitles', () => {
    const items = bundledManifest().itemsOf('schema').filter((it) => it.section === '临时英文' && it.advanced);
    const s = moreSummary(items);
    expect(s.startsWith(items[0].title), s).toBe(true);
    expect(s.endsWith(`等 ${items.length} 项`), s).toBe(true);
  });

  // 「更多设置」页挂在分组二级页下：进阶项只能出现在分子页的页面里，否则无处可去
  it('advancedItemsLiveOnSubpagePages', () => {
    const m = bundledManifest();
    const pages = new Map(m.pages.map((p) => [p.id, p]));
    const stray = m.items.filter((it) => it.advanced && pages.get(it.page)?.subpages !== true);
    expect(stray.map((it) => `${it.page}/${it.key}`)).toEqual([]);
  });

  // 组名不能撞路由前缀：sub = "scheme:…" 会被当成方案设置页，detail = "more:…" 会被当成更多设置页
  it('sectionNamesAvoidRoutePrefixes', () => {
    const bad = [...new Set(bundledManifest().items.map((it) => it.section))]
      .filter((s) => s.startsWith('scheme:') || s.startsWith('more:'));
    expect(bad).toEqual([]);
    expect(schemeIdOf('临时英文')).toBeNull();
  });
});
