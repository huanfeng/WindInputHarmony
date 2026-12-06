// 键盘上方的条区（移植自安卓 keyboard/BarView.kt）。高度恒定 = 编码行 + 候选行，三态叠在同一块地方：
//
//   候选态：编码行（方案短称 / 编码 / 页码）+ 候选行（候选条 + 展开钮）
//   剪贴板建议：图标 + 建议文字（点即上屏）+ 关闭钮，30s 自动消失
//   工具栏：快捷功能入口、常驻钉项、中间格（准备中 / 展开态编码 / 无痕）、尾格（收起键盘 / 展开时「返回」）
//
// 高度为什么必须恒定：条区高度直接决定输入法面板高度。若编码出现时整体变高，每次起手打字键盘都会向上跳一下。
// 主行三态优先级：候选 > 剪贴板建议 > 工具栏。状态判定在 BarCore，模型在 BarModel。
import { BarViewListener, CandidateBarListener, ToolbarAction } from '../inputmethod/ViewContracts';
import { Glyph } from '../keyboard/PanelGlyph';
import { ToolbarItem } from '../keyboard/ToolbarItem';
import { BarHaptics } from './BarHaptics';
import { BarModel } from './BarModel';
import { BarPane } from './BarCore';
import { CandidateStripView } from './CandidateStripView';
import { GlyphIcon } from './GlyphIcon';
import { PreeditRow } from './PreeditRow';

/** 空闲工具栏的图标尺寸（量自小米小爱输入法）：格宽 49、图标框 21（收起箭头 27）、两侧留白 10；圆托直径 34 */
export const TOOLBAR_ICON_VP: number = 49;
export const TOOLBAR_ICON_BOX_VP: number = 21;
export const TOOLBAR_COLLAPSE_BOX_VP: number = 27;
export const TOOLBAR_SIDE_PAD_VP: number = 10;
export const TOOLBAR_CHIP_VP: number = 34;
/** 候选态尾格（展开钮）与剪贴板建议条两端格的宽 */
const EXPAND_CELL_VP: number = 44;
const SUGGESTION_ICON_CELL_VP: number = 40;
const SUGGESTION_CLOSE_CELL_VP: number = 44;

@Component
export struct BarView {
  @ObjectLink model: BarModel;
  /** 条区往上报（工具栏动作、展开、续取、建议上屏、钉项、按住条区） */
  listener: BarViewListener | null = null;
  /** 候选条往上报（点选、长按） */
  candidateListener: CandidateBarListener | null = null;

  aboutToAppear(): void {
    const c = this.model.candidates;
    c.listener = this.candidateListener;
    c.needMoreHandler = (): void => {
      if (this.listener !== null) {
        this.listener.onNeedMoreCandidates();
      }
    };
  }

  private chip(): number {
    return this.model.iconChip ? TOOLBAR_CHIP_VP : 0;
  }

  // ── 候选态：编码行 + 候选行（含展开钮） ──

  @Builder
  candidateRow() {
    Column() {
      PreeditRow({
        preedit: this.model.preedit,
        modeLabel: this.model.modeLabel,
        pageText: this.model.pageText,
        barBackground: this.model.palette.barBackground,
        accent: this.model.palette.accent,
        onAccent: this.model.palette.onAccent,
        preeditColor: this.model.palette.preedit,
        hintColor: this.model.palette.hint,
        rowHeight: this.model.preeditHeight,
      })
      Row() {
        CandidateStripView({ model: this.model.candidates })
          .layoutWeight(1)
          .height('100%')
        GlyphIcon({
          glyph: Glyph.EXPAND,
          tint: this.model.palette.icon,
          chipColor: this.model.palette.key,
          chipPressedColor: this.model.palette.keyPressed,
          onTap: (): void => {
            if (this.listener !== null) {
              this.listener.onToggleExpanded();
            }
          },
        })
          .width(EXPAND_CELL_VP)
          .height('100%')
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.model.palette.barBackground)
  }

  // ── 主行：剪贴板建议 ──

  @Builder
  suggestionRow() {
    Row() {
      GlyphIcon({
        glyph: Glyph.CLIPBOARD,
        tint: this.model.palette.hint,
        decorative: true,
        chipColor: this.model.palette.key,
        chipPressedColor: this.model.palette.keyPressed,
      })
        .width(SUGGESTION_ICON_CELL_VP)
        .height('100%')
      Text(this.model.suggestionText)
        .fontSize(15)
        .fontColor(this.model.palette.text)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
        .height('100%')
        .textAlign(TextAlign.Start)
        .onClick(() => {
          const text = this.model.suggestionText;
          BarHaptics.tap();
          this.model.hideClipSuggestion();
          if (this.listener !== null) {
            this.listener.onPasteSuggestion(text);
          }
        })
      GlyphIcon({
        glyph: Glyph.CLOSE,
        tint: this.model.palette.icon,
        chipColor: this.model.palette.key,
        chipPressedColor: this.model.palette.keyPressed,
        onTap: (): void => this.model.hideClipSuggestion(),
      })
        .width(SUGGESTION_CLOSE_CELL_VP)
        .height('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.model.palette.barBackground)
  }

  // ── 主行：工具栏 ──

  @Builder
  pinnedItem(item: ToolbarItem) {
    if (item.glyph !== null) {
      GlyphIcon({
        glyph: item.glyph,
        tint: this.model.palette.icon,
        boxVp: TOOLBAR_ICON_BOX_VP,
        chipVp: this.chip(),
        chipColor: this.model.palette.key,
        chipPressedColor: this.model.palette.keyPressed,
        label: item.label,
        onTap: (): void => {
          if (this.listener !== null) {
            this.listener.onToolbarItem(item);
          }
        },
      })
        .width(TOOLBAR_ICON_VP)
        .height('100%')
    } else {
      // 「拼」这类本身就是字的入口
      Text(item.text ?? '')
        .fontSize(17)
        .fontColor(this.model.palette.icon)
        .textAlign(TextAlign.Center)
        .width(TOOLBAR_ICON_VP)
        .height('100%')
        .accessibilityText(item.label)
        .onClick(() => {
          BarHaptics.tap();
          if (this.listener !== null) {
            this.listener.onToolbarItem(item);
          }
        })
    }
  }

  @Builder
  toolbarRow() {
    Row() {
      GlyphIcon({
        glyph: Glyph.GRID,
        tint: this.model.palette.icon,
        boxVp: TOOLBAR_ICON_BOX_VP,
        chipVp: this.chip(),
        chipColor: this.model.palette.key,
        chipPressedColor: this.model.palette.keyPressed,
        onTap: (): void => {
          if (this.listener !== null) {
            this.listener.onToolbarAction(ToolbarAction.QUICK_PANEL);
          }
        },
      })
        .width(TOOLBAR_ICON_VP)
        .height('100%')
      // 工具栏上常驻的功能按钮，排在「快捷功能」之后
      Row() {
        ForEach(this.model.pins, (item: ToolbarItem) => {
          this.pinnedItem(item)
        }, (item: ToolbarItem): string => item.id)
      }
      .height('100%')
      // 中间格（图标 + 字）。空时隐藏但仍占弹性空间：隐藏掉尾格就挤到左边去了
      Row() {
        if (this.model.centerShowsIcon) {
          GlyphIcon({
            glyph: Glyph.INCOGNITO,
            tint: this.model.palette.hint,
            iconScale: 0.9,
            decorative: true,
            chipColor: this.model.palette.key,
            chipPressedColor: this.model.palette.keyPressed,
          })
            .width(18)
            .height(18)
            .margin({ right: 4 })
        }
        Text(this.model.centerText)
          .fontSize(13)
          .fontColor(this.model.centerPreparing ? this.model.palette.preedit : this.model.palette.hint)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .visibility(this.model.centerText.length === 0 ? Visibility.Hidden : Visibility.Visible)
      // 尾格：与候选态的展开钮同一个屏幕位置。常态「收起键盘」；候选展开时变「返回」
      GlyphIcon({
        glyph: this.model.expanded ? Glyph.BACK : Glyph.COLLAPSE,
        tint: this.model.palette.icon,
        boxVp: TOOLBAR_COLLAPSE_BOX_VP,
        chipVp: this.chip(),
        chipColor: this.model.palette.key,
        chipPressedColor: this.model.palette.keyPressed,
        onTap: (): void => {
          if (this.listener === null) {
            return;
          }
          if (this.model.expanded) {
            this.listener.onToggleExpanded();
          } else {
            this.listener.onToolbarAction(ToolbarAction.HIDE_IME);
          }
        },
      })
        .width(TOOLBAR_ICON_VP)
        .height('100%')
    }
    .width('100%')
    .height('100%')
    .padding({ left: TOOLBAR_SIDE_PAD_VP, right: TOOLBAR_SIDE_PAD_VP })
    .backgroundColor(this.model.palette.barBackground)
  }

  build() {
    // 条区自身高度写死 = 编码行 + 候选行：「总高恒定」这条规矩的落点
    Column() {
      if (this.model.state === BarPane.CANDIDATES) {
        this.candidateRow()
      } else if (this.model.state === BarPane.CLIP_SUGGESTION) {
        this.suggestionRow()
      } else {
        this.toolbarRow()
      }
    }
    .width('100%')
    .height(this.model.totalHeight)
    .backgroundColor(this.model.palette.barBackground)
    .onTouch((event: TouchEvent) => {
      if (this.listener === null) {
        return;
      }
      if (event.type === TouchType.Down) {
        this.listener.onBarTouch(true);
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.listener.onBarTouch(false);
      }
    })
  }
}
