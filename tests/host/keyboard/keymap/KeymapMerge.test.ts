// 移植自安卓 app/src/test/.../keyboard/keymap/KeymapMergeTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { KeyAction, KeyboardLayer, KeyboardLayouts, KeyDef } from '../../../../entry/src/main/ets/keyboard/KeyboardLayout';
import { KeyOutput, KeymapParseResult } from '../../../../entry/src/main/ets/keyboard/keymap/Keymap';
import { IMPLEMENTED_FUNCS, KeymapMerge } from '../../../../entry/src/main/ets/keyboard/keymap/KeymapMerge';
import { KeymapParser } from '../../../../entry/src/main/ets/keyboard/keymap/KeymapParser';
import { parseToml } from '../../_support/toml';

const rows = KeyboardLayouts.qwerty;

const parse = (text: string): KeymapParseResult => KeymapParser.parseText(text, parseToml);

function key(r: KeyDef[][], id: string): KeyDef {
  return r.flat().find((k) => k.id === id) as KeyDef;
}

function merge(toml: string, warns: string[] = []): KeyDef[][] {
  return KeymapMerge.apply(rows, KeyboardLayer.LETTERS, parse(toml), (m) => warns.push(m));
}

describe('KeymapMerge', () => {
  it('noOverridesReturnsSameInstance', () => {
    expect(KeymapMerge.apply(rows, KeyboardLayer.LETTERS, KeymapParseResult.empty())).toBe(rows);
    // 只有别的层的覆盖：本层也原样
    const other = parse('[layer.symbols.key.x1]\nswipe_up = "a"');
    expect(KeymapMerge.apply(rows, KeyboardLayer.LETTERS, other)).toBe(rows);
  });

  it('singleCharSwipeUpGoesThroughLegacyPath', () => {
    const m = merge('[layer.letters.key.z]\nswipe_up = { text = "《" }');
    const z = key(m, 'z');
    expect(z.swipeUp).toBe('《');
    expect(z.upOut).toBeNull();
    expect(z.swipeFor(true)).toBe('《');
    // 别的键不受影响
    expect(key(rows, 'x')).toEqual(key(m, 'x'));
  });

  it('multiCharTextAndFuncUseUpOut', () => {
    const m = merge(`
[layer.letters.key.z]
swipe_up = { text = "……" }
[layer.letters.key.x]
swipe_up = { func = "paste" }
`);
    expect(key(m, 'z').upOut).toEqual(KeyOutput.text('……'));
    expect(key(m, 'z').swipeUp).toBeNull();
    expect(key(m, 'x').upOut).toEqual(KeyOutput.func('paste'));
  });

  it('swipeDownBindsFuncOrChar', () => {
    const m = merge(`
[layer.letters.key.x]
swipe_down = { func = "cut" }
[layer.letters.key.c]
swipe_down = { char = "-" }
`);
    expect(key(m, 'x').downOut).toEqual(KeyOutput.func('cut'));
    expect(key(m, 'c').downOut).toEqual(KeyOutput.ch('-'));
    // 出厂布局没有下滑
    expect(rows.flat().every((k) => k.downOut === null)).toBe(true);
  });

  it('longPressReplacesBubbleChars', () => {
    const m = merge('[layer.letters.key.comma]\nlong_press = ["，", "；", "·"]');
    expect(key(m, 'comma').longPress).toBe('，；·');
    const cleared = merge('[layer.letters.key.comma]\nlong_press = []');
    expect(key(cleared, 'comma').longPress).toBe('');
  });

  it('multiCharBubbleItemIsSkippedWithWarning', () => {
    const warns: string[] = [];
    const m = merge('[layer.letters.key.comma]\nlong_press = ["，", "……"]', warns);
    expect(key(m, 'comma').longPress).toBe('，');
    expect(warns.some((w) => w.includes('单个字符'))).toBe(true);
  });

  it('historyFuncIsStillSkippedWithWarning', () => {
    const warns: string[] = [];
    const m = merge('[layer.letters.key.z]\nswipe_up = { func = "history" }', warns);
    expect(key(m, 'z')).toEqual(key(rows, 'z'));
    expect(warns.length).toBe(1);
  });

  it('templatePhraseAndNewFuncsAreAccepted', () => {
    const m = merge(`
[layer.letters.key.z]
swipe_up = { template = "{date}" }
swipe_down = { phrase = "rq" }
[layer.letters.key.x]
swipe_up = { func = "punct_toggle" }
swipe_down = { func = "one_hand" }
`);
    expect(key(m, 'z').upOut).toEqual(KeyOutput.template('{date}'));
    expect(key(m, 'z').downOut).toEqual(KeyOutput.phrase('rq'));
    expect(key(m, 'x').upOut).toEqual(KeyOutput.func('punct_toggle'));
    expect(key(m, 'x').downOut).toEqual(KeyOutput.func('one_hand'));
  });

  it('outputLabels', () => {
    expect(KeymapMerge.outputLabel(KeyOutput.template('{date}'))).toBe('日期');
    expect(KeymapMerge.outputLabel(KeyOutput.phrase('rq'))).toBe('rq');
    expect(KeymapMerge.outputLabel(KeyOutput.func('punct_toggle'))).toBe('标点');
    expect(KeymapMerge.outputLabel(KeyOutput.func('candidate_2'))).toBe('次选');
    expect(KeymapMerge.outputLabel(KeyOutput.text('《'))).toBe('《');
  });

  it('spaceSwipePicksSecondAndLangSwipePicksThird', () => {
    const filled = KeymapMerge.fillCandidateSwipes(rows, true, true).flat();
    const spaces = filled.filter((k) => k.action.equals(KeyAction.SPACE));
    const langs = filled.filter((k) => k.action.equals(KeyAction.SWITCH_LANG));
    expect(spaces.length > 0 && langs.length > 0).toBe(true);
    expect(spaces.every((k) => k.upOut?.equals(KeyOutput.func('candidate_2')))).toBe(true);
    expect(langs.every((k) => k.upOut?.equals(KeyOutput.func('candidate_3')))).toBe(true);
    // 其余键一个字节都不变
    const others = (l: KeyDef[][]): KeyDef[] => l.flat().filter(
      (k) => !k.action.equals(KeyAction.SPACE) && !k.action.equals(KeyAction.SWITCH_LANG));
    expect(others(rows)).toEqual(others(KeymapMerge.fillCandidateSwipes(rows, true, true)));
  });

  it('eachSwipeSwitchIsIndependent', () => {
    const onlySpace = KeymapMerge.fillCandidateSwipes(rows, true, false).flat();
    expect(onlySpace.filter((k) => k.action.equals(KeyAction.SWITCH_LANG)).every((k) => k.upOut === null)).toBe(true);
    const onlyLang = KeymapMerge.fillCandidateSwipes(rows, false, true).flat();
    expect(onlyLang.filter((k) => k.action.equals(KeyAction.SPACE)).every((k) => k.upOut === null)).toBe(true);
    expect(onlyLang.filter((k) => k.action.equals(KeyAction.SWITCH_LANG))
      .every((k) => k.upOut?.equals(KeyOutput.func('candidate_3')))).toBe(true);
  });

  it('candidateSwipeKeepsUserBoundSlot', () => {
    const bound = merge('[layer.letters.key.space]\nswipe_up = { func = "paste" }');
    const space = bound.flat().find((k) => k.action.equals(KeyAction.SPACE)) as KeyDef;
    expect(space.upOut).toEqual(KeyOutput.func('paste'));
    const filled = KeymapMerge.fillCandidateSwipes(bound, true, true).flat()
      .find((k) => k.action.equals(KeyAction.SPACE)) as KeyDef;
    expect(filled.upOut).toEqual(KeyOutput.func('paste'));
  });

  it('thirdCandidateIsAnImplementedFunc', () => {
    expect(IMPLEMENTED_FUNCS).toContain('candidate_3');
    expect(KeymapMerge.outputLabel(KeyOutput.func('candidate_3'))).toBe('三选');
  });

  it('backspaceAndUnknownIdsAreSkipped', () => {
    const warns: string[] = [];
    const bs = rows.flat().find((k) => k.action.equals(KeyAction.BACKSPACE))!.id;
    const m = merge(`
[layer.letters.key.${bs}]
swipe_down = { func = "undo" }
[layer.letters.key.nosuchkey]
swipe_up = "a"
`, warns);
    expect(m).toEqual(rows);
    expect(warns.length).toBe(2);
  });

  it('nonLetterBubbleFollowsOverriddenSwipeUp', () => {
    // 非字母键的上滑字符兼作长按气泡（布局解析器的约定）；覆盖上滑后气泡一并换掉
    const k = new KeyDef('1', KeyAction.text('1')).withSwipeUp('!').withLongPress('!').withId('k1');
    const r = parse('[layer.symbols.key.k1]\nswipe_up = "~"');
    const nk = KeymapMerge.apply([[k]], KeyboardLayer.SYMBOLS, r).flat()[0];
    expect(nk.swipeUp).toBe('~');
    expect(nk.longPress).toBe('~');
  });
});
