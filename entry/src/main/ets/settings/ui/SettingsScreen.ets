// 一屏（NavDestination）：标题栏 + 可滚动内容，按路由分派到清单页或登记的代码区块。
// 对应安卓 SettingsActivity.kt 的 Screen 与 SettingsApp 里按 Route 分派的 when。
import { DICT_PHRASES, moreSectionOf } from '../SettingsActivity';
import { isPhraseSetDetail } from '../DictPagesLogic';
import { PhraseSetPage } from './PhrasesScreen';
import { guardBack, MoreScreen, PageScreen, ScreenChrome, SlotList, SubScreen } from './ManifestScreens';
import { TitleBar } from './SettingsChrome';
import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { CONTENT_MAX_WIDTH, START_PAGE, routeDepth, showBack } from '../SettingsLayout';
import { StartScreen } from './HomeScreen';
import { Route, SettingsNav, SlotKey, hasSlot, prefixSlotKey } from './SettingsNav';

/**
 * 路由 → 内容（顺序同安卓）：分栏的开始使用页 → 整页代码画（数据同步）→ 一级页 → 按前缀登记的二级页（方案设置 `scheme:<id>`）→
 * 登记的详情页（快捷候选来源）→「更多设置」→ 登记的二级页（我的词条、隐私政策…）→ 清单分组页
 */
@Component
struct ScreenBody {
  route: Route = new Route(null, null, null, '');

  private page(): string {
    return this.route.page ?? '';
  }

  private detailKey(): string {
    return SlotKey.detail(this.page(), this.route.detail ?? '');
  }

  private subKey(): string {
    return SlotKey.subpage(this.page(), this.route.sub ?? '');
  }

  build() {
    if (this.route.page === START_PAGE) {
      StartScreen()
    } else if (hasSlot(SlotKey.wholePage(this.page()))) {
      SlotList({ slotKey: SlotKey.wholePage(this.page()), route: this.route })
    } else if (this.route.sub === null) {
      PageScreen({ route: this.route })
    } else if (prefixSlotKey(this.route.page, this.route.sub) !== null) {
      SlotList({ slotKey: prefixSlotKey(this.route.page, this.route.sub) as string, route: this.route })
    } else if (this.route.sub === DICT_PHRASES && isPhraseSetDetail(this.route.detail)) {
      PhraseSetPage({ detail: this.route.detail as string })
    } else if (this.route.detail !== null && hasSlot(this.detailKey())) {
      SlotList({ slotKey: this.detailKey(), route: this.route })
    } else if (moreSectionOf(this.route.detail) !== null) {
      MoreScreen({ route: this.route, section: moreSectionOf(this.route.detail) as string })
    } else if (hasSlot(this.subKey())) {
      SlotList({ slotKey: this.subKey(), route: this.route })
    } else {
      SubScreen({ route: this.route })
    }
  }
}

/**
 * 退到后台（手机首页按返回时 UIAbility 的默认行为）。PC 自由窗口下 moveAbilityToBackground 实测失败
 * （2097229），退而最小化主窗口，效果相同。
 */
function toBackground(ctx: common.UIAbilityContext): void {
  ctx.moveAbilityToBackground().catch((): void => {
    window.getLastWindow(ctx).then((w: window.Window): Promise<void> => w.minimize()).catch((): void => {});
  });
}

@Component
export struct SettingsScreen {
  route: Route = new Route(null, null, null, '');
  @Provide('screenChrome') chrome: ScreenChrome = new ScreenChrome();
  @StorageLink('settingsSplit') split: boolean = false;

  /** 分栏时的右栏根页（一级页）：没有返回箭头，系统返回退出设置 */
  private splitRoot(): boolean {
    return this.split && routeDepth(this.route.sub, this.route.detail) === 1;
  }

  build() {
    NavDestination() {
      Column() {
        TitleBar({
          title: this.route.title,
          showBack: showBack(this.split, routeDepth(this.route.sub, this.route.detail)),
          hasReset: this.chrome.reset !== null,
          onBack: (): void => {
            if (!guardBack(this.chrome)) {
              SettingsNav.back();
            }
          },
          onReset: (): void => {
            const r = this.chrome.reset;
            if (r !== null) {
              r();
            }
          },
        })
        Scroll() {
          Column({ space: 12 }) {
            ScreenBody({ route: this.route })
            Blank().height(24)
          }
          .padding({ left: 12, right: 12, top: 4 })
          .width('100%')
          .constraintSize({ maxWidth: this.split ? CONTENT_MAX_WIDTH : '100%' })
        }
        .layoutWeight(1)
        .width('100%')
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)

        // 页底固定的按钮栏（安卓 LocalPageBar）
        if (hasSlot(SlotKey.pageBar(this.route.page ?? ''))) {
          Column() {
            SlotList({ slotKey: SlotKey.pageBar(this.route.page ?? ''), route: this.route })
          }
          .width('100%')
          .constraintSize({ maxWidth: this.split ? CONTENT_MAX_WIDTH : '100%' })
        }
      }
      .width('100%')
      .height('100%')
    }
    .hideTitleBar(true)
    .onShown((): void => {
      SettingsNav.topGuard = (): boolean => guardBack(this.chrome);
    })
    // 系统返回（手势 / 返回键）：被页上的拦截吃掉时不出栈；分栏的右栏根页不出栈（否则右栏空了又压回默认页），
    // 退到后台——与手机首页按返回（UIAbility 默认行为）一致。不 terminateSelf：SettingsSession 是进程单例，
    // 销毁 Ability 会留下旧导航栈与失效的 ctx
    .onBackPressed((): boolean => {
      if (guardBack(this.chrome)) {
        return true;
      }
      if (this.splitRoot()) {
        toBackground(this.getUIContext().getHostContext() as common.UIAbilityContext);
        return true;
      }
      return false;
    })
    .backgroundColor($r('app.color.s_page_bg'))
  }
}
