// 清单驱动的页面（对应安卓 SettingsActivity.kt 的 PageScreen / SubScreen / MoreScreen / PageResetInTitle）：
// 一级页按分组列卡（项多的页每组一个二级入口），二级页列一组的卡片（按 card 再分卡、勾选网格），进阶项收进
// 「更多设置」。代码画的区块按 SettingsNav 的注册点插在固定位置。
import { MORE_TITLE, moreDetail, moreSummary } from '../SettingsActivity';
import { SectionItems, SettingItem, SettingPage } from '../SettingsManifest';
import {
  groupByCard, pageResetText, sectionItems, sectionSummary, visibleSections,
} from '../SettingsScreens';
import { ItemsCard, ToggleGridCard } from './ItemRows';
import { NavRow, NoteCard, SCard, SmallTitle, showConfirmDialog } from './SettingsChrome';
import { Route, SettingsNav, SlotArgs, SlotBuilder, SlotKey, hasSlot, slotsOf } from './SettingsNav';
import { ImeLink, SettingsSession, SettingsState } from './SettingsSession';
import { sectionSymbol } from './SettingsSymbols';

/** 一屏标题栏的动作（「恢复默认」）：页面内容挂上，标题栏画出来 */
@Observed
export class ScreenChrome {
  reset: (() => void) | null = null;
  /**
   * 返回拦截（安卓 BackHandler(enabled = …)）：标题栏返回与系统返回都先问它，返回 true = 已处理、不出栈。
   * 例：同步子页在「新同步密钥还没勾已保存」「导入在途」时拦下并说明原因。
   */
  backGuard: (() => boolean) | null = null;
}

/** 按页上登记的返回拦截处理一次返回；true = 被拦下（不出栈） */
export function guardBack(chrome: ScreenChrome): boolean {
  const g = chrome.backGuard;
  return g !== null && g();
}

/**
 * 标题栏「恢复默认」：items 里改过的项回到出厂值。点了先数改过几项，一项没改直接提示，否则确认后恢复。
 * 安卓设置没有「应用 / 保存」，改了即生效，所以不在每行标「已自定义」，而是每页一个恢复入口。
 */
export function pageReset(ui: UIContext, items: () => SettingItem[]): void {
  const s = SettingsSession.get();
  const changed = s.values.customized(items().filter((it: SettingItem) => s.values.available(it)));
  if (changed.length === 0) {
    s.toast('本页都是默认设置');
    return;
  }
  showConfirmDialog(ui, '恢复默认', pageResetText(changed), '恢复', (): void => {
    const err = s.values.reset(changed);
    s.bump();
    if (err !== null) {
      s.toast('恢复失败：' + err);
    }
  });
}

/** 某个注册点上登记的区块，依次画出 */
@Component
export struct SlotList {
  slotKey: string = '';
  route: Route = new Route(null, null, null, '');

  build() {
    Column({ space: 12 }) {
      ForEach(slotsOf(this.slotKey), (b: SlotBuilder) => {
        b.builder(new SlotArgs(this.route))
      }, (b: SlotBuilder, i: number): string => this.slotKey + '#' + i)
    }
    .width('100%')
  }
}

/** 输入法进程没连上时，设置项读写不了：说明原因（准备中 / 没切到清风 / 拉不起来） */
@Component
export struct ImeStatusNote {
  @Consume('settings') st: SettingsState;

  private text(): string {
    switch (this.st.link) {
      case ImeLink.CONNECTING:
        return '正在连接输入法…';
      case ImeLink.NOT_CURRENT:
        return '清风输入法还不是当前输入法：先在首页启用并切换到清风，这里的设置才能读写。';
      case ImeLink.FAILED:
        return '清风输入法未运行，请先弹出一次清风键盘，再回到这里。';
      default:
        return '正在启动输入法核心…';
    }
  }

  build() {
    NoteCard({ text: this.text() })
  }
}

/** 一级页 */
@Component
export struct PageScreen {
  route: Route = new Route(null, null, null, '');
  @Consume('settings') st: SettingsState;
  @Consume('screenChrome') chrome: ScreenChrome;
  private page: SettingPage = new SettingPage('', '', '', null, false);

  aboutToAppear(): void {
    const s = SettingsSession.get();
    for (const p of s.manifest.pages) {
      if (p.id === this.route.page) {
        this.page = p;
      }
    }
    const items = s.manifest.itemsOf(this.page.id);
    if (!this.page.subpages && items.length > 0) {
      this.chrome.reset = (): void => pageReset(this.getUIContext(), (): SettingItem[] => {
        const all: SettingItem[] = [];
        for (const sec of s.manifest.sectionsOf(this.page.id)) {
          for (const it of sec.items) {
            all.push(it);
          }
        }
        return all;
      });
    }
  }

  private sections(): SectionItems[] {
    const s = SettingsSession.get();
    return this.st.version >= 0 ? visibleSections(s.manifest, this.page.id, s.values) : [];
  }

  private hasItems(): boolean {
    return SettingsSession.get().manifest.itemsOf(this.page.id).length > 0;
  }

  private summaryOf(sec: SectionItems): string {
    return sectionSummary(sec.name, sec.items, SettingsSession.get().values);
  }

  build() {
    Column({ space: 12 }) {
      if (hasSlot(SlotKey.pageTop(this.page.id))) {
        SlotList({ slotKey: SlotKey.pageTop(this.page.id), route: this.route })
      }
      if (!this.st.loaded && this.hasItems()) {
        ImeStatusNote()
      }
      if (this.page.subpages) {
        // 每组一个入口，副标题列出组里前几项，点进去才是开关
        if (this.sections().length > 0) {
          SmallTitle({ text: this.page.id === 'schema' ? '所有拼音方案共用' : '分类' })
          SCard() {
            ForEach(this.sections(), (sec: SectionItems) => {
              NavRow({
                title: sec.name,
                summary: this.summaryOf(sec),
                icon: sectionSymbol(sec.name),
                onTap: (): void => SettingsNav.openSub(this.route, sec.name),
              })
            }, (sec: SectionItems): string => sec.name + '|' + this.summaryOf(sec))
          }
        }
      } else {
        ForEach(this.sections(), (sec: SectionItems) => {
          ItemsCard({
            cardTitle: sec.name,
            items: sec.items,
            values: SettingsSession.get().values,
            writer: SettingsSession.get(),
            ver: this.st.version,
          })
        }, (sec: SectionItems): string => sec.name + '|' + sec.items.map((it: SettingItem) => it.key).join(','))
      }
      if (hasSlot(SlotKey.pageBottom(this.page.id))) {
        SlotList({ slotKey: SlotKey.pageBottom(this.page.id), route: this.route })
      }
    }
    .width('100%')
  }
}

/** 清单二级页：一组的卡片 + 本组的代码区块 + 「更多设置」入口 */
@Component
export struct SubScreen {
  route: Route = new Route(null, null, null, '');
  @Consume('settings') st: SettingsState;
  @Consume('screenChrome') chrome: ScreenChrome;

  aboutToAppear(): void {
    const s = SettingsSession.get();
    const page = this.route.page ?? '';
    const sub = this.route.sub ?? '';
    // 恢复本组看得见的这层（进阶项归「更多设置」页）；随开关收起的项也算在内
    this.chrome.reset = (): void => pageReset(this.getUIContext(),
      (): SettingItem[] => sectionItems(s.manifest, page, sub).filter((it: SettingItem) => !it.advanced));
  }

  private all(): SettingItem[] {
    const s = SettingsSession.get();
    if (this.st.version < 0) {
      return [];
    }
    for (const sec of visibleSections(s.manifest, this.route.page ?? '', s.values)) {
      if (sec.name === this.route.sub) {
        return sec.items;
      }
    }
    return [];
  }

  private cards(): SectionItems[] {
    return groupByCard(this.all().filter((it: SettingItem) => !it.advanced));
  }

  private more(): SettingItem[] {
    return this.all().filter((it: SettingItem) => it.advanced);
  }

  private allGrid(items: SettingItem[]): boolean {
    return items.every((it: SettingItem) => it.grid);
  }

  build() {
    Column({ space: 12 }) {
      if (!this.st.loaded) {
        ImeStatusNote()
      }
      // 组内再按 card 分卡（模糊音：总开关 / 声母 / 韵母；纠错与提示：总开关 / 纠错规则 / 正确拼音提示）
      ForEach(this.cards(), (card: SectionItems) => {
        if (this.allGrid(card.items)) {
          ToggleGridCard({
            cardTitle: card.name,
            items: card.items,
            values: SettingsSession.get().values,
            writer: SettingsSession.get(),
            ver: this.st.version,
          })
        } else {
          ItemsCard({
            cardTitle: card.name,
            items: card.items,
            values: SettingsSession.get().values,
            writer: SettingsSession.get(),
            ver: this.st.version,
          })
        }
      }, (card: SectionItems): string => card.name + '|' + card.items.map((it: SettingItem) => it.key).join(','))
      if (hasSlot(SlotKey.sectionBottom(this.route.page ?? '', this.route.sub ?? ''))) {
        SlotList({ slotKey: SlotKey.sectionBottom(this.route.page ?? '', this.route.sub ?? ''), route: this.route })
      }
      if (this.more().length > 0) {
        // 进阶项（工程参数）不折叠，放进下一层页面
        Column() {
          SCard() {
            NavRow({
              title: MORE_TITLE,
              summary: moreSummary(this.more()),
              onTap: (): void => SettingsNav.openDetail(this.route, moreDetail(this.route.sub ?? ''), MORE_TITLE),
            })
          }
        }
        .margin({ top: 16 })
      }
    }
    .width('100%')
  }
}

/** 「更多设置」页：一个分组的进阶项 */
@Component
export struct MoreScreen {
  route: Route = new Route(null, null, null, '');
  section: string = '';
  @Consume('settings') st: SettingsState;
  @Consume('screenChrome') chrome: ScreenChrome;

  aboutToAppear(): void {
    const s = SettingsSession.get();
    const page = this.route.page ?? '';
    this.chrome.reset = (): void => pageReset(this.getUIContext(),
      (): SettingItem[] => sectionItems(s.manifest, page, this.section).filter((it: SettingItem) => it.advanced));
  }

  private items(): SettingItem[] {
    const s = SettingsSession.get();
    if (this.st.version < 0) {
      return [];
    }
    for (const sec of visibleSections(s.manifest, this.route.page ?? '', s.values)) {
      if (sec.name === this.section) {
        return sec.items.filter((it: SettingItem) => it.advanced);
      }
    }
    return [];
  }

  private itemsKey(): string {
    return this.items().map((it: SettingItem) => it.key).join(',');
  }

  build() {
    Column({ space: 12 }) {
      ForEach([this.itemsKey()], (_k: string) => {
        ItemsCard({
          items: this.items(),
          values: SettingsSession.get().values,
          writer: SettingsSession.get(),
          ver: this.st.version,
        })
      }, (k: string): string => k)
    }
    .width('100%')
  }
}
