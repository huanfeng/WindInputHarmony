// 设置 App 入口（桌面图标）。与输入法扩展是两个进程、两个数据沙箱（见 docs/architecture.md §3）。
//
// 调试：`aa start -a EntryAbility -b com.windinput.ime --ps page pages/dev/KeyboardDev` 直接打开某页
// （开发期各视图的独立调试页，见 pages/dev/）。
//
// 从输入法跳来（ImeController.openSettings）：Want 参数 settings_page / settings_sub / settings_detail
// （对应安卓 SettingsActivity 的 EXTRA_PAGE / EXTRA_SUB / EXTRA_DETAIL），转给设置首页直达那一页。
// 调试时也可 `aa start -a EntryAbility -b com.windinput.ime --ps settings_page keyboard --ps settings_sub 数字键盘符号`。

import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import '../common/PureModules';
import { bumpFocus, requestDeepLink } from '../settings/ui/SettingsNav';

const DEFAULT_PAGE = 'pages/Index';

function param(want: Want, key: string): string | null {
  const params = want.parameters;
  if (params === undefined) {
    return null;
  }
  const v = params[key];
  return typeof v === 'string' && (v as string).length > 0 ? v as string : null;
}

function pageOf(want: Want): string {
  return param(want, 'page') ?? DEFAULT_PAGE;
}

/** 输入法里的「设置」入口带的直达参数；有就交给设置首页 */
function takeDeepLink(want: Want): void {
  const page = param(want, 'settings_page');
  if (page !== null) {
    requestDeepLink(page, param(want, 'settings_sub'), param(want, 'settings_detail'));
  }
}

export default class EntryAbility extends UIAbility {
  private page: string = DEFAULT_PAGE;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.page = pageOf(want);
    takeDeepLink(want);
    hilog.info(0x0057, 'WindApp', 'EntryAbility onCreate page=%{public}s settings_page=%{public}s', this.page,
      param(want, 'settings_page') ?? '');
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.page = pageOf(want);
    takeDeepLink(want);
    hilog.info(0x0057, 'WindApp', 'EntryAbility onNewWant settings_page=%{public}s', param(want, 'settings_page') ?? '');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    // 窗口重新获得焦点（系统设置、输入法选择框回来）：设置首页重查「开始使用」（安卓 onWindowFocusChanged）
    windowStage.on('windowStageEvent', (e: window.WindowStageEventType): void => {
      if (e === window.WindowStageEventType.ACTIVE) {
        bumpFocus();
      }
    });
    windowStage.loadContent(this.page, (err: BusinessError) => {
      if (err.code) {
        hilog.error(0x0057, 'WindApp', '加载页面 %{public}s 失败：%{public}s', this.page, err.message);
      }
    });
  }
}
