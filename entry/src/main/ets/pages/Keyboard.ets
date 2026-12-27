// 软键盘面板页（Panel.setUiContent 加载）：输入法根布局（安卓 keyboard/InputRootView.kt + 服务里
// onCreateInputView 搭的那棵视图树）。只摆视图，状态全在 InputRootModel，回调交给 ImeController 的各 Listener。
//
// 自上而下：顶部透明余量（键区气泡、上滑气泡伸到这里；余量不在面板的输入热区里，触摸落到宿主）
// → 条区（面板让位时隐藏）→ 面板区（键盘 / 各面板；单手时一侧让出一条）→ 底部留空。
// 最上层叠三层覆盖：提示行（条区顶上的一行细字，不接触摸）、键区气泡层（不接触摸）、
// 候选长按卡片层（有卡片时拦触摸，点外面只收起）。
import { ImeController } from '../inputmethod/ImeController';
import { InputRootModel, PanelKind, ROOT_KEY } from '../inputmethod/InputRootModel';
import { KeyboardModel } from '../keyboard/KeyboardModel';
import { KeyboardView } from '../keyboard/KeyboardView';
import { KeyboardPopupLayer } from '../keyboard/KeyboardPopupLayer';
import { cssColor } from '../keyboard/KeyIcons';
import { KeyVibrator } from '../keyboard/KeyVibrator';
import { OneHandStrip } from '../keyboard/OneHandStrip';
import { noticeWarnColor } from '../keyboard/NoticeQueue';
import { BarView } from '../bar/BarView';
import { TextMeasurer } from '../bar/TextMeasurer';
import { DESKTOP_CANDIDATE_KEY, DesktopCandidateModel, DesktopMenuItem } from '../desktop/DesktopCandidateModel';
import { MENU_PAD_VP, MENU_ROW_VP, MENU_WIDTH_VP } from '../desktop/DesktopCandidateWindow';
import { CandidatePopupLayer } from '../bar/CandidatePopupLayer';
import { PanelMetrics } from '../panels/PanelMetrics';
import { QuickPanel } from '../panels/QuickPanel';
import { KeyboardSelectPanel } from '../panels/KeyboardSelectPanel';
import { ExpandedCandidatesPanel } from '../panels/ExpandedCandidatesPanel';
import { SymbolPanel } from '../panels/SymbolPanel';
import { EmojiPanel } from '../panels/EmojiPanel';
import { ClipboardPanel } from '../panels/ClipboardPanel';
import { TextEditingPanel } from '../panels/TextEditingPanel';

/** 单手条（安卓 keyboard/OneHandStrip.kt 的视图部分）：换边 / 退出单手 */
@Component
struct OneHandStripView {
  @ObjectLink root: InputRootModel;

  @Builder
  stripButton(label: string, onTap: () => void) {
    Text(label)
      .fontSize(13)
      .textAlign(TextAlign.Center)
      .fontColor(cssColor(this.root.keyboard.palette.text))
      .width('100%')
      .height(64 - 12)
      .borderRadius(8)
      .backgroundColor(cssColor(this.root.keyboard.palette.keySpecial))
      .stateStyles({
        pressed: {
          .backgroundColor(cssColor(this.root.keyboard.palette.keyPressed))
        }
      })
      .onClick(() => {
        KeyVibrator.tap();
        onTap();
      })
  }

  build() {
    Column() {
      this.stripButton('换边', () => ImeController.get().switchOneHandSide())
      Blank().height(12 + 12)
      this.stripButton('退出\n单手', () => ImeController.get().setOneHand(OneHandStrip.OFF))
    }
    .padding(6)
    .justifyContent(FlexAlign.Center)
    .height('100%')
    .width(this.root.screenWidthVp * OneHandStrip.WIDTH_FRACTION)
    .backgroundColor(cssColor(this.root.background))
  }
}

/** 面板区：按 activePanel 切换键盘与各面板（安卓 InputWindowManager） */
@Component
struct PanelArea {
  @ObjectLink root: InputRootModel;
  areaWidth: number = 360;

  @Builder
  keyboardArea(kb: KeyboardModel) {
    KeyboardView({ model: kb })
  }

  build() {
    Column() {
      if (this.root.activePanel === PanelKind.KEYBOARD) {
        // 键盘模型换了新实例（几何变了）时按 epoch 重建组件：KeyboardView 的 model 是普通属性，只在构造时取
        ForEach([this.root.epoch], (e: number) => {
          this.keyboardArea(this.root.keyboard)
        }, (e: number): string => `kb${e}`)
      } else if (this.root.activePanel === PanelKind.QUICK) {
        QuickPanel({ model: this.root.quick, listener: ImeController.get().quickListener,
          windowWidth: this.areaWidth })
      } else if (this.root.activePanel === PanelKind.KEYBOARD_SELECT) {
        KeyboardSelectPanel({ model: this.root.select, listener: ImeController.get().selectListener })
      } else if (this.root.activePanel === PanelKind.EXPANDED) {
        ExpandedCandidatesPanel({ model: this.root.expanded, listener: ImeController.get().expandedListener })
      } else if (this.root.activePanel === PanelKind.SYMBOL) {
        SymbolPanel({ model: this.root.symbol, listener: ImeController.get().symbolListener,
          recentStore: ImeController.get().recentSymbolStore, windowWidth: this.areaWidth })
      } else if (this.root.activePanel === PanelKind.EMOJI) {
        EmojiPanel({ model: this.root.emoji, listener: ImeController.get().emojiListener,
          recentStore: ImeController.get().recentEmojiStore, windowWidth: this.areaWidth })
      } else if (this.root.activePanel === PanelKind.CLIPBOARD) {
        ClipboardPanel({ model: this.root.clip, store: ImeController.get().clipStore(),
          listener: ImeController.get().clipboardListener, windowWidth: this.areaWidth })
      } else if (this.root.activePanel === PanelKind.TEXT_EDIT) {
        TextEditingPanel({ model: this.root.edit, listener: ImeController.get().editListener,
          windowWidth: this.areaWidth })
      }
    }
    .width('100%')
  }
}

@Entry
@Component
struct Keyboard {
  @StorageLink(ROOT_KEY) root: InputRootModel = ImeController.get().root;
  /** 电脑形态候选窗（面板切成 FLAG_CANDIDATE 时整页只贴这张位图，见 desktop/DesktopCandidateWindow） */
  @StorageLink(DESKTOP_CANDIDATE_KEY) desk: DesktopCandidateModel = new DesktopCandidateModel();

  aboutToAppear(): void {
    TextMeasurer.uiReady();
    this.desk.uiReady = true;
    ImeController.get().onKeyboardUiReady();
    // 键盘没显示时的提示：输入法进程没有 Activity，经本页的 UIContext 弹 Toast（安卓是系统 Toast）
    ImeController.get().toastSink = (text: string): void => {
      try {
        this.getUIContext().getPromptAction().showToast({ message: text, duration: 1500 });
      } catch (e) {
        // 弹不出：日志里已有
      }
    };
  }

  aboutToDisappear(): void {
    ImeController.get().toastSink = null;
  }

  private areaWidth(): number {
    const oneHand = this.root.oneHand !== OneHandStrip.OFF;
    const full = this.root.screenWidthVp - this.root.sideGapVp * 2;
    return oneHand ? full - this.root.screenWidthVp * OneHandStrip.WIDTH_FRACTION : full;
  }

  /** 面板区高度：保留条区的窗口（键盘 / 展开候选 / 符号页）占键盘的高度，其余面板连条区一起占 */
  private areaHeight(): number {
    if (this.root.barVisible) {
      return this.root.activePanel === PanelKind.KEYBOARD ? this.root.panelAreaVp : PanelMetrics.keyboardHeight();
    }
    return this.root.bar.totalHeight + this.root.panelAreaVp;
  }

  build() {
    if (this.desk.active) {
      this.desktopCandidate()
    } else {
      this.keyboardRoot()
    }
  }

  @Builder
  desktopCandidate() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.desk.pixelMap !== undefined) {
        Image(this.desk.pixelMap)
          .position({ x: px2vp(this.desk.bitmapX), y: px2vp(this.desk.bitmapY) })
          .width(px2vp(this.desk.widthPx))
          .height(px2vp(this.desk.heightPx))
          .objectFit(ImageFit.Fill)
          .interpolation(ImageInterpolation.None)
          .syncLoad(true)
          // 鼠标：点候选上屏、点箭头翻页，悬停高亮（坐标换成位图 px 交给中枢判定）
          .onClick((e: ClickEvent) => {
            const ui = this.getUIContext();
            ImeController.get().onDesktopClick(ui.vp2px(e.x), ui.vp2px(e.y));
          })
          .onMouse((e: MouseEvent) => {
            const ui = this.getUIContext();
            if (e.action === MouseAction.Move) {
              ImeController.get().onDesktopHover(ui.vp2px(e.x), ui.vp2px(e.y));
            } else if (e.action === MouseAction.Press && e.button === MouseButton.Right) {
              ImeController.get().onDesktopRightPress(ui.vp2px(e.x), ui.vp2px(e.y));
            }
          })
          .onHover((isHover: boolean) => {
            if (!isHover) {
              ImeController.get().onDesktopHover(-1, -1);
            }
          })
      }
      if (this.desk.menuItems.length > 0) {
        this.desktopMenu()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Transparent)
  }

  /**
   * 候选右键菜单（电脑版同款：置顶 / 删词……由核心按候选类型给）。输入法面板开不了子窗口（ArkUI 自带菜单
   * 弹不出），画在面板里，面板临时扩大装下它（见 DesktopCandidateWindow.openMenu）
   */
  @Builder
  desktopMenu() {
    Column() {
      ForEach(this.desk.menuItems, (it: DesktopMenuItem) => {
        Text(it.label)
          .fontSize(14)
          .fontColor(it.enabled ? (this.desk.menuDark ? '#E6FFFFFF' : '#E6000000') :
            (this.desk.menuDark ? '#66FFFFFF' : '#66000000'))
          .width('100%')
          .height(MENU_ROW_VP)
          .padding({ left: 12, right: 12 })
          .borderRadius(6)
          .stateStyles({
            normal: { .backgroundColor(Color.Transparent) },
            pressed: { .backgroundColor(this.desk.menuDark ? '#33FFFFFF' : '#1A000000') },
          })
          .hoverEffect(HoverEffect.Highlight)
          .enabled(it.enabled)
          .onClick(() => ImeController.get().onDesktopMenu(it.action))
      }, (it: DesktopMenuItem): string => it.action)
    }
    .position({ x: px2vp(this.desk.menuX), y: px2vp(this.desk.menuY) })
    .width(MENU_WIDTH_VP)
    .padding(MENU_PAD_VP)
    .borderRadius(8)
    .backgroundColor(this.desk.menuDark ? '#FF2B2B2B' : '#FFFFFFFF')
    .border({ width: 0.5, color: this.desk.menuDark ? '#33FFFFFF' : '#1F000000' })
  }

  /**
   * 键盘内提示：条区顶上的一行细字，与编码行同一位置、同一高度（安卓 keyboard/NoticeLine.kt）。
   * 不打字时那一行是空的，所以不占新高度、不挡按键；有编码时靠右、最多占一半宽。叠在条区与面板区外层：
   * 面板打开时条区会隐藏，放在条区里就看不到了。
   */
  @Builder
  noticeLine() {
    Row() {
      Text(this.root.noticeText)
        .id('notice_line')
        // 按 vp 不按 fp，且按行高收字号：与编码行同理，系统大字体下不能被裁
        .fontSize(`${Math.min(12, (this.root.bar.preeditHeight - 2) / 1.2)}vp`)
        .fontColor(cssColor(this.root.noticeWarn ? noticeWarnColor(this.root.bar.palette.barBackground) :
          this.root.bar.palette.text))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .ellipsisMode(EllipsisMode.CENTER)
        .textAlign(TextAlign.Center)
        .height('100%')
        .padding({ left: 8, right: 8 })
        .borderRadius(6)
        // 底色与条区相同：盖住底下的页码、图标圆托，字才看得清
        .backgroundColor(cssColor(this.root.bar.palette.barBackground))
        .constraintSize({ maxWidth: this.root.noticeBesidePreedit ? '50%' : '100%' })
        .hitTestBehavior(HitTestMode.None)
    }
    .position({ x: this.root.sideGapVp, y: this.root.popupMarginVp })
    .width(this.root.screenWidthVp - this.root.sideGapVp * 2)
    .height(this.root.bar.preeditHeight)
    .justifyContent(this.root.noticeBesidePreedit ? FlexAlign.End : FlexAlign.Center)
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  keyboardRoot() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column() {
        // 顶部透明余量
        Column().width('100%').height(this.root.popupMarginVp)
        Column() {
          if (this.root.barVisible) {
            BarView({
              model: this.root.bar,
              listener: ImeController.get().barListener,
              candidateListener: ImeController.get().candidateListener,
            })
          }
          if (!this.root.hardKeyboardOnly) {
            Row() {
              if (this.root.oneHand === OneHandStrip.RIGHT) {
                OneHandStripView({ root: this.root })
              }
              PanelArea({ root: this.root, areaWidth: this.areaWidth() })
                .layoutWeight(1)
              if (this.root.oneHand === OneHandStrip.LEFT) {
                OneHandStripView({ root: this.root })
              }
            }
            .width('100%')
            .height(this.areaHeight())
            .alignItems(VerticalAlign.Top)
          }
          Column().width('100%').height(this.root.bottomGapVp + this.root.systemInsetVp)
        }
        .width('100%')
        .padding({ left: this.root.sideGapVp, right: this.root.sideGapVp })
        .backgroundColor(cssColor(this.root.background))
      }
      .width('100%')

      if (this.root.noticeText.length > 0 && !this.root.hardKeyboardOnly) {
        this.noticeLine()
      }
      if (this.root.activePanel === PanelKind.KEYBOARD) {
        ForEach([this.root.epoch], (e: number) => {
          KeyboardPopupLayer({ model: this.root.keyboard })
            .hitTestBehavior(HitTestMode.None)
            .width('100%')
            .height(this.root.totalVp)
        }, (e: number): string => `pop${e}`)
      }
      CandidatePopupLayer({ bar: this.root.bar, popup: this.root.bar.popup, topInset: this.root.popupMarginVp })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Transparent)
  }
}
