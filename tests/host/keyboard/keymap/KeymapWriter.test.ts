// 移植自安卓 app/src/test/.../keyboard/keymap/KeymapWriterTest.kt（用例一一对应）；
// 另补 outputText：钉住写出文本与安卓逐字一致（安卓侧只测往返）。
import { describe, expect, it } from 'vitest';
import {
  Gesture, GestureMap, GestureOverride, KeyGestureMap, KeyOutput, LayerMap,
} from '../../../../entry/src/main/ets/keyboard/keymap/Keymap';
import { KeymapParser } from '../../../../entry/src/main/ets/keyboard/keymap/KeymapParser';
import { KeymapWriter } from '../../../../entry/src/main/ets/keyboard/keymap/KeymapWriter';
import { parseToml } from '../../_support/toml';

function gm(entries: [Gesture, GestureOverride][]): GestureMap {
  return new Map(entries);
}

function sampleLayers(): LayerMap {
  const keys: KeyGestureMap = new Map<string, GestureMap>([
    ['z', gm([
      [Gesture.SWIPE_UP, new GestureOverride(KeyOutput.text('《'))],
      [Gesture.SWIPE_DOWN, new GestureOverride(KeyOutput.func('paste'))],
      [Gesture.LONG_PRESS, new GestureOverride(null, [KeyOutput.text('〔'), KeyOutput.text('·')])],
    ])],
    ['x2c', gm([[Gesture.SWIPE_UP, new GestureOverride(KeyOutput.template('{date} "引"\\'))]])],
    ['q', gm([[Gesture.SWIPE_DOWN, new GestureOverride(KeyOutput.phrase('rq'))]])],
    ['a', gm([[Gesture.SWIPE_UP, new GestureOverride(KeyOutput.ch('!'))]])],
  ]);
  return new Map([['letters', keys]]);
}

const parse = (text: string) => KeymapParser.parseText(text, parseToml);

describe('KeymapWriter', () => {
  it('roundTripsThroughParser', () => {
    const sample = sampleLayers();
    const back = parse(KeymapWriter.write(sample));
    expect(back.warnings, back.warnings.toString()).toEqual([]);
    expect(back.layers).toEqual(sample);
  });

  it('emptyEditsWriteOnlyHeader', () => {
    const back = parse(KeymapWriter.write(new Map()));
    expect(back.layers.size).toBe(0);
    expect(back.warnings.length).toBe(0);
  });

  it('explicitEmptyBubbleSurvives', () => {
    const m: LayerMap = new Map([['letters', new Map([
      ['comma', gm([[Gesture.LONG_PRESS, new GestureOverride(null, [])]])],
    ])]]);
    expect(parse(KeymapWriter.write(m)).layers).toEqual(m);
  });

  it('outputIsStable', () => {
    const sample = sampleLayers();
    expect(KeymapWriter.write(sample)).toBe(KeymapWriter.write(sample));
  });

  it('outputText', () => {
    expect(KeymapWriter.write(sampleLayers())).toBe(
      '# 由「设置 → 键盘 → 自定义键位」生成，页面会整份重写它；\n' +
      '# 想手写 / 保留自己的注释，请改 keymap.toml（它的优先级更高，不会被页面改动）。\n' +
      'version = 1\n' +
      '\n[layer.letters.key.a]\nswipe_up = { char = "!" }\n' +
      '\n[layer.letters.key.q]\nswipe_down = { phrase = "rq" }\n' +
      '\n[layer.letters.key.x2c]\nswipe_up = { template = "{date} \\"引\\"\\\\" }\n' +
      '\n[layer.letters.key.z]\nswipe_up = { text = "《" }\nswipe_down = { func = "paste" }\n' +
      'long_press = [{ text = "〔" }, { text = "·" }]\n',
    );
  });

  it('quoteEscapesControlChars', () => {
    expect(KeymapWriter.quote('a\nb\t\r"\\\u0001')).toBe('"a\\nb\\t\\r\\"\\\\\\u0001"');
  });
});
