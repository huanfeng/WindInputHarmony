// 软键盘面板页（Panel.setUiContent 加载）。只管画与把按键报给 ImeController，不做输入判断。
//
// 布局首轮写死（26 键 + 数字符号层），安卓版的 TOML 布局、长按副字符、上滑等见 IMPLEMENTATION_PLAN Stage 4。

import {
  ImeController, KeyAction, BAR_HEIGHT, KEY_ROW_HEIGHT, PANEL_PADDING,
} from '../inputmethod/ImeController';
import { KeyboardState, KeyLayer, ShiftState, STATE_KEY } from '../inputmethod/KeyboardState';

/** 一个键的定义 */
class KeyDef {
  label: string;
  action: KeyAction;
  /** CHAR / LITERAL 的字符 */
  text: string;
  weight: number;
  /** 功能键（底色区分） */
  fn: boolean;

  constructor(label: string, action: KeyAction, text: string, weight: number, fn: boolean) {
    this.label = label;
    this.action = action;
    this.text = text;
    this.weight = weight;
    this.fn = fn;
  }
}

function chars(s: string): KeyDef[] {
  const out: KeyDef[] = [];
  for (const c of s.split('')) {
    out.push(new KeyDef(c, KeyAction.CHAR, c, 1, false));
  }
  return out;
}

function fnKey(label: string, action: KeyAction, weight: number): KeyDef {
  return new KeyDef(label, action, '', weight, true);
}

/** 半个键宽的留白（第二行字母居中） */
function gap(weight: number): KeyDef {
  return new KeyDef('', KeyAction.LITERAL, '', weight, false);
}

const REPEAT_DELAY_MS = 400;
const REPEAT_INTERVAL_MS = 60;

@Entry
@Component
struct Keyboard {
  @StorageLink(STATE_KEY) st: KeyboardState = new KeyboardState();
  private repeatTimer: number = -1;
  private repeatInterval: number = -1;

  private rows(): KeyDef[][] {
    const comma = this.st.latinInput ? ',' : '，';
    const period = this.st.latinInput ? '.' : '。';
    const lang = this.st.latinInput ? '英' : '中';
    const bottom: KeyDef[] = [
      fnKey(this.st.layer === KeyLayer.ALPHA ? '123' : 'ABC', KeyAction.LAYER, 1.5),
      new KeyDef(comma, KeyAction.CHAR, ',', 1, false),
      new KeyDef(this.st.schemaName, KeyAction.SPACE, '', 4.5, false),
      new KeyDef(period, KeyAction.CHAR, '.', 1, false),
      fnKey(lang, KeyAction.LANGUAGE, 1),
      fnKey(this.st.enterLabel, KeyAction.ENTER, 1.5),
    ];
    if (this.st.layer === KeyLayer.NUMBER) {
      return [
        chars('1234567890'),
        chars('-/:;()@"&?'),
        [new KeyDef('#', KeyAction.CHAR, '#', 1.5, true)].concat(chars('%*+=_!\'')).concat([fnKey('⌫', KeyAction.BACKSPACE, 1.5)]),
        bottom,
      ];
    }
    const upper = this.st.shift !== ShiftState.OFF;
    const letters = (s: string): KeyDef[] => {
      const keys = chars(s);
      if (upper) {
        for (const k of keys) {
          k.label = k.label.toUpperCase();
        }
      }
      return keys;
    };
    return [
      letters('qwertyuiop'),
      [gap(0.5)].concat(letters('asdfghjkl')).concat([gap(0.5)]),
      [fnKey(this.st.shift === ShiftState.LOCKED ? '⇪' : '⇧', KeyAction.SHIFT, 1.5)]
        .concat(letters('zxcvbnm')).concat([fnKey('⌫', KeyAction.BACKSPACE, 1.5)]),
      bottom,
    ];
  }

  // ── 退格长按连删 ──────────────────────────────────────────────

  private startRepeat(): void {
    this.stopRepeat();
    ImeController.get().onKey(KeyAction.BACKSPACE, '');
    this.repeatTimer = setTimeout(() => {
      this.repeatInterval = setInterval(() => {
        ImeController.get().onKey(KeyAction.BACKSPACE, '');
      }, REPEAT_INTERVAL_MS);
    }, REPEAT_DELAY_MS);
  }

  private stopRepeat(): void {
    if (this.repeatTimer >= 0) {
      clearTimeout(this.repeatTimer);
      this.repeatTimer = -1;
    }
    if (this.repeatInterval >= 0) {
      clearInterval(this.repeatInterval);
      this.repeatInterval = -1;
    }
  }

  aboutToDisappear(): void {
    this.stopRepeat();
  }

  // ── 候选栏 ────────────────────────────────────────────────────

  @Builder
  candidateBar() {
    Column() {
      if (this.st.preedit.length > 0) {
        Text(this.st.preedit)
          .fontSize(13)
          .fontColor($r('app.color.key_text_secondary'))
          .height(16)
          .width('100%')
          .padding({ left: 8 })
      }
      if (this.st.candidates.length > 0) {
        List({ space: 2 }) {
          ForEach(this.st.candidates, (item: string, index: number) => {
            ListItem() {
              Text(item)
                .fontSize(18)
                .fontColor(index === this.st.selected ? $r('app.color.accent') : $r('app.color.key_text'))
                .padding({ left: 10, right: 10 })
                .height('100%')
            }
            .onClick(() => {
              ImeController.get().selectCandidate(index);
            })
          }, (item: string, index: number) => index + ':' + item)
        }
        .listDirection(Axis.Horizontal)
        .scrollBar(BarState.Off)
        .layoutWeight(1)
        .width('100%')
        .onReachEnd(() => {
          ImeController.get().loadMoreCandidates();
        })
      } else {
        this.toolRow()
      }
    }
    .height(BAR_HEIGHT)
    .width('100%')
  }

  @Builder
  toolRow() {
    Row() {
      Text(this.st.modeLabel)
        .fontSize(16)
        .fontColor($r('app.color.accent'))
        .width(40)
        .height('100%')
        .textAlign(TextAlign.Center)
        .onClick(() => {
          ImeController.get().nextSchema();
        })
      Text(this.st.ready ? this.st.toast : '正在准备词库…')
        .fontSize(14)
        .fontColor($r('app.color.key_text_secondary'))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text('⌄')
        .fontSize(22)
        .fontColor($r('app.color.key_text'))
        .width(44)
        .height('100%')
        .textAlign(TextAlign.Center)
        .onClick(() => {
          ImeController.get().hideKeyboard();
        })
    }
    .layoutWeight(1)
    .width('100%')
  }

  // ── 键 ────────────────────────────────────────────────────────

  @Builder
  keyCell(k: KeyDef) {
    if (k.label.length === 0 && k.action === KeyAction.LITERAL) {
      Blank().layoutWeight(k.weight)
    } else {
      Text(k.label)
        .fontSize(k.label.length > 2 ? 14 : 20)
        .fontColor($r('app.color.key_text'))
        .textAlign(TextAlign.Center)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .height('100%')
        .layoutWeight(k.weight)
        .margin({ left: 3, right: 3, top: 4, bottom: 4 })
        .borderRadius(6)
        .backgroundColor(this.keyColor(k))
        .stateStyles({
          pressed: {
            .backgroundColor($r('app.color.key_pressed'))
          }
        })
        .onTouch((e: TouchEvent) => {
          if (k.action !== KeyAction.BACKSPACE) {
            return;
          }
          if (e.type === TouchType.Down) {
            this.startRepeat();
          } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
            this.stopRepeat();
          }
        })
        .onClick(() => {
          if (k.action !== KeyAction.BACKSPACE) {
            ImeController.get().onKey(k.action, k.text);
          }
        })
    }
  }

  private keyColor(k: KeyDef): ResourceColor {
    if (k.action === KeyAction.SHIFT && this.st.shift === ShiftState.LOCKED) {
      return $r('app.color.key_pressed');
    }
    return k.fn ? $r('app.color.key_fn_bg') : $r('app.color.key_bg');
  }

  build() {
    Column() {
      this.candidateBar()
      ForEach(this.rows(), (row: KeyDef[], r: number) => {
        Row() {
          ForEach(row, (k: KeyDef) => {
            this.keyCell(k)
          }, (k: KeyDef, i: number) => r + ':' + i + ':' + k.label)
        }
        .height(KEY_ROW_HEIGHT)
        .width('100%')
      }, (row: KeyDef[], r: number) => r + ':' + row.map((k: KeyDef) => k.label).join(''))
    }
    .width('100%')
    .height('100%')
    .padding({ top: PANEL_PADDING, bottom: PANEL_PADDING, left: 2, right: 2 })
    .backgroundColor($r('app.color.keyboard_bg'))
  }
}
