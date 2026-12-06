// 开发期调试页：独立承载键盘视图（KeyboardView + KeyboardPopupLayer）、用假 Listener 打 hilog（tag WindDev），
// 供模拟器上截屏 / 点击验证。按真实面板结构排：顶部透明余量 + 假条区 + 键区，叠上气泡覆盖层。
// 打开：aa start -a EntryAbility -b com.windinput.ime --ps page pages/dev/KeyboardDev
import { hilog } from '@kit.PerformanceAnalysisKit';
import { KeyOptions, KeyboardViewListener } from '../../inputmethod/ViewContracts';
import { KeyAction, KeyActionKind, KeyDef, KeyboardDimens, KeyboardLayer, KeyboardLayouts } from '../../keyboard/KeyboardLayout';
import { KeyboardModel } from '../../keyboard/KeyboardModel';
import { KeyboardView } from '../../keyboard/KeyboardView';
import { KeyboardPopupLayer } from '../../keyboard/KeyboardPopupLayer';
import { BubbleBox, RectF, popupMarginVp } from '../../keyboard/KeyPopupState';
import { BackspaceBubbleState } from '../../keyboard/BackspaceGesture';
import { BackspaceBubble } from '../../keyboard/BackspaceGestureMachine';
import { cssColor } from '../../keyboard/KeyIcons';
import { NumberSideSymbols } from '../../keyboard/NumberSideSymbols';
import { T9SideSymbols } from '../../keyboard/T9SideSymbols';
import { paletteDark, paletteLight } from '../../keyboard/PaletteResolve';

const DOMAIN = 0x0057;
const TAG = 'WindDev';

function actionStr(a: KeyAction): string {
  return a.value.length > 0 ? `${a.kind}(${a.value})` : a.kind;
}

/** 假 Listener：每个回调打一行 hilog，内容含方法名与参数 */
class DevListener extends KeyboardViewListener {
  canRestore: boolean = false;
  private shown: (msg: string) => void;

  constructor(shown: (msg: string) => void) {
    super();
    this.shown = shown;
  }

  private log(msg: string): void {
    hilog.info(DOMAIN, TAG, '%{public}s', msg);
    this.shown(msg);
  }

  onKeyAction(action: KeyAction, shifted: boolean): void {
    this.log(`onKeyAction ${actionStr(action)} shifted=${shifted}`);
  }

  onCursorMove(delta: number): void {
    this.log(`onCursorMove ${delta}`);
  }

  onBackspaceSelect(count: number): void {
    this.log(`onBackspaceSelect ${count}`);
  }

  onBackspaceSwipeDelete(): void {
    this.log('onBackspaceSwipeDelete');
  }

  onBackspaceDeleteBeforeCursor(): void {
    this.log('onBackspaceDeleteBeforeCursor');
  }

  onBackspaceClearAll(): void {
    this.log('onBackspaceClearAll');
  }

  onBackspaceRestore(): void {
    this.log('onBackspaceRestore');
  }

  canRestoreDeleted(): boolean {
    return this.canRestore;
  }

  onKeyFunc(name: string): void {
    this.log(`onKeyFunc ${name}`);
  }

  onSideReading(index: number): void {
    this.log(`onSideReading ${index}`);
  }

  onKeyPhrase(code: string): void {
    this.log(`onKeyPhrase ${code}`);
  }

  onKeyLongPress(action: KeyAction): void {
    this.log(`onKeyLongPress ${actionStr(action)}`);
  }

  longPressOptions(action: KeyAction): KeyOptions | null {
    if (action.kind === KeyActionKind.SWITCH_LANG) {
      return new KeyOptions(['五笔', '全拼', '切换输入法'], 0);
    }
    return null;
  }

  onLongPressOption(action: KeyAction, index: number | null): void {
    this.log(`onLongPressOption ${actionStr(action)} ${index === null ? 'null' : index}`);
  }

  onSideCustomize(t9: boolean): void {
    this.log(`onSideCustomize t9=${t9}`);
  }
}

/** 假条区高度（vp）：编码行 + 候选行，同 KeyboardDimens.barHeightPx */
const BAR_VP = KeyboardDimens.barHeightPx(1);

@Entry
@Component
struct KeyboardDev {
  @State lastLog: string = '';
  @State t9: boolean = false;
  @State latin: boolean = false;
  @State composing: boolean = false;
  @State split: boolean = false;
  @State preview: boolean = false;
  @State readings: boolean = false;
  @State sendLabel: boolean = false;
  @State dark: boolean = false;
  @State spaceLong: boolean = false;
  @State restore: boolean = false;
  @State layerName: string = 'LETTERS';
  @State demo: number = 0;
  private model: KeyboardModel = new KeyboardModel(paletteLight());
  private listener: DevListener = new DevListener((msg: string): void => {
    this.lastLog = msg;
  });

  aboutToAppear(): void {
    const m = this.model;
    m.listener = this.listener;
    m.spaceLabel = '五笔';
    m.sideSymbols = NumberSideSymbols.DEFAULTS;
    m.sideCustomize = true;
    m.letterSideSymbols = T9SideSymbols.DEFAULTS;
    m.letterSideCustomize = true;
    m.layoutProvider = (layer: KeyboardLayer): KeyDef[][] =>
      layer === KeyboardLayer.LETTERS && this.t9 ? KeyboardLayouts.t9 : KeyboardLayouts.rows(layer);
    m.addRedraw((): void => {
      this.layerName = m.currentLayer as string;
    });
  }

  /**
   * 静态摆出各种气泡供截屏自查（uitest 无法在手势途中截屏）：依次为 长按气泡 / 竖排菜单 / 上滑气泡 /
   * 预览 + 退格双选项 / 退格恢复 / 收起。直接改模型里的气泡状态，与手势走同一套几何与绘制。
   */
  private nextDemo(): void {
    const m = this.model;
    m.popup.dismissAll();
    m.backspaceGesture.bubble.visible = false;
    this.demo = (this.demo + 1) % 6;
    const keyOf = (pred: (k: KeyDef) => boolean): RectF | null => {
      for (const b of m.keyBounds) {
        if (pred(b.key)) {
          return b.rect;
        }
      }
      return null;
    };
    const w = keyOf((k: KeyDef): boolean => k.action.isTextChar('w'));
    const e = keyOf((k: KeyDef): boolean => k.action.isTextChar('e'));
    const lang = keyOf((k: KeyDef): boolean => k.action.kind === KeyActionKind.SWITCH_LANG);
    const bs = keyOf((k: KeyDef): boolean => k.action.kind === KeyActionKind.BACKSPACE);
    if (this.demo === 1 && w !== null) {
      m.popup.showPopup(w, ['W', '2', 'w'], 1);
    } else if (this.demo === 2 && lang !== null) {
      m.popup.showMenu(lang, ['五笔', '全拼', '切换输入法'], 0);
      m.popup.updatePopupSelection(lang.centerX, m.popup.menuTop + m.popup.menuRowH * 1.5);
    } else if (this.demo === 3 && e !== null) {
      m.popup.showSwipeBubble(e, 'E', '3', e.centerY - 45);
      m.popup.setSwipeArmed(true);
    } else if ((this.demo === 4 || this.demo === 5) && bs !== null && w !== null) {
      m.popup.showPreview(w, 'W');
      const b = m.backspaceGesture.bubble;
      b.choice = this.demo === 4 ? BackspaceBubble.BEFORE : BackspaceBubble.RESTORE_ARMED;
      b.box = new BubbleBox(this.demo === 4 ? bs.centerX - BackspaceBubbleState.RIGHT_CELL_CENTER
        : bs.centerX - BackspaceBubbleState.WIDTH / 2, (this.demo === 4 ? bs.centerY - 50 : bs.centerY) -
        BackspaceBubbleState.HEIGHT - 40, BackspaceBubbleState.WIDTH, BackspaceBubbleState.HEIGHT);
      if (b.box.x + b.box.w > m.width) {
        b.box.x = m.width - b.box.w;
      }
      b.visible = true;
    }
    m.invalidate();
  }

  @Builder
  toggle(label: string, on: boolean, act: () => void) {
    Button(`${label}${on ? '✓' : ''}`, { type: ButtonType.Normal })
      .fontSize(13)
      .height(32)
      .padding({ left: 8, right: 8 })
      .margin(3)
      .borderRadius(6)
      .backgroundColor(on ? '#2F6FEB' : '#8A91A0')
      .onClick(act)
  }

  build() {
    Column() {
      Flex({ wrap: FlexWrap.Wrap }) {
        this.toggle('字母', this.layerName === 'LETTERS', (): void => this.model.setLayer(KeyboardLayer.LETTERS))
        this.toggle('123', this.layerName === 'SYMBOLS', (): void => this.model.setLayer(KeyboardLayer.SYMBOLS))
        this.toggle('数字', this.layerName === 'NUMBER', (): void => this.model.setLayer(KeyboardLayer.NUMBER))
        this.toggle('九宫格', this.t9, (): void => {
          this.t9 = !this.t9;
          this.model.refreshLayout();
        })
        this.toggle('英文', this.latin, (): void => {
          this.latin = !this.latin;
          this.model.latinInput = this.latin;
          this.model.chinesePunct = !this.latin;
        })
        this.toggle('有编码', this.composing, (): void => {
          this.composing = !this.composing;
          this.model.composing = this.composing;
        })
        this.toggle('分词符', this.split, (): void => {
          this.split = !this.split;
          this.model.splitChar = this.split ? '\'' : null;
        })
        this.toggle('预览', this.preview, (): void => {
          this.preview = !this.preview;
          this.model.previewEnabled = this.preview;
        })
        this.toggle('读法', this.readings, (): void => {
          this.readings = !this.readings;
          this.model.sideReadings = this.readings ? ['zhuang', 'chuang', 'a', 'b'] : [];
        })
        this.toggle('发送', this.sendLabel, (): void => {
          this.sendLabel = !this.sendLabel;
          this.model.enterLabel = this.sendLabel ? '发送' : null;
        })
        this.toggle('长按空格', this.spaceLong, (): void => {
          this.spaceLong = !this.spaceLong;
          this.model.spaceLongPressEnabled = this.spaceLong;
        })
        this.toggle('可恢复', this.restore, (): void => {
          this.restore = !this.restore;
          this.listener.canRestore = this.restore;
        })
        this.toggle('深色', this.dark, (): void => {
          this.dark = !this.dark;
          this.model.palette = this.dark ? paletteDark() : paletteLight();
        })
        this.toggle('自动大写', false, (): void => this.model.setAutoCaps(true))
        this.toggle(`气泡演示${this.demo}`, this.demo > 0, (): void => this.nextDemo())
      }
      .width('100%')
      .padding(6)

      Text(this.lastLog)
        .fontSize(14)
        .fontColor('#1A1D24')
        .width('100%')
        .padding(8)

      Blank()

      // 真实面板结构：透明余量 + 条区 + 键区，叠上覆盖层（覆盖层不接触摸）
      Stack({ alignContent: Alignment.TopStart }) {
        Column() {
          Column()
            .width('100%')
            .height(popupMarginVp(BAR_VP))
          Row() {
            Text('假条区').fontSize(14).fontColor(cssColor(this.model.palette.hint))
          }
          .width('100%')
          .height(BAR_VP)
          .padding({ left: 12 })
          .backgroundColor(cssColor(this.model.palette.barBackground))

          KeyboardView({ model: this.model })
        }
        .width('100%')

        KeyboardPopupLayer({ model: this.model })
          .hitTestBehavior(HitTestMode.None)
          .width('100%')
          .height(popupMarginVp(BAR_VP) + BAR_VP + this.model.heightVp)
      }
      .width('100%')
      .height(popupMarginVp(BAR_VP) + BAR_VP + this.model.heightVp)
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F3F4F6')
  }
}
