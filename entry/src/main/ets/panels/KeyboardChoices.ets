// 「键盘选择」面板的格子列表（同安卓 panels/KeyboardChoices.kt，纯逻辑，不碰 View）。
//
// 照微信「键盘选择」：每个启用的方案一格（方框字徽章 + 「全键盘拼音」「五笔键盘」这类标签），
// 英文方案（清风英文，带补全候选）也是普通方案格；再加「英文直输」（引擎的英文模式：字母直出、
// 无候选）与最后的「键盘管理」。
//
// 九宫格是键盘布局，不是方案：能用九宫格的方案（全拼、纯字母双拼）出两格，全键盘一格、
// 九宫格一格（「九宫格拼音」「九宫格双拼」），选哪格就是「这个方案 + 这种布局」。
import { SchemaEntry } from '../core/SchemaEntry';

export enum ChoiceActionKind {
  /** 切到第 index 个方案，t9 = 用九宫格布局 */
  Schema,
  /** 英文直输：走引擎的英文命令（系统英文模式，字母直出、无候选），不按方案下标切 */
  English,
  /** 打开设置里的「启用的方案」页 */
  Manage,
}

export class ChoiceAction {
  kind: ChoiceActionKind;
  /** 仅 Schema：SchemaEntry.index；其余为 0 */
  index: number;
  /** 仅 Schema：是否九宫格布局 */
  t9: boolean;

  constructor(kind: ChoiceActionKind, index: number = 0, t9: boolean = false) {
    this.kind = kind;
    this.index = index;
    this.t9 = t9;
  }

  static schema(index: number, t9: boolean = false): ChoiceAction {
    return new ChoiceAction(ChoiceActionKind.Schema, index, t9);
  }

  static readonly English: ChoiceAction = new ChoiceAction(ChoiceActionKind.English);
  static readonly Manage: ChoiceAction = new ChoiceAction(ChoiceActionKind.Manage);
}

/**
 * badge 方框字徽章（null = 用矢量图标，只有「键盘管理」）；selected 当前所在的方案（高亮）
 */
export class Choice {
  badge: string | null;
  label: string;
  selected: boolean;
  action: ChoiceAction;

  constructor(badge: string | null, label: string, selected: boolean, action: ChoiceAction) {
    this.badge = badge;
    this.label = label;
    this.selected = selected;
    this.action = action;
  }
}

/** 方案 + 布局（安卓 expand 返回的 Pair<SchemaEntry, Boolean>） */
export class SchemaLayoutPair {
  schema: SchemaEntry;
  t9: boolean;

  constructor(schema: SchemaEntry, t9: boolean) {
    this.schema = schema;
    this.t9 = t9;
  }
}

enum SchemaType {
  PINYIN,
  SHUANGPIN,
  ENGLISH,
  WUBI,
  OTHER,
}

/** 英文方案 id（与 assets/data/schemas/english.schema.toml 一致） */
const ENGLISH_SCHEMA_ID: string = 'english';

/** 按 id 认类型：自带方案的 id 固定（pinyin / shuangpin / english / wubi86…），导入的五笔类多以 wubi 开头 */
function typeOf(id: string): SchemaType {
  if (id === 'pinyin') {
    return SchemaType.PINYIN;
  }
  if (id === 'shuangpin') {
    return SchemaType.SHUANGPIN;
  }
  if (id === ENGLISH_SCHEMA_ID) {
    return SchemaType.ENGLISH;
  }
  if (id.startsWith('wubi')) {
    return SchemaType.WUBI;
  }
  return SchemaType.OTHER;
}

function displayName(id: string, name: string): string {
  return name.length === 0 ? id : name;
}

/** 取前 n 个字符（Kotlin take(1) 按 UTF-16 单元，与 charAt 同口径） */
function takeFirst(s: string): string {
  return s.substring(0, 1);
}

export class KeyboardChoices {
  static readonly ENGLISH_SCHEMA_ID: string = ENGLISH_SCHEMA_ID;

  /** 英文直输格：徽章用「A」，与英文方案的「英」区分 */
  static readonly DIRECT_ENGLISH_BADGE: string = 'A';
  static readonly DIRECT_ENGLISH_LABEL: string = '英文直输';
  static readonly MANAGE_LABEL: string = '键盘管理';

  /** 九宫格格子的方框字 */
  static readonly T9_BADGE: string = '九';

  /** 方案的九宫格格子标签：拼音「九宫格拼音」、双拼「九宫格双拼」，其余「方案名九宫格」 */
  static t9LabelOf(id: string, name: string): string {
    const t = typeOf(id);
    if (t === SchemaType.PINYIN) {
      return '九宫格拼音';
    }
    if (t === SchemaType.SHUANGPIN) {
      return '九宫格双拼';
    }
    return displayName(id, name) + '九宫格';
  }

  /** 竖排菜单（长按中英键、方案卡片）里的一项：方案名，九宫格的加「· 九宫格」 */
  static menuLabelOf(s: SchemaEntry, t9: boolean): string {
    return displayName(s.id, s.name) + (t9 ? ' · 九宫格' : '');
  }

  /**
   * 方案按布局展开：能用九宫格的方案（t9Capable）紧跟着多出一项九宫格，其余一项。
   * 顺序同 schemas。键盘选择面板、长按中英键菜单、方案卡片共用，几处才对得上。
   */
  static expand(schemas: SchemaEntry[], t9Capable: Set<string>): SchemaLayoutPair[] {
    const out: SchemaLayoutPair[] = [];
    for (let i = 0; i < schemas.length; i++) {
      out.push(new SchemaLayoutPair(schemas[i], false));
      if (t9Capable.has(schemas[i].id)) {
        out.push(new SchemaLayoutPair(schemas[i], true));
      }
    }
    return out;
  }

  /** 方案 → 格子标签：认得出类型的按类型起名，认不出的用方案名 */
  static labelOf(id: string, name: string): string {
    const t = typeOf(id);
    if (t === SchemaType.PINYIN) {
      return '全键盘拼音';
    }
    if (t === SchemaType.SHUANGPIN) {
      return '双拼键盘';
    }
    if (t === SchemaType.ENGLISH) {
      // 英文方案用方案名（清风英文），与「英文直输」那格分得开
      return displayName(id, name);
    }
    if (t === SchemaType.WUBI) {
      // 五笔类各方案名字不同（五笔、五笔拼音、五笔98…），保留名字再补「键盘」
      return displayName(id, name) + '键盘';
    }
    return displayName(id, name);
  }

  /** 方案 → 方框字：拼音「拼」、双拼「双」、英文「英」，其余取方案名首字 */
  static badgeOf(id: string, name: string): string {
    const t = typeOf(id);
    if (t === SchemaType.PINYIN) {
      return '拼';
    }
    if (t === SchemaType.SHUANGPIN) {
      return '双';
    }
    if (t === SchemaType.ENGLISH) {
      return '英';
    }
    return takeFirst(displayName(id, name));
  }

  /**
   * 格子列表：中文方案按方案列表的顺序 → 英文方案 → 英文直输 → 键盘管理。
   *
   * 选中态与引擎一致：英文模式（chineseMode 为 false，含密码框强制英文）高亮「英文直输」，
   * 否则高亮当前方案（英文方案也算方案：SelectSchema 会把 chineseMode 设回 true）。
   */
  static build(schemas: SchemaEntry[], chineseMode: boolean, t9Capable: Set<string> = new Set<string>(),
    t9Schemas: Set<string> = new Set<string>()): Choice[] {
    const out: Choice[] = [];
    // 英文方案排在中文方案之后：方案按文件名排序，english 会夹在中间
    const ordered = schemas.filter((s: SchemaEntry): boolean => s.id !== ENGLISH_SCHEMA_ID)
      .concat(schemas.filter((s: SchemaEntry): boolean => s.id === ENGLISH_SCHEMA_ID));
    const pairs = KeyboardChoices.expand(ordered, t9Capable);
    for (let i = 0; i < pairs.length; i++) {
      const s = pairs[i].schema;
      const t9 = pairs[i].t9;
      // 选中：方案对，且布局与这个方案记着的布局一致
      const selected = chineseMode && s.active && t9 === (t9Schemas.has(s.id) && t9Capable.has(s.id));
      if (t9) {
        out.push(new Choice(KeyboardChoices.T9_BADGE, KeyboardChoices.t9LabelOf(s.id, s.name), selected,
          ChoiceAction.schema(s.index, true)));
      } else {
        out.push(new Choice(KeyboardChoices.badgeOf(s.id, s.name), KeyboardChoices.labelOf(s.id, s.name), selected,
          ChoiceAction.schema(s.index)));
      }
    }
    out.push(new Choice(KeyboardChoices.DIRECT_ENGLISH_BADGE, KeyboardChoices.DIRECT_ENGLISH_LABEL, !chineseMode,
      ChoiceAction.English));
    out.push(new Choice(null, KeyboardChoices.MANAGE_LABEL, false, ChoiceAction.Manage));
    return out;
  }
}
