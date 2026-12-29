// 候选长按提示卡 / 操作菜单的覆盖层（移植自安卓 keyboard/CandidateMenuPopup.kt）。
//
// 面板里不能建子窗，卡片画在面板窗口内：本组件铺满整个面板（顶部透明余量 + 条区 + 键区），
// 放在面板根 Stack 的最上层。卡片落在条区之下、键盘区之上——输入法窗口以外的区域收不到触摸，
// 菜单必须落在窗口里才点得到。点卡外任何地方只收起、不执行动作（覆盖层拦下触摸，
// 不落到底下的键上，「点空白处关菜单」不会顺手打出一个字母）。
import { BarModel } from './BarModel';
import { CandidatePopupModel, PopupMenuItem, PopupMode } from './CandidatePopupModel';
import { FontRun, splitPua } from './BarText';
import { chunk, menuMaxBody, MENU_COLUMNS, tooltipMaxBody, TooltipRow } from './PopupLogic';

const DEFAULT_FAMILY: string = 'HarmonyOS Sans';
const MENU_CELL_HEIGHT: number = 40;
const MENU_CELL_MARGIN: number = 3;

@Component
export struct CandidatePopupLayer {
  @ObjectLink bar: BarModel;
  @ObjectLink popup: CandidatePopupModel;
  /** 面板顶部的透明余量（给气泡 / 卡片留的地方，条区在它之下） */
  topInset: number = 0;
  @State layerHeight: number = 0;
  @State layerWidth: number = 0;

  aboutToAppear(): void {
    const fonts = this.getUIContext().getFont();
    this.popup.ziFonts.attach((family: string, path: string | null): void => {
      if (path === null) {
        fonts.registerFont({ familyName: family, familySrc: $rawfile('data/schemas/wubi86/HeiTiZiGen.ttf') });
      } else {
        fonts.registerFont({ familyName: family, familySrc: 'file://' + path });
      }
    });
  }

  /** 条区之下到面板底的高度（卡片内容最大高度的基准） */
  private keyboardArea(): number {
    return Math.max(this.layerHeight - this.topInset - this.bar.totalHeight, 0);
  }

  /** 带字根字体的文字：私用区那段换字体，其余用系统字体 */
  @Builder
  ziText(text: string, size: number, color: number) {
    Text() {
      ForEach(splitPua(text), (run: FontRun) => {
        Span(run.text).fontFamily(run.pua && this.popup.ziFamily.length > 0 ? this.popup.ziFamily : DEFAULT_FAMILY)
      }, (run: FontRun, i: number): string => `${i}:${this.popup.ziFamily}:${run.text}`)
    }
    .fontSize(size)
    .fontColor(color)
    .width('100%')
  }

  /** 标题行右侧 / 网格里的一格：超宽时缩字号（下限 11）而不是截断 */
  @Builder
  actionCell(label: string, enabled: boolean, current: boolean, fill: boolean, padH: number, onTap: () => void) {
    Text(label)
      .fontSize(14)
      .width(fill ? '100%' : undefined)
      .height(fill ? '100%' : 36)
      .padding({ left: padH, right: padH })
      .maxLines(1)
      .minFontSize(11)
      .maxFontSize(14)
      .textAlign(TextAlign.Center)
      .fontColor(current ? this.bar.palette.accentText : (enabled ? this.bar.palette.popupText : this.bar.palette.hint))
      .fontWeight(current ? FontWeight.Bold : FontWeight.Normal)
      .backgroundColor(current ? this.bar.palette.popupSelected : this.bar.palette.popupBackground)
      .borderRadius(6)
      .enabled(enabled)
      .onClick(() => {
        if (enabled) {
          onTap();
        }
      })
  }

  @Builder
  header() {
    Row() {
      Text(this.popup.title)
        .fontSize(15)
        .fontColor(this.bar.palette.popupText)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .padding({ left: 4, right: 4 })
        .layoutWeight(1)
      if (this.popup.mode === PopupMode.TOOLTIP) {
        // 操作放在标题行右侧：位置固定，不随下面提示的长短上下跑；提示再长也挤不掉它们
        Row() {
          this.actionCell('复制', true, false, false, 14, (): void => this.popup.onCopyTap())
        }
        .margin({ left: 6 })
        if (this.popup.hasMore) {
          Row() {
            this.actionCell('更多操作 ›', true, false, false, 14, (): void => this.popup.onMoreTap())
          }
          .margin({ left: 6 })
        }
      }
    }
    .width('100%')
    .padding({ bottom: 6 })
  }

  @Builder
  tooltipBody() {
    Scroll() {
      Column() {
        ForEach(this.popup.rows, (row: TooltipRow, i: number) => {
          if (row.head) {
            Text(row.text)
              .fontSize(12)
              .fontColor(this.bar.palette.accentText)
              .width('100%')
              .padding({ top: 6, bottom: 2 })
          } else {
            this.ziText(row.text, 15, this.bar.palette.popupText)
          }
        }, (row: TooltipRow, i: number): string => `${i}:${this.popup.ziFamily}:${row.text}`)
      }
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 4, right: 4 })
      .width('100%')
    }
    .scrollBar(BarState.Auto)
    .constraintSize({ maxHeight: tooltipMaxBody(this.keyboardArea()) })
  }

  @Builder
  menuBody() {
    Scroll() {
      Column() {
        ForEach(chunk(this.popup.items, MENU_COLUMNS), (row: PopupMenuItem[], r: number) => {
          Row() {
            ForEach(row, (item: PopupMenuItem) => {
              // ⚠️ 格子等宽等高（安卓 GridLayout 的行默认按基线对齐会让同一行的格子一高一低）
              Column() {
                this.actionCell(item.label, item.enabled, item.current, true, 0,
                  (): void => this.popup.onItemTap(item))
              }
              .layoutWeight(1)
              .height(MENU_CELL_HEIGHT)
              .margin(MENU_CELL_MARGIN)
            }, (item: PopupMenuItem, i: number): string => `${r}:${i}:${item.action}`)
            // 最后一行不足的用占位补齐，格宽才与上面几行一致
            ForEach(new Array<number>(MENU_COLUMNS - row.length).fill(0), (n: number, i: number) => {
              Blank().layoutWeight(1).height(MENU_CELL_HEIGHT).margin(MENU_CELL_MARGIN)
            }, (n: number, i: number): string => `pad${r}:${i}`)
          }
          .width('100%')
        }, (row: PopupMenuItem[], r: number): string => `row${r}`)
      }
      .width('100%')
    }
    .scrollBar(BarState.Auto)
    .constraintSize({ maxHeight: menuMaxBody(this.keyboardArea()) })
  }

  build() {
    Column() {
      if (this.popup.mode !== PopupMode.NONE) {
        // 卡片：圆角 10、面板色底、1 描边；顶边落在条区之下 4
        Column() {
          this.header()
          if (this.popup.mode === PopupMode.TOOLTIP) {
            this.tooltipBody()
          } else {
            this.menuBody()
          }
        }
        .width(Math.max(this.layerWidth - 16, 0))
        .margin({ left: 8, top: this.topInset + this.bar.totalHeight + 4 })
        .padding({ left: 10, top: 8, right: 10, bottom: 10 })
        .backgroundColor(this.bar.palette.panelBackground)
        .borderRadius(10)
        .border({ width: 1, color: this.bar.palette.popupBorder, radius: 10 })
        // 点卡片空白处不算「点外面」
        .onClick(() => {
        })
      }
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Start)
    // 没有卡片时整层不参与命中，键盘照常接触摸；有卡片时整层拦触摸，点外面只收起
    .hitTestBehavior(this.popup.mode === PopupMode.NONE ? HitTestMode.None : HitTestMode.Default)
    .backgroundColor(Color.Transparent)
    .onAreaChange((oldValue: Area, newValue: Area) => {
      this.layerWidth = Number(newValue.width);
      this.layerHeight = Number(newValue.height);
    })
    .onClick(() => this.popup.onShadeTap())
  }
}
