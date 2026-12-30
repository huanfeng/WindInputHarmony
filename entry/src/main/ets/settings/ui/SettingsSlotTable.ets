// 代码画区块的登记表：哪个位置画什么（对应安卓 SettingsActivity.kt 里 PageScreen / SubScreen 的 when 分支）。
// 注册方式见 docs/settings-ui.md。后续分区任务（方案 / 词库 / 统计 / 键位 / 皮肤 / 同步）把自己的 @Builder
// 换进下面标着「占位」的那一行即可，路由与标题栏不用动。
import {
  DICT_ADD, DICT_PHRASES, DICT_STATS, DICT_WORDS, SUB_KEYMAP_EDITOR, SUB_NUMPAD_SYMBOLS, SUB_PRIVACY,
  SUB_SCHEME_ADVANCED,
} from '../SettingsActivity';
import {
  ASSOC_SECTION, CORRECTION_SECTION, DETAIL_QUICK_SOURCES, EMOJI_SECTION, KEYMAP_SECTION, PAGE_KEYBOARD, PAGE_TOOLBAR, PAGE_SCHEMA, PAGE_SYNC,
  SECTION_QUICK_INPUT,
} from '../SettingsScreens';
import { AboutSection, PrivacySection } from './AboutScreens';
import {
  AssocLearningSection, EmojiModulesSection, KeymapStatusNote, PendingSection, ResetSection, TooltipSectionsSection,
  TouchHabitSection,
} from './ExtraSections';
import { DictAdd, DictOverview, DictStatsPage, DictWords } from './DictScreens';
import { PhrasesPage } from './PhrasesScreen';
import { QuickSourcesEntry, QuickSourcesSection } from './QuickSourcesScreen';
import { KeymapEditorEntry, KeymapEditorSection } from './KeymapEditorScreens';
import { NumpadSymbolsEntry, NumpadSymbolsSection } from './NumpadSymbolsScreens';
import { SkinSection } from './SkinScreens';
import { NavRow, SCard } from './SettingsChrome';
import { SchemeAdvancedSection } from './SchemeImportUi';
import { SchemaListSection } from './SchemeListUi';
import { SchemeSettingsPage } from './SchemeSettingsUi';
import { SettingsNav, SlotArgs, SlotKey, registerSlot, registerSubPrefix } from './SettingsNav';
import { SettingsSymbols } from './SettingsSymbols';
import { StatsSection } from './StatsScreen';
import { SyncBar, SyncPage } from './SyncScreens';
import { ClipAccessSection } from './ClipAccessSection';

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
@Builder
function clipAccessBlock(a: SlotArgs) {
  ClipAccessSection()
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
function touchHabitBlock(a: SlotArgs) {
  TouchHabitSection()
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

@Builder
function schemaListTop(a: SlotArgs) {
  SchemaListSection({ route: a.route })
}

@Builder
function schemeAdvancedPage(a: SlotArgs) {
  SchemeAdvancedSection({ route: a.route })
}

@Builder
function schemeSettingsPage(a: SlotArgs) {
  SchemeSettingsPage({ route: a.route })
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

// ── 词库、统计、短语、快捷候选来源 ─────────────────────────────

@Builder
function statsTop(a: SlotArgs) {
  StatsSection()
}

@Builder
function dictOverview(a: SlotArgs) {
  DictOverview({ route: a.route })
}

@Builder
function dictWordsPage(a: SlotArgs) {
  DictWords()
}

@Builder
function dictAddPage(a: SlotArgs) {
  DictAdd()
}

@Builder
function dictPhrasesPage(a: SlotArgs) {
  PhrasesPage({ route: a.route })
}

@Builder
function dictStatsPage(a: SlotArgs) {
  DictStatsPage()
}

@Builder
function quickEntry(a: SlotArgs) {
  QuickSourcesEntry({ route: a.route })
}

@Builder
function quickSourcesPage(a: SlotArgs) {
  QuickSourcesSection()
}

// ── 占位：后续分区任务替换 ─────────────────────────────────────

@Builder
function syncPage(a: SlotArgs) {
  SyncPage({ route: a.route })
}

@Builder
function syncBar(a: SlotArgs) {
  SyncBar({ route: a.route })
}

@Builder
function skinBlock(a: SlotArgs) {
  SkinSection()
}

@Builder
function numpadEntry(a: SlotArgs) {
  NumpadSymbolsEntry({ route: a.route })
}

@Builder
function keymapEditorEntry(a: SlotArgs) {
  KeymapEditorEntry({ route: a.route })
}

@Builder
function numpadPage(a: SlotArgs) {
  NumpadSymbolsSection()
}

@Builder
function keymapEditorPage(a: SlotArgs) {
  KeymapEditorSection()
}

let registered = false;

/** 设置页启动时登记一次（Index.aboutToAppear） */
export function registerBuiltinSlots(): void {
  if (registered) {
    return;
  }
  registered = true;

  // 方案
  registerSlot(SlotKey.pageTop(PAGE_SCHEMA), wrapBuilder(schemaListTop));
  registerSlot(SlotKey.pageBottom(PAGE_SCHEMA), wrapBuilder(schemeAdvancedEntry));
  registerSlot(SlotKey.subpage(PAGE_SCHEMA, SUB_SCHEME_ADVANCED), wrapBuilder(schemeAdvancedPage));
  registerSubPrefix(PAGE_SCHEMA, 'scheme:', wrapBuilder(schemeSettingsPage));

  // 输入
  registerSlot(SlotKey.sectionBottom('input', ASSOC_SECTION), wrapBuilder(assocBlock));
  registerSlot(SlotKey.sectionBottom('input', CORRECTION_SECTION), wrapBuilder(touchHabitBlock));
  registerSlot(SlotKey.sectionBottom('input', SECTION_QUICK_INPUT), wrapBuilder(quickEntry));
  registerSlot(SlotKey.detail('input', DETAIL_QUICK_SOURCES), wrapBuilder(quickSourcesPage));
  registerSlot(SlotKey.sectionBottom('input', EMOJI_SECTION), wrapBuilder(emojiBlock));

  // 外观：清单卡之后依次是皮肤（含几何）、长按候选提示
  registerSlot(SlotKey.pageBottom('ui'), wrapBuilder(skinBlock));
  registerSlot(SlotKey.pageBottom('ui'), wrapBuilder(tooltipBlock));

  // 统计、词库（整页代码画在清单之前）
  registerSlot(SlotKey.pageTop('stats'), wrapBuilder(statsTop));
  registerSlot(SlotKey.pageTop('dict'), wrapBuilder(dictOverview));
  registerSlot(SlotKey.subpage('dict', DICT_WORDS), wrapBuilder(dictWordsPage));
  registerSlot(SlotKey.subpage('dict', DICT_ADD), wrapBuilder(dictAddPage));
  registerSlot(SlotKey.subpage('dict', DICT_PHRASES), wrapBuilder(dictPhrasesPage));
  registerSlot(SlotKey.subpage('dict', DICT_STATS), wrapBuilder(dictStatsPage));

  // 键盘布局
  registerSlot(SlotKey.sectionBottom(PAGE_KEYBOARD, KEYMAP_SECTION), wrapBuilder(keymapNote));
  registerSlot(SlotKey.pageBottom(PAGE_KEYBOARD), wrapBuilder(numpadEntry));
  registerSlot(SlotKey.pageBottom(PAGE_KEYBOARD), wrapBuilder(keymapEditorEntry));
  registerSlot(SlotKey.subpage(PAGE_KEYBOARD, SUB_NUMPAD_SYMBOLS), wrapBuilder(numpadPage));
  registerSlot(SlotKey.subpage(PAGE_KEYBOARD, SUB_KEYMAP_EDITOR), wrapBuilder(keymapEditorPage));

  // 工具栏与剪贴板
  registerSlot(SlotKey.pageBottom(PAGE_TOOLBAR), wrapBuilder(clipAccessBlock));

  // 高级、关于、同步
  registerSlot(SlotKey.pageBottom('advanced'), wrapBuilder(resetBlock));
  registerSlot(SlotKey.pageTop('about'), wrapBuilder(aboutTop));
  registerSlot(SlotKey.subpage('about', SUB_PRIVACY), wrapBuilder(privacyPage));
  registerSlot(SlotKey.wholePage(PAGE_SYNC), wrapBuilder(syncPage));
  registerSlot(SlotKey.pageBar(PAGE_SYNC), wrapBuilder(syncBar));
}
