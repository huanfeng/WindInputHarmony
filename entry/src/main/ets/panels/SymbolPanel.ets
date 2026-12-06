// 分类符号页（移植自安卓 panels/SymbolWindow.kt）：上面 3 行是和键盘同样样式的符号键，
// 底部一行是 返回 · 横滑分类 tab · 锁定 · ⌫。
//
// - 符号区能上下滚（日文、序号一类一页放不下），⌫ 在底行，「返回」直接回进来前的那一层
//   （123 层或数字键盘）。
// - 点一个符号后回到进来前的那一层；底行的锁定键锁上后改为停在本页，连着打几个符号时不用每次重进三层。
//   锁定态由宿主持久化（isSymbolLocked / onSymbolLockChanged）。
// - 符号原样上屏，不经引擎。「最近」只记不刷（正在看的格子不在手指底下挪位）；最近用过的在条区候选行里，
//   由服务经 onSymbolPageShown 接管。
// 保留条区（安卓 keepsBar），与键盘同高，进出时整个输入法不跳。
import { Palette } from '../keyboard/Palette';
import { currentPalette } from '../keyboard/PaletteResolve';
import { Glyph } from '../keyboard/PanelGlyph';
import { KeyboardDimens } from '../keyboard/KeyboardLayout';
import { SymbolWindowListener } from '../inputmethod/ViewContracts';
import { BackspaceGestureListener } from '../keyboard/BackspaceGestureMachine';
import { RecentStore } from '../core/RecentStore';
import { SymbolCategory } from './SymbolPages';
import { SymbolCommon } from './SymbolCommon';
import { PanelMetrics } from './PanelMetrics';
import { BackspaceKey, KeyCell, screenWidthVp } from './PanelUi';
import {
  ScrollThumbController, ThumbRect, ThumbTimer, THUMB_ALPHA, thumbRect,
} from './ScrollThumb';

/** 符号页的状态（安卓 SymbolWindow 的构造参数 categoriesProvider） */
@Observed
export class SymbolModel {
  palette: Palette = currentPalette();
  /** 分类（来自 SymbolPagesLoader.load()）；读不到时为空，页面只剩「常用」 */
  categories: SymbolCategory[] = [];
  currentTab: number = 0;
  locked: boolean = false;
}

class TimeoutThumbTimer implements ThumbTimer {
  private id: number = -1;

  postDelayed(delayMs: number, task: () => void): void {
    this.cancel();
    this.id = setTimeout((): void => {
      this.id = -1;
      task();
    }, delayMs);
  }

  cancel(): void {
    if (this.id >= 0) {
      clearTimeout(this.id);
      this.id = -1;
    }
  }
}

@Component
export struct SymbolPanel {
  @ObjectLink model: SymbolModel;
  listener: SymbolWindowListener | null = null;
  recentStore: RecentStore | null = null;
  windowWidth: number = screenWidthVp();
  @State private items: string[] = [];
  @State private thumbAlpha: number = 0;
  @State private thumbFadeMs: number = 0;
  @State private thumbOffset: number = 0;
  @State private gridWidth: number = 0;
  private scroller: Scroller = new Scroller();
  private backspaceGesture: BackspaceGestureListener | null = null;
  private timer: TimeoutThumbTimer = new TimeoutThumbTimer();
  private thumb: ScrollThumbController = new ScrollThumbController(this.timer, (target: number, ms: number): void => {
    this.thumbFadeMs = ms;
    this.thumbAlpha = target;
  });

  aboutToAppear(): void {
    if (this.listener !== null) {
      this.backspaceGesture = this.listener.symbolBackspaceGesture();
      this.model.locked = this.listener.isSymbolLocked();
      this.listener.onSymbolPageShown(true);
    }
    this.selectTab(0);
  }

  aboutToDisappear(): void {
    this.thumb.dispose();
    if (this.listener !== null) {
      this.listener.onSymbolPageShown(false);
    }
  }

  private tabLabels(): string[] {
    return [SymbolCommon.COMMON_LABEL].concat(this.model.categories.map((c: SymbolCategory): string => c.name));
  }

  private selectTab(index: number): void {
    this.model.currentTab = index;
    this.items = index === 0 ? SymbolCommon.COMMON_DEFAULTS : this.model.categories[index - 1].items;
    this.thumbOffset = 0;
    try {
      this.scroller.scrollToIndex(0);
    } catch (e) {
      // 网格还没挂上（首次进入）：本来就在顶部
    }
    // 换类别 / 打开面板时亮一下，提示这里能上下滑
    setTimeout((): void => this.thumb.flash(), 0);
  }

  private onSymbol(symbol: string): void {
    // 只记不刷：正在看「最近」时不让格子在手指底下挪位（微信也是下次进来才更新）
    if (this.recentStore !== null) {
      this.recentStore.record(symbol);
    }
    if (this.listener === null) {
      return;
    }
    this.listener.onSymbolSelected(symbol);
    if (!this.model.locked) {
      this.listener.onSymbolBack();
    }
  }

  private contentHeight(): number {
    return Math.ceil(this.items.length / SymbolCommon.COLUMNS) * KeyboardDimens.rowHeightPx(1);
  }

  private thumbGeometry(): ThumbRect | null {
    return thumbRect(this.contentHeight(), SymbolCommon.GRID_ROWS * KeyboardDimens.rowHeightPx(1), this.thumbOffset,
      this.gridWidth);
  }

  build() {
    Column() {
      Stack({ alignContent: Alignment.TopStart }) {
        Grid(this.scroller) {
          ForEach(this.items, (symbol: string, i: number) => {
            GridItem() {
              KeyCell({
                label: symbol, face: this.model.palette.key, pressedFace: this.model.palette.keyPressed,
                textColor: this.model.palette.text, fontSize: 20,
                onTap: (): void => this.onSymbol(symbol),
              })
            }
            .height(KeyboardDimens.rowHeightPx(1))
          }, (symbol: string, i: number) => `${this.model.currentTab}|${i}|${symbol}`)
        }
        .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr 1fr 1fr 1fr 1fr')
        .scrollBar(BarState.Off)
        .width('100%')
        .height(KeyboardDimens.rowHeightPx(1) * SymbolCommon.GRID_ROWS)
        .accessibilityText('symbol-grid')
        .onAreaChange((_o: Area, n: Area) => {
          this.gridWidth = Number(n.width);
        })
        .onScrollStart(() => this.thumb.scrollStateChanged(false))
        .onScrollStop(() => this.thumb.scrollStateChanged(true))
        .onDidScroll((_d: number, _s: ScrollState) => {
          this.thumbOffset = this.scroller.currentOffset().yOffset;
        })

        // 滚动指示：右缘细条，平时淡出；不可滚时不画
        if (this.thumbGeometry() !== null) {
          Column()
            .width((this.thumbGeometry() as ThumbRect).width)
            .height((this.thumbGeometry() as ThumbRect).height)
            .borderRadius((this.thumbGeometry() as ThumbRect).width / 2)
            .backgroundColor(this.model.palette.hint)
            .position({ x: (this.thumbGeometry() as ThumbRect).left, y: (this.thumbGeometry() as ThumbRect).top })
            .opacity(this.thumbAlpha * THUMB_ALPHA)
            .animation({ duration: this.thumbFadeMs })
            .hitTestBehavior(HitTestMode.None)
        }
      }
      .width('100%')
      .height(KeyboardDimens.rowHeightPx(1) * SymbolCommon.GRID_ROWS)

      Row() {
        // 底行宽度按主键盘底行的权重（总权重 10）：「返回」占「符号」键的位置和宽度，点进来、点回去手指不用挪
        KeyCell({
          label: '返回', glyph: Glyph.BACK, face: this.model.palette.keySpecial,
          pressedFace: this.model.palette.keyPressed, textColor: this.model.palette.text, desc: 'symbol-back',
          onTap: (): void => {
            if (this.listener !== null) {
              this.listener.onSymbolBack();
            }
          },
        })
          .layoutWeight(SymbolCommon.BACK_WEIGHT)
          .height('100%')

        Scroll() {
          Row() {
            ForEach(this.tabLabels(), (label: string, index: number) => {
              Text(label)
                .fontSize(16)
                .fontColor(this.model.palette.text)
                .height(KeyboardDimens.rowHeightPx(1) * SymbolCommon.TAB_HEIGHT_RATIO)
                .padding({ left: 14, right: 14 })
                .textAlign(TextAlign.Center)
                .backgroundColor(index === this.model.currentTab ? this.model.palette.accentSoft : Color.Transparent)
                .borderRadius(16)
                .onClick(() => {
                  this.selectTab(index);
                })
            }, (label: string, index: number) => `${index}|${label}|${index === this.model.currentTab}`)
          }
          .height('100%')
          .alignItems(VerticalAlign.Center)
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .layoutWeight(SymbolCommon.TOTAL_WEIGHT - SymbolCommon.BACK_WEIGHT - SymbolCommon.LOCK_WEIGHT -
          SymbolCommon.BACKSPACE_WEIGHT)
        .height('100%')

        KeyCell({
          label: '', glyph: this.model.locked ? Glyph.LOCK : Glyph.UNLOCK, face: this.model.palette.keySpecial,
          pressedFace: this.model.palette.keyPressed,
          textColor: this.model.locked ? this.model.palette.accentText : this.model.palette.text,
          desc: 'symbol-lock',
          onTap: (): void => {
            this.model.locked = !this.model.locked;
            if (this.listener !== null) {
              this.listener.onSymbolLockChanged(this.model.locked);
            }
          },
        })
          .layoutWeight(SymbolCommon.LOCK_WEIGHT)
          .height('100%')

        BackspaceKey({
          listener: this.backspaceGesture,
          palette: this.model.palette,
          iconColor: this.model.palette.text,
          face: this.model.palette.keySpecial,
          pressedFace: this.model.palette.keyPressed,
          windowWidth: this.windowWidth,
        })
          .layoutWeight(SymbolCommon.BACKSPACE_WEIGHT)
          .height('100%')
      }
      .width('100%')
      .height(KeyboardDimens.rowHeightPx(1))
    }
    .width('100%')
    .height(PanelMetrics.keyboardHeight())
    .padding({ left: KeyboardDimens.EDGE_PAD_DP, right: KeyboardDimens.EDGE_PAD_DP, top: KeyboardDimens.PAD_TOP_DP })
    .backgroundColor(this.model.palette.background)
  }
}
