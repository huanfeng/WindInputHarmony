// 快捷功能面板（移植自安卓 panels/QuickPanelWindow.kt）：主流输入法「更多」页的形态——4 列图标格子。
// 切方案在「键盘」格打开的键盘选择面板里。
//
// 格子统一：上图标、下文字、等宽等高，开关类格子用强调色表示「开着」。格子清单与顺序见 QuickPanelLogic
// （纯逻辑，有单测）；这里只管画与触摸。开关的显示态一律来自引擎推送（updateStatus），本地不记一份。
//
// 编辑工具栏：顶部出工具栏预览（拖动换位、⊖ 移除）；能常驻的格子右上角出 ＋（未常驻）/ ✓（已常驻），
// 点格子改为加入 / 移除，不能常驻的格子（中文标点等开关）变淡、点了无效。顶栏右侧「编辑工具栏 / 完成」切换。
import type { InputStatus } from 'libwind_harmony.so';
import { Palette } from '../keyboard/Palette';
import { currentPalette } from '../keyboard/PaletteResolve';
import { Glyph } from '../keyboard/PanelGlyph';
import { ToolbarItem } from '../keyboard/ToolbarItem';
import { ToolbarPinEdit } from '../keyboard/ToolbarPinEdit';
import { QuickPanelListener, QuickPanelTarget } from '../inputmethod/ViewContracts';
import { QuickPanelLogic, QuickTile, QuickTileInput, QuickTileKind } from './QuickPanelLogic';
import { PanelMetrics } from './PanelMetrics';
import { EngineCmds } from './EngineCmds';
import { CharBadge, PanelFeedback, PanelGlyphIcon, PanelScaffold, screenWidthVp } from './PanelUi';

/** 工具栏预览里图标的框（安卓 BarView.TOOLBAR_ICON_BOX_DP） */
const TOOLBAR_ICON_BOX: number = 21;
/** 小圆钮（⊖ ＋ ✓）边长与离角距离 */
const BADGE_SIZE: number = 18;
const BADGE_MARGIN: number = 3;

/** 快捷面板的状态（安卓 QuickPanelWindow 被服务调用的 updateStatus / refresh / onDetached） */
@Observed
export class QuickPanelModel {
  palette: Palette = currentPalette();
  // 引擎推送的模式真值；null = 还没推送（面板懒创建，首次打开时用最新值构建）
  chinesePunct: boolean | null = null;
  fullWidth: boolean | null = null;
  s2tShown: boolean | null = null;
  s2tEnabled: boolean | null = null;
  /** 编辑工具栏中 */
  editing: boolean = false;
  /** 编辑提示行文案与是否是「满了」的警示色 */
  hint: string = QuickPanelLogic.EDIT_HINT;
  hintWarn: boolean = false;
  /** 重画计数：Listener 里的状态（无痕、单手、工具栏常驻、临时拼音可用、语音可用）变了后调 refresh */
  rev: number = 0;

  /** 引擎推送的模式真值到达：刷新开关选中态 */
  updateStatus(status: InputStatus): void {
    this.chinesePunct = status.chinesePunct;
    this.fullWidth = status.fullWidth;
    this.s2tShown = status.s2tShown;
    this.s2tEnabled = status.s2tEnabled;
    this.rev++;
  }

  /**
   * 重画格子（临时拼音格随当前方案出没）。切方案在后台做，引擎推状态时后台任务还没收尾、方案列表
   * 还是切之前的缓存——所以后台切完（忙状态解除）时服务再叫一次这里；每次进入面板也刷新一次。
   */
  refresh(): void {
    this.rev++;
  }

  setEditing(on: boolean): void {
    this.editing = on;
    this.resetHint();
    this.rev++;
  }

  resetHint(): void {
    this.hint = QuickPanelLogic.EDIT_HINT;
    this.hintWarn = false;
  }

  /** 离开面板就退出编辑：下次进来是正常的快捷面板 */
  onDetached(): void {
    if (this.editing) {
      this.setEditing(false);
    }
  }
}

@Component
export struct QuickPanel {
  @ObjectLink model: QuickPanelModel;
  listener: QuickPanelListener | null = null;
  windowWidth: number = screenWidthVp();
  // 预览行拖动：被拖项下标（-1 = 没在拖）、手指横向位移、当前落点；换位动画时长（提交重建那一帧要 0，免得项飞过去）
  @State private dragIndex: number = -1;
  @State private dragDx: number = 0;
  @State private dragTarget: number = 0;
  @State private animMs: number = 120;
  @State private previewWidth: number = 0;
  private dragStartX: number = 0;
  private downX: number = 0;
  private downY: number = 0;

  aboutToAppear(): void {
    this.model.refresh();
  }

  aboutToDisappear(): void {
    this.model.onDetached();
  }

  private pins(): ToolbarItem[] {
    const l = this.listener;
    return l === null || this.model.rev < 0 ? [] : l.toolbarPins();
  }

  private tiles(): QuickTile[] {
    const l = this.listener;
    if (l === null || this.model.rev < 0) {
      return [];
    }
    const m = this.model;
    const input = new QuickTileInput();
    input.chinesePunct = m.chinesePunct;
    input.fullWidth = m.fullWidth;
    input.s2tShown = m.s2tShown;
    input.s2tEnabled = m.s2tEnabled;
    input.incognito = l.incognito();
    input.incognitoForced = l.incognitoForced();
    input.tempPinyinAvailable = l.tempPinyinAvailable();
    input.voiceAvailable = l.voiceInputAvailable();
    input.oneHand = l.oneHand();
    return QuickPanelLogic.buildTiles(input);
  }

  private rows(): QuickTile[][] {
    const all = this.tiles();
    const out: QuickTile[][] = [];
    for (let i = 0; i < all.length; i += PanelMetrics.QUICK_COLUMNS) {
      out.push(all.slice(i, i + PanelMetrics.QUICK_COLUMNS));
    }
    return out;
  }

  private tileHeight(): number {
    return PanelMetrics.quickTileHeight(
      QuickPanelLogic.rowsOf(this.tiles().length, PanelMetrics.QUICK_COLUMNS), this.model.editing);
  }

  private fillers(count: number): number[] {
    const out: number[] = [];
    for (let i = count; i < PanelMetrics.QUICK_COLUMNS; i++) {
      out.push(i);
    }
    return out;
  }

  private onTile(t: QuickTile): void {
    const l = this.listener;
    if (l === null) {
      return;
    }
    switch (t.kind) {
      case QuickTileKind.PUNCT:
        l.onQuickCommand(EngineCmds.togglePunct());
        break;
      case QuickTileKind.WIDTH:
        l.onQuickCommand(EngineCmds.toggleWidth());
        break;
      case QuickTileKind.S2T:
        l.onQuickCommand(EngineCmds.toggleS2t());
        break;
      case QuickTileKind.INCOGNITO:
        l.onToggleIncognito();
        this.model.refresh();
        break;
      case QuickTileKind.TEMP_PINYIN:
        l.onToolbarItemFromPanel(ToolbarItem.TEMP_PINYIN);
        break;
      case QuickTileKind.QUICK_INPUT:
        l.onToolbarItemFromPanel(ToolbarItem.QUICK_INPUT);
        break;
      case QuickTileKind.KEYBOARD:
        l.onOpenPanel(QuickPanelTarget.KEYBOARD_SELECT);
        break;
      case QuickTileKind.EMOJI:
        l.onOpenPanel(QuickPanelTarget.EMOJI);
        break;
      case QuickTileKind.CLIPBOARD:
        l.onOpenPanel(QuickPanelTarget.CLIPBOARD);
        break;
      case QuickTileKind.TEXT_EDIT:
        l.onOpenPanel(QuickPanelTarget.TEXT_EDIT);
        break;
      case QuickTileKind.VOICE:
        l.onVoiceInput();
        break;
      case QuickTileKind.SWITCH_IME:
        l.onSwitchInputMethod();
        break;
      case QuickTileKind.ONE_HAND:
        l.onToggleOneHand(); // 选中态由服务改完配置后经 refresh 重画
        break;
      default:
        l.onOpenSettings();
        break;
    }
  }

  /** 网格里点能常驻的格子：已常驻就移除，否则加入；满了不加，提示行改说原因 */
  private togglePin(item: ToolbarItem): void {
    const pins = this.pins();
    const next = pins.indexOf(item) >= 0 ? ToolbarPinEdit.remove(pins, item) : ToolbarPinEdit.add(pins, item);
    if (next === null) {
      this.model.hint = QuickPanelLogic.fullHint(ToolbarItem.MAX_PINS);
      this.model.hintWarn = true;
      return;
    }
    this.applyPins(next);
  }

  private applyPins(next: ToolbarItem[]): void {
    if (this.listener !== null) {
      this.listener.onToolbarPinsChanged(next);
    }
    this.model.resetHint();
    this.model.refresh();
  }

  // ── 预览行拖动 ──

  private slotWidth(): number {
    const w = this.previewWidth > 0 ? this.previewWidth : this.windowWidth - 14;
    return QuickPanelLogic.previewSlotWidth(w, ToolbarItem.MAX_PINS);
  }

  private pitch(): number {
    const w = this.previewWidth > 0 ? this.previewWidth : this.windowWidth - 14;
    return QuickPanelLogic.previewPitch(w, ToolbarItem.MAX_PINS);
  }

  /** 第 i 项当前的横向偏移：被拖项跟手，其余项给被拖项让位 */
  private shiftX(i: number): number {
    if (this.dragIndex < 0) {
      return 0;
    }
    if (i === this.dragIndex) {
      return this.dragDx;
    }
    return ToolbarPinEdit.shiftOf(i, this.dragIndex, this.dragTarget) * this.pitch();
  }

  private settle(): void {
    this.dragIndex = -1;
    this.dragDx = 0;
    this.dragTarget = 0;
  }

  /** 触点落在 ⊖ 小圆钮上（右上角 18×18、离角 3） */
  private inBadge(x: number, y: number): boolean {
    const w = this.slotWidth();
    return x >= w - BADGE_MARGIN - BADGE_SIZE && x <= w - BADGE_MARGIN && y >= BADGE_MARGIN &&
      y <= BADGE_MARGIN + BADGE_SIZE;
  }

  /**
   * 按下即拖：被拖项浮起跟手，其余项让位；抬手落位才保存。⊖ 自己可点：按在它上面且没拖动，抬手就是移除。
   */
  private onPreviewTouch(e: TouchEvent, pins: ToolbarItem[], index: number): void {
    const t = e.changedTouches[0];
    if (e.type === TouchType.Down) {
      this.dragStartX = t.windowX;
      this.downX = t.x;
      this.downY = t.y;
      this.dragIndex = index;
      this.dragTarget = index;
      this.dragDx = 0;
      this.animMs = 120;
    } else if (e.type === TouchType.Move) {
      if (this.dragIndex !== index) {
        return;
      }
      const dx = t.windowX - this.dragStartX;
      this.dragDx = dx;
      this.dragTarget = ToolbarPinEdit.dropIndex(index * this.pitch() + this.slotWidth() / 2 + dx, this.pitch(),
        pins.length);
    } else if (e.type === TouchType.Up) {
      if (this.dragIndex !== index) {
        return;
      }
      const moved = Math.abs(t.windowX - this.dragStartX) >= 8;
      const target = this.dragTarget;
      if (target !== index) {
        const next = ToolbarPinEdit.move(pins, index, target);
        // 提交后顺序变了，换位动画要关掉，免得项从让位的位置飞回去
        this.animMs = 0;
        this.settle();
        setTimeout((): void => {
          this.applyPins(next);
          this.animMs = 120;
        }, 0);
      } else if (!moved && this.inBadge(this.downX, this.downY)) {
        this.settle();
        this.applyPins(ToolbarPinEdit.remove(pins, pins[index]));
      } else {
        this.settle();
      }
    } else if (e.type === TouchType.Cancel) {
      this.settle();
    }
  }

  // ── 构件 ──

  /** 右上角小圆钮：纯显示，点击由所在格子统一处理 */
  @Builder
  badge(mark: string, bg: number, fg: number, alpha: number = 1) {
    Text(mark)
      .width(BADGE_SIZE)
      .height(BADGE_SIZE)
      .fontSize(12)
      .fontWeight(FontWeight.Bold)
      .fontColor(fg)
      .textAlign(TextAlign.Center)
      .backgroundColor(bg)
      .borderRadius(BADGE_SIZE / 2)
      .opacity(alpha)
      .margin({ top: BADGE_MARGIN, right: BADGE_MARGIN })
      .hitTestBehavior(HitTestMode.None)
  }

  /** 虚线空位 */
  @Builder
  dashedSlot() {
    Stack() {
      Rect()
        .width('100%')
        .height('100%')
        .radius(10)
        .fill(Color.Transparent)
        .stroke(this.model.palette.hint)
        .strokeWidth(1.2)
        .strokeDashArray([4, 3])
    }
    .layoutWeight(1)
    .height('100%')
    .margin({ right: QuickPanelLogic.SLOT_GAP })
  }

  /** 预览里的一个常驻项：图标与真工具栏一致，右上角 ⊖ */
  @Builder
  previewCell(pins: ToolbarItem[], i: number) {
    Stack({ alignContent: Alignment.TopEnd }) {
      Stack() {
        if (pins[i].glyph !== null) {
          PanelGlyphIcon({
            glyph: pins[i].glyph as Glyph, tint: this.model.palette.icon, boxSize: TOOLBAR_ICON_BOX, decorative: true,
          })
        } else {
          Text(pins[i].text ?? '')
            .fontSize(17)
            .fontColor(this.model.palette.icon)
        }
      }
      .width('100%')
      .height('100%')
      this.badge('−', this.model.palette.hint, this.model.palette.surface)
    }
    .layoutWeight(1)
    .height('100%')
    .margin({ right: QuickPanelLogic.SLOT_GAP })
    .backgroundColor(this.model.palette.key)
    .borderRadius(10)
    .accessibilityText(QuickPanelLogic.previewCellDesc(pins[i].label))
    .translate({ x: this.shiftX(i) })
    .scale(this.dragIndex === i ? { x: 1.08, y: 1.08 } : { x: 1, y: 1 })
    .opacity(this.dragIndex === i ? 0.92 : 1)
    .zIndex(this.dragIndex === i ? 5 : 0)
    .animation({ duration: this.dragIndex === i ? 0 : this.animMs })
    .onTouch((e: TouchEvent) => this.onPreviewTouch(e, pins, i))
  }

  /** 工具栏预览：只在编辑工具栏时出现。常驻项按工具栏顺序排，不足 MAX_PINS 个补虚线空位，让每格宽度稳定 */
  @Builder
  previewRow() {
    Row() {
      if (this.pins().length === 0) {
        Stack() {
          Rect()
            .width('100%')
            .height('100%')
            .radius(10)
            .fill(Color.Transparent)
            .stroke(this.model.palette.hint)
            .strokeWidth(1.2)
            .strokeDashArray([4, 3])
          Text(QuickPanelLogic.EMPTY_PREVIEW_TEXT)
            .fontSize(13)
            .fontColor(this.model.palette.hint)
            .textAlign(TextAlign.Center)
        }
        .layoutWeight(1)
        .height('100%')
        .margin({ right: QuickPanelLogic.SLOT_GAP })
      } else {
        ForEach(this.pins(), (item: ToolbarItem, i: number) => {
          this.previewCell(this.pins(), i)
        }, (item: ToolbarItem, i: number) => `${item.id}@${i}`)
        ForEach(this.emptySlots(), (n: number) => {
          this.dashedSlot()
        }, (n: number) => `empty${n}`)
      }
    }
    .width('100%')
    .height(PanelMetrics.QUICK_PREVIEW_ROW)
    .margin({ bottom: 8 })
    .onAreaChange((_o: Area, n: Area) => {
      this.previewWidth = Number(n.width);
    })
  }

  private emptySlots(): number[] {
    const out: number[] = [];
    for (let i = this.pins().length; i < ToolbarItem.MAX_PINS; i++) {
      out.push(i);
    }
    return out;
  }

  /** 一个格子：上图标下文字 */
  @Builder
  tileBody(t: QuickTile) {
    Column() {
      if (t.glyph !== null) {
        PanelGlyphIcon({
          glyph: t.glyph as Glyph,
          tint: t.selected === true ? this.model.palette.onAccent : this.model.palette.text,
          boxSize: 26 * 0.86, decorative: true,
        })
          .width(26)
          .height(26)
      } else {
        CharBadge({
          text: t.char ?? '', color: t.selected === true ? this.model.palette.onAccent : this.model.palette.text,
          boxSize: 26,
        })
      }
      Text(t.label)
        .fontSize(11)
        .maxLines(1)
        .fontColor(t.selected === true ? this.model.palette.onAccent : this.model.palette.hint)
        .padding({ top: 2 })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor(t.selected === true ? this.model.palette.accent : this.model.palette.key)
    .borderRadius(10)
  }

  @Builder
  tile(t: QuickTile, pins: ToolbarItem[]) {
    Stack({ alignContent: Alignment.TopEnd }) {
      this.tileBody(t)
      if (this.model.editing && t.pin !== null) {
        if (pins.indexOf(t.pin) >= 0) {
          this.badge(QuickPanelLogic.gridBadgeMark(true), this.model.palette.accent, this.model.palette.onAccent)
        } else if (pins.length >= ToolbarItem.MAX_PINS) {
          // 已满时 ＋ 变灰，点了仍走 togglePin，由它提示为什么加不进去
          this.badge(QuickPanelLogic.gridBadgeMark(false), this.model.palette.hint, this.model.palette.surface,
            QuickPanelLogic.FULL_BADGE_ALPHA)
        } else {
          this.badge(QuickPanelLogic.gridBadgeMark(false), this.model.palette.accent, this.model.palette.onAccent)
        }
      }
    }
    .layoutWeight(1)
    .height(this.tileHeight())
    .margin({ right: 6 })
    .opacity(this.model.editing && t.pin === null ? QuickPanelLogic.UNPINNABLE_ALPHA : 1)
    .accessibilityText(this.tileDesc(t, pins))
    .onClick(() => {
      PanelFeedback.tap();
      if (!this.model.editing) {
        this.onTile(t);
      } else if (t.pin !== null) {
        this.togglePin(t.pin);
      }
    })
  }

  private tileDesc(t: QuickTile, pins: ToolbarItem[]): string {
    if (this.model.editing && t.pin !== null) {
      return QuickPanelLogic.gridBadgeDesc(pins.indexOf(t.pin) >= 0, t.label);
    }
    return t.label;
  }

  build() {
    PanelScaffold({
      title: QuickPanelLogic.TITLE,
      palette: this.model.palette,
      windowWidth: this.windowWidth,
      rightButton: this.model.editing ? QuickPanelLogic.DONE_BUTTON : QuickPanelLogic.EDIT_BUTTON,
      onBack: (): void => {
        if (this.listener !== null) {
          this.listener.onBackToKeyboard();
        }
      },
      onRightButton: (): void => this.model.setEditing(!this.model.editing),
    }) {
      // 面板高度固定（= 条区 + 键盘），格子多了要能滚
      Scroll() {
        Column() {
          if (this.model.editing) {
            Text(this.model.hint)
              .fontSize(12)
              .fontColor(this.model.hintWarn ? this.model.palette.accentText : this.model.palette.hint)
              .width('100%')
              .margin({ bottom: 8 })
            this.previewRow()
          }
          ForEach(this.rows(), (row: QuickTile[], rowIdx: number) => {
            Row() {
              ForEach(row, (t: QuickTile) => {
                this.tile(t, this.pins())
              }, (t: QuickTile) => `${t.kind}|${t.selected}|${this.model.editing}|${this.pins().map((p: ToolbarItem): string => p.id).join(',')}|${t.label}`)
              ForEach(this.fillers(row.length), (_i: number) => {
                Column()
                  .layoutWeight(1)
                  .height(this.tileHeight())
                  .margin({ right: 6 })
              }, (i: number) => `pad${i}`)
            }
            .width('100%')
            .margin({ bottom: 6 })
          }, (row: QuickTile[], rowIdx: number) => `${rowIdx}|${this.model.editing}|${row.length}`)
        }
        .width('100%')
        .padding({ left: 10, top: 8, right: 4, bottom: 8 })
      }
      .scrollBar(BarState.Off)
      .enableScrollInteraction(this.dragIndex < 0)
      .align(Alignment.Top)
      .width('100%')
      .height('100%')
      .backgroundColor(this.model.palette.background)
    }
  }
}
