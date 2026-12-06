// 电脑形态工具栏面板页（STATUS_BAR 面板加载，见 desktop/DesktopToolbar）：一字排开的格，点格交中枢，
// 拖动整条挪位置。
import { ImeController } from '../inputmethod/ImeController';
import { ToolbarCell } from '../desktop/DesktopToolbarLogic';
import {
  DESKTOP_TOOLBAR_KEY, DesktopToolbarModel, TOOLBAR_CELL_VP, TOOLBAR_PAD_VP,
} from '../desktop/DesktopToolbarModel';

@Entry
@Component
struct DesktopToolbar {
  @StorageLink(DESKTOP_TOOLBAR_KEY) model: DesktopToolbarModel = new DesktopToolbarModel();
  /** 拖动起点（屏幕坐标，vp） */
  private dragX: number = 0;
  private dragY: number = 0;

  private fg(active: boolean): ResourceColor {
    if (active) {
      return this.model.dark ? '#FF7AB8FF' : '#FF1F6FEB';
    }
    return this.model.dark ? '#CCFFFFFF' : '#CC000000';
  }

  @Builder
  cell(c: ToolbarCell) {
    Stack() {
      if (c.icon === 'keyboard') {
        SymbolGlyph($r('sys.symbol.keyboard')).fontSize(18).fontColor([this.fg(c.active)])
      } else if (c.icon === 'settings') {
        SymbolGlyph($r('sys.symbol.gearshape')).fontSize(18).fontColor([this.fg(c.active)])
      } else {
        Text(c.label)
          .fontSize(c.label.length > 1 ? 13 : 16)
          .fontWeight(c.active ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.fg(c.active))
      }
    }
    .width(TOOLBAR_CELL_VP)
    .height(TOOLBAR_CELL_VP)
    .borderRadius(6)
    .hoverEffect(HoverEffect.Highlight)
    .stateStyles({
      normal: { .backgroundColor(Color.Transparent) },
      pressed: { .backgroundColor(this.model.dark ? '#33FFFFFF' : '#1A000000') },
    })
    .onClick(() => ImeController.get().onToolbarClick(c.key))
  }

  build() {
    Row() {
      ForEach(this.model.cells, (c: ToolbarCell) => {
        this.cell(c)
      }, (c: ToolbarCell): string => `${c.key}:${c.label}:${c.active}`)
    }
    .padding(TOOLBAR_PAD_VP)
    .width('100%')
    .height('100%')
    .borderRadius(8)
    .backgroundColor(this.model.dark ? '#FF2B2B2B' : '#FFFFFFFF')
    .border({ width: 0.5, color: this.model.dark ? '#33FFFFFF' : '#1F000000' })
    .gesture(
      // 位移按屏幕坐标算：窗口跟着挪，相对本窗口的 offset 会被自己的移动抵掉一半
      PanGesture({ distance: 4 })
        .onActionStart((e: GestureEvent) => {
          const f = e.fingerList[0];
          this.dragX = f.displayX;
          this.dragY = f.displayY;
          ImeController.get().onToolbarDrag(0, 0, 0);
        })
        .onActionUpdate((e: GestureEvent) => {
          const f = e.fingerList[0];
          const ui = this.getUIContext();
          ImeController.get().onToolbarDrag(1, ui.vp2px(f.displayX - this.dragX), ui.vp2px(f.displayY - this.dragY));
        })
        .onActionEnd(() => ImeController.get().onToolbarDrag(2, 0, 0))
    )
  }
}
