// 移植自安卓 PhraseSetsTest.kt
import { describe, expect, it } from 'vitest';
import {
  PhraseSetLike, isPhraseSetDetail, phraseGroupDetail, phraseLibDetail, phraseSetSummary, showPhraseLibs,
} from '../../../entry/src/main/ets/settings/DictPagesLogic';
import { DETAIL_QUICK_SOURCES } from '../../../entry/src/main/ets/settings/SettingsScreens';

function lib(enabled: boolean = true): PhraseSetLike {
  return { enabled: enabled, entries: 1, broken: false };
}

describe('PhraseSets', () => {
  it('summaryTellsStateFirst', () => {
    expect(phraseSetSummary(24, true, false)).toBe('24 条');
    expect(phraseSetSummary(24, false, false)).toBe('已关闭 · 24 条');
    expect(phraseSetSummary(0, true, true)).toBe('文件有误，读不出内容');
  });

  // 平时不列分库卡；默认库被关掉时要列，否则手机上找不到地方开回来
  it('libsShownOnlyWhenThereIsSomethingToManage', () => {
    expect(showPhraseLibs([lib()])).toBe(false);
    expect(showPhraseLibs([lib(false)])).toBe(true);
    expect(showPhraseLibs([lib(), lib()])).toBe(true);
  });

  // 分库可以叫任何名字，路由值不能与别的详情页撞
  it('detailRoutesDoNotCollide', () => {
    expect(isPhraseSetDetail(phraseGroupDetail('datetime'))).toBe(true);
    expect(isPhraseSetDetail(phraseLibDetail(''))).toBe(true);
    expect(isPhraseSetDetail(DETAIL_QUICK_SOURCES)).toBe(false);
    expect(isPhraseSetDetail(null)).toBe(false);
  });
});
