// 代码画区块的登记表：哪个位置画什么（对应安卓 SettingsActivity.kt 里 PageScreen / SubScreen 的 when 分支）。
// 注册方式见 docs/settings-ui.md。后续分区任务（方案 / 词库 / 统计 / 键位 / 皮肤 / 同步）把自己的 @Builder
// 换进下面标着「占位」的那一行即可，路由与标题栏不用动。
import {
  DICT_ADD, DICT_PHRASES, DICT_STATS, DICT_WORDS, SUB_KEYMAP_EDITOR, SUB_NUMPAD_SYMBOLS, SUB_PRIVACY,
  SUB_SCHEME_ADVANCED, SUB_UPDATE,
} from '../SettingsActivity';
import {
  ASSOC_SECTION, DETAIL_QUICK_SOURCES, EMOJI_SECTION, KEYMAP_SECTION, PAGE_KEYBOARD, PAGE_SCHEMA, PAGE_SYNC,
  SECTION_QUICK_INPUT,
} from '../SettingsScreens';
import { AboutSection, PrivacySection, UpdateSection } from './AboutScreens';
import {
  AssocLearningSection, EmojiModulesSection, KeymapStatusNote, PendingSection, ResetSection, TooltipSectionsSection,
} from './ExtraSections';
import { NavRow, SCard } from './SettingsChrome';
import { SettingsNav, SlotArgs, SlotKey, registerSlot, registerSubPrefix } from './SettingsNav';
import { SettingsSymbols } from './SettingsSymbols';

// ── 本批已实现 ─────────────────────────────────────────────────

@Builder
function aboutTop(a: SlotArgs) {
  AboutSection({ route: a.route })
}

@Builder
function privacyPage(a: SlotArgs) {
  PrivacySection()
}

@Builder
function updatePage(a: SlotArgs) {
  UpdateSection()
}

@Builder
function resetBlock(a: SlotArgs) {
  ResetSection()
}

@Builder
function assocBlock(a: SlotArgs) {
  AssocLearningSection()
}

@Builder
function tooltipBlock(a: SlotArgs) {
  TooltipSectionsSection()
}

@Builder
function emojiBlock(a: SlotArgs) {
  EmojiModulesSection()
}

@Builder
function keymapNote(a: SlotArgs) {
  KeymapStatusNote()
}

/** 方案页末尾单行：「高级」（导入方案、已隐藏的方案），进二级页 */
@Builder
function schemeAdvancedEntry(a: SlotArgs) {
  Column() {
    SCard() {
      NavRow({
        title: SUB_SCHEME_ADVANCED,
        summary: '导入方案、已隐藏的方案',
        icon: SettingsSymbols.importFile,
        onTap: (): void => SettingsNav.openSub(a.route, SUB_SCHEME_ADVANCED),
      })
    }
  }
  .margin({ top: 12 })
}

// ── 占位：后续分区任务替换 ─────────────────────────────────────

@Builder
function pendingSchemaList(a: SlotArgs) {
  PendingSection({ what: '方案列表（启用、排序、进方案设置）' })
}

@Builder
function pendingSchemeAdvanced(a: SlotArgs) {
  PendingSection({ what: '导入方案、已隐藏的方案' })
}

@Builder
function pendingSchemeSettings(a: SlotArgs) {
  PendingSection({ what: '方案设置（' + (a.route.sub ?? '') + (a.route.detail !== null ? ' / ' + a.route.detail : '') + '）' })
}

@Builder
function pendingStats(a: SlotArgs) {
  PendingSection({ what: '输入统计（概览、近 30 天、清空）' })
}

@Builder
function pendingDict(a: SlotArgs) {
  PendingSection({ what: '词库（我的词条、添加词条、命令短语、词库统计、备份）' })
}

@Builder
function pendingDictSub(a: SlotArgs) {
  PendingSection({ what: a.route.sub ?? '' })
}

@Builder
function pendingSync(a: SlotArgs) {
  PendingSection({ what: '数据同步' })
}

@Builder
function pendingSkin(a: SlotArgs) {
  PendingSection({ what: '键盘皮肤与键盘几何' })
}

@Builder
function pendingKeyboardEntries(a: SlotArgs) {
  PendingSection({ what: '数字键盘符号、自定义键位' })
}

@Builder
function pendingKeyboardSub(a: SlotArgs) {
  PendingSection({ what: a.route.sub ?? '' })
}

@Builder
function pendingQuickEntry(a: SlotArgs) {
  PendingSection({ what: DETAIL_QUICK_SOURCES })
}

@Builder
function pendingQuickSources(a: SlotArgs) {
  PendingSection({ what: DETAIL_QUICK_SOURCES })
}

let registered = false;

/** 设置页启动时登记一次（Index.aboutToAppear） */
export function registerBuiltinSlots(): void {
  if (registered) {
    return;
  }
  registered = true;

  // 方案（Stage 7 方案任务替换占位）
  registerSlot(SlotKey.pageTop(PAGE_SCHEMA), wrapBuilder(pendingSchemaList)); // 占位：SchemaSection
  registerSlot(SlotKey.pageBottom(PAGE_SCHEMA), wrapBuilder(schemeAdvancedEntry));
  registerSlot(SlotKey.subpage(PAGE_SCHEMA, SUB_SCHEME_ADVANCED), wrapBuilder(pendingSchemeAdvanced)); // 占位
  registerSubPrefix(PAGE_SCHEMA, 'scheme:', wrapBuilder(pendingSchemeSettings)); // 占位：SchemeSettingsScreen

  // 输入
  registerSlot(SlotKey.sectionBottom('input', ASSOC_SECTION), wrapBuilder(assocBlock));
  registerSlot(SlotKey.sectionBottom('input', SECTION_QUICK_INPUT), wrapBuilder(pendingQuickEntry)); // 占位：入口
  registerSlot(SlotKey.detail('input', DETAIL_QUICK_SOURCES), wrapBuilder(pendingQuickSources)); // 占位
  registerSlot(SlotKey.sectionBottom('input', EMOJI_SECTION), wrapBuilder(emojiBlock));

  // 外观：清单卡之后依次是皮肤（含几何）、长按候选提示
  registerSlot(SlotKey.pageBottom('ui'), wrapBuilder(pendingSkin)); // 占位：SkinSection
  registerSlot(SlotKey.pageBottom('ui'), wrapBuilder(tooltipBlock));

  // 统计、词库（整页代码画在清单之前）
  registerSlot(SlotKey.pageTop('stats'), wrapBuilder(pendingStats)); // 占位：StatsSection
  registerSlot(SlotKey.pageTop('dict'), wrapBuilder(pendingDict)); // 占位：DictOverview
  for (const sub of [DICT_WORDS, DICT_ADD, DICT_PHRASES, DICT_STATS]) {
    registerSlot(SlotKey.subpage('dict', sub), wrapBuilder(pendingDictSub)); // 占位
  }

  // 键盘布局
  registerSlot(SlotKey.sectionBottom(PAGE_KEYBOARD, KEYMAP_SECTION), wrapBuilder(keymapNote));
  registerSlot(SlotKey.pageBottom(PAGE_KEYBOARD), wrapBuilder(pendingKeyboardEntries)); // 占位：两个入口
  registerSlot(SlotKey.subpage(PAGE_KEYBOARD, SUB_NUMPAD_SYMBOLS), wrapBuilder(pendingKeyboardSub)); // 占位
  registerSlot(SlotKey.subpage(PAGE_KEYBOARD, SUB_KEYMAP_EDITOR), wrapBuilder(pendingKeyboardSub)); // 占位

  // 高级、关于、同步
  registerSlot(SlotKey.pageBottom('advanced'), wrapBuilder(resetBlock));
  registerSlot(SlotKey.pageTop('about'), wrapBuilder(aboutTop));
  registerSlot(SlotKey.subpage('about', SUB_PRIVACY), wrapBuilder(privacyPage));
  registerSlot(SlotKey.subpage('about', SUB_UPDATE), wrapBuilder(updatePage));
  registerSlot(SlotKey.wholePage(PAGE_SYNC), wrapBuilder(pendingSync)); // 占位：SyncSection
}
