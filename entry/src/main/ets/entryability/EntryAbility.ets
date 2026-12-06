// 设置 App 入口（桌面图标）。与输入法扩展是两个进程、两个数据沙箱（见 docs/architecture.md §3）。
//
// 调试：`aa start -a EntryAbility -b com.windinput.ime --ps page pages/dev/KeyboardDev` 直接打开某页
// （开发期各视图的独立调试页，见 pages/dev/）。

import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import '../common/PureModules';

const DEFAULT_PAGE = 'pages/Index';

function pageOf(want: Want): string {
  const params = want.parameters;
  if (params === undefined) {
    return DEFAULT_PAGE;
  }
  const page = params['page'];
  return typeof page === 'string' && page.length > 0 ? page as string : DEFAULT_PAGE;
}

export default class EntryAbility extends UIAbility {
  private page: string = DEFAULT_PAGE;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.page = pageOf(want);
    hilog.info(0x0057, 'WindApp', 'EntryAbility onCreate page=%{public}s', this.page);
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.page = pageOf(want);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent(this.page, (err: BusinessError) => {
      if (err.code) {
        hilog.error(0x0057, 'WindApp', '加载页面 %{public}s 失败：%{public}s', this.page, err.message);
      }
    });
  }
}
