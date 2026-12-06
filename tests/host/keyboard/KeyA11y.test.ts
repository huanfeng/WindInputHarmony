// 读屏描述文本与节点几何。移植自安卓 androidTest/.../keyboard/A11yActionTest.kt 的两例（描述 + 点击落到回调），
// 其余按 KeyboardView.a11yLabel / populateSideNode / CandidateBarView 节点规则补充。
import { beforeEach, describe, expect, it } from 'vitest';
import {
  KeyA11yState, candidateA11yBox, candidateA11yLabel, keyA11yLabel, sideA11yBox, sideA11yLabel,
} from '../../../entry/src/main/ets/keyboard/KeyA11y';
import { KeyAction, KeyActionKind, KeyboardLayer } from '../../../entry/src/main/ets/keyboard/KeyboardLayout';
import { KeyBounds, KeyboardLogic, KeyboardPlatform, KeySoundKind } from '../../../entry/src/main/ets/keyboard/KeyboardLogic';
import { KeyboardViewListener } from '../../../entry/src/main/ets/inputmethod/ViewContracts';

const IDLE = new KeyA11yState(false, false, false);

class QuietPlatform implements KeyboardPlatform {
  now(): number { return 1000; }
  setTimer(fn: () => void, delayMs: number): number { return 1; }
  clearTimer(id: number): void {}
  haptic(): void {}
  keySound(kind: KeySoundKind): void {}
  measureText(text: string, sizeFp: number): number { return text.length * sizeFp; }
  menuShown(labels: string[], centersY: number[]): void {}
  warn(msg: string): void {}
}

class Rec extends KeyboardViewListener {
  actions: string[] = [];
  onKeyAction(action: KeyAction, shifted: boolean): void {
    this.actions.push(`${action.kind}${action.value}`);
  }
}

/** 与视图一致：节点描述 = 模型当前键面 + 状态（安卓 findVirtualId 按 content-desc 找） */
function descOf(kb: KeyboardLogic, b: KeyBounds): string {
  return keyA11yLabel(b.key.action.kind, b.key.action.value, b.key.label, kb.displayLabel(b.key),
    new KeyA11yState(kb.splitMode, kb.isShiftLocked, kb.isShifted));
}

describe('KeyA11y 描述文本', () => {
  it('functionKeysSayWhatTheyDo', () => {
    const f = (k: KeyActionKind): string => keyA11yLabel(k, '', '', '', IDLE);
    expect(f(KeyActionKind.BACKSPACE)).toBe('删除');
    expect(f(KeyActionKind.SPACE)).toBe('空格');
    expect(f(KeyActionKind.SWITCH_LANG)).toBe('中英切换');
    expect(f(KeyActionKind.EMOJI)).toBe('表情');
    expect(f(KeyActionKind.SYMBOL_PAGE)).toBe('符号');
    expect(f(KeyActionKind.NUMBER_PAD)).toBe('数字键盘');
    expect(f(KeyActionKind.CLEAR_INPUT)).toBe('重输');
    expect(f(KeyActionKind.SHIFT)).toBe('上档');
  });

  it('shiftReadingFollowsState', () => {
    const f = (s: KeyA11yState): string => keyA11yLabel(KeyActionKind.SHIFT, '', '', '', s);
    expect(f(new KeyA11yState(false, false, true))).toBe('上档，已开');
    expect(f(new KeyA11yState(false, true, true))).toBe('大写锁定');
    expect(f(new KeyA11yState(true, true, true))).toBe('分词');
  });

  it('letterAndEnterReadDisplayLabel', () => {
    expect(keyA11yLabel(KeyActionKind.TEXT, 'q', 'q', 'Q', IDLE)).toBe('Q');
    expect(keyA11yLabel(KeyActionKind.ENTER, '', '换行', '确定', IDLE)).toBe('确定');
  });

  it('keypadReadsDigitAndLetters_separatorReadsSplit', () => {
    expect(keyA11yLabel(KeyActionKind.KEYPAD, '2', 'ABC', 'ABC', IDLE)).toBe('2 ABC');
    expect(keyA11yLabel(KeyActionKind.KEYPAD, '\'', '分词', '分词', IDLE)).toBe('分词');
  });

  it('sideCellsReadSymbolOrCustomize', () => {
    expect(sideA11yLabel(0, ['，', '。'], true)).toBe('左列·，');
    expect(sideA11yLabel(2, ['，', '。'], true)).toBe('自定义');
    expect(sideA11yLabel(2, ['，', '。'], false)).toBeNull();
    expect(sideA11yLabel(5, ['，', '。'], true)).toBeNull();
  });

  it('candidateReadsCommentAsCode', () => {
    expect(candidateA11yLabel('式', 'a')).toBe('式，编码 a');
    expect(candidateA11yLabel('工', '')).toBe('工');
  });
});

describe('KeyA11y 节点几何', () => {
  it('candidateBoxIsClampedToViewport', () => {
    // 内容 [100,200) 滚动 150、视口宽 300：只看得见 [0,50)
    const box = candidateA11yBox(100, 200, 150, 300, 40)!;
    expect([box.x, box.width, box.height]).toEqual([0, 50, 40]);
    // 右边出视口：[250,400) 滚 0、视口 300 → [250,300)
    const r = candidateA11yBox(250, 400, 0, 300, 40)!;
    expect([r.x, r.width]).toEqual([250, 50]);
  });

  it('candidateOutsideViewportHasNoNode', () => {
    expect(candidateA11yBox(0, 100, 100, 300, 40)).toBeNull();
    expect(candidateA11yBox(400, 500, 0, 300, 40)).toBeNull();
  });

  it('sideCellHalfScrolledReportsVisiblePart', () => {
    const b = sideA11yBox(0, -20, 60, 30, 0, 200)!;
    expect([b.y, b.height]).toEqual([0, 30]);
    expect(sideA11yBox(0, -80, 60, -10, 0, 200)).toBeNull();
  });
});

// A11yActionTest.clickingKeyNodeTypesTheKey：读屏双击键节点与手指点按走同一条路
describe('KeyA11y 点击节点 = 按键', () => {
  let kb: KeyboardLogic;
  let rec: Rec;
  beforeEach(() => {
    kb = new KeyboardLogic(new QuietPlatform());
    rec = new Rec();
    kb.listener = rec;
    kb.setWidth(400);
  });

  function indexByDesc(desc: string): number {
    const i = kb.keyBounds.findIndex((b) => descOf(kb, b) === desc);
    if (i < 0) {
      throw new Error(`找不到描述为「${desc}」的节点`);
    }
    return i;
  }

  it('clickingKeyNodeTypesTheKey', () => {
    expect(kb.currentLayer).toBe(KeyboardLayer.LETTERS);
    expect(kb.a11yClickKey(indexByDesc('Q'))).toBe(true);
    expect(kb.a11yClickKey(indexByDesc('删除'))).toBe(true);
    expect(rec.actions).toEqual(['Textq', 'Backspace']);
  });

  it('clickingOutOfRangeNodeIsIgnored', () => {
    expect(kb.a11yClickKey(-1)).toBe(false);
    expect(kb.a11yClickKey(9999)).toBe(false);
    expect(rec.actions).toEqual([]);
  });

  it('clickingShiftNodeTogglesShiftAndChangesReading', () => {
    kb.a11yClickKey(indexByDesc('上档'));
    expect(kb.isShifted).toBe(true);
    expect(descOf(kb, kb.keyBounds[indexByDesc('上档，已开')])).toBe('上档，已开');
  });
});
