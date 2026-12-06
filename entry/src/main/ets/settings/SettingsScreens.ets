// 设置页各屏的文案与取舍（纯逻辑）：首页摘要、二级入口摘要、可见分组、更新检查状态句、恢复默认的提示……
// 移植自安卓 settings/SettingsActivity.kt（pageSummary / sectionSummary / visibleSections / statsOff /
// sectionList）、KeymapStatusNote.kt（keymapStatusText）、UpdateSection.kt（状态句）、ResetSection.kt
// （三档文案与结果提示）、AssocLearningSection.kt、TooltipSectionsSection.kt 的文案。
// 安卓这些写在 Composable 里，鸿蒙抽出来，界面层（settings/ui/）只管画。

import { ItemValues } from './ItemValues';
import { SectionItems, SettingItem, SettingPage, SettingsManifestData } from './SettingsManifest';
import { UpdateResult, UpdateResultKind } from './UpdateCheck';

// ── 首页 ───────────────────────────────────────────────────────

/** 首页分段（SEGMENT_TITLES）：段 id 与标题 */
export class SegmentTitle {
  id: string;
  title: string;

  constructor(id: string, title: string) {
    this.id = id;
    this.title = title;
  }
}

export const SEGMENT_TITLES: SegmentTitle[] = [
  new SegmentTitle('shared', '清风引擎'),
  new SegmentTitle('android', '手机键盘'),
  new SegmentTitle('tail', '其他'),
];

/** 某页前 4 个分组名（首页大多数行的摘要） */
export function sectionList(manifest: SettingsManifestData, pageId: string): string {
  return manifest.sectionsOf(pageId).map((s: SectionItems) => s.name).filter((n: string) => n.length > 0)
    .slice(0, 4).join(' · ');
}

/** 输入统计关着时首页不写「今日 0 字」——那读起来像「今天没打字」 */
export function statsOff(manifest: SettingsManifestData, values: ItemValues): boolean {
  for (const it of manifest.items) {
    if (it.key === 'stats.enabled') {
      return values.available(it) ? !values.bool(it) : false;
    }
  }
  return false;
}

/** 首页「开始使用」以外每一行摘要需要的运行时状态（方案名、今日字数、版本…） */
export class HomeSummaryState {
  /** 正在使用的方案名；null = 还没读到 */
  activeSchema: string | null = null;
  /** 已启用方案数；-1 = 还没读到 */
  enabledSchemas: number = -1;
  /** 切换超过 300 ms 还没完的方案名 */
  slowSwitching: string | null = null;
  /** 今日字数；null = 读不到 */
  todayChars: number | null = null;
  versionName: string = '';
  /** 自动检查发现的新版本号；null = 没有 */
  updateFound: string | null = null;
}

/** 首页「方案」行的摘要（同 SettingsActivity.schemaHomeSummary，这里补上「还没读到」的退路） */
function schemaSummary(st: HomeSummaryState, manifest: SettingsManifestData): string {
  if (st.slowSwitching !== null) {
    return '正在切换到「' + st.slowSwitching + '」…';
  }
  if (st.enabledSchemas < 0) {
    return sectionList(manifest, 'schema');
  }
  const parts: string[] = [];
  if (st.activeSchema !== null) {
    parts.push('正在使用：' + st.activeSchema);
  }
  parts.push('已启用 ' + st.enabledSchemas + ' 个');
  return parts.join(' · ');
}

/**
 * 首页每一行的摘要：几个页面给出当前状态（方案名、版本），其余列出前几张卡片的名字，让人知道点进去有什么。
 * 「统计」一行写今日字数（统计关着写「统计已关闭」）。
 */
export function pageSummary(manifest: SettingsManifestData, page: SettingPage, values: ItemValues,
  st: HomeSummaryState): string {
  if (page.id === 'stats' && statsOff(manifest, values)) {
    return '统计已关闭';
  }
  if (page.id === 'stats' && st.todayChars !== null) {
    return '今日已输入 ' + st.todayChars + ' 字';
  }
  switch (page.id) {
    case 'schema':
      return schemaSummary(st, manifest);
    case 'dict':
      return '我的词条 · 添加词条 · 命令短语 · 词库统计';
    case 'sync':
      return 'WebDAV / S3 · 同步密钥加密 · 设备组';
    case 'about':
      return '版本 ' + st.versionName + (st.updateFound !== null ? ' · 发现新版本 ' + st.updateFound : '');
    default:
      return sectionList(manifest, page.id);
  }
}

// ── 一级页与二级页 ─────────────────────────────────────────────

/** 一页里看得见的分组：项要能显示（核心就绪、依赖开关开着），空组不列 */
export function visibleSections(manifest: SettingsManifestData, pageId: string, values: ItemValues): SectionItems[] {
  const out: SectionItems[] = [];
  for (const s of manifest.sectionsOf(pageId)) {
    const items = s.items.filter((it: SettingItem) => values.available(it) && values.visible(it, manifest.items));
    if (items.length > 0) {
      out.push(new SectionItems(s.name, items));
    }
  }
  return out;
}

/** 一组的全部清单项（不看依赖开关，看不看得见都算） */
export function sectionItems(manifest: SettingsManifestData, pageId: string, section: string): SettingItem[] {
  for (const s of manifest.sectionsOf(pageId)) {
    if (s.name === section) {
      return s.items;
    }
  }
  return [];
}

/**
 * 二级入口的摘要。组里打头是与组同名的总开关（如「模糊音」）时写**现在的状态**：关着写「未开启」，
 * 开着列出打开了的子项——只列子项标题（「zh ↔ z · ch ↔ c」）读起来像这几项已经开了。
 */
export function sectionSummary(name: string, items: SettingItem[], values: ItemValues): string {
  const first = items.length > 0 ? items[0] : null;
  if (first !== null && first.type === 'toggle' && first.title === name) {
    if (!values.bool(first)) {
      return '未开启';
    }
    const on = items.slice(1).filter((it: SettingItem) => it.type === 'toggle' && values.bool(it));
    if (on.length === 0) {
      return '已开启';
    }
    const head = on.slice(0, 3).map((it: SettingItem) => it.title).join(' · ');
    return on.length > 3 ? head + ' 等 ' + on.length + ' 项' : head;
  }
  return items.slice(0, 3).map((it: SettingItem) => it.title).join(' · ');
}

/** 一组按 card 再分卡（模糊音：总开关 / 声母 / 韵母），保持首次出现的顺序；null 卡名记为 '' */
export function groupByCard(items: SettingItem[]): SectionItems[] {
  const map = new Map<string, SettingItem[]>();
  for (const it of items) {
    const k = it.card ?? '';
    const list = map.get(k);
    if (list === undefined) {
      map.set(k, [it]);
    } else {
      list.push(it);
    }
  }
  const out: SectionItems[] = [];
  map.forEach((list: SettingItem[], k: string) => {
    out.push(new SectionItems(k, list));
  });
  return out;
}

/** 本页恢复默认时最多列出几项的名字 */
export const RESET_LIST_MAX: number = 5;

/** 标题栏「恢复默认」确认框的正文 */
export function pageResetText(changed: SettingItem[]): string {
  const names = changed.slice(0, RESET_LIST_MAX).map((it: SettingItem) => it.title).join('、') +
    (changed.length > RESET_LIST_MAX ? ' 等' : '');
  return '本页改过的 ' + changed.length + ' 项回到默认值：' + names + '。';
}

/** 滑块行右侧的当前值 */
export function intValueText(value: number, unit: string | null): string {
  return unit !== null ? value + ' ' + unit : value.toString();
}

// ── 代码画的区块 ───────────────────────────────────────────────

/** 「键位」小节所在的二级页名（settings_manifest.toml 里的 section） */
export const KEYMAP_SECTION: string = '键位';

/** 键位文件状态提示（同安卓 KeymapStatusNote.kt）：版本过高 / 有被跳过的项才有话说 */
export function keymapStatusText(tooNew: boolean, version: number, warnings: number): string | null {
  if (tooNew) {
    return 'mobile/keymap.toml 来自更新版本（version=' + version + '），当前版本不认识，已整份忽略；文件原样保留，不会被改写。';
  }
  if (warnings > 0) {
    return 'mobile/keymap.toml 里有 ' + warnings + ' 处写法无法识别，已跳过，其余照常生效（详情见日志）。';
  }
  return null;
}

/** 输入页「Emoji/OpenCC」二级页与它的总开关（附加模块卡跟着开关显示） */
export const EMOJI_SECTION: string = 'Emoji/OpenCC';
export const EMOJI_ENABLED_KEY: string = 'input.emoji.enabled';
/** 输入页「联想输入」二级页（页底接「学习数据」） */
export const ASSOC_SECTION: string = '联想输入';
/** 输入页的「快捷输入」组：清单项之后，代码画「快捷候选来源」入口 */
export const SECTION_QUICK_INPUT: string = '快捷输入';
/** 输入页「快捷输入」下的详情页（安卓 QuickSourcesSection.kt 的 DETAIL_QUICK_SOURCES） */
export const DETAIL_QUICK_SOURCES: string = '快捷候选来源';
/** 数据同步页 id（安卓 SyncSection.kt 的 PAGE_SYNC） */
export const PAGE_SYNC: string = 'sync';
export const PAGE_KEYBOARD: string = 'keyboard';
export const PAGE_SCHEMA: string = 'schema';

/** 联想学习行的副标题 */
export function assocLearningSummary(n: number): string {
  return n === 0 ? '还没有学到搭配' : '已学到 ' + n + ' 条搭配（联想里选过的词、常连着打的词）';
}

/** 「长按候选提示」里不列的段：「完整原文」只在候选被截断时出现、「调试」是排查用的 */
export const TOOLTIP_HIDDEN: Set<string> = new Set<string>(['完整原文', '调试']);

/** 「长按候选提示」各段的副标题（核心只给段名） */
export function tooltipSummary(title: string): string | null {
  switch (title) {
    case '编码':
      return '这个词在码表方案里怎么打';
    case '拼音':
      return '逐字读音';
    case '拆字':
      return '五笔字根拆分（逐字）';
    case '释义':
      return '注释库里的解释';
    case 'Unicode':
      return '逐字码位';
    default:
      return null;
  }
}

/** 恢复默认三档（键盘 / 输入 / 方案） */
export enum ResetTier {
  KEYBOARD,
  ENGINE,
  SCHEMES,
}

export class ResetTierText {
  tier: ResetTier;
  title: string;
  summary: string;

  constructor(tier: ResetTier, title: string, summary: string) {
    this.tier = tier;
    this.title = title;
    this.summary = summary;
  }
}

export const RESET_TIERS: ResetTierText[] = [
  new ResetTierText(ResetTier.KEYBOARD, '恢复键盘设置', '键盘高度、振动与按键音、手势、工具栏等键盘侧设置回到出厂值'),
  new ResetTierText(ResetTier.ENGINE, '恢复输入设置', '输入页、外观、模糊音等全局输入设置回到出厂值；方案、扩展等共享数据不动'),
  new ResetTierText(ResetTier.SCHEMES, '恢复所有方案设置', '每个方案的设置回到方案默认；启用的方案、扩展词库保留'),
];

/** 恢复完的提示（n = 恢复了几项 / 几个方案） */
export function resetDoneText(tier: ResetTier, n: number): string {
  switch (tier) {
    case ResetTier.KEYBOARD:
      return n === 0 ? '键盘设置已是出厂值' : '已恢复 ' + n + ' 项键盘设置，下次弹出键盘时生效';
    case ResetTier.ENGINE:
      return n === 0 ? '输入设置已是出厂值' : '已恢复 ' + n + ' 项输入设置';
    default:
      return n === 0 ? '各方案设置已是方案默认' : '已恢复 ' + n + ' 个方案的设置';
  }
}

// ── 检查更新 ───────────────────────────────────────────────────

/** 「检查更新」行的副标题：null = 还没点过（此前不联网）；checking = 正在查 */
export function updateStatusText(result: UpdateResult | null, checking: boolean): string {
  if (checking) {
    return '正在检查…';
  }
  if (result === null) {
    return '查询官网上的最新版本';
  }
  switch (result.kind) {
    case UpdateResultKind.UP_TO_DATE:
      return '已是最新版本（' + result.latestVersion + '）';
    case UpdateResultKind.AVAILABLE: {
      const l = result.latest;
      if (l === null) {
        return '查询官网上的最新版本';
      }
      return '发现新版本 ' + l.version + (l.isBeta ? '（测试版）' : '') +
        (l.size > 0 ? '（' + Math.floor(l.size / 1048576) + ' MB）' : '') + '，点击下载';
    }
    default:
      return '检查失败：' + result.reason;
  }
}

/** 「自动检查更新」与「更新通道」的 ⓘ */
export const UPDATE_AUTO_DETAIL: string =
  '打开设置页时联网查一次官网，24 小时内最多一次，发现新版本在首页提示。默认关闭；没打开时只有点「检查更新」才联网。';
export const UPDATE_CHANNEL_DETAIL: string =
  '测试版先于正式版发布，可能不稳定。从测试版改回正式版不会降级，要等下一个正式版。';
