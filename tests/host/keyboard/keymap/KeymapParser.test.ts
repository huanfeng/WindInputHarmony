// 移植自安卓 app/src/test/.../keyboard/keymap/KeymapParserTest.kt（用例一一对应）
// 安卓的 tooNewFileIsNeverModifiedOrDeleted 用临时目录真文件；这里用内存 MemFile，断言「读取不改文件内容」。
import { describe, expect, it } from 'vitest';
import { Gesture, KeyOutput, KeymapParseResult } from '../../../../entry/src/main/ets/keyboard/keymap/Keymap';
import { KeymapParser } from '../../../../entry/src/main/ets/keyboard/keymap/KeymapParser';
import { MemFile } from '../../_support/layoutFiles';
import { parseToml } from '../../_support/toml';

const parse = (text: string): KeymapParseResult => KeymapParser.parseText(text, parseToml);

describe('KeymapParser', () => {
  it('emptyFileMeansNoOverrides', () => {
    const r = parse('');
    expect(r.tooNew).toBe(false);
    expect(r.version).toBe(1);
    expect(r.layers.size).toBe(0);
    expect(r.warnings.length).toBe(0);
  });

  it('missingFileMeansNoOverrides', () => {
    expect(KeymapParser.load(new MemFile('nope.toml'), parseToml)).toEqual(KeymapParseResult.empty());
  });

  it('missingVersionIsTreatedAsOne', () => {
    const r = parse('[layer.letters.key.z]\nswipe_up = { text = "《" }\n');
    expect(r.version).toBe(1);
    expect(r.overrideFor('letters', 'z', Gesture.SWIPE_UP)?.output).toEqual(KeyOutput.text('《'));
  });

  it('newerVersionIsIgnoredWholeButFlagged', () => {
    const r = parse('version = 99\n[layer.letters.key.z]\nswipe_up = { text = "x" }\n');
    expect(r.tooNew).toBe(true);
    expect(r.version).toBe(99);
    expect(r.layers.size).toBe(0);
    expect(r.warnings.length).toBe(1);
  });

  it('tooNewFileIsNeverModifiedOrDeleted', () => {
    const f = new MemFile('keymap.toml');
    f.write('version = 5\n');
    expect(KeymapParser.load(f, parseToml).tooNew).toBe(true);
    expect(f.isFile()).toBe(true);
    expect(f.readText()).toBe('version = 5\n');
  });

  it('validSampleParsesAllGestureKinds', () => {
    const r = parse(`
version = 1
[layer.letters.key.z]
swipe_up   = { text = "《" }
swipe_down = { func = "cut" }
long_press = ["〔", "〕", { char = "-" }]
[layer.letters.key.x]
tap = { char = "q" }
swipe_up = { template = "{date}" }
swipe_down = { phrase = "sig" }
[layer.letters.bottom.comma]
long_press = ["，", "；"]
`);
    expect(r.warnings, r.warnings.toString()).toEqual([]);
    expect(r.overrideFor('letters', 'z', Gesture.SWIPE_DOWN)?.output).toEqual(KeyOutput.func('cut'));
    expect(r.overrideFor('letters', 'z', Gesture.LONG_PRESS)?.bubble)
      .toEqual([KeyOutput.text('〔'), KeyOutput.text('〕'), KeyOutput.ch('-')]);
    expect(r.overrideFor('letters', 'x', Gesture.TAP)?.output).toEqual(KeyOutput.ch('q'));
    expect(r.overrideFor('letters', 'x', Gesture.SWIPE_UP)?.output).toEqual(KeyOutput.template('{date}'));
    expect(r.overrideFor('letters', 'x', Gesture.SWIPE_DOWN)?.output).toEqual(KeyOutput.phrase('sig'));
    expect(r.overrideFor('letters', 'comma', Gesture.LONG_PRESS)?.bubble.length).toBe(2);
  });

  it('unknownGestureIsSkippedOthersSurvive', () => {
    const r = parse('[layer.letters.key.z]\nswipe_left = { text = "a" }\nswipe_up = { text = "b" }\n');
    expect(r.overrideFor('letters', 'z', Gesture.TAP)).toBeNull();
    expect(r.overrideFor('letters', 'z', Gesture.SWIPE_UP)?.output).toEqual(KeyOutput.text('b'));
    expect(r.warnings.length).toBe(1);
    expect(r.warnings[0]).toContain('swipe_left');
  });

  it('unknownFuncIsSkippedWithWarning', () => {
    const r = parse('[layer.letters.key.z]\nswipe_up = { func = "rm_rf" }\nswipe_down = { func = "paste" }\n');
    expect(r.overrideFor('letters', 'z', Gesture.SWIPE_UP)).toBeNull();
    expect(r.overrideFor('letters', 'z', Gesture.SWIPE_DOWN)?.output).toEqual(KeyOutput.func('paste'));
    expect(r.warnings.length).toBe(1);
  });

  it('misspelledOutputFieldIsSkipped', () => {
    const r = parse('[layer.letters.key.z]\nswipe_up = { txt = "a" }\nswipe_down = { char = "ab" }\ntap = { text = "" }\n');
    expect(r.layers.size).toBe(0);
    expect(r.warnings.length).toBe(3);
  });

  it('unknownLayerSectionAndTopLevelAreSkippedNotFatal', () => {
    const r = parse(
      'colour = 1\n[layer.weird.key.a]\ntap={text="x"}\n[layer.letters.oops.a]\ntap={text="x"}\n[layer.letters.key.a]\ntap={text="ok"}\n',
    );
    expect(r.overrideFor('letters', 'a', Gesture.TAP)?.output).toEqual(KeyOutput.text('ok'));
    expect(r.warnings.length).toBe(3);
  });

  it('syntaxErrorIgnoresWholeFileWithoutThrowing', () => {
    const r = parse('version = \n[[[');
    expect(r.tooNew).toBe(false);
    expect(r.layers.size).toBe(0);
    expect(r.warnings.length).toBe(1);
  });

  it('badVersionTypeFallsBackToOne', () => {
    const r = parse('version = "two"\n[layer.letters.key.a]\ntap = { text = "x" }\n');
    expect(r.version).toBe(1);
    expect(r.warnings.length).toBe(1);
    expect(r.overrideFor('letters', 'a', Gesture.TAP)?.output).toEqual(KeyOutput.text('x'));
  });

  it('emptyLongPressArrayIsAValidOverrideMeaningNoBubble', () => {
    const r = parse('[layer.letters.bottom.period]\nlong_press = []\n');
    expect(r.overrideFor('letters', 'period', Gesture.LONG_PRESS)?.bubble).toEqual([]);
  });
});
