// 设置页的路由与「代码画区块」的注册点（对应安卓 SettingsActivity.kt 的 Route、PageScreen / SubScreen
// 里按页 id、组名分派的 when 分支）。注册方式见 docs/settings-ui.md。
//
// 路由：首页（Navigation 根）→ 一级页（page）→ 二级页（sub）→ 详情（detail）。安卓用一个 Route 记三层、
// 返回时 up() 去掉一层；鸿蒙每层是 NavPathStack 上的一个 NavDestination，返回 = 出栈，「从高级页进的方案
// 设置页回到高级页」（安卓的 via）自然成立。从输入法直达某页时把各层依次压栈，返回照样逐层回去。
//
// 代码画的区块（方案列表、词库、键位编辑、皮肤、同步……）不在清单里，由各自的模块往这里登记一个
// WrappedBuilder；框架在对应位置把登记了的依次画出来。

import { SettingsSession } from './SettingsSession';
import { collapseOnNarrow } from '../SettingsLayout';

/** 一层页面的位置。title 是这一层的标题（方案设置页是方案名、「更多设置」页是「更多设置」） */
export class Route {
  page: string | null;
  sub: string | null;
  detail: string | null;
  title: string;
  /** 分栏时为填右栏自动压的默认页（用户没点过）；变窄时据此清栈回首页 */
  auto: boolean = false;

  constructor(page: string | null, sub: string | null, detail: string | null, title: string) {
    this.page = page;
    this.sub = sub;
    this.detail = detail;
    this.title = title;
  }

  get key(): string {
    return (this.page ?? '') + '/' + (this.sub ?? '') + '/' + (this.detail ?? '');
  }
}

/**
 * 从输入法直达某页的请求（EntryAbility 解析 Want 的 settings_page / settings_sub / settings_detail 后写进
 * AppStorage 的 DEEP_LINK_KEY，设置首页 @StorageLink 收到后压栈）。n 递增：同一页再跳一次也能触发。
 */
export class DeepLink {
  page: string = '';
  sub: string | null = null;
  detail: string | null = null;
  n: number = 0;
}

export const DEEP_LINK_KEY: string = 'settingsDeepLink';
/** 窗口重新获得焦点的次数（EntryAbility 递增；首页据此重查「开始使用」的状态） */
export const FOCUS_KEY: string = 'settingsFocus';
/** 当前是否左右分栏（Index 按窗口宽与设备类型算出；标题栏返回箭头、首页选中态据此） */
export const SPLIT_KEY: string = 'settingsSplit';
/** 分栏时右栏根页的 id（首页那一行显示选中）；空串 = 无 */
export const SELECTED_PAGE_KEY: string = 'settingsSelectedPage';

let deepLinkSeq = 0;

export function requestDeepLink(page: string, sub: string | null, detail: string | null): void {
  const d = new DeepLink();
  d.page = page;
  d.sub = sub;
  d.detail = detail;
  d.n = ++deepLinkSeq;
  AppStorage.setOrCreate<string>(DEEP_LINK_KEY, JSON.stringify(d));
}

export function bumpFocus(): void {
  AppStorage.setOrCreate<number>(FOCUS_KEY, (AppStorage.get<number>(FOCUS_KEY) ?? 0) + 1);
}

/** NavDestination 的名字（只有一种目的页，按 Route 分派） */
export const DEST_NAME: string = 'settings';

/** 页面导航：压栈下一层 / 返回 */
export class SettingsNav {
  /** 当前显示的那一屏的返回拦截（SettingsScreen 显示时登记）：分栏时左栏换页也先问它 */
  static topGuard: (() => boolean) | null = null;

  private static split(): boolean {
    return AppStorage.get<boolean>(SPLIT_KEY) ?? false;
  }

  /** 首页点一页：单栏压栈；分栏时右栏换成那一页的根（不叠层），页上拦截时不换 */
  static openPage(id: string, title: string): void {
    const nav = SettingsSession.get().nav;
    if (!SettingsNav.split()) {
      nav.pushPath({ name: DEST_NAME, param: new Route(id, null, null, title) });
      return;
    }
    const guard = SettingsNav.topGuard;
    if (guard !== null && guard()) {
      return;
    }
    nav.clear(false);
    nav.pushPath({ name: DEST_NAME, param: new Route(id, null, null, title) }, false);
    SettingsNav.syncSelected();
  }

  /** 当前页 from 的下一层二级页 */
  static openSub(from: Route, sub: string, title: string = sub): void {
    SettingsNav.touch();
    SettingsSession.get().nav.pushPath({ name: DEST_NAME, param: new Route(from.page, sub, null, title) });
  }

  /** 当前二级页 from 的下一层详情页 */
  static openDetail(from: Route, detail: string, title: string = detail): void {
    SettingsNav.touch();
    SettingsSession.get().nav.pushPath({ name: DEST_NAME, param: new Route(from.page, from.sub, detail, title) });
  }

  /** 变成分栏：右栏空着就压默认页（标 auto，不动画） */
  static enterSplit(pageId: string | null, title: string): void {
    const nav = SettingsSession.get().nav;
    if (nav.size() === 0 && pageId !== null) {
      const r = new Route(pageId, null, null, title);
      r.auto = true;
      nav.pushPath({ name: DEST_NAME, param: r }, false);
    }
    SettingsNav.syncSelected();
  }

  /** 变回单栏：右栏只有用户没动过的默认页时清栈回首页 */
  static leaveSplit(): void {
    const nav = SettingsSession.get().nav;
    const root = nav.size() > 0 ? nav.getParamByIndex(0) as Route : null;
    if (collapseOnNarrow(nav.size(), root !== null && root.auto)) {
      nav.clear(false);
    }
    SettingsNav.syncSelected();
  }

  /** 用户在右栏里动过（下钻）：栈内的页都不再算自动压的 */
  private static touch(): void {
    const nav = SettingsSession.get().nav;
    for (let i = 0; i < nav.size(); i++) {
      (nav.getParamByIndex(i) as Route).auto = false;
    }
  }

  private static syncSelected(): void {
    const nav = SettingsSession.get().nav;
    const root = nav.size() > 0 ? nav.getParamByIndex(0) as Route : null;
    AppStorage.setOrCreate<string>(SELECTED_PAGE_KEY, root !== null ? (root.page ?? '') : '');
  }

  static back(): void {
    SettingsSession.get().nav.pop();
  }

  /** 从输入法直达：清栈后把 page → sub → detail 依次压上，返回逐层回到首页 */
  static deepLink(page: string, sub: string | null, detail: string | null, pageTitle: string): void {
    const nav = SettingsSession.get().nav;
    nav.clear(false);
    nav.pushPath({ name: DEST_NAME, param: new Route(page, null, null, pageTitle) }, false);
    if (sub !== null) {
      nav.pushPath({ name: DEST_NAME, param: new Route(page, sub, null, sub) }, false);
      if (detail !== null) {
        nav.pushPath({ name: DEST_NAME, param: new Route(page, sub, detail, detail) }, false);
      }
    }
    SettingsNav.syncSelected();
  }
}

// ── 代码画区块的注册点 ──────────────────────────────────────────

/** 登记的区块拿到的参数：所在页面的路由 */
export class SlotArgs {
  route: Route;

  constructor(route: Route) {
    this.route = route;
  }
}

export type SlotBuilder = WrappedBuilder<[SlotArgs]>;

/**
 * 区块位置（键）。每个位置可登记多个区块，按登记顺序画：
 * - pageTop(page)：一级页里、清单分组之前（方案列表、统计、词库总览、关于）
 * - pageBottom(page)：一级页里、清单分组之后（外观页的皮肤与长按提示、键盘布局页的入口、高级页的恢复默认）
 * - wholePage(page)：整页代码画、连同它的各层子页（数据同步）
 * - pageBar(page)：该页各层底部固定的按钮栏，画在滚动区之下（数据同步的子页；没有按钮时区块自己不占位）
 * - sectionBottom(page, section)：清单二级页里、卡片之后（联想学习、Emoji 附加模块、快捷候选来源入口）
 * - subpage(page, sub)：代码画的二级页（我的词条、隐私政策……；名字要进 RESERVED_SUBPAGES）
 * - subPrefix(page, prefix)：按前缀匹配的二级页及其详情（方案设置页 `scheme:<id>`）
 * - detail(page, detail)：代码画的详情页（快捷候选来源）
 */
export class SlotKey {
  static pageTop(page: string): string {
    return 'top:' + page;
  }

  static pageBottom(page: string): string {
    return 'bottom:' + page;
  }

  static wholePage(page: string): string {
    return 'page:' + page;
  }

  static pageBar(page: string): string {
    return 'bar:' + page;
  }

  static sectionBottom(page: string, section: string): string {
    return 'section:' + page + '/' + section;
  }

  static subpage(page: string, sub: string): string {
    return 'sub:' + page + '/' + sub;
  }

  static subPrefix(page: string, prefix: string): string {
    return 'prefix:' + page + '/' + prefix;
  }

  static detail(page: string, detail: string): string {
    return 'detail:' + page + '/' + detail;
  }
}

const slots: Map<string, SlotBuilder[]> = new Map<string, SlotBuilder[]>();
const prefixes: Map<string, string[]> = new Map<string, string[]>();

/** 登记一个区块（同一位置可多个，按登记顺序画） */
export function registerSlot(key: string, builder: SlotBuilder): void {
  const list = slots.get(key);
  if (list === undefined) {
    slots.set(key, [builder]);
  } else {
    list.push(builder);
  }
}

/** 登记按前缀匹配的二级页（如方案设置页 `scheme:`）：sub 以 prefix 开头的都交给它（含其详情层） */
export function registerSubPrefix(page: string, prefix: string, builder: SlotBuilder): void {
  const list = prefixes.get(page);
  if (list === undefined) {
    prefixes.set(page, [prefix]);
  } else {
    list.push(prefix);
  }
  registerSlot(SlotKey.subPrefix(page, prefix), builder);
}

export function slotsOf(key: string): SlotBuilder[] {
  return slots.get(key) ?? [];
}

export function hasSlot(key: string): boolean {
  return (slots.get(key) ?? []).length > 0;
}

/** sub 命中的前缀登记（没有则 null） */
export function prefixSlotKey(page: string | null, sub: string | null): string | null {
  if (page === null || sub === null) {
    return null;
  }
  for (const p of prefixes.get(page) ?? []) {
    if (sub.startsWith(p)) {
      return SlotKey.subPrefix(page, p);
    }
  }
  return null;
}
