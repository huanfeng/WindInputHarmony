// 移植自安卓 app/src/test/.../keyboard/LayoutParserTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { KeyAction, KeyDef, KeyboardLayouts } from '../../../entry/src/main/ets/keyboard/KeyboardLayout';
import { LayoutParser } from '../../../entry/src/main/ets/keyboard/LayoutRepository';
import { parseToml } from '../_support/toml';
import { readBundled } from '../_support/layoutFiles';

function parse(text: string, warn?: (m: string) => void): KeyDef[][] {
  return LayoutParser.parse(parseToml(text), warn);
}

function weights(row: KeyDef[]): number[] {
  return row.map((k) => k.widthWeight);
}

function bundledLetters(): Map<string, KeyDef> {
  const m = new Map<string, KeyDef>();
  for (const k of parse(readBundled('layouts/qwerty.toml')).flat()) {
    const a = k.action;
    if (a.kind === 'Text' && a.value >= 'a' && a.value <= 'z') {
      m.set(a.value, k);
    }
  }
  return m;
}

function key(m: Map<string, KeyDef>, c: string): KeyDef {
  return m.get(c) as KeyDef;
}

describe('LayoutParser', () => {
  it('spacerAcceptsFloatAndIntegerWidth', () => {
    const rows = parse(`
[[rows]]
key = [ { spacer = 0.5 }, { chars = "ab" }, { spacer = 1 } ]
`);
    expect(rows[0].map((k) => k.action)).toEqual(
      [KeyAction.SPACER, KeyAction.text('a'), KeyAction.text('b'), KeyAction.SPACER]);
    expect(weights(rows[0])).toEqual([0.5, 1, 1, 1]);
  });

  it('letterKeysHaveSwipeButNoLongPress', () => {
    const k = parse('[[rows]]\nkeys = "q"\nswipe = "1"')[0][0];
    expect(k.swipeUp).toBe('1');
    expect(k.longPress).toBe('');
  });

  it('bundledLetterSwipesFollowAssignment', () => {
    const keys = bundledLetters();
    const zh = 'asdfghjkl' + 'zxcvbnm';
    // 小米输入法截图（2026-10-24）；中文 h“ j” m、，英文仅 h' j& m/ 三处不同
    const zhSym = '~!@#%"”*?' + '()-_:;\\';
    for (let i = 0; i < zh.length; i++) {
      expect(key(keys, zh[i]).swipeFor(false), `zh ${zh[i]}`).toBe(zhSym[i]);
    }
    const enSym: Record<string, string> = { h: "'", j: '&', m: '/' };
    for (let i = 0; i < zh.length; i++) {
      expect(key(keys, zh[i]).swipeFor(true), `en ${zh[i]}`).toBe(enSym[zh[i]] ?? zhSym[i]);
    }
  });

  it('letterPopupIsUpperSymbolLowerWithSymbolInitial', () => {
    const l = key(bundledLetters(), 'l');
    expect(l.popupChars(false)).toBe('L?l');
    expect(l.popupInitialIndex(false)).toBe(1);
    const a = key(bundledLetters(), 'a');
    expect(a.popupChars(true)).toBe('A~a');
    expect(a.popupChars(false)).toBe('A~a');
    const j = key(bundledLetters(), 'j');
    expect(j.popupChars(false)).toBe('J”j');
    expect(j.popupChars(true)).toBe('J&j');
    const q = parse('[[rows]]\nkeys = "q"\nswipe = "1"')[0][0];
    expect(q.popupChars(false)).toBe('Q1q');
    const bare = parse('[[rows]]\nkeys = "q"')[0][0];
    expect(bare.popupChars(false)).toBe('qQ');
    expect(bare.popupInitialIndex(false)).toBe(0);
  });

  it('symbolKeysUseSwipeAsLongPress', () => {
    const k = parse('[[rows]]\nkeys = ","\nswipe = "."')[0][0];
    expect(k.longPress).toBe('.');
  });

  it('combinedPunctKeySwitchesOutputByMode', () => {
    const k = parse(`
[[rows]]
key = [ { text = ",", swipe_up = ".", en_text = ".", en_swipe_up = "'" } ]
`)[0][0];
    expect(k.textFor(false)).toBe(',');
    expect(k.swipeFor(false)).toBe('.');
    expect(k.textFor(true)).toBe('.');
    expect(k.swipeFor(true)).toBe("'");
  });

  it('functionKeyHasNoText', () => {
    const k = parse('[[rows]]\nkey = [ { label = "换行", action = "enter", width = 2 } ]')[0][0];
    expect(k.action).toEqual(KeyAction.ENTER);
    expect(k.widthWeight).toBe(2);
    expect(k.textFor(true)).toBeNull();
  });

  /** 随包布局与代码内置布局必须一致：TOML 解析失败时回退内置，两者不同步会让用户看到两套键盘 */
  function assertBundledMatchesBuiltin(file: string, builtin: KeyDef[][]): void {
    const bundled = parse(readBundled(`layouts/${file}`));
    expect(bundled.length).toBe(builtin.length);
    for (let i = 0; i < builtin.length; i++) {
      const b = builtin[i];
      const t = bundled[i];
      expect(t.map((k) => k.action), `${file} row ${i} actions`).toEqual(b.map((k) => k.action));
      expect(t.map((k) => k.label), `${file} row ${i} labels`).toEqual(b.map((k) => k.label));
      expect(weights(t), `${file} row ${i} weights`).toEqual(weights(b));
      expect(t.map((k) => k.swipeUp), `${file} row ${i} swipe`).toEqual(b.map((k) => k.swipeUp));
      expect(t.map((k) => k.enSwipeUp), `${file} row ${i} enSwipe`).toEqual(b.map((k) => k.enSwipeUp));
      expect(t.map((k) => k.longPress), `${file} row ${i} longPress`).toEqual(b.map((k) => k.longPress));
      expect(t.map((k) => k.longPressInitial), `${file} row ${i} longPressInitial`)
        .toEqual(b.map((k) => k.longPressInitial));
      expect(t.map((k) => k.enText), `${file} row ${i} enText`).toEqual(b.map((k) => k.enText));
      expect(t.map((k) => k.rowSpan), `${file} row ${i} rowSpan`).toEqual(b.map((k) => k.rowSpan));
      expect(t.map((k) => k.isAccent), `${file} row ${i} accent`).toEqual(b.map((k) => k.isAccent));
      // 键底色（功能键灰、字母与空格白）也要一致：此前文件里的空格被解析成灰键，内置是白键
      expect(t.map((k) => k.isSpecial), `${file} row ${i} special`).toEqual(b.map((k) => k.isSpecial));
      // 键位 id 也要一致：覆盖按 id 定位，随包与内置两套 id 不同会让覆盖在回退时悄悄失效
      expect(t.map((k) => k.id), `${file} row ${i} id`).toEqual(b.map((k) => k.id));
    }
  }

  it('bundledQwertyMatchesBuiltin', () => assertBundledMatchesBuiltin('qwerty.toml', KeyboardLayouts.qwerty));

  it('bundledSymbolsMatchesBuiltin', () => assertBundledMatchesBuiltin('symbols.toml', KeyboardLayouts.symbols));

  it('bundledNumberMatchesBuiltin', () => assertBundledMatchesBuiltin('number.toml', KeyboardLayouts.number));

  it('bundledT9MatchesBuiltin', () => assertBundledMatchesBuiltin('t9.toml', KeyboardLayouts.t9));

  /** 九宫格编码键：`keypad` 是上报的键字符，分词键是 `'`，上滑是真数字 */
  it('t9KeypadKeysCarryKeyAndDigit', () => {
    const keys = KeyboardLayouts.t9.flat();
    const sep = keys.find((k) => k.action.kind === 'Keypad' && k.action.value === "'") as KeyDef;
    expect(sep.swipeUp).toBe('1');
    expect(sep.id).toBe('kp_separator');
    const two = keys.find((k) => k.action.kind === 'Keypad' && k.action.value === '2') as KeyDef;
    expect(two.label).toBe('ABC');
    expect(two.swipeUp).toBe('2');
    // 长按气泡：大写、数字（初始选中）、小写
    expect(two.popupChars(false)).toBe('ABC2abc');
    expect(two.popupInitialIndex(false)).toBe(3);
    expect(keys.some((k) => k.action.equals(KeyAction.CLEAR_INPUT))).toBe(true);
    // 右下角是换行，右列第三格是 0
    const t9 = KeyboardLayouts.t9;
    expect(t9[t9.length - 1][t9[t9.length - 1].length - 1].action).toEqual(KeyAction.ENTER);
    expect(t9[2][t9[2].length - 1].action).toEqual(KeyAction.commit('0'));
  });

  it('commitKeyBypassesEngineAndCanSwitchInEnglish', () => {
    const k = parse('[[rows]]\nkey = [ { commit = ".", en_text = ";" } ]')[0][0];
    expect(k.action).toEqual(KeyAction.commit('.'));
    expect(k.label).toBe('.');
    expect(k.textFor(false)).toBeNull();
    expect(k.textFor(true)).toBe(';');
  });

  it('rowSpanAccentAndPanelActionsParse', () => {
    const row = parse(`
[[rows]]
key = [
  { label = "←", action = "switch_symbols", accent = true },
  { label = "符号", action = "symbol_page" },
  { label = "1234", action = "number_pad" },
  { label = "换行", action = "enter", row_span = 2 },
]
`)[0];
    expect(row.map((k) => k.isAccent)).toEqual([true, false, false, false]);
    expect(row.map((k) => k.action)).toEqual(
      [KeyAction.SWITCH_SYMBOLS, KeyAction.SYMBOL_PAGE, KeyAction.NUMBER_PAD, KeyAction.ENTER]);
    expect(row.map((k) => k.rowSpan)).toEqual([1, 1, 1, 2]);
  });

  /**
   * 跨行键的下方必须是等宽占位：否则第 4 行的键会画进「换行」底下。
   * 按每行累计权重求键的横向区间来比对，行总权重也必须一致（列才对得齐）。
   */
  it('numberPadSpanningKeyHasSpacerBelow', () => {
    const rows = KeyboardLayouts.number;
    const totals = rows.map((r) => r.reduce((s, k) => s + k.widthWeight, 0));
    expect(new Set(totals).size).toBe(1);
    rows.forEach((row, r) => {
      let x = 0;
      for (const k of row) {
        if (k.rowSpan > 1) {
          let bx = 0;
          // Kotlin 的 first { (bx >= x - 1e-6).also { bx += weight } }：找起点不小于 x 的第一个键
          let below: KeyDef | undefined;
          for (const cand of rows[r + 1]) {
            const hit = bx >= x - 1e-6;
            bx += cand.widthWeight;
            if (hit) {
              below = cand;
              break;
            }
          }
          expect((below as KeyDef).action).toEqual(KeyAction.SPACER);
          expect((below as KeyDef).widthWeight).toBe(k.widthWeight);
        }
        x += k.widthWeight;
      }
    });
  });

  /** 大众布局：每行总权重 10，第 2 行键宽与第 1 行相同（两侧各缩进半键） */
  it('qwertyRowsAllSumToTen', () => {
    KeyboardLayouts.qwerty.forEach((row, i) => {
      const sum = Math.fround(row.reduce((s, k) => s + k.widthWeight, 0));
      expect(Math.abs(sum - 10), `row ${i}`).toBeLessThanOrEqual(0.001);
    });
  });

  // ── 稳定 id（用户键位覆盖的锚点，见 LayoutIds）──

  function ids(file: string): string[] {
    return parse(readBundled(`layouts/${file}`)).flat().map((k) => k.id);
  }

  it('idsAreUniqueNonBlankInEveryBundledLayout', () => {
    for (const f of ['qwerty.toml', 'symbols.toml', 'number.toml']) {
      const all = ids(f);
      expect(all.every((s) => s.trim() !== ''), `${f} 有空 id`).toBe(true);
      expect(new Set(all).size, `${f} id 重复`).toBe(all.length);
    }
  });

  /** 钉死出厂 id 集合：以后无意改键面 / 顺序导致 id 变化，用户的覆盖会静默失效，这里要红 */
  it('qwertyIdsAreStable', () => {
    const all = ids('qwerty.toml');
    expect(all.slice(0, 10)).toEqual(['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p']);
    const set = new Set(all);
    for (const c of 'asdfghjklzxcvbnm') {
      expect(set.has(c), `缺字母键 ${c}`).toBe(true);
    }
    for (const id of ['shift', 'backspace', 'symbol_page', 'switch_symbols', 'comma', 'space', 'period',
      'switch_lang', 'enter']) {
      expect(set.has(id), `缺功能键 ${id}`).toBe(true);
    }
    // 半宽占位：spacer、spacer-2（出现顺序）
    expect(set.has('spacer') && set.has('spacer-2')).toBe(true);
  });

  it('symbolsAndNumberIdsAreStable', () => {
    const sym = new Set(ids('symbols.toml'));
    for (const id of ['1', '0', 'number_pad', 'backspace', 'symbol_page', 'switch_symbols', 'emoji', 'space',
      'enter', 'c_period', 'x5c']) {
      expect(sym.has(id), `symbols 缺 ${id}`).toBe(true);
    }
    const num = new Set(ids('number.toml'));
    for (const id of ['c_1', 'c_0', 'c_9', 'backspace', 'space', 'enter', 'symbol_page', 'switch_symbols',
      'c_period', 'spacer']) {
      expect(num.has(id), `number 缺 ${id}`).toBe(true);
    }
  });

  it('explicitIdWinsAndDuplicatesFallBackWithWarning', () => {
    const warnings: string[] = [];
    const rows = parse(`
[[rows]]
key = [ { text = "a", id = "mine" }, { text = "b", id = "mine" }, { text = "mine" } ]
`, (m) => warnings.push(m));
    expect(rows[0][0].id).toBe('mine');
    expect(rows[0][1].id).toBe('b');
    expect(warnings.length).toBe(1);
    expect(new Set(rows[0].map((k) => k.id)).size).toBe(3);
  });

  it('derivedIdsGetOccurrenceSuffixOnCollision', () => {
    const rows = parse('[[rows]]\nkeys = "aa"\n[[rows]]\nkeys = "a"\n');
    expect(rows.flat().map((k) => k.id)).toEqual(['a', 'a-2', 'a-3']);
  });
});
