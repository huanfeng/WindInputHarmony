// 输入测试台（「试一试」）：**手动试打 + 自动化测试共用**（对应安卓 settings/TestPadActivity.kt）。
// 做成聊天界面的样子：底部输入栏、发出去的内容进上面的对话气泡——输入法最常见的使用场景就是聊天框。
//
// # 为什么只有一个输入框
// 多个框并排时，回到前台恢复的是上次的焦点而不是脚本点的那个，「操作后再打字」类用例会读到空框。现在是
// 单框 + 顶部场景分段：框只有一个，焦点无处可跑；场景（输入类型 / 回车键）由分段切换。ArkUI 里多行与单行是
// 两个组件（TextArea / TextInput），切场景时换一个，同一时刻仍只有一个框，id 都是 TEST_PAD_ID。
//
// 输入框内容一变就记一行 hilog（tag WindTestPad，`text=` 后接内容，反斜杠与换行转义），脚本读日志拿内容，
// 不必每次抓整个界面。隐私页与诊断包都说明 / 排除了这部分。
import { hilog } from '@kit.PerformanceAnalysisKit';
import { SettingsSymbols } from './SettingsSymbols';
import { TitleBar } from './SettingsChrome';

/** 与自动化脚本约定的定位锚点（安卓是 content-desc） */
export const TEST_PAD_ID: string = 'windinput-testpad';

class Scene {
  tab: string;
  hint: string;

  constructor(tab: string, hint: string) {
    this.tab = tab;
    this.hint = hint;
  }
}

/** 顺序即分段顺序。脚本按分段文字点 */
const SCENES: Scene[] = [
  new Scene('普通', '多行文本，回车换行'),
  new Scene('搜索', '回车键应显示「搜索」'),
  new Scene('数字', '应直接调起九宫格数字键盘'),
  // 「可见密码」：同样走直输分支，但字不变成圆点，脚本读得出来
  new Scene('密码', '可见密码：应强制英文直输、不学习'),
  // 聊天类应用的输入框大多句首大写：英文句首自动大写只在这种框里生效
  new Scene('句子', '英文句首应自动大写'),
];

const SCENE_NORMAL = 0;
const SCENE_SEARCH = 1;
const SCENE_NUMBER = 2;
const SCENE_PASSWORD = 3;
const SCENE_SENTENCE = 4;

function logText(text: string): void {
  hilog.info(0x0057, 'WindTestPad', 'text=%{public}s', text.replace(/\\/g, '\\\\').replace(/\n/g, '\\n'));
}

class Message {
  id: number;
  text: string;

  constructor(id: number, text: string) {
    this.id = id;
    this.text = text;
  }
}

@Component
export struct TestPadView {
  onBack: () => void = (): void => {};
  /**
   * 嵌在分栏右栏的「开始使用」页里：不画标题栏、不铺页面底色、不抢焦点（点输入框才弹键盘）。
   * 独立页（pages/TestPad）为 false：一进来就聚焦，是来试打的。
   */
  embedded: boolean = false;
  @State private scene: number = 0;
  @State private text: string = '';
  @State private messages: Message[] = [];
  @State private roomy: boolean = true;
  private seq: number = 0;
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    logText('');
  }

  private send(): void {
    if (this.text.trim().length > 0) {
      this.messages.push(new Message(++this.seq, this.text));
      setTimeout((): void => this.scroller.scrollEdge(Edge.Bottom), 50);
    }
    this.text = '';
    logText('');
  }

  private onText(v: string): void {
    this.text = v;
    logText(v);
  }

  private pick(i: number): void {
    if (i === this.scene) {
      return;
    }
    this.scene = i;
    // 换了组件：焦点交给新框，输入法拿到新的输入属性
    setTimeout((): void => {
      this.getUIContext().getFocusController().requestFocus(TEST_PAD_ID);
    }, 50);
  }

  @Builder
  field() {
    if (this.scene === SCENE_NORMAL || this.scene === SCENE_SENTENCE) {
      TextArea({ text: this.text, placeholder: '测试输入框' })
        .id(TEST_PAD_ID)
        .fontSize(16)
        .constraintSize({ minHeight: 44, maxHeight: 140 })
        .backgroundColor($r('app.color.s_field_bg'))
        .borderRadius(22)
        .padding({ left: 14, right: 14, top: 7, bottom: 7 })
        .defaultFocus(!this.embedded)
        .autoCapitalizationMode(this.scene === SCENE_SENTENCE ? AutoCapitalizationMode.SENTENCES :
          AutoCapitalizationMode.NONE)
        .onChange((v: string): void => this.onText(v))
        .layoutWeight(1)
    } else {
      TextInput({ text: this.text, placeholder: '测试输入框' })
        .id(TEST_PAD_ID)
        .fontSize(16)
        .height(44)
        .backgroundColor($r('app.color.s_field_bg'))
        .borderRadius(22)
        .padding({ left: 14, right: 14 })
        .defaultFocus(!this.embedded)
        .type(this.scene === SCENE_NUMBER ? InputType.Number :
          (this.scene === SCENE_PASSWORD ? InputType.Password : InputType.Normal))
        .showPassword(this.scene === SCENE_PASSWORD)
        .showPasswordIcon(false)
        .enterKeyType(this.scene === SCENE_SEARCH ? EnterKeyType.Search :
          (this.scene === SCENE_PASSWORD ? EnterKeyType.Done : EnterKeyType.Send))
        // 搜索 / 完成键当发送
        .onSubmit((): void => this.send())
        .onChange((v: string): void => this.onText(v))
        .layoutWeight(1)
    }
  }

  build() {
    Column() {
      if (!this.embedded) {
        TitleBar({ title: '试一试', showBack: true, onBack: (): void => this.onBack() })
      }
      // 横屏弹出键盘后只剩一百多 vp：场景页签与说明让位，否则输入框被挤出屏外
      if (this.roomy) {
        Row() {
          ForEach(SCENES, (s: Scene, i: number) => {
            Text(s.tab)
              .fontSize(15)
              .fontColor(i === this.scene ? $r('app.color.s_title') : $r('app.color.s_summary'))
              .fontWeight(i === this.scene ? FontWeight.Medium : FontWeight.Normal)
              .textAlign(TextAlign.Center)
              .height(36)
              .layoutWeight(1)
              .borderRadius(10)
              .backgroundColor(i === this.scene ? $r('app.color.s_card_bg') : Color.Transparent)
              .onClick((): void => this.pick(i))
          }, (s: Scene): string => s.tab)
        }
        .padding(3)
        .margin({ left: 12, right: 12 })
        .borderRadius(12)
        .backgroundColor($r('app.color.s_chip_bg'))
        Text(SCENES[this.scene].hint)
          .fontSize(13)
          .fontColor($r('app.color.s_summary'))
          .padding({ left: 20, right: 20, top: 8, bottom: 8 })
          .width('100%')
      }
      Scroll(this.scroller) {
        Column({ space: 8 }) {
          if (this.messages.length === 0) {
            Text('在下面试打，点发送就像发一条消息')
              .fontSize(13)
              .fontColor($r('app.color.s_summary'))
              .width('100%')
              .textAlign(TextAlign.Center)
          }
          ForEach(this.messages, (m: Message) => {
            Row() {
              Text(m.text)
                .fontColor($r('app.color.s_on_primary'))
                .fontSize(16)
                .constraintSize({ maxWidth: 280 })
                .backgroundColor($r('app.color.s_primary'))
                .borderRadius(16)
                .padding({ left: 14, right: 14, top: 9, bottom: 9 })
            }
            .width('100%')
            .justifyContent(FlexAlign.End)
            .padding({ left: 12, right: 12 })
          }, (m: Message): string => m.id.toString())
        }
        .width('100%')
        .justifyContent(FlexAlign.End)
        .constraintSize({ minHeight: '100%' })
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
      Row() {
        this.field()
        Row() {
          SymbolGlyph(SettingsSymbols.send).fontSize(24).fontColor([$r('app.color.s_primary')])
        }
        .width(44).height(44).justifyContent(FlexAlign.Center)
        .margin({ left: 4 })
        .accessibilityText('发送')
        .onClick((): void => this.send())
      }
      .alignItems(VerticalAlign.Bottom)
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.embedded ? Color.Transparent : $r('app.color.s_page_bg'))
    .onAreaChange((_o: Area, n: Area): void => {
      this.roomy = (n.height as number) >= 200 + 56;
    })
  }
}
