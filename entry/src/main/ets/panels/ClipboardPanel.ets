// 剪贴板历史面板（移植自安卓 panels/ClipboardWindow.kt）：点击粘贴、置顶、删除、清空（跳过置顶）。
// 存储逻辑在 core/ClipboardStore（纯逻辑，有单测）；系统剪贴板监听留给服务。
// 每行：文本（最多 2 行，末尾省略）、置顶图钮、删除图钮，按钮 44；空列表提示「复制的内容会出现在这里」。
import { Palette } from '../keyboard/Palette';
import { currentPalette } from '../keyboard/PaletteResolve';
import { Glyph } from '../keyboard/PanelGlyph';
import { ClipboardWindowListener } from '../inputmethod/ViewContracts';
import { ClipboardEntry, ClipboardStore } from '../core/ClipboardStore';
import { ClipImages } from '../core/ClipImages';
import { canReadClipboard } from '../ipc/LinkPlatformIo';
import { image } from '@kit.ImageKit';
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
  /** 没允许读系统剪贴板：放系统的粘贴控件（点一下读一次）与去授权的入口 */
  @State pasteButton: boolean = false;
  /** 同步来的图片的缩略图，按 syncId；解不出的不放 */
  @State thumbs: Map<string, image.PixelMap> = new Map<string, image.PixelMap>();
  private decoding: Set<string> = new Set<string>();

  aboutToAppear(): void {
    this.pasteButton = !canReadClipboard();
    if (this.store !== null) {
      this.store.onChanged = (): void => this.model.refresh();
    }
    this.model.refresh();
  }

  aboutToDisappear(): void {
    if (this.store !== null) {
      this.store.onChanged = null;
    }
    this.thumbs.forEach((m: image.PixelMap): void => {
      m.release();
    });
    this.thumbs = new Map<string, image.PixelMap>();
  }

  /** 缩略图是对端发来的：先只读尺寸，过大不解、偏大缩小解 */
  private loadThumb(id: string, png: Uint8Array | null): void {
    if (png === null || png.length === 0 || this.decoding.has(id)) {
      return;
    }
    this.decoding.add(id);
    const src = image.createImageSource(png.slice().buffer as ArrayBuffer);
    src.getImageInfo().then((info: image.ImageInfo): Promise<image.PixelMap> | null => {
      const sample = ClipImages.thumbSampleSize(info.size.width, info.size.height);
      return sample === null ? null : src.createPixelMap({
        desiredSize: { width: Math.ceil(info.size.width / sample), height: Math.ceil(info.size.height / sample) },
      });
    }).then((m: image.PixelMap | null): void => {
      if (m !== null) {
        this.thumbs.set(id, m);
      }
    }).catch((_e: Error): void => {
      // 解不出：只显示文字标签
    }).finally((): void => {
      src.release();
    });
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
  imageRow(entry: ClipboardEntry, id: string) {
    Row() {
      Row() {
        if (this.thumbs.has(id)) {
          Image(this.thumbs.get(id))
            .objectFit(ImageFit.Contain)
            .width(48)
            .height(48)
            .margin({ right: 10 })
        }
        Text(ClipImages.label(entry.from ?? '', entry.imageSize ?? 0))
          .maxLines(2)
          .fontColor(this.model.palette.text)
          .layoutWeight(1)
      }
      .layoutWeight(1)
      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
      .onAppear((): void => this.loadThumb(id, entry.thumb))
      .onClick(() => {
        PanelFeedback.tap();
        if (this.listener !== null) {
          this.listener.onPickImage(id);
        }
      })
      this.actionButton(Glyph.CLOSE, this.model.palette.hint, (): void => {
        if (this.store !== null) {
          this.store.removeSync(id);
        }
      })
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .backgroundColor(this.model.palette.key)
    .margin({ left: 3, right: 3, top: 3 })
  }

  @Builder
  pasteRow() {
    Row() {
      Text('允许自动读取复制的内容 ›')
        .fontSize(13)
        .fontColor(this.model.palette.accentText)
        .layoutWeight(1)
        .padding({ left: 10, top: 10, bottom: 10 })
        .onClick(() => {
          PanelFeedback.tap();
          if (this.listener !== null) {
            this.listener.onClipAccess();
          }
        })
      PasteButton({ icon: PasteIconStyle.LINES, text: PasteDescription.PASTE, buttonType: ButtonType.Capsule })
        .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
          if (result === PasteButtonOnClickResult.SUCCESS && this.listener !== null) {
            this.listener.onReadClip();
          }
        })
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ top: 4, bottom: 4, right: 8 })
  }

  @Builder
  row(entry: ClipboardEntry) {
    Row() {
      Text() {
        // 同步来的条目在前面标出来源设备
        if (entry.from !== null) {
          Span('来自 ' + entry.from + '  ').fontColor(this.model.palette.hint)
        }
        Span(entry.text)
      }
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
          if (this.pasteButton) {
            this.pasteRow()
          }
          if (this.entries().length === 0) {
            Text('复制的内容会出现在这里')
              .fontColor(this.model.palette.hint)
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding({ top: 48 })
          } else {
            ForEach(this.entries(), (entry: ClipboardEntry) => {
              if (entry.syncId !== null && entry.imageSize !== null) {
                this.imageRow(entry, entry.syncId)
              } else {
                this.row(entry)
              }
            }, (entry: ClipboardEntry) => `${entry.text}|${entry.time}|${entry.pinned}|${entry.syncId ?? ''}`)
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
