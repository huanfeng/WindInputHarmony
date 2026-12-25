// 设置各屏的摘要与文案（settings/SettingsScreens.ets）。安卓这些写在 Composable 里没有单测，
// 这里按安卓 SettingsActivity.kt / UpdateSection.kt / ResetSection.kt 的行为逐条核对。
import { describe, expect, it } from 'vitest';
import { ItemValues } from '../../../entry/src/main/ets/settings/ItemValues';
import { SettingItem, SettingSource } from '../../../entry/src/main/ets/settings/SettingsManifest';
import {
  HomeSummaryState, ResetTier, groupByCard, pageResetText, pageSummary, resetDoneText, sectionSummary,
  APP_MARKET_URI, statsOff, touchHabitSummary, visibleSections,
} from '../../../entry/src/main/ets/settings/SettingsScreens';
import { bundledManifest } from './_data';

/** 只按 Map 取开关值的假 ItemValues；available 可指定不可用的键 */
class FakeValues implements ItemValues {
  version = 0;
  on = new Map<string, boolean>();
  unavailable = new Set<string>();

  available(item: SettingItem): boolean {
    return !this.unavailable.has(item.key);
  }

  visible(item: SettingItem, all: SettingItem[]): boolean {
    if (item.enabledWhen === null) {
      return true;
    }
    const dep = all.find((it) => it.key === item.enabledWhen);
    return dep === undefined || this.bool(dep);
  }

  bool(item: SettingItem): boolean {
    return this.on.get(item.key) ?? false;
  }

  int(): number {
    return 0;
  }

  text(): string {
    return '';
  }

  choice(): string {
    return '';
  }

  summary(item: SettingItem): string | null {
    return item.summary;
  }

  set(): string | null {
    return null;
  }

  customized(): SettingItem[] {
    return [];
  }

  reset(): string | null {
    return null;
  }
}

function toggle(key: string, title: string): SettingItem {
  return new SettingItem('input', '模糊音', key, SettingSource.ENGINE, 'toggle', title, null, null);
}

describe('SettingsScreens', () => {
  // 移植自安卓 TouchHabitSummaryTest.kt：没学过、学了一些、数到模型上限三种说法
  it('touchHabitSummary_wording', () => {
    expect(touchHabitSummary(0)).toBe('还没有记下按键落点');
    expect(touchHabitSummary(37)).toBe('已记下 37 次按键的落点');
    expect(touchHabitSummary(400)).toBe('已记下最近 400 次按键的落点');
  });

  it('sectionSummaryMasterOff', () => {
    const v = new FakeValues();
    const items = [toggle('m', '模糊音'), toggle('a', 'zh ↔ z')];
    expect(sectionSummary('模糊音', items, v)).toBe('未开启');
    v.on.set('m', true);
    expect(sectionSummary('模糊音', items, v)).toBe('已开启');
    v.on.set('a', true);
    expect(sectionSummary('模糊音', items, v)).toBe('zh ↔ z');
  });

  it('sectionSummaryCountsWhenMoreThanThree', () => {
    const v = new FakeValues();
    const items = [toggle('m', '模糊音')];
    for (let i = 0; i < 5; i++) {
      items.push(toggle('k' + i, 't' + i));
      v.on.set('k' + i, true);
    }
    v.on.set('m', true);
    expect(sectionSummary('模糊音', items, v)).toBe('t0 · t1 · t2 等 5 项');
  });

  it('sectionSummaryWithoutMasterListsTitles', () => {
    const items = [toggle('a', 'A'), toggle('b', 'B'), toggle('c', 'C'), toggle('d', 'D')];
    expect(sectionSummary('别的', items, new FakeValues())).toBe('A · B · C');
  });

  it('homeSummaries', () => {
    const m = bundledManifest();
    const v = new FakeValues();
    const st = new HomeSummaryState();
    st.versionName = '0.1.0';
    const about = m.pages.find((p) => p.id === 'about')!;
    expect(pageSummary(m, about, v, st)).toBe('版本 0.1.0');
    const schema = m.pages.find((p) => p.id === 'schema')!;
    st.activeSchema = '全拼';
    st.enabledSchemas = 3;
    expect(pageSummary(m, schema, v, st)).toBe('正在使用：全拼 · 已启用 3 个');
    st.slowSwitching = '五笔';
    expect(pageSummary(m, schema, v, st)).toBe('正在切换到「五笔」…');
  });

  // 统计关着时首页不写「今日 0 字」；核心没就绪（项不可用）时不算关着
  it('statsRowFollowsSwitch', () => {
    const m = bundledManifest();
    const v = new FakeValues();
    const st = new HomeSummaryState();
    st.todayChars = 12;
    const stats = m.pages.find((p) => p.id === 'stats')!;
    expect(statsOff(m, v)).toBe(true);
    expect(pageSummary(m, stats, v, st)).toBe('统计已关闭');
    v.on.set('stats.enabled', true);
    expect(pageSummary(m, stats, v, st)).toBe('今日已输入 12 字');
    v.unavailable.add('stats.enabled');
    expect(statsOff(m, v)).toBe(false);
  });

  it('visibleSectionsHideDependents', () => {
    const m = bundledManifest();
    const v = new FakeValues();
    const all = visibleSections(m, 'schema', v).find((s) => s.name === '模糊音')!;
    // 总开关关着：只剩总开关本身
    expect(all.items.map((it) => it.key)).toEqual(['input.fuzzy.enabled']);
    v.on.set('input.fuzzy.enabled', true);
    expect(visibleSections(m, 'schema', v).find((s) => s.name === '模糊音')!.items.length).toBeGreaterThan(5);
  });

  it('cardsKeepFirstSeenOrder', () => {
    const m = bundledManifest();
    const items = m.sectionsOf('schema').find((s) => s.name === '模糊音')!.items;
    expect(groupByCard(items).map((c) => c.name)).toEqual(['', '声母', '韵母']);
  });

  it('pageResetListsAtMostFive', () => {
    const items = ['a', 'b', 'c', 'd', 'e', 'f'].map((t) => toggle(t, t));
    expect(pageResetText(items.slice(0, 2))).toBe('本页改过的 2 项回到默认值：a、b。');
    expect(pageResetText(items)).toBe('本页改过的 6 项回到默认值：a、b、c、d、e 等。');
  });

  it('resetToasts', () => {
    expect(resetDoneText(ResetTier.KEYBOARD, 0)).toBe('键盘设置已是出厂值');
    expect(resetDoneText(ResetTier.KEYBOARD, 3)).toBe('已恢复 3 项键盘设置，下次弹出键盘时生效');
    expect(resetDoneText(ResetTier.ENGINE, 2)).toBe('已恢复 2 项输入设置');
    expect(resetDoneText(ResetTier.SCHEMES, 0)).toBe('各方案设置已是方案默认');
  });

  it('appMarketLinkOpensOwnDetailPage', () => {
    // 上架版只能经应用市场更新（审核指南 3.13），关于页只留「在应用市场中查看」
    expect(APP_MARKET_URI).toBe('store://appgallery.huawei.com/app/detail?id=com.windinput.ime');
  });
});
