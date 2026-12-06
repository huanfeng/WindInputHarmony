// 键盘选择面板（移植自安卓 panels/KeyboardSelectWindow.kt，照微信「键盘选择」）：
// 每个启用的方案一格（含英文方案）、「英文直输」一格，最后是「键盘管理」（设置里的「启用的方案」页）。
// 点方案格切过去并回到键盘。
//
// 格子列表与标签由 KeyboardChoices 生成；选中态（当前方案）来自引擎推送的状态，
// 与快捷面板同一做法，本地不记一份。
import type { InputStatus } from 'libwind_harmony.so';
import { Palette } from '../keyboard/Palette';
import { currentPalette } from '../keyboard/PaletteResolve';
import { Glyph } from '../keyboard/PanelGlyph';
import { KeyboardSelectListener } from '../inputmethod/ViewContracts';
import { SchemaEntry } from '../core/SchemaEntry';
import { Choice, ChoiceAction, ChoiceActionKind, KeyboardChoices } from './KeyboardChoices';
import { EngineCmds } from './EngineCmds';
import { PanelMetrics } from './PanelMetrics';
import { CharBadge, PanelGlyphIcon, PanelFeedback, PanelScaffold } from './PanelUi';

/** 键盘选择面板的状态（安卓 KeyboardSelectWindow 被服务调用的 updateStatus / refresh） */
@Observed
export class KeyboardSelectModel {
  palette: Palette = currentPalette();
  /** 引擎当前是不是中文模式（英文模式 / 密码框强制英文时高亮「英文直输」）；状态没推送前按中文 */
  chineseMode: boolean = true;
  /** 重画计数：方案列表在别处被切过 / 增删后调 refresh，面板据此重读 Listener */
  rev: number = 0;

  /** 引擎推送的状态到达 */
  updateStatus(status: InputStatus): void {
    this.chineseMode = status.chineseMode;
    this.rev++;
  }

  /** 每次进入面板刷新一次：方案可能在别处（中英键卡片、设置页）被切过或增删 */
  refresh(): void {
    this.rev++;
  }
}

@Component
export struct KeyboardSelectPanel {
  @ObjectLink model: KeyboardSelectModel;
  listener: KeyboardSelectListener | null = null;

  aboutToAppear(): void {
    this.model.refresh();
  }

  private choices(): Choice[] {
    const l = this.listener;
    if (l === null || this.model.rev < 0) {
      return [];
    }
    const schemas: SchemaEntry[] = l.quickSchemas();
    return KeyboardChoices.build(schemas, this.model.chineseMode, l.t9CapableSchemas(schemas), l.t9Schemas());
  }

  /** 按 4 列切行，最后一行用空位补齐，保持每格等宽 */
  private rows(): Choice[][] {
    const all = this.choices();
    const out: Choice[][] = [];
    for (let i = 0; i < all.length; i += PanelMetrics.SELECT_COLUMNS) {
      out.push(all.slice(i, i + PanelMetrics.SELECT_COLUMNS));
    }
    return out;
  }

  private onChoice(action: ChoiceAction): void {
    const l = this.listener;
    if (l === null) {
      return;
    }
    if (action.kind === ChoiceActionKind.Schema) {
      l.onKeyboardSelectSchema(action.index, action.t9);
      l.onBackToKeyboard();
    } else if (action.kind === ChoiceActionKind.English) {
      l.onQuickCommand(EngineCmds.english());
      l.onBackToKeyboard();
    } else {
      l.onKeyboardManage();
    }
  }

  /** 一格：上方框字徽章（「键盘管理」是矢量图标），下标签；当前方案浅强调底 + 强调色文字 */
  @Builder
  tile(c: Choice) {
    Column() {
      if (c.badge === null) {
        PanelGlyphIcon({
          glyph: Glyph.SETTINGS, tint: c.selected ? this.model.palette.accentText : this.model.palette.text,
          boxSize: 28 * 0.86, decorative: true,
        })
          .width(28)
          .height(28)
      } else {
        CharBadge({
          text: c.badge, color: c.selected ? this.model.palette.accentText : this.model.palette.text, boxSize: 28,
        })
      }
      Text(c.label)
        .fontSize(12)
        .maxLines(1)
        .fontColor(c.selected ? this.model.palette.accentText : this.model.palette.hint)
        .padding({ top: 4 })
    }
    .layoutWeight(1)
    .height(PanelMetrics.SELECT_TILE_HEIGHT)
    .margin({ right: 6 })
    .justifyContent(FlexAlign.Center)
    .backgroundColor(c.selected ? this.model.palette.accentSoft : this.model.palette.key)
    .borderRadius(10)
    // 读屏念标签，选中的带上「当前」（e2e 也据此认出当前方案）
    .accessibilityText(c.selected ? `${c.label}·当前` : c.label)
    .onClick(() => {
      PanelFeedback.tap();
      this.onChoice(c.action);
    })
  }

  build() {
    PanelScaffold({
      title: '键盘选择',
      palette: this.model.palette,
      onBack: (): void => {
        if (this.listener !== null) {
          this.listener.onBackToKeyboard();
        }
      },
    }) {
      Scroll() {
        Column() {
          ForEach(this.rows(), (row: Choice[], rowIdx: number) => {
            Row() {
              ForEach(row, (c: Choice) => {
                this.tile(c)
              }, (c: Choice) => `${c.label}|${c.selected}`)
              ForEach(this.fillers(row.length), (_i: number) => {
                Column()
                  .layoutWeight(1)
                  .height(PanelMetrics.SELECT_TILE_HEIGHT)
                  .margin({ right: 6 })
              }, (i: number) => `pad${i}`)
            }
            .width('100%')
            .margin({ bottom: 6 })
          }, (row: Choice[], rowIdx: number) => `${rowIdx}|${row.map((c: Choice): string => c.label + c.selected).join(',')}`)
        }
        .width('100%')
        .padding({ left: 10, top: 10, right: 4, bottom: 8 })
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .width('100%')
      .height('100%')
      .backgroundColor(this.model.palette.background)
    }
  }

  private fillers(count: number): number[] {
    const out: number[] = [];
    for (let i = count; i < PanelMetrics.SELECT_COLUMNS; i++) {
      out.push(i);
    }
    return out;
  }
}
