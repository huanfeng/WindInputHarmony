// 设置清单的数据模型与解析（移植自安卓 settings/SettingsManifest.kt）。
//
// 清单文件 rawfile/data/settings_manifest.toml 与安卓逐字同步。ArkTS 里不解析 TOML：入参是调用方
// 经绑定层 `tomlToJson` 转好的 TomlTable。读文件（安卓的 load(context)）留给 UI 层：读 rawfile、
// 转 JSON、调 parseManifest，失败时退回空清单（SettingsManifestData([], [])）并记警告。
// 清单写错（缺字段、页面不存在）直接抛错，同安卓的 IllegalArgumentException。

import {
  TomlTable, tomlBool, tomlGet, tomlNumber, tomlString, tomlStringArray, tomlTableArray,
} from '../common/Toml';

/** 一级页面（首页的一行）。格式见清单文件头部注释 */
export class SettingPage {
  id: string;
  title: string;
  /** 首页分段：shared（清风引擎）/ android（手机键盘）/ tail（其他） */
  segment: string;
  /** 首页图标名，见 SettingsIcons */
  icon: string | null;
  /** true = 页内每个 section 是一个二级入口（项多的页：方案、输入），点进去才是那组设置 */
  subpages: boolean;

  constructor(id: string, title: string, segment: string, icon: string | null, subpages: boolean) {
    this.id = id;
    this.title = title;
    this.segment = segment;
    this.icon = icon;
    this.subpages = subpages;
  }
}

/** 设置项写到哪里 */
export enum SettingSource {
  /** 引擎配置：经核心 `config_set` 写进核心用户层 */
  ENGINE,

  /** 键盘自己的配置：K 侧 `<用户根>/mobile/keyboard.toml`，引擎不读（安卓项的来源名沿用 ANDROID） */
  ANDROID,
}

/** select 的一个选项：value 一律是字符串，写入时按键的类型转换 */
export class SettingOption {
  value: string;
  label: string;

  constructor(value: string, label: string) {
    this.value = value;
    this.label = label;
  }
}

export class SettingItem {
  page: string;
  /** 卡片名 */
  section: string;
  key: string;
  source: SettingSource;
  /** toggle / select / int / text */
  type: string;
  title: string;
  /** 短说明：常驻在标题下一行，一句话（≤ 20 字） */
  summary: string | null;
  /** 仅 android 项；引擎项的值来自核心。boolean / number / string / 数组 */
  defaultValue: Object | null;
  min: number | null = null;
  max: number | null = null;
  step: number = 1;
  unit: string | null = null;
  options: SettingOption[] = [];
  /** 工程参数：不在分组页列出，放进分组页底部「更多设置」的下一层（只用于分子页的页面） */
  advanced: boolean = false;
  /** int 项拖动时的预览：keyboard_rows（按所选行高画四行键）/ candidate_text（按所选字号写一行候选） */
  preview: string | null = null;
  /** 二选一的另一个开关键：本项打开时把它关掉（照电脑版清单的 exclusive_with） */
  exclusiveWith: string | null = null;
  /** 另一个开关键：它开着时本项才显示（照电脑版清单的 enabled_when，这里只写键） */
  enabledWhen: string | null = null;
  /** 二级页里的子卡片名：同 section 内按它再分卡，null = 无标题的头一张 */
  card: string | null = null;
  /** 本项所在卡画成两列勾选网格（只用于短标题的开关） */
  grid: boolean = false;
  /** 只对实体键盘有意义（触发键、快捷键）：「显示实体键盘设置」打开才显示 */
  hardware: boolean = false;
  /** 只在电脑形态显示（鸿蒙 PC / 二合一的电脑版候选窗外观）；手机上不显示 */
  desktop: boolean = false;
  /** 方案表单项适用的方案类型（pinyin / shuangpin / codetable / mixed / english）；只在 scheme_form 页写 */
  schemes: string[] = [];
  /** 详细说明：行尾 ⓘ 点开才看（原理、例子、例外、默认值）；null = 不画 ⓘ */
  detail: string | null = null;

  constructor(page: string, section: string, key: string, source: SettingSource, type: string, title: string,
    summary: string | null, defaultValue: Object | null) {
    this.page = page;
    this.section = section;
    this.key = key;
    this.source = source;
    this.type = type;
    this.title = title;
    this.summary = summary;
    this.defaultValue = defaultValue;
  }
}

/** 一个分组名与它的设置项（安卓的 Pair<String, List<SettingItem>>） */
export class SectionItems {
  name: string;
  items: SettingItem[];

  constructor(name: string, items: SettingItem[]) {
    this.name = name;
    this.items = items;
  }
}

/** 方案表单页：每个方案的设置页按方案类型从这里取项 */
export const SCHEME_FORM_PAGE: string = 'scheme_form';

/** 首页不列的页面段 */
export const HIDDEN_SEGMENT: string = 'hidden';

/** 方案表单项 schemes 的取值 */
export const SCHEME_TYPES: Set<string> = new Set<string>(['pinyin', 'shuangpin', 'codetable', 'mixed', 'english']);

/** 设置页认识的预览种类 */
export const PREVIEWS: Set<string> = new Set<string>(['keyboard_rows', 'candidate_text']);

/** 按首次出现顺序分组（Kotlin groupBy 保序） */
function groupBySection(items: SettingItem[]): SectionItems[] {
  const map = new Map<string, SettingItem[]>();
  for (const it of items) {
    const list = map.get(it.section);
    if (list === undefined) {
      map.set(it.section, [it]);
    } else {
      list.push(it);
    }
  }
  const out: SectionItems[] = [];
  map.forEach((list: SettingItem[], name: string) => {
    out.push(new SectionItems(name, list));
  });
  return out;
}

export class SettingsManifestData {
  pages: SettingPage[];
  items: SettingItem[];

  constructor(pages: SettingPage[], items: SettingItem[]) {
    this.pages = pages;
    this.items = items;
  }

  itemsOf(page: string): SettingItem[] {
    return this.items.filter((it: SettingItem) => it.page === page);
  }

  /** 某页的卡片，按清单里首次出现的顺序 */
  sectionsOf(page: string): SectionItems[] {
    return groupBySection(this.itemsOf(page));
  }

  /** 首页列出的页（不含 hidden 段：方案表单这类只从别处进的页） */
  get homePages(): SettingPage[] {
    return this.pages.filter((p: SettingPage) => p.segment !== HIDDEN_SEGMENT);
  }

  /** 某类方案的设置分组（name = 组名），按清单首次出现的顺序 */
  schemeGroups(engineType: string): SectionItems[] {
    return groupBySection(
      this.itemsOf(SCHEME_FORM_PAGE).filter((it: SettingItem) => it.schemes.includes(engineType)));
  }
}

function isBlank(s: string): boolean {
  return s.trim().length === 0;
}

function requireString(t: TomlTable, key: string, msg: string): string {
  const v = tomlString(t, key);
  if (v === null) {
    throw new Error(msg);
  }
  return v;
}

/** 纯函数解析，可在 host 单测里直接跑。清单写错（缺字段、页面不存在）直接抛错 */
export function parseManifest(root: TomlTable): SettingsManifestData {
  const pageTables = tomlTableArray(root, 'page');
  const pages: SettingPage[] = [];
  if (pageTables !== null) {
    for (const t of pageTables) {
      const subpages = tomlBool(t, 'subpages');
      pages.push(new SettingPage(
        requireString(t, 'id', 'page 缺少 id'),
        tomlString(t, 'title') ?? '',
        tomlString(t, 'segment') ?? 'shared',
        tomlString(t, 'icon'),
        subpages ?? false,
      ));
    }
  }
  const pageIds = new Set<string>();
  for (const p of pages) {
    pageIds.add(p.id);
  }
  const itemTables = tomlTableArray(root, 'item');
  const items: SettingItem[] = [];
  if (itemTables !== null) {
    for (const t of itemTables) {
      items.push(parseItem(t, pageIds));
    }
  }
  // 引用的键必须是清单里的开关：写错一个字，二选一就变成能同时开、依赖项就永远不显示
  const toggles = new Map<string, SettingItem>();
  for (const it of items) {
    if (it.type === 'toggle') {
      toggles.set(it.key, it);
    }
  }
  for (const item of items) {
    const refs: string[] = [];
    if (item.exclusiveWith !== null) {
      refs.push(item.exclusiveWith);
    }
    if (item.enabledWhen !== null) {
      refs.push(item.enabledWhen);
    }
    for (const ref of refs) {
      if (!toggles.has(ref)) {
        throw new Error(item.key + ' 引用的「' + ref + '」不是清单里的开关');
      }
    }
    if (item.grid && item.type !== 'toggle') {
      throw new Error(item.key + '：grid 只能用在开关上');
    }
    // 二选一只在引擎项上实现（先关对方、一次重载），写在键盘项上会被静默忽略
    if (item.exclusiveWith !== null) {
      const other = toggles.get(item.exclusiveWith) as SettingItem;
      if (!(item.source === SettingSource.ENGINE && other.source === SettingSource.ENGINE)) {
        throw new Error(item.key + ' ↔ ' + item.exclusiveWith + '：exclusive_with 两端都必须是引擎开关');
      }
    }
  }
  return new SettingsManifestData(pages, items);
}

function parseItem(t: TomlTable, pageIds: Set<string>): SettingItem {
  const key = requireString(t, 'key', 'item 缺少 key');
  const page = requireString(t, 'page', key + ' 缺少 page');
  if (!pageIds.has(page)) {
    throw new Error(key + ' 的 page「' + page + '」不存在');
  }
  const s = tomlString(t, 'source');
  let source: SettingSource;
  if (s === 'engine') {
    source = SettingSource.ENGINE;
  } else if (s === 'android') {
    source = SettingSource.ANDROID;
  } else {
    throw new Error(key + ' 的 source「' + s + '」不认识');
  }
  const item = new SettingItem(
    page,
    tomlString(t, 'section') ?? '',
    key,
    source,
    tomlString(t, 'type') ?? 'toggle',
    tomlString(t, 'title') ?? '',
    tomlString(t, 'summary'),
    tomlGet(t, 'default'),
  );
  const detail = tomlString(t, 'detail');
  item.detail = detail !== null && !isBlank(detail) ? detail : null;
  item.min = tomlNumber(t, 'min');
  item.max = tomlNumber(t, 'max');
  item.step = tomlNumber(t, 'step') ?? 1;
  item.unit = tomlString(t, 'unit');
  const optTables = tomlTableArray(t, 'options');
  if (optTables !== null) {
    for (const opt of optTables) {
      const value = requireString(opt, 'value', key + ' 的选项缺少 value');
      item.options.push(new SettingOption(value, tomlString(opt, 'label') ?? value));
    }
  }
  item.advanced = tomlBool(t, 'advanced') ?? false;
  const preview = tomlString(t, 'preview');
  if (preview !== null) {
    if (!PREVIEWS.has(preview)) {
      throw new Error(key + ' 的 preview「' + preview + '」不认识');
    }
    item.preview = preview;
  }
  item.exclusiveWith = tomlString(t, 'exclusive_with');
  item.enabledWhen = tomlString(t, 'enabled_when');
  item.card = tomlString(t, 'card');
  item.grid = tomlBool(t, 'grid') ?? false;
  item.hardware = tomlBool(t, 'hardware') ?? false;
  item.desktop = tomlBool(t, 'desktop') ?? false;
  item.schemes = tomlStringArray(t, 'schemes') ?? [];
  if (page === SCHEME_FORM_PAGE) {
    let ok = item.schemes.length > 0;
    for (const sc of item.schemes) {
      if (!SCHEME_TYPES.has(sc)) {
        ok = false;
      }
    }
    if (!ok) {
      throw new Error(key + '：方案表单项的 schemes 必须是 ' + Array.from(SCHEME_TYPES).join(', ') + ' 里的值');
    }
  } else if (item.schemes.length > 0) {
    throw new Error(key + '：schemes 只能写在方案表单页（' + SCHEME_FORM_PAGE + '）');
  }
  return item;
}
