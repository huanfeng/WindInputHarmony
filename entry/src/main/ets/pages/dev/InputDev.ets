// 开发期调试页：输入法中枢的宿主——一个单行框、一个多行框、一个密码框、一个数字框，
// 内容一变就打 hilog（tag WindDev，「InputDev <框名>=<内容>」），模拟器实打时据此断言上屏结果。
// 打开：aa start -a EntryAbility -b com.windinput.ime --ps page pages/dev/InputDev
import { hilog } from '@kit.PerformanceAnalysisKit';
import { RpcClient } from '../../ipc/RpcClient';

function log(name: string, text: string): void {
  hilog.info(0x0057, 'WindDev', 'InputDev %{public}s=%{public}s', name, JSON.stringify(text));
}

/**
 * 测试配置通道：输入法进程沙箱 hdc shell 读写不了，emu-test 经本页的按钮走设置 App ↔ 输入法 RPC（docs/ipc.md）
 * 写 / 删 mobile/keyboard.toml、切方案。内容对应安卓 emu-test 的基线：候选编码灰字关（tap_candidate 按固定步长点）、
 * 「123」先进全键盘数字页（用例按此写）。
 */
const TEST_CFG: string = '[ui.android]\ncandidate_comment = false\nnumber_page = "full"\n';

class FileWriteArgs {
  root: string = 'mobile';
  path: string = 'keyboard.toml';
  text: string = '';
}

class FileDeleteArgs {
  root: string = 'mobile';
  path: string = 'keyboard.toml';
}

class SchemaRow {
  id: string = '';
}

class EngineCmd {
  kind: number;
  index: number;
  id: string = '';

  constructor(kind: number, index: number) {
    this.kind = kind;
    this.index = index;
  }
}

async function setTestCfg(on: boolean): Promise<void> {
  try {
    const rpc = RpcClient.get();
    if (on) {
      const a = new FileWriteArgs();
      a.text = TEST_CFG;
      await rpc.call('file.write', JSON.stringify(a));
    } else {
      await rpc.call('file.delete', JSON.stringify(new FileDeleteArgs()));
    }
    hilog.info(0x0057, 'WindDev', 'InputDev cfg=%{public}s', on ? 'on' : 'off');
  } catch (e) {
    hilog.error(0x0057, 'WindDev', 'InputDev cfg 失败 %{public}s', (e as Error).message);
  }
}

/** 经 RPC 切到某方案（core.runCommand SelectSchema，kind 1 = 按下标选） */
async function selectSchema(id: string): Promise<void> {
  try {
    const rpc = RpcClient.get();
    const list = await rpc.callCore<SchemaRow[]>('schemas', []);
    let idx = -1;
    for (let i = 0; i < list.length; i++) {
      if (list[i].id === id) {
        idx = i;
      }
    }
    const ok = await rpc.callCore<boolean>('runCommand', [new EngineCmd(1, idx)]);
    hilog.info(0x0057, 'WindDev', 'InputDev schema=%{public}s idx=%{public}d ok=%{public}s', id, idx, `${ok}`);
  } catch (e) {
    hilog.error(0x0057, 'WindDev', 'InputDev schema 失败 %{public}s', (e as Error).message);
  }
}

@Entry
@Component
struct InputDev {
  @State single: string = '';
  @State multi: string = '';
  @State sentence: string = '';
  // 受控文本（清空 / 预填都经它，onChange 照常打 hilog，emu-test 靠这条读结果）
  @State pw: string = '';
  @State num: string = '';
  @State search: string = '';
  singleCtl: TextInputController = new TextInputController();
  multiCtl: TextAreaController = new TextAreaController();

  private clearAll(): void {
    this.single = '';
    this.multi = '';
    this.sentence = '';
    this.pw = '';
    this.num = '';
    this.search = '';
    log('single', '');
    log('multi', '');
    log('sentence', '');
    log('password', '');
    log('number', '');
    log('search', '');
  }

  build() {
    Column({ space: 4 }) {
      TextInput({ placeholder: 'single', text: this.single, controller: this.singleCtl })
        .id('single')
        .enterKeyType(EnterKeyType.Search)
        .onChange((v: string) => {
          this.single = v;
          log('single', v);
        })
        .onTextSelectionChange((s: number, e: number) => {
          hilog.info(0x0057, 'WindDev', 'InputDev sel=%{public}d,%{public}d', s, e);
        })
      TextArea({ placeholder: 'multi', text: this.multi, controller: this.multiCtl })
        .id('multi')
        .height(70)
        .onChange((v: string) => {
          this.multi = v;
          log('multi', v);
        })
        .onTextSelectionChange((s: number, e: number) => {
          hilog.info(0x0057, 'WindDev', 'InputDev msel=%{public}d,%{public}d', s, e);
        })
      TextInput({ placeholder: 'password', text: this.pw })
        .id('password')
        .type(InputType.Password)
        .onChange((v: string) => {
          this.pw = v;
          log('password', v);
        })
      TextInput({ placeholder: 'number', text: this.num })
        .id('number')
        .type(InputType.Number)
        .onChange((v: string) => {
          this.num = v;
          log('number', v);
        })
      // 安卓 TestPad 的「句子」场景：英文句首自动大写（宿主侧的大小写模式由系统按框属性给）
      // 句首大写框（安卓 TYPE_TEXT_FLAG_CAP_SENTENCES）：API 20 起 ArkUI 才有 autoCapitalizationMode
      TextInput({ placeholder: 'sentence', text: this.sentence })
        .id('sentence')
        .autoCapitalizationMode(AutoCapitalizationMode.SENTENCES)
        .onChange((v: string) => {
          this.sentence = v;
          log('sentence', v);
        })
      // 回车键为「搜索」的框（安卓「搜索」场景）
      TextInput({ placeholder: 'search', text: this.search })
        .id('search')
        .enterKeyType(EnterKeyType.Search)
        .onChange((v: string) => {
          this.search = v;
          log('search', v);
        })
      // 清空全部框并打 hilog；不抢焦点（focusOnTouch=false），点它键盘不收。
      // 放在面板透明余量之上的固定位置（y≈1280），emu-test 的 reset_pad 点它
      Button('clear')
        .id('clear')
        .focusOnTouch(false)
        .height(30)
        .width('100%')
        .margin({ top: 10 })
        .onClick(() => this.clearAll())
      // 预填：多行框（默认测试框，同安卓 TestPad「普通」场景）写入「前缀后缀」，光标落在两段之间（退格上滑 / 选区类用例的前置）
      Button('fill')
        .id('fill')
        .focusOnTouch(false)
        .height(30)
        .width('100%')
        .onClick(() => {
          this.multi = '前缀后缀';
          log('multi', this.multi);
          this.multiCtl.caretPosition(2);
        })
      // 测试配置 / 切五笔（经 RPC，见 TEST_CFG）；这几个按钮在键盘弹出前点
      Button('cfg-on').id('cfgon').focusOnTouch(false).height(30).width('100%')
        .onClick(() => {
          setTestCfg(true);
        })
      Button('cfg-off').id('cfgoff').focusOnTouch(false).height(30).width('100%')
        .onClick(() => {
          setTestCfg(false);
        })
      Button('wubi86').id('wubi').focusOnTouch(false).height(30).width('100%')
        .onClick(() => {
          selectSchema('wubi86');
        })
      // 探针：落在键盘面板顶部透明余量的高度上，点得到就说明余量区的触摸穿透到了宿主
      Button('probe')
        .id('probe')
        .margin({ top: 10 })
        .height(60)
        .width('100%')
        .onClick(() => log('probe', 'click'))
    }
    .padding({ left: 12, right: 12, top: 40 })
    .width('100%')
    .height('100%')
  }
}
