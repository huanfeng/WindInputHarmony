// 文本编辑面板（移植自安卓 panels/TextEditingWindow.kt）：光标移动 / 选择 / 剪切复制粘贴，参考 fcitx5。
// 编辑操作经 Listener 回调服务执行。
//
// 4×3 网格 + 底行撤销 / 重做（各占半行）：
//   全选 ↑ 剪切 行首 / ← 选择 → 行尾 / 复制 ↓ 粘贴 ⌫ / 撤销 重做
// 方向键与「选择」是主键（字母键底色），其余用功能键底色，同主键盘的分法；选择态下「选择」加粗并变强调色。
// 方向键用矢量箭头，与键盘上其他功能图标同一套笔画；⌫ 接退格手势。
import { Palette } from '../keyboard/Palette';
import { currentPalette } from '../keyboard/PaletteResolve';
import { Glyph } from '../keyboard/PanelGlyph';
import { KeyboardDimens } from '../keyboard/KeyboardLayout';
import { BackspaceGestureListener } from '../keyboard/BackspaceGestureMachine';
import { EditAction, TextEditingListener } from '../inputmethod/ViewContracts';
import { BackspaceKey, KeyCell, PanelScaffold, screenWidthVp } from './PanelUi';

/** 一个按钮：文字标注、可选矢量图标 */
class EditKey {
  label: string;
  action: EditAction;
  glyph: Glyph | null;

  constructor(label: string, action: EditAction, glyph: Glyph | null = null) {
    this.label = label;
    this.action = action;
    this.glyph = glyph;
  }

  /** 方向键与「选择」是主键（字母键底色），其余用功能键底色 */
  get primary(): boolean {
    return this.glyph !== null || this.action === EditAction.TOGGLE_SELECT;
  }
}

@Observed
export class TextEditingModel {
  palette: Palette = currentPalette();
  /** 重画计数：选择态变了（服务从别处改的）后调 refreshSelectState */
  rev: number = 0;

  /** 进入面板与每次点按后重读一次选择态 */
  refreshSelectState(): void {
    this.rev++;
  }
}

const ROWS: EditKey[][] = [
  [new EditKey('全选', EditAction.SELECT_ALL), new EditKey('↑', EditAction.UP, Glyph.ARROW_UP),
    new EditKey('剪切', EditAction.CUT), new EditKey('行首', EditAction.HOME)],
  [new EditKey('←', EditAction.LEFT, Glyph.ARROW_LEFT), new EditKey('选择', EditAction.TOGGLE_SELECT),
    new EditKey('→', EditAction.RIGHT, Glyph.ARROW_RIGHT), new EditKey('行尾', EditAction.END)],
  [new EditKey('复制', EditAction.COPY), new EditKey('↓', EditAction.DOWN, Glyph.ARROW_DOWN),
    new EditKey('粘贴', EditAction.PASTE), new EditKey('⌫', EditAction.BACKSPACE)],
  [new EditKey('撤销', EditAction.UNDO), new EditKey('重做', EditAction.REDO)],
];

@Component
export struct TextEditingPanel {
  @ObjectLink model: TextEditingModel;
  listener: TextEditingListener | null = null;
  windowWidth: number = screenWidthVp();
  private backspaceGesture: BackspaceGestureListener | null = null;

  aboutToAppear(): void {
    if (this.listener !== null) {
      this.backspaceGesture = this.listener.editBackspaceGesture();
    }
    this.model.refreshSelectState();
  }

  private selecting(): boolean {
    return this.listener !== null && this.model.rev >= 0 && this.listener.isSelecting();
  }

  private onKey(k: EditKey): void {
    if (this.listener !== null) {
      this.listener.onEditAction(k.action);
    }
    this.model.refreshSelectState();
  }

  @Builder
  editKey(k: EditKey) {
    if (k.action === EditAction.BACKSPACE) {
      BackspaceKey({
        listener: this.backspaceGesture,
        palette: this.model.palette,
        iconColor: this.model.palette.text,
        face: this.model.palette.keySpecial,
        pressedFace: this.model.palette.keyPressed,
        windowWidth: this.windowWidth,
      })
        .layoutWeight(1)
        .height('100%')
    } else {
      KeyCell({
        label: k.label,
        glyph: k.glyph,
        face: k.primary ? this.model.palette.key : this.model.palette.keySpecial,
        pressedFace: this.model.palette.keyPressed,
        textColor: k.action === EditAction.TOGGLE_SELECT && this.selecting() ? this.model.palette.accentText :
        this.model.palette.text,
        fontSize: 16,
        bold: k.action === EditAction.TOGGLE_SELECT && this.selecting(),
        onTap: (): void => this.onKey(k),
      })
        .layoutWeight(1)
        .height('100%')
    }
  }

  build() {
    PanelScaffold({
      title: '编辑',
      palette: this.model.palette,
      windowWidth: this.windowWidth,
      onBack: (): void => {
        if (this.listener !== null) {
          this.listener.onBackToKeyboard();
        }
      },
    }) {
      // 左右留白同主键盘；键缝由键帽格子自己的内缩画出（同符号页）
      Column() {
        ForEach(ROWS, (row: EditKey[], rowIdx: number) => {
          Row() {
            ForEach(row, (k: EditKey) => {
              this.editKey(k)
            }, (k: EditKey) => `${k.action}|${this.selecting()}`)
          }
          .width('100%')
          .layoutWeight(1)
        }, (_row: EditKey[], rowIdx: number) => `${rowIdx}`)
      }
      .width('100%')
      .height('100%')
      .padding({ left: KeyboardDimens.EDGE_PAD_DP, right: KeyboardDimens.EDGE_PAD_DP })
      .backgroundColor(this.model.palette.background)
    }
  }
}
