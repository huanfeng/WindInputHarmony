// 开发期调试页：输入法中枢的宿主——一个单行框、一个多行框、一个密码框、一个数字框，
// 内容一变就打 hilog（tag WindDev，「InputDev <框名>=<内容>」），模拟器实打时据此断言上屏结果。
// 打开：aa start -a EntryAbility -b com.windinput.ime --ps page pages/dev/InputDev
import { hilog } from '@kit.PerformanceAnalysisKit';

function log(name: string, text: string): void {
  hilog.info(0x0057, 'WindDev', 'InputDev %{public}s=%{public}s', name, JSON.stringify(text));
}

@Entry
@Component
struct InputDev {
  @State single: string = '';
  @State multi: string = '';

  build() {
    Column({ space: 8 }) {
      TextInput({ placeholder: 'single', text: this.single })
        .id('single')
        .enterKeyType(EnterKeyType.Search)
        .onChange((v: string) => {
          this.single = v;
          log('single', v);
        })
      TextArea({ placeholder: 'multi', text: this.multi })
        .id('multi')
        .height(120)
        .onChange((v: string) => {
          this.multi = v;
          log('multi', v);
        })
      TextInput({ placeholder: 'password' })
        .id('password')
        .type(InputType.Password)
        .onChange((v: string) => log('password', v))
      TextInput({ placeholder: 'number' })
        .id('number')
        .type(InputType.Number)
        .onChange((v: string) => log('number', v))
      // 探针：落在键盘面板顶部透明余量的高度上，点得到就说明余量区的触摸穿透到了宿主
      Button('probe')
        .id('probe')
        .margin({ top: 60 })
        .height(60)
        .width('100%')
        .onClick(() => log('probe', 'click'))
    }
    .padding({ left: 12, right: 12, top: 40 })
    .width('100%')
    .height('100%')
  }
}
