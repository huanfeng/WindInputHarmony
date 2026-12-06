// 移植自安卓 app/src/test/.../settings/KeymapEditModelTest.kt（用例一一对应）
// 键盘区的 KeyDef / KeyAction / KeyOutput / Gesture / KeymapMerge 尚未落地，用模块里的最小本地类型顶上
import { describe, expect, it } from 'vitest';
import {
  EditKind, EditableKey, EditableKeyAction, FUNC_CHOICES, Gesture, GestureEdits, GestureOverride, IMPLEMENTED_FUNCS,
  KeyOutput, bubbleFromString, bubbleToString, inputOf, keyEditable, kindOf, outputOf, withGesture,
} from '../../../entry/src/main/ets/settings/KeymapEditModel';

/** 照 KeymapMerge.funcLabel：没登记的功能名原样返回 */
function funcLabel(name: string): string {
  const labels: Record<string, string> = {
    select_all: '全选', cut: '剪切', copy: '复制', paste: '粘贴', undo: '撤销', redo: '重做', para_start: '行首',
    para_end: '行末', clipboard: '剪贴板', symbol_page: '符号', punct_toggle: '标点', one_hand: '单手',
    candidate_2: '次选', candidate_3: '三选', history: '历史',
  };
  return labels[name] ?? name;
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
      expect(IMPLEMENTED_FUNCS.has(f), f).toBe(true);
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
    expect(keyEditable(new EditableKey('z', EditableKeyAction.TEXT))).toBe(true);
    expect(keyEditable(new EditableKey('space', EditableKeyAction.SPACE))).toBe(true);
    expect(keyEditable(new EditableKey('backspace', EditableKeyAction.BACKSPACE))).toBe(false);
    expect(keyEditable(new EditableKey('spacer', EditableKeyAction.SPACER))).toBe(false);
    expect(keyEditable(new EditableKey('', EditableKeyAction.TEXT))).toBe(false);
  });
});
