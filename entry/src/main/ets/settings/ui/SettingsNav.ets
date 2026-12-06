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

/** 一层页面的位置。title 是这一层的标题（方案设置页是方案名、「更多设置」页是「更多设置」） */
export class Route {
  page: string | null;
  sub: string | null;
  detail: string | null;
  title: string;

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
  static openPage(id: string, title: string): void {
    SettingsSession.get().nav.pushPath({ name: DEST_NAME, param: new Route(id, null, null, title) });
  }

  /** 当前页 from 的下一层二级页 */
  static openSub(from: Route, sub: string, title: string = sub): void {
    SettingsSession.get().nav.pushPath({ name: DEST_NAME, param: new Route(from.page, sub, null, title) });
  }

  /** 当前二级页 from 的下一层详情页 */
  static openDetail(from: Route, detail: string, title: string = detail): void {
    SettingsSession.get().nav.pushPath({ name: DEST_NAME, param: new Route(from.page, from.sub, detail, title) });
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
 * - sectionBottom(page, section)：清单二级页里、卡片之后（联想学习、Emoji 附加模块、快捷候选来源入口）
 * - subpage(page, sub)：代码画的二级页（我的词条、隐私政策、检查更新……；名字要进 RESERVED_SUBPAGES）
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
