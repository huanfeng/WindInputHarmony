// 设置主界面里的纯函数与常量（移植自安卓 settings/SettingsActivity.kt 与 KeymapEditorSection.kt 的
// 路由常量）。Activity、Compose 页面、系统输入法查询都留给 UI 层。

import { SettingItem } from './SettingsManifest';
import { InstalledSchemaInfo } from './SchemaDetailSection';

// ── 首页「开始使用」 ────────────────────────────────────────────

/** 首页「开始使用」处在哪一步（docs/mobile-ux-reference.md §6.3） */
export enum ImeSetup {
  /** 第 1 步：去系统设置里启用 */
  ENABLE,

  /** 第 2 步：已启用，还没切成当前输入法 */
  SWITCH,

  /** 已在使用 */
  READY,
}

export function imeSetupOf(enabled: boolean, current: boolean): ImeSetup {
  if (current) {
    return ImeSetup.READY; // 能是当前输入法就一定已启用（个别系统的启用列表查询会漏）
  }
  if (enabled) {
    return ImeSetup.SWITCH;
  }
  return ImeSetup.ENABLE;
}

/** 系统设置应用（启用输入法、选默认输入法都在它里面） */
export const SYSTEM_SETTINGS_BUNDLE: string = 'com.huawei.hmos.settings';
export const SYSTEM_SETTINGS_ABILITY: string = 'com.huawei.hmos.settings.MainAbility';

/**
 * 系统设置里「输入法」那一页的 uri：启用列表与默认输入法都在这一页。手机、平板是「系统 › 输入法」（页名
 * set_input，模拟器实测；input_method_settings 只落到一张空白页）；鸿蒙 PC 在「键盘」页 pc_keyboard。
 * IME Kit 的 getSystemInputMethodConfigAbility 报的是系统自带输入法自己的设置页，不是这一页。
 */
export function imeSettingsUri(desktop: boolean): string {
  return desktop ? 'pc_keyboard' : 'set_input';
}

// ── 二级页路由名 ────────────────────────────────────────────────

export const DICT_WORDS: string = '我的词条';
export const DICT_ADD: string = '添加词条';
export const DICT_PHRASES: string = '命令短语';
export const DICT_STATS: string = '词库统计';
export const SUB_NUMPAD_SYMBOLS: string = '数字键盘符号';
export const SUB_PRIVACY: string = '隐私政策';
export const SUB_SCHEME_ADVANCED: string = '高级';
/** 来自 KeymapEditorSection.kt */
export const SUB_KEYMAP_EDITOR: string = '自定义键位';

/** 代码画的二级页名：清单里的 section 不能与它们重名，否则被遮住 */
export const RESERVED_SUBPAGES: Set<string> = new Set<string>([
  DICT_WORDS, DICT_ADD, DICT_PHRASES, DICT_STATS, SUB_NUMPAD_SYMBOLS, SUB_KEYMAP_EDITOR, SUB_PRIVACY,
  SUB_SCHEME_ADVANCED,
]);

// ── 分组页下的「更多设置」 ──────────────────────────────────────

/** 分组页下「更多设置」页的路由：`Route(page, sub = <组名>, detail = "more:<组名>")` */
const MORE_DETAIL_PREFIX: string = 'more:';
export const MORE_TITLE: string = '更多设置';

export function moreDetail(section: string): string {
  return MORE_DETAIL_PREFIX + section;
}

export function moreSectionOf(detail: string | null): string | null {
  if (detail !== null && detail.startsWith(MORE_DETAIL_PREFIX)) {
    return detail.substring(MORE_DETAIL_PREFIX.length);
  }
  return null;
}

/** 「更多设置」入口的副标题：前三项标题，多了写总数 */
export function moreSummary(items: SettingItem[]): string {
  const head = items.slice(0, 3).map((it: SettingItem) => it.title).join(' · ');
  return items.length > 3 ? head + ' 等 ' + items.length + ' 项' : head;
}

// ── 方案设置页的路由 ────────────────────────────────────────────

/** 方案设置页的路由：`Route(page = "schema", sub = "scheme:<方案 id>", detail = <组名>)` */
const SCHEME_SUB_PREFIX: string = 'scheme:';

export function schemeSub(id: string): string {
  return SCHEME_SUB_PREFIX + id;
}

export function schemeIdOf(sub: string | null): string | null {
  if (sub !== null && sub.startsWith(SCHEME_SUB_PREFIX)) {
    return sub.substring(SCHEME_SUB_PREFIX.length);
  }
  return null;
}

/** 列表行副标题：当前在用的写「正在使用」，锁定的写原因 */
export function schemaRowSummary(s: InstalledSchemaInfo, activeId: string | null): string | null {
  const parts: string[] = [];
  if (s.id === activeId) {
    parts.push('正在使用');
  }
  if (s.locked) {
    parts.push('中英键切换要用，不能关');
  }
  return parts.length === 0 ? null : parts.join(' · ');
}

/** 首页「方案」行的摘要 */
export function schemaHomeSummary(activeName: string | null, enabledCount: number): string {
  const parts: string[] = [];
  if (activeName !== null) {
    parts.push('正在使用：' + activeName);
  }
  parts.push('已启用 ' + enabledCount + ' 个');
  return parts.join(' · ');
}

// ── 滑块 ───────────────────────────────────────────────────────

/** 滑块的浮点值吸附到 min 起算的步长网格，且不出范围 */
export function snapToStep(raw: number, min: number, max: number, step: number): number {
  const s = Math.max(step, 1);
  const snapped = min + Math.round((raw - min) / s) * s;
  return Math.min(Math.max(snapped, min), max);
}
