// KeyboardLogic（安卓 KeyboardView.kt 的手势与状态）的行为测试。安卓侧没有 KeyboardView 的 JVM 单测
// （靠 e2e 覆盖），这里按安卓源码的行为逐条写：点按、Shift、长按气泡、上滑、空格移光标、退格、
// 中英键菜单、多指 rollover、左列。
import { beforeEach, describe, expect, it } from 'vitest';
import { KeyOptions, KeyboardViewListener } from '../../../entry/src/main/ets/inputmethod/ViewContracts';
import { KeyAction, KeyActionKind, KeyboardLayer, KeyboardLayouts } from '../../../entry/src/main/ets/keyboard/KeyboardLayout';
import {
  KeyBounds, KeyboardLogic, KeyboardPlatform, KeySoundKind, TouchPoint,
} from '../../../entry/src/main/ets/keyboard/KeyboardLogic';
import { KEY_POPUP_EXTENT_VP, PopupKind, popupMarginVp } from '../../../entry/src/main/ets/keyboard/KeyPopupState';
import { BackspaceBubble } from '../../../entry/src/main/ets/keyboard/BackspaceGestureMachine';
import { KeyGeom } from '../../../entry/src/main/ets/keyboard/TouchCode';

class Timer {
  constructor(public id: number, public at: number, public fn: () => void) {}
}

class FakePlatform implements KeyboardPlatform {
  t = 1000;
  timers: Timer[] = [];
  nextId = 1;
  haptics = 0;
  menus: string[] = [];

  now(): number {
    return this.t;
  }

  setTimer(fn: () => void, delayMs: number): number {
    const id = this.nextId++;
    this.timers.push(new Timer(id, this.t + delayMs, fn));
    return id;
  }

  clearTimer(id: number): void {
    this.timers = this.timers.filter((x) => x.id !== id);
  }

  haptic(): void {
    this.haptics++;
  }

  keySound(kind: KeySoundKind): void {}

  measureText(text: string, sizeFp: number): number {
    return text.length * sizeFp;
  }

  menuShown(labels: string[], centersY: number[]): void {
    this.menus.push(labels.join('|'));
  }

  warn(msg: string): void {}

  advance(ms: number): void {
    const end = this.t + ms;
    for (;;) {
      const due = this.timers.filter((x) => x.at <= end).sort((a, b) => a.at - b.at)[0];
      if (due === undefined) {
        break;
      }
      this.timers = this.timers.filter((x) => x !== due);
      this.t = Math.max(this.t, due.at);
      due.fn();
    }
    this.t = end;
  }
}

class Rec extends KeyboardViewListener {
  log: string[] = [];
  options: KeyOptions | null = null;
  restorable = false;

  onKeyAction(action: KeyAction, shifted: boolean): void {
    this.log.push(`key ${action.kind}${action.value ? '(' + action.value + ')' : ''}${shifted ? ' S' : ''}`);
  }

  onCursorMove(delta: number): void {
    this.log.push(`cursor ${delta}`);
  }

  onBackspaceSelect(count: number): void {
    this.log.push(`select ${count}`);
  }

  onBackspaceSwipeDelete(): void {
    this.log.push('swipeDelete');
  }

  onBackspaceDeleteBeforeCursor(): void {
    this.log.push('deleteBefore');
  }

  onBackspaceClearAll(): void {
    this.log.push('clearAll');
  }

  onBackspaceRestore(): void {
    this.log.push('restore');
  }

  canRestoreDeleted(): boolean {
    return this.restorable;
  }

  onKeyLongPress(action: KeyAction): void {
    this.log.push(`long ${action.kind}`);
  }

  longPressOptions(action: KeyAction): KeyOptions | null {
    return action.kind === KeyActionKind.SWITCH_LANG ? this.options : null;
  }

  onLongPressOption(action: KeyAction, index: number | null): void {
    this.log.push(`option ${action.kind} ${index}`);
  }

  onSideCustomize(t9: boolean): void {
    this.log.push(`customize ${t9}`);
  }

  onSideReading(index: number): void {
    this.log.push(`reading ${index}`);
  }

  /** 落点与按键的先后：`touch x,y` / `key …` / `touch off`（不进 log，免得别的用例都要改） */
  touchLog: string[] = [];
  geom: KeyGeom[] = [];
  geomReports = 0;

  onKeyTouch(x: number, y: number, valid: boolean): void {
    this.touchLog.push(valid ? `touch ${x},${y}` : 'touch off');
  }

  onKeyGeometry(keys: KeyGeom[]): void {
    this.geom = keys;
    this.geomReports++;
  }
}

let p: FakePlatform;
let kb: KeyboardLogic;
let rec: Rec;

function keyOf(pred: (b: KeyBounds) => boolean): KeyBounds {
  const b = kb.keyBounds.find(pred);
  if (b === undefined) {
    throw new Error('key not found');
  }
  return b;
}

function textKey(c: string): KeyBounds {
  return keyOf((b) => b.key.action.isTextChar(c));
}

function actionKey(kind: KeyActionKind): KeyBounds {
  return keyOf((b) => b.key.action.kind === kind);
}

function tap(b: KeyBounds, id = 0): void {
  kb.onDown(id, b.rect.centerX, b.rect.centerY);
  p.advance(20);
  kb.onUp(id);
}

/** 逐步移动（每步 4vp，间隔 8ms） */
function drag(id: number, x0: number, y0: number, x1: number, y1: number): void {
  const steps = Math.max(1, Math.ceil(Math.max(Math.abs(x1 - x0), Math.abs(y1 - y0)) / 4));
  for (let i = 1; i <= steps; i++) {
    p.advance(8);
    kb.onMove([new TouchPoint(id, x0 + (x1 - x0) * i / steps, y0 + (y1 - y0) * i / steps)]);
  }
}

beforeEach(() => {
  p = new FakePlatform();
  kb = new KeyboardLogic(p);
  rec = new Rec();
  kb.listener = rec;
  kb.setWidth(400);
  kb.setOverlayTop(-200);
});

describe('KeyboardLogic', () => {
  // 邻键纠错（安卓 KeyboardView 的 onKeyTouch / onKeyGeometry）
  it('letter_tap_reports_down_point_around_the_key_action', () => {
    const g = textKey('g');
    const x = g.rect.right - 1;
    kb.onDown(0, x, g.rect.centerY);
    p.advance(20);
    kb.onUp(0);
    expect(rec.log).toEqual(['key Text(g)']);
    expect(rec.touchLog).toEqual([`touch ${x},${g.rect.centerY}`, 'touch off']);
  });

  it('non_code_keys_report_no_touch', () => {
    tap(actionKey(KeyActionKind.SPACE));
    tap(actionKey(KeyActionKind.SHIFT));
    tap(textKey('a'));
    // ⇧ 之后的 a 是大写：键面仍是字母键，落点照报，由会话按 shifted 决定用不用
    expect(rec.touchLog.filter((t) => t !== 'touch off').length).toBe(1);
  });

  it('geometry_lists_letter_keys_with_full_pitch_and_follows_resize', () => {
    const before = rec.geomReports;
    kb.setWidth(400);
    kb.setWidth(360);
    expect(rec.geomReports).toBeGreaterThan(before);
    const geom = kb.codeKeyGeometry();
    expect(rec.geom).toEqual(geom);
    expect(geom.map((k) => k.ch).sort().join('')).toBe('abcdefghijklmnopqrstuvwxyz');
    const q = geom.find((k) => k.ch === 'q')!;
    const w = geom.find((k) => k.ch === 'w')!;
    // 含键缝的整格：相邻两键的中心距 = 一个键宽
    expect(w.cx - q.cx).toBeCloseTo(q.w, 5);
    expect(q.cx).toBeCloseTo(textKey('q').rect.centerX, 5);
  });

  it('tap_letter_reports_text_and_clears_highlight_after_min_time', () => {
    const q = textKey('q');
    kb.onDown(0, q.rect.centerX, q.rect.centerY);
    expect(kb.highlightKey).toBe(q.key);
    kb.onUp(0);
    expect(rec.log).toEqual(['key Text(q)']);
    expect(kb.highlightKey).toBe(q.key);
    p.advance(70);
    expect(kb.highlightKey).toBeNull();
  });

  it('tap_in_gap_goes_to_nearest_key_of_row', () => {
    const a = textKey('a');
    // 第 2 行左侧半键缩进里
    kb.onDown(0, 5, a.rect.centerY);
    kb.onUp(0);
    expect(rec.log).toEqual(['key Text(a)']);
  });

  it('drift_out_of_key_cancels_tap', () => {
    const q = textKey('q');
    kb.onDown(0, q.rect.centerX, q.rect.centerY);
    drag(0, q.rect.centerX, q.rect.centerY, q.rect.centerX + 80, q.rect.centerY);
    kb.onUp(0);
    expect(rec.log).toEqual([]);
  });

  it('shift_single_then_letter_resets', () => {
    tap(actionKey(KeyActionKind.SHIFT));
    expect(kb.isShifted).toBe(true);
    tap(textKey('a'));
    expect(rec.log).toEqual(['key Text(a) S']);
    expect(kb.isShifted).toBe(false);
  });

  it('shift_double_tap_locks_and_third_tap_unlocks', () => {
    const sh = actionKey(KeyActionKind.SHIFT);
    tap(sh);
    p.advance(100);
    tap(sh);
    expect(kb.isShiftLocked).toBe(true);
    expect(kb.displayLabel(sh.key)).toBe('⇪');
    tap(textKey('a'));
    tap(textKey('b'));
    expect(rec.log).toEqual(['key Text(a) S', 'key Text(b) S']);
    tap(sh);
    expect(kb.isShiftLocked).toBe(false);
    expect(kb.isShifted).toBe(false);
  });

  it('shift_slow_second_tap_just_toggles_off', () => {
    const sh = actionKey(KeyActionKind.SHIFT);
    tap(sh);
    p.advance(400);
    tap(sh);
    expect(kb.isShiftLocked).toBe(false);
    expect(kb.isShifted).toBe(false);
  });

  it('shift_becomes_split_key_when_composing_with_separator', () => {
    kb.composing = true;
    kb.splitChar = '\'';
    const sh = actionKey(KeyActionKind.SHIFT);
    expect(kb.displayLabel(sh.key)).toBe('分词');
    tap(sh);
    expect(rec.log).toEqual(['key Text(\')']);
  });

  it('shift_ignored_when_composing_chinese_without_separator', () => {
    kb.composing = true;
    tap(actionKey(KeyActionKind.SHIFT));
    expect(kb.isShifted).toBe(false);
  });

  it('auto_caps_is_withdrawn_but_manual_shift_kept', () => {
    kb.setAutoCaps(true);
    expect(kb.isShifted).toBe(true);
    kb.setAutoCaps(false);
    expect(kb.isShifted).toBe(false);
    tap(actionKey(KeyActionKind.SHIFT));
    kb.setAutoCaps(false);
    expect(kb.isShifted).toBe(true);
  });

  it('long_press_letter_shows_popup_with_symbol_initial_and_slide_selects', () => {
    const w = textKey('w');
    kb.onDown(0, w.rect.centerX, w.rect.centerY);
    p.advance(300);
    expect(kb.popup.kind).toBe(PopupKind.CHARS);
    expect(kb.popup.items).toEqual(['W', '2', 'w']);
    expect(kb.popup.selectedIndex).toBe(1);
    // 往左一格 → 大写
    drag(0, w.rect.centerX, w.rect.centerY, w.rect.centerX - 44, w.rect.centerY - 2);
    expect(kb.popup.selectedIndex).toBe(0);
    kb.onUp(0);
    expect(rec.log).toEqual(['key Text(w) S']);
    expect(kb.popup.kind).toBe(PopupKind.NONE);
  });

  it('long_press_hold_still_outputs_symbol', () => {
    const w = textKey('w');
    kb.onDown(0, w.rect.centerX, w.rect.centerY);
    p.advance(350);
    kb.onUp(0);
    expect(rec.log).toEqual(['key Text(2)']);
  });

  it('long_press_popup_slide_down_out_of_key_cancels', () => {
    const w = textKey('w');
    kb.onDown(0, w.rect.centerX, w.rect.centerY);
    p.advance(300);
    drag(0, w.rect.centerX, w.rect.centerY, w.rect.centerX, w.rect.bottom + 10);
    kb.onUp(0);
    expect(rec.log).toEqual([]);
  });

  it('long_press_punct_shows_chinese_forms_but_outputs_ascii', () => {
    const comma = textKey(',');
    kb.onDown(0, comma.rect.centerX, comma.rect.centerY);
    p.advance(300);
    expect(kb.popup.items[0]).toBe('，');
    kb.onUp(0);
    expect(rec.log).toEqual(['key Text(,)']);
  });

  it('swipe_up_shows_bubble_and_commits_secondary_after_threshold', () => {
    const e = textKey('e');
    kb.onDown(0, e.rect.centerX, e.rect.centerY);
    drag(0, e.rect.centerX, e.rect.centerY, e.rect.centerX, e.rect.centerY - 20);
    expect(kb.popup.swipe).not.toBeNull();
    expect(kb.popup.swipe?.armed).toBe(false);
    drag(0, e.rect.centerX, e.rect.centerY - 20, e.rect.centerX, e.rect.centerY - 45);
    expect(kb.popup.swipe?.armed).toBe(true);
    kb.onUp(0);
    expect(rec.log).toEqual(['key Text(3)']);
  });

  // 安卓同：气泡不算长按气泡，退回阈值内抬手照常出主字符
  it('swipe_up_back_below_threshold_outputs_main_char', () => {
    const e = textKey('e');
    kb.onDown(0, e.rect.centerX, e.rect.centerY);
    drag(0, e.rect.centerX, e.rect.centerY, e.rect.centerX, e.rect.centerY - 45);
    drag(0, e.rect.centerX, e.rect.centerY - 45, e.rect.centerX, e.rect.centerY - 20);
    kb.onUp(0);
    expect(rec.log).toEqual(['key Text(e)']);
  });

  it('swipe_up_non_ascii_secondary_is_committed_literally', () => {
    const j = textKey('j');
    kb.onDown(0, j.rect.centerX, j.rect.centerY);
    drag(0, j.rect.centerX, j.rect.centerY, j.rect.centerX, j.rect.centerY - 45);
    kb.onUp(0);
    expect(rec.log).toEqual(['key Commit(”)']);
  });

  it('space_swipe_moves_cursor_in_steps_and_no_space', () => {
    const sp = actionKey(KeyActionKind.SPACE);
    kb.onDown(0, sp.rect.centerX, sp.rect.centerY);
    drag(0, sp.rect.centerX, sp.rect.centerY, sp.rect.centerX + 60, sp.rect.centerY);
    drag(0, sp.rect.centerX + 60, sp.rect.centerY, sp.rect.centerX + 20, sp.rect.centerY);
    kb.onUp(0);
    const moves = rec.log.filter((l) => l.startsWith('cursor'));
    expect(moves.length).toBeGreaterThan(0);
    const deltas = moves.map((l) => Number(l.split(' ')[1]));
    // 起算 16vp 后以 12vp 一步：右滑到 +60 共 3 步，再左回 40vp 共 -3 步
    expect(deltas.filter((d) => d > 0).reduce((a, b) => a + b, 0)).toBe(3);
    expect(deltas.filter((d) => d < 0).reduce((a, b) => a + b, 0)).toBe(-3);
    expect(rec.log.some((l) => l.startsWith('key'))).toBe(false);
  });

  it('space_tap_outputs_space', () => {
    tap(actionKey(KeyActionKind.SPACE));
    expect(rec.log).toEqual(['key Space']);
  });

  it('backspace_tap_and_repeat', () => {
    const bs = actionKey(KeyActionKind.BACKSPACE);
    tap(bs);
    expect(rec.log).toEqual(['key Backspace']);
    rec.log = [];
    kb.onDown(0, bs.rect.centerX, bs.rect.centerY);
    p.advance(300 + 50 * 3 + 10);
    kb.onUp(0);
    expect(rec.log).toEqual(['key Backspace', 'key Backspace', 'key Backspace', 'key Backspace']);
  });

  it('backspace_left_swipe_selects_then_deletes', () => {
    const bs = actionKey(KeyActionKind.BACKSPACE);
    kb.onDown(0, bs.rect.centerX, bs.rect.centerY);
    drag(0, bs.rect.centerX, bs.rect.centerY, bs.rect.centerX - 40, bs.rect.centerY);
    kb.onUp(0);
    expect(rec.log).toEqual(['select 1', 'select 2', 'select 3', 'swipeDelete']);
  });

  it('backspace_up_swipe_deletes_before_cursor_and_up_left_clears', () => {
    const bs = actionKey(KeyActionKind.BACKSPACE);
    kb.onDown(0, bs.rect.centerX, bs.rect.centerY);
    drag(0, bs.rect.centerX, bs.rect.centerY, bs.rect.centerX, bs.rect.centerY - 50);
    expect(kb.backspaceGesture.bubble.visible).toBe(true);
    expect(kb.backspaceGesture.bubble.choice).toBe(BackspaceBubble.BEFORE);
    kb.onUp(0);
    expect(kb.backspaceGesture.bubble.visible).toBe(false);
    kb.onDown(0, bs.rect.centerX, bs.rect.centerY);
    drag(0, bs.rect.centerX, bs.rect.centerY, bs.rect.centerX - 40, bs.rect.centerY - 50);
    kb.onUp(0);
    expect(rec.log).toEqual(['deleteBefore', 'clearAll']);
  });

  it('backspace_down_swipe_restores_only_when_restorable', () => {
    const bs = actionKey(KeyActionKind.BACKSPACE);
    kb.onDown(0, bs.rect.centerX, bs.rect.centerY - 20);
    drag(0, bs.rect.centerX, bs.rect.centerY - 20, bs.rect.centerX, bs.rect.centerY + 30);
    kb.onUp(0);
    // 没有可恢复的删除：下滑不进恢复，照旧是单击
    expect(rec.log).toEqual(['key Backspace']);
    rec.log = [];
    rec.restorable = true;
    kb.onDown(0, bs.rect.centerX, bs.rect.centerY - 20);
    drag(0, bs.rect.centerX, bs.rect.centerY - 20, bs.rect.centerX, bs.rect.centerY + 30);
    expect(kb.backspaceGesture.bubble.choice).toBe(BackspaceBubble.RESTORE_ARMED);
    kb.onUp(0);
    expect(rec.log).toEqual(['restore']);
  });

  it('lang_long_press_menu_selects_by_moving_up', () => {
    rec.options = new KeyOptions(['五笔', '全拼', '切换输入法'], 0);
    const lang = actionKey(KeyActionKind.SWITCH_LANG);
    kb.onDown(0, lang.rect.centerX, lang.rect.centerY);
    p.advance(300);
    expect(kb.popup.kind).toBe(PopupKind.MENU);
    expect(p.menus).toEqual(['五笔|全拼|切换输入法']);
    // 移到第二项（全拼）的行中线
    const y = kb.popup.menuTop + kb.popup.menuRowH * 1.5;
    drag(0, lang.rect.centerX, lang.rect.centerY, lang.rect.centerX, y);
    expect(kb.popup.selectedIndex).toBe(1);
    kb.onUp(0);
    expect(rec.log).toEqual(['option SwitchLang 1']);
  });

  it('lang_long_press_menu_release_on_key_is_cancel', () => {
    rec.options = new KeyOptions(['五笔', '全拼', '切换输入法'], 0);
    const lang = actionKey(KeyActionKind.SWITCH_LANG);
    kb.onDown(0, lang.rect.centerX, lang.rect.centerY);
    p.advance(300);
    drag(0, lang.rect.centerX, lang.rect.centerY, lang.rect.centerX + 3, lang.rect.centerY + 3);
    kb.onUp(0);
    expect(rec.log).toEqual(['option SwitchLang null']);
  });

  it('lang_long_press_without_menu_falls_back_to_long_press', () => {
    const lang = actionKey(KeyActionKind.SWITCH_LANG);
    kb.onDown(0, lang.rect.centerX, lang.rect.centerY);
    p.advance(300);
    kb.onUp(0);
    expect(rec.log).toEqual(['long SwitchLang']);
  });

  it('second_finger_rollover_finishes_first_as_tap', () => {
    const a = textKey('a');
    const s = textKey('s');
    kb.onDown(0, a.rect.centerX, a.rect.centerY);
    kb.onPointerDown(1, s.rect.centerX, s.rect.centerY);
    kb.onPointerUp(0);
    kb.onUp(1);
    expect(rec.log).toEqual(['key Text(a)', 'key Text(s)']);
  });

  it('second_finger_ignored_while_first_is_in_gesture', () => {
    const w = textKey('w');
    const s = textKey('s');
    kb.onDown(0, w.rect.centerX, w.rect.centerY);
    p.advance(300);
    kb.onPointerDown(1, s.rect.centerX, s.rect.centerY);
    kb.onPointerUp(1);
    kb.onUp(0);
    expect(rec.log).toEqual(['key Text(2)']);
  });

  it('switch_symbols_goes_to_number_pad_and_back', () => {
    tap(actionKey(KeyActionKind.SWITCH_SYMBOLS));
    expect(kb.currentLayer).toBe(KeyboardLayer.NUMBER);
    expect(kb.sideRect).not.toBeNull();
    tap(actionKey(KeyActionKind.SWITCH_SYMBOLS));
    expect(kb.currentLayer).toBe(KeyboardLayer.LETTERS);
  });

  it('number_side_column_tap_commits_and_customize_cell', () => {
    kb.sideSymbols = ['+', '-', '*'];
    kb.sideCustomize = true;
    kb.setLayer(KeyboardLayer.NUMBER);
    const side = kb.sideRect!;
    const h = kb.sideItemHeight;
    kb.onDown(0, side.centerX, side.top + h * 0.5);
    kb.onUp(0);
    kb.onDown(0, side.centerX, side.top + h * 3.5);
    kb.onUp(0);
    expect(rec.log).toEqual(['key Commit(+)', 'customize false']);
  });

  it('side_column_drag_scrolls_without_click', () => {
    kb.sideSymbols = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '10'];
    kb.setLayer(KeyboardLayer.NUMBER);
    const side = kb.sideRect!;
    kb.onDown(0, side.centerX, side.bottom - 10);
    drag(0, side.centerX, side.bottom - 10, side.centerX, side.bottom - 60);
    kb.onUp(0);
    expect(rec.log).toEqual([]);
    expect(kb.sideScroll).toBeGreaterThan(0);
  });

  it('t9_readings_column_reports_reading_index', () => {
    kb.layoutProvider = (layer) => layer === KeyboardLayer.LETTERS ? KeyboardLayouts.t9 : KeyboardLayouts.rows(layer);
    kb.sideReadings = ['a', 'b'];
    const side = kb.sideRect!;
    kb.onDown(0, side.centerX, side.top + kb.sideItemHeight * 1.5);
    kb.onUp(0);
    expect(rec.log).toEqual(['reading 1']);
  });

  it('t9_keypad_swipe_up_commits_digit', () => {
    kb.layoutProvider = (layer) => layer === KeyboardLayer.LETTERS ? KeyboardLayouts.t9 : KeyboardLayouts.rows(layer);
    const k2 = keyOf((b) => b.key.action.kind === KeyActionKind.KEYPAD && b.key.action.value === '2');
    kb.onDown(0, k2.rect.centerX, k2.rect.centerY);
    drag(0, k2.rect.centerX, k2.rect.centerY, k2.rect.centerX, k2.rect.centerY - 45);
    kb.onUp(0);
    expect(rec.log).toEqual(['key Commit(2)']);
  });

  it('enter_label_and_composing_confirm', () => {
    const en = actionKey(KeyActionKind.ENTER);
    expect(kb.displayLabel(en.key)).toBe('换行');
    kb.enterLabel = '发送';
    expect(kb.displayLabel(en.key)).toBe('发送');
    kb.composing = true;
    expect(kb.displayLabel(en.key)).toBe('确定');
  });

  it('letters_upper_in_chinese_lower_in_english', () => {
    const q = textKey('q');
    expect(kb.displayLabel(q.key)).toBe('Q');
    kb.latinInput = true;
    expect(kb.englishMode).toBe(true);
    expect(kb.displayLabel(q.key)).toBe('q');
  });

  it('popup_margin_covers_highest_bubble_above_bar', () => {
    expect(KEY_POPUP_EXTENT_VP).toBe(142);
    expect(popupMarginVp(57)).toBe(85);
  });
});
