// 设置 App 首页（桌面图标进来）：Navigation 根是首页，各层设置页是 NavDestination（settings/ui/）。
// 对应安卓 settings/SettingsActivity.kt 的 SettingsActivity + SettingsApp。
//
// 生命周期：页面可见时连上输入法进程（ensureImeProcess(true) 保持绑定、拉配置），离开时放开绑定；
// 窗口重新获得焦点（系统设置 / 输入法选择框回来）时重查「开始使用」的状态。
// 从输入法跳来的 settings_page / settings_sub / settings_detail 由 EntryAbility 放进 AppStorage，这里直达。
import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { defaultPage, isLargeDeviceType, navWidth, splitLayout } from '../settings/SettingsLayout';
import { HomeScreen } from '../settings/ui/HomeScreen';
import { SettingsScreen } from '../settings/ui/SettingsScreen';
import { DeepLink, Route, SettingsNav } from '../settings/ui/SettingsNav';
import { SettingsSession, SettingsState, slog } from '../settings/ui/SettingsSession';
import { registerBuiltinSlots } from '../settings/ui/SettingsSlotTable';
import { TitleBar, showToast } from '../settings/ui/SettingsChrome';

@Entry
@Component
struct Index {
  @Provide('settings') st: SettingsState = SettingsSession.get().state;
  @StorageLink('settingsDeepLink') @Watch('onDeepLink') deepLink: string = '';
  @StorageLink('settingsFocus') @Watch('onWindowFocus') focus: number = 0;
  @StorageLink('settingsSplit') split: boolean = false;
  @State navBarWidth: number = 300;
  private session: SettingsSession = SettingsSession.get();
  private largeDevice: boolean = isLargeDeviceType(deviceInfo.deviceType ?? '');

  /** 窗口宽变了：按 SettingsLayout 切分栏 / 单栏（大屏分栏，docs/superpowers/specs/2026-12-07-settings-large-screen-design.md） */
  private onWidth(widthVp: number): void {
    this.navBarWidth = navWidth(widthVp);
    const s = splitLayout(this.largeDevice, widthVp);
    if (s === this.split) {
      if (s) {
        this.fillSplit();
      }
      return;
    }
    this.split = s;
    if (s) {
      this.fillSplit();
    } else {
      SettingsNav.leaveSplit();
    }
  }

  private fillSplit(): void {
    const id = defaultPage(this.session.manifest.pages);
    let title = id ?? '';
    for (const p of this.session.manifest.pages) {
      if (p.id === id) {
        title = p.title;
      }
    }
    SettingsNav.enterSplit(id, title);
  }

  aboutToAppear(): void {
    this.session.init(this.getUIContext().getHostContext() as common.UIAbilityContext);
    this.session.toast = (msg: string): void => showToast(this.getUIContext(), msg);
    registerBuiltinSlots();
    this.onDeepLink();
  }

  onPageShow(): void {
    this.session.connect();
  }

  onPageHide(): void {
    this.session.release();
  }

  onWindowFocus(): void {
    this.session.refreshSetup();
    if (!this.st.loaded) {
      this.session.connect();
    }
  }

  onDeepLink(): void {
    if (this.deepLink.length === 0) {
      return;
    }
    let link: DeepLink;
    try {
      link = JSON.parse(this.deepLink) as DeepLink;
    } catch (e) {
      return;
    }
    let title = link.page;
    for (const p of this.session.manifest.pages) {
      if (p.id === link.page) {
        title = p.title;
      }
    }
    // 「试一试」等 router 页压在设置首页之上时先回到首页，直达的那一页才看得见
    const router = this.getUIContext().getRouter();
    if (Number(router.getLength()) > 1) {
      router.back({ url: 'pages/Index' });
    }
    slog('直达 page=' + link.page + ' sub=' + String(link.sub) + ' detail=' + String(link.detail));
    SettingsNav.deepLink(link.page, link.sub ?? null, link.detail ?? null, title);
  }

  @Builder
  destination(name: string, param: Object) {
    SettingsScreen({ route: param as Route })
  }

  build() {
    Navigation(this.session.nav) {
      Column() {
        TitleBar({ title: '清风输入法', showBack: false })
        Scroll() {
          Column({ space: 12 }) {
            HomeScreen()
            Blank().height(24)
          }
          .padding({ left: 12, right: 12, top: 4 })
          .width('100%')
        }
        .layoutWeight(1)
        .width('100%')
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.s_page_bg'))
    }
    .mode(this.split ? NavigationMode.Split : NavigationMode.Stack)
    .navBarWidth(this.navBarWidth)
    .minContentWidth(240)
    .onAreaChange((_old: Area, now: Area): void => this.onWidth(Number(now.width)))
    .hideTitleBar(true)
    .hideToolBar(true)
    .navDestination(this.destination)
    .backgroundColor($r('app.color.s_page_bg'))
  }
}
