// 设置首页（首轮只做引导：启用与切换输入法）。设置项见 IMPLEMENTATION_PLAN Stage 5。

import { inputMethod } from '@kit.IMEKit';
import { BusinessError } from '@kit.BasicServicesKit';

@Entry
@Component
struct Index {
  @State testText: string = '';

  build() {
    Column({ space: 16 }) {
      Image($r('app.media.app_icon')).width(72).height(72).margin({ top: 48 })
      Text($r('app.string.app_name')).fontSize(24).fontWeight(FontWeight.Medium)
      Text('在系统设置里启用清风输入法，再切换为当前输入法。')
        .fontSize(14).fontColor($r('sys.color.font_secondary')).textAlign(TextAlign.Center)
        .padding({ left: 24, right: 24 })
      Button('切换输入法').width('80%').onClick(() => {
        inputMethod.getSetting().showOptionalInputMethods().catch((e: BusinessError) => {
          this.getUIContext().getPromptAction().showToast({ message: '无法打开输入法列表：' + e.message });
        });
      })
      TextArea({ placeholder: '在这里试打字', text: this.testText })
        .width('90%').height(120).margin({ top: 16 })
        .onChange((v: string) => {
          this.testText = v;
        })
    }
    .width('100%')
    .height('100%')
  }
}
