// 「试一试」测试输入框页（安卓 TestPadActivity，独立页面）。设置首页「试一试」router 进来；脚本也可直接打开：
// `aa start -a EntryAbility -b com.windinput.ime --ps page pages/TestPad`
import { KeyboardAvoidMode } from '@kit.ArkUI';
import { TestPadView } from '../settings/ui/TestPadView';

@Entry
@Component
struct TestPad {
  aboutToAppear(): void {
    // 键盘弹起时页面让出高度（安卓 adjustResize），输入栏贴在键盘上沿
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
  }

  build() {
    Column() {
      TestPadView({
        onBack: (): void => {
          this.getUIContext().getRouter().back();
        },
      })
    }
    .width('100%')
    .height('100%')
  }
}
