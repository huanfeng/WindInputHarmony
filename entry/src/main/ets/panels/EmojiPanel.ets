// 表情面板（移植自安卓 panels/EmojiWindow.kt）：分类 Tab（最近使用置首）+ 多行网格 + 顶栏退格。
// 数据为精简集（EmojiData）；肤色变体长按 / 可渲染过滤为后续能力。
//
// 8 个分类 + 最前面的「最近」tab（时钟矢量图标）；网格 8 列、格高 44、字号 24；进入面板时有最近记录就
// 默认显示「最近」，否则第一个分类；切 tab 网格回顶，当前 tab 加粗并高亮；点击即上屏并记录最近
// （无痕时 RecentStore.paused 不记）。
import { Palette } from '../keyboard/Palette';
import { currentPalette } from '../keyboard/PaletteResolve';
import { Glyph } from '../keyboard/PanelGlyph';
import { BackspaceGestureListener } from '../keyboard/BackspaceGestureMachine';
import { EmojiWindowListener } from '../inputmethod/ViewContracts';
import { RecentStore } from '../core/RecentStore';
import { EmojiCategory, EmojiData } from './EmojiData';
import { PanelMetrics } from './PanelMetrics';
import { PanelFeedback, PanelGlyphIcon, PanelScaffold, screenWidthVp } from './PanelUi';

@Observed
export class EmojiModel {
  palette: Palette = currentPalette();
  /** 当前 tab：0 = 最近，1.. = 分类 */
  currentTab: number = 0;
}

@Component
export struct EmojiPanel {
  @ObjectLink model: EmojiModel;
  listener: EmojiWindowListener | null = null;
  recentStore: RecentStore | null = null;
  windowWidth: number = screenWidthVp();
  @State private items: string[] = [];
  private scroller: Scroller = new Scroller();
  private backspaceGesture: BackspaceGestureListener | null = null;

  aboutToAppear(): void {
    if (this.listener !== null) {
      this.backspaceGesture = this.listener.emojiBackspaceGesture();
    }
    // 有最近使用则默认展示「最近」，否则第一个分类
    this.selectTab(this.recent().length === 0 ? 1 : 0);
  }

  private recent(): string[] {
    return this.recentStore === null ? [] : this.recentStore.list();
  }

  private selectTab(index: number): void {
    this.model.currentTab = index;
    this.items = index === 0 ? this.recent() : EmojiData.categories[index - 1].items;
    try {
      this.scroller.scrollToIndex(0);
    } catch (e) {
      // 网格还没挂上（首次进入）：本来就在顶部
    }
  }

  private tabLabels(): string[] {
    return ['🕐'].concat(EmojiData.categories.map((c: EmojiCategory): string => c.label));
  }

  build() {
    PanelScaffold({
      title: '表情',
      palette: this.model.palette,
      windowWidth: this.windowWidth,
      backspace: this.backspaceGesture,
      onBack: (): void => {
        if (this.listener !== null) {
          this.listener.onBackToKeyboard();
        }
      },
    }) {
      Column() {
        Scroll() {
          Row() {
            ForEach(this.tabLabels(), (label: string, index: number) => {
              Stack() {
                if (index === 0) {
                  // 「最近」不是表情，用矢量图标（同快捷面板那一套），不拿 🕐 冒充分类
                  PanelGlyphIcon({
                    glyph: Glyph.CLOCK, tint: this.model.palette.text, boxSize: 20, decorative: true,
                  })
                } else {
                  Text(label)
                    .fontSize(18)
                    .fontWeight(index === this.model.currentTab ? FontWeight.Bold : FontWeight.Normal)
                }
              }
              .height(PanelMetrics.EMOJI_TAB_HEIGHT)
              .constraintSize({ minWidth: index === 0 ? PanelMetrics.EMOJI_RECENT_MIN_WIDTH : 0 })
              .padding({ left: 12, right: 12 })
              .backgroundColor(index === this.model.currentTab ? this.model.palette.accentSoft : Color.Transparent)
              .accessibilityText(index === 0 ? '最近' : label)
              .onClick(() => {
                PanelFeedback.tap();
                this.selectTab(index);
              })
            }, (label: string, index: number) => `${index}|${label}|${index === this.model.currentTab}`)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .height(PanelMetrics.EMOJI_TAB_HEIGHT)

        Grid(this.scroller) {
          ForEach(this.items, (emoji: string, i: number) => {
            GridItem() {
              Text(emoji)
                .fontSize(24)
                .width('100%')
                .height('100%')
                .textAlign(TextAlign.Center)
                .onClick(() => {
                  PanelFeedback.tap();
                  if (this.recentStore !== null) {
                    this.recentStore.record(emoji);
                  }
                  if (this.listener !== null) {
                    this.listener.onEmojiSelected(emoji);
                  }
                })
            }
            .height(PanelMetrics.EMOJI_CELL_HEIGHT)
          }, (emoji: string, i: number) => `${this.model.currentTab}|${i}|${emoji}`)
        }
        .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr 1fr 1fr')
        .scrollBar(BarState.Off)
        .width('100%')
        .layoutWeight(1)
        .backgroundColor(this.model.palette.panelBackground)
      }
      .width('100%')
      .height('100%')
    }
  }
}
