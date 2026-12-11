// 条区三态状态机（对应安卓 keyboard/BarView.kt 的状态规则；安卓无同名单测，用例按源码注释的规则新写）
import { describe, expect, it } from 'vitest';
import { BarCore, BarPane, SUGGESTION_TIMEOUT_MS, suggestionTimeoutMs } from '../../../entry/src/main/ets/bar/BarCore';

describe('BarCore', () => {
  it('startsOnToolbar', () => {
    expect(new BarCore().state).toBe(BarPane.TOOLBAR);
  });

  it('candidatesBeatToolbar', () => {
    const c = new BarCore();
    c.onFrame(true, 'ni');
    expect(c.state).toBe(BarPane.CANDIDATES);
    c.onFrame(false, '');
    expect(c.state).toBe(BarPane.TOOLBAR);
  });

  it('preeditWithoutCandidatesStaysOnCandidateRow', () => {
    const c = new BarCore();
    c.onFrame(false, 'zzzz');
    expect(c.state).toBe(BarPane.CANDIDATES);
  });

  it('suggestionOnlyWhenIdle', () => {
    const c = new BarCore();
    c.onFrame(true, 'a');
    expect(c.showSuggestion()).toBe(false);
    expect(c.state).toBe(BarPane.CANDIDATES);
    c.onFrame(false, '');
    expect(c.showSuggestion()).toBe(true);
    expect(c.state).toBe(BarPane.CLIP_SUGGESTION);
  });

  it('hideSuggestionReturnsToToolbarOrCandidates', () => {
    const c = new BarCore();
    c.showSuggestion();
    c.hideSuggestion();
    expect(c.state).toBe(BarPane.TOOLBAR);
  });

  it('suggestionStaysWhenFrameEmptyButYieldsToCandidates', () => {
    const c = new BarCore();
    c.showSuggestion();
    c.onFrame(false, '');
    expect(c.state).toBe(BarPane.CLIP_SUGGESTION);
    c.onFrame(true, 'a');
    expect(c.state).toBe(BarPane.CANDIDATES);
  });

  it('expandedForcesToolbarAndCollapseRestores', () => {
    const c = new BarCore();
    c.onFrame(true, 'ni');
    c.setExpanded(true);
    expect(c.state).toBe(BarPane.TOOLBAR);
    // 展开期间帧到达：不动主行，但 hasCandidates 要更新
    c.onFrame(false, '');
    expect(c.state).toBe(BarPane.TOOLBAR);
    c.setExpanded(false);
    expect(c.state).toBe(BarPane.TOOLBAR);
    c.setExpanded(true);
    c.onFrame(true, 'ni');
    c.setExpanded(false);
    expect(c.state).toBe(BarPane.CANDIDATES);
  });

  it('preparingHidesCandidateRowAndNonEmptyPreeditClearsIt', () => {
    const c = new BarCore();
    c.onFrame(true, 'a');
    c.setPreparing(true);
    expect(c.state).toBe(BarPane.TOOLBAR);
    expect(c.wantsCandidateRow()).toBe(false);
    c.onFrame(true, 'b');
    expect(c.preparing).toBe(false);
    expect(c.state).toBe(BarPane.CANDIDATES);
  });

  it('preparingDoesNotDisturbSuggestionOrExpanded', () => {
    const c = new BarCore();
    c.showSuggestion();
    c.setPreparing(true);
    expect(c.state).toBe(BarPane.CLIP_SUGGESTION);
    const d = new BarCore();
    d.setExpanded(true);
    d.setPreparing(true);
    d.setPreparing(false);
    expect(d.state).toBe(BarPane.TOOLBAR);
  });

  it('centerNotePriority', () => {
    const c = new BarCore();
    c.incognito = true;
    expect(c.centerNoteText()).toBe('无痕');
    expect(c.centerNoteShowsIcon()).toBe(true);
    c.setExpanded(true);
    c.onFrame(true, 'ni');
    expect(c.centerNoteText()).toBe('ni');
    expect(c.centerNoteShowsIcon()).toBe(false);
    c.setPreparing(true);
    expect(c.centerNoteText()).toBe('词库准备中…');
    expect(c.centerNoteShowsIcon()).toBe(false);
  });

  it('pagerAndModeLabelRules', () => {
    expect(BarCore.pagerText(true, 'ni', 2, 3)).toBe('2/3');
    expect(BarCore.pagerText(false, 'ni', 2, 3)).toBe('');
    expect(BarCore.pagerText(true, '', 2, 3)).toBe('');
    expect(BarCore.pagerText(true, 'ni', 1, 1)).toBe('');
    expect(BarCore.modeLabelVisible('拼', 'ni')).toBe(true);
    expect(BarCore.modeLabelVisible('', 'ni')).toBe(false);
    expect(BarCore.modeLabelVisible('拼', '')).toBe(false);
  });

  // 设置项 ui.android.clip_suggestion_seconds（安卓 BarView.suggestionSeconds）：非正数按默认 30 秒
  it('suggestionTimeoutFollowsSetting', () => {
    expect(suggestionTimeoutMs(10)).toBe(10000);
    expect(suggestionTimeoutMs(120)).toBe(120000);
    expect(suggestionTimeoutMs(0)).toBe(SUGGESTION_TIMEOUT_MS);
    expect(suggestionTimeoutMs(-5)).toBe(SUGGESTION_TIMEOUT_MS);
  });
});
