// 设置 App 入口（桌面图标）。与输入法扩展是两个进程、两个数据沙箱（见 docs/architecture.md §3）。
//
// 调试：`aa start -a EntryAbility -b com.windinput.ime --ps page pages/dev/KeyboardDev` 直接打开某页
// （开发期各视图的独立调试页，见 pages/dev/）。
//
// 从输入法跳来（ImeController.openSettings）：Want 参数 settings_page / settings_sub / settings_detail
// （对应安卓 SettingsActivity 的 EXTRA_PAGE / EXTRA_SUB / EXTRA_DETAIL），转给设置首页直达那一页。
// 调试时也可 `aa start -a EntryAbility -b com.windinput.ime --ps settings_page keyboard --ps settings_sub 数字键盘符号`。
//
// 官方同步授权回跳（安卓 OAuthCallbackActivity）：浏览器打开 `com.windinput.ime:/oauth/callback?...`，
// module.json5 的 skills 按 scheme 收进来（同安卓 Manifest 只按 scheme 过滤），want.uri 交给同步页的回跳门禁，
// 门禁放行才转交输入法进程里的核心；不论结果都停在设置页原样（onNewWant 不换页、不清导航栈）。
// 调试：`aa start -U "com.windinput.ime:/oauth/callback?code=x&state=y"`。回跳地址带授权码，不写日志。

import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import '../common/PureModules';
import { bumpFocus, requestDeepLink } from '../settings/ui/SettingsNav';
import { deliverOAuthCallback } from '../settings/ui/SyncScreens';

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
    // 进程刚起来时没有等回跳的登录（门禁是空的）：只判定、不转交，照常打开设置首页
    deliverOAuthCallback(want.uri);
    hilog.info(0x0057, 'WindApp', 'EntryAbility onCreate page=%{public}s settings_page=%{public}s', this.page,
      param(want, 'settings_page') ?? '');
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    if (deliverOAuthCallback(want.uri)) {
      // 回跳：设置页保持原状（同步页在等登录结果），不按 page 参数换页
      return;
    }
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
