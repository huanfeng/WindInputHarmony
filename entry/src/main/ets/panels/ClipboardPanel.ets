// 剪贴板历史面板（移植自安卓 panels/ClipboardWindow.kt）：点击粘贴、置顶、删除、清空（跳过置顶）。
// 存储逻辑在 core/ClipboardStore（纯逻辑，有单测）；系统剪贴板监听留给服务。
// 每行：文本（最多 2 行，末尾省略）、置顶图钮、删除图钮，按钮 44；空列表提示「复制的内容会出现在这里」。
import { Palette } from '../keyboard/Palette';
import { currentPalette } from '../keyboard/PaletteResolve';
import { Glyph } from '../keyboard/PanelGlyph';
import { ClipboardWindowListener } from '../inputmethod/ViewContracts';
import { ClipboardEntry, ClipboardStore } from '../core/ClipboardStore';
import { PanelAction, PanelFeedback, PanelGlyphIcon, PanelScaffold, screenWidthVp } from './PanelUi';

@Observed
export class ClipboardModel {
  palette: Palette = currentPalette();
  /** 重画计数：store.onChanged 时由面板自己加；也可由服务手动 refresh */
  rev: number = 0;

  refresh(): void {
    this.rev++;
  }
}

@Component
export struct ClipboardPanel {
  @ObjectLink model: ClipboardModel;
  store: ClipboardStore | null = null;
  listener: ClipboardWindowListener | null = null;
  windowWidth: number = screenWidthVp();

  aboutToAppear(): void {
    if (this.store !== null) {
      this.store.onChanged = (): void => this.model.refresh();
    }
    this.model.refresh();
  }

  aboutToDisappear(): void {
    if (this.store !== null) {
      this.store.onChanged = null;
    }
  }

  private entries(): ClipboardEntry[] {
    return this.store === null || this.model.rev < 0 ? [] : this.store.list();
  }

  /** 条目右侧的小按钮（置顶 / 删除）：矢量图标，与键盘其他功能图标同一套（图标框 = 44 × 0.5） */
  @Builder
  actionButton(glyph: Glyph, tint: number, onTap: () => void) {
    Stack() {
      PanelGlyphIcon({ glyph: glyph, tint: tint, boxSize: 22 })
    }
    .width(44)
    .height(44)
    .onClick(() => {
      PanelFeedback.tap();
      onTap();
    })
  }

  @Builder
  row(entry: ClipboardEntry) {
    Row() {
      Text(entry.text)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .fontColor(this.model.palette.text)
        .layoutWeight(1)
        .padding(10)
        .onClick(() => {
          PanelFeedback.tap();
          if (this.listener !== null) {
            this.listener.onPasteText(entry.text);
          }
        })
      this.actionButton(entry.pinned ? Glyph.PIN : Glyph.PIN_OUTLINE,
        entry.pinned ? this.model.palette.accentText : this.model.palette.hint, (): void => {
        if (this.store !== null) {
          this.store.setPinned(entry.text, !entry.pinned);
        }
      })
      this.actionButton(Glyph.CLOSE, this.model.palette.hint, (): void => {
        if (this.store !== null) {
          this.store.remove(entry.text);
        }
      })
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .backgroundColor(this.model.palette.key)
    .margin({ left: 3, right: 3, top: 3 })
  }

  build() {
    PanelScaffold({
      title: '剪贴板',
      palette: this.model.palette,
      windowWidth: this.windowWidth,
      rightActions: [new PanelAction('清空', (): void => {
        if (this.store !== null) {
          this.store.clearUnpinned();
        }
      })],
      onBack: (): void => {
        if (this.listener !== null) {
          this.listener.onBackToKeyboard();
        }
      },
    }) {
      Scroll() {
        Column() {
          if (this.entries().length === 0) {
            Text('复制的内容会出现在这里')
              .fontColor(this.model.palette.hint)
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding({ top: 48 })
          } else {
            ForEach(this.entries(), (entry: ClipboardEntry) => {
              this.row(entry)
            }, (entry: ClipboardEntry) => `${entry.text}|${entry.time}|${entry.pinned}`)
          }
        }
        .width('100%')
      }
      .align(Alignment.Top)
      .width('100%')
      .height('100%')
      .backgroundColor(this.model.palette.background)
    }
  }
}
