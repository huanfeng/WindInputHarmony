// 移植自安卓 app/src/test/.../settings/KeymapEditModelTest.kt（用例一一对应）
// 类型取键盘区的正式导出（KeyDef / KeyAction / KeyOutput / Gesture / KeymapMerge）
import { describe, expect, it } from 'vitest';
import {
  EditKind, FUNC_CHOICES, GestureEdits, bubbleFromString, bubbleToString, inputOf, keyEditable, kindOf, outputOf,
  withGesture,
} from '../../../entry/src/main/ets/settings/KeymapEditModel';
import { KeyAction, KeyDef } from '../../../entry/src/main/ets/keyboard/KeyboardLayout';
import { Gesture, GestureOverride, KeyOutput } from '../../../entry/src/main/ets/keyboard/keymap/Keymap';
import { IMPLEMENTED_FUNCS, KeymapMerge } from '../../../entry/src/main/ets/keyboard/keymap/KeymapMerge';

function funcLabel(name: string): string {
  return KeymapMerge.funcLabel(name);
}

function keyOf(id: string, action: KeyAction): KeyDef {
  return new KeyDef(id, action).withId(id);
}

describe('KeymapEditModel', () => {
  it('outputRoundTripPerKind', () => {
    const cases: Array<[EditKind, string]> = [
      [EditKind.TEXT, '《'],
      [EditKind.TEXT, '……'],
      [EditKind.TEMPLATE, '今天{date_cn}'],
      [EditKind.PHRASE, 'rq'],
      [EditKind.FUNC, 'paste'],
    ];
    for (const [kind, input] of cases) {
      const o = outputOf(kind, input);
      expect(kindOf(o)).toBe(kind);
      expect(inputOf(o)).toBe(input);
    }
  });

  it('emptyInputNoneAndUnknownFuncGiveNoOverride', () => {
    expect(outputOf(EditKind.NONE, 'x')).toBeNull();
    expect(outputOf(EditKind.TEXT, '')).toBeNull();
    expect(outputOf(EditKind.FUNC, 'format_disk')).toBeNull();
    expect(outputOf(EditKind.FUNC, 'history')).toBeNull(); // 白名单里有但未实现
  });

  it('funcChoicesAreAllImplementedAndLabelled', () => {
    for (const f of FUNC_CHOICES) {
      expect(IMPLEMENTED_FUNCS.includes(f), f).toBe(true);
      expect(funcLabel(f) !== f, f).toBe(true);
    }
  });

  it('bubbleStringIsPerCharDedupedAndTrimmed', () => {
    const items = bubbleFromString(' 《 》，《 ');
    expect(items.map((it) => inputOf(it))).toEqual(['《', '》', '，']);
    expect(bubbleToString(items)).toBe('《》，');
    expect(bubbleFromString('  ').length).toBe(0);
  });

  it('withGestureAddsRemovesAndPrunesEmptyKeys', () => {
    let e: GestureEdits = new Map();
    e = withGesture(e, 'z', Gesture.SWIPE_UP, new GestureOverride(KeyOutput.text('《')));
    e = withGesture(e, 'z', Gesture.SWIPE_DOWN, new GestureOverride(KeyOutput.func('cut')));
    expect(new Set(e.get('z')!.keys())).toEqual(new Set([Gesture.SWIPE_UP, Gesture.SWIPE_DOWN]));
    e = withGesture(e, 'z', Gesture.SWIPE_UP, null);
    expect(new Set(e.get('z')!.keys())).toEqual(new Set([Gesture.SWIPE_DOWN]));
    e = withGesture(e, 'z', Gesture.SWIPE_DOWN, null);
    expect(e.size).toBe(0);
  });

  it('editableKeys', () => {
    expect(keyEditable(keyOf('z', KeyAction.text('z')))).toBe(true);
    expect(keyEditable(keyOf('space', KeyAction.SPACE))).toBe(true);
    expect(keyEditable(keyOf('backspace', KeyAction.BACKSPACE))).toBe(false);
    expect(keyEditable(keyOf('spacer', KeyAction.SPACER))).toBe(false);
    expect(keyEditable(keyOf('', KeyAction.text('z')))).toBe(false);
  });
});

// 以下是鸿蒙侧新增：页面与文件之间的换算（安卓在 KeymapEditorSection.kt 的 Compose 里，不单测）
import { KeymapParser } from '../../../entry/src/main/ets/keyboard/keymap/KeymapParser';
import { EDIT_LAYER, editorFileText, editsOfLayers, keymapEntrySummary, keymapResetAllText } from '../../../entry/src/main/ets/settings/KeymapEditModel';
import { parseToml } from '../_support/toml';

describe('KeymapEditModel 落盘', () => {
  it('emptyEditsMeanDeleteFile', () => {
    expect(editorFileText(new Map())).toBeNull();
  });

  it('writeThenParseRoundTripsSwipeUpAndBubble', () => {
    let e: GestureEdits = new Map();
    e = withGesture(e, 'q', Gesture.SWIPE_UP, new GestureOverride(KeyOutput.text('《')));
    e = withGesture(e, 'q', Gesture.LONG_PRESS, new GestureOverride(null, bubbleFromString('「」')));
    e = withGesture(e, 'a', Gesture.SWIPE_DOWN, new GestureOverride(KeyOutput.func('paste')));
    const text = editorFileText(e) as string;
    expect(text).toContain('[layer.letters.key.q]');
    const back = editsOfLayers(KeymapParser.parseText(text, parseToml).layers);
    expect(new Set(back.keys())).toEqual(new Set(['q', 'a']));
    expect(inputOf(back.get('q')!.get(Gesture.SWIPE_UP)!.output)).toBe('《');
    expect(bubbleToString(back.get('q')!.get(Gesture.LONG_PRESS)!.bubble)).toBe('「」');
    expect(kindOf(back.get('a')!.get(Gesture.SWIPE_DOWN)!.output)).toBe(EditKind.FUNC);
    expect(EDIT_LAYER).toBe('letters');
  });

  it('otherLayersAreIgnoredWhenReading', () => {
    const r = KeymapParser.parseText('version = 1\n[layer.number.key.n1]\nswipe_up = { text = "x" }\n', parseToml);
    expect(editsOfLayers(r.layers).size).toBe(0);
  });

  it('entrySummaryAndResetText', () => {
    expect(keymapEntrySummary(0)).toBe('点选键盘上的键，改它的上滑 / 下滑 / 长按');
    expect(keymapEntrySummary(3)).toBe('已自定义 3 个键');
    expect(keymapResetAllText(2)).toBe('本页自定义的 2 个键都回到出厂 / 预设。手写的 keymap.toml 不受影响。');
  });
});
