// 设置 App 入口（桌面图标）。与输入法扩展是两个 Ability、不共享内存：
// 设置只写用户层配置文件，键盘下次弹出时读到。

import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import '../common/PureModules';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(0x0057, 'WindApp', 'EntryAbility onCreate');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err: BusinessError) => {
      if (err.code) {
        hilog.error(0x0057, 'WindApp', '加载设置页失败：%{public}s', err.message);
      }
    });
  }
}
