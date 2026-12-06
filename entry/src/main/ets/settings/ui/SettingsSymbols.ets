// 设置页图标（对应安卓 settings/SettingsIcons.kt 的图标映射部分）。
//
// 安卓只用 miuix-icons 一套（线条与 miuix 组件同源）；鸿蒙对应地只用系统 HM Symbol（sys.symbol.*），
// 线条粗细与系统组件一致，不另带图标资源。名字集合与纯逻辑 settings/SettingsIcons.ets 的
// PAGE_ICON_NAMES / SECTION_ICON_NAMES 同步（那边的单测核对清单）。图形是按含义挑的近似，不与 miuix 逐笔一致。

/** 清单 `icon` 字段可写的名字 → 图标 */
export function pageSymbol(name: string | null): Resource {
  switch (name) {
    case 'Layers':
      return $r('sys.symbol.layer');
    case 'Tune':
      return $r('sys.symbol.slider_horizontal_2');
    case 'Theme':
      return $r('sys.symbol.paintpalette');
    case 'Months':
      return $r('sys.symbol.calendar');
    case 'Notes':
      return $r('sys.symbol.notepad');
    case 'GridView':
      return $r('sys.symbol.keyboard');
    case 'Tasks':
      return $r('sys.symbol.hand_point_up_tap');
    case 'Paste':
      return $r('sys.symbol.text_clipboard');
    case 'Settings':
      return $r('sys.symbol.gearshape');
    case 'Info':
      return $r('sys.symbol.info_circle');
    case 'Backup':
      return $r('sys.symbol.arrow_2_circlepath');
    default:
      return SettingsSymbols.fallback;
  }
}

/** 二级入口（subpages 页里的 section）的图标；没登记的落回通用图标 */
export function sectionSymbol(name: string): Resource {
  switch (name) {
    case '码表':
      return $r('sys.symbol.list_bullet');
    case '拼音':
      return $r('sys.symbol.message');
    case '模糊音':
      return $r('sys.symbol.slider_horizontal_2');
    case '双拼':
      return $r('sys.symbol.rectangle_split_2x1');
    case '混输':
      return $r('sys.symbol.arrow_triangle_merge');
    case '英文':
    case '临时英文':
      return $r('sys.symbol.translate');
    case '默认状态':
    case '智能符号':
      return $r('sys.symbol.arrow_clockwise');
    case '字符与标点':
    case '临时拼音':
      return $r('sys.symbol.square_and_pencil');
    case '标点配对':
    case '短语匹配':
      return $r('sys.symbol.rectangle_on_rectangle');
    case '快捷输入':
      return $r('sys.symbol.stopwatch');
    case '特殊输入':
    case '联想输入':
      return $r('sys.symbol.link');
    case '简繁转换':
      return $r('sys.symbol.character_arrow_2_circlepath');
    case 'Emoji/OpenCC':
      return $r('sys.symbol.star');
    case '纠错与提示':
      return $r('sys.symbol.questionmark_circle');
    default:
      return SettingsSymbols.fallback;
  }
}

/** 代码画的行用的固定图标（同 SettingsIcons.kt 的 enable / switchIme / privacy …） */
export class SettingsSymbols {
  static readonly fallback: Resource = $r('sys.symbol.gearshape');
  static readonly enable: Resource = $r('sys.symbol.lock_open');
  static readonly enabled: Resource = $r('sys.symbol.checkmark');
  static readonly switchIme: Resource = $r('sys.symbol.arrow_left_arrow_right');
  static readonly tryIt: Resource = $r('sys.symbol.square_and_pencil');
  static readonly words: Resource = $r('sys.symbol.notepad');
  static readonly addWord: Resource = $r('sys.symbol.plus');
  static readonly phrases: Resource = $r('sys.symbol.message');
  static readonly dictStats: Resource = $r('sys.symbol.calendar');
  static readonly clear: Resource = $r('sys.symbol.trash');
  static readonly backup: Resource = $r('sys.symbol.arrow_2_circlepath');
  static readonly importFile: Resource = $r('sys.symbol.square_and_arrow_down');
  static readonly refresh: Resource = $r('sys.symbol.arrow_clockwise');
  static readonly exportFile: Resource = $r('sys.symbol.paperplane');
  static readonly licenses: Resource = $r('sys.symbol.share');
  static readonly privacy: Resource = $r('sys.symbol.lock');
  static readonly website: Resource = $r('sys.symbol.link');
  static readonly feedback: Resource = $r('sys.symbol.exclamationmark_message');
  static readonly diagnostics: Resource = $r('sys.symbol.paperplane');
  /** 恢复默认的行用循环箭头（回转箭头放在行首像「返回」） */
  static readonly reset: Resource = $r('sys.symbol.arrow_clockwise');
  static readonly schemaSettings: Resource = $r('sys.symbol.gearshape');
  static readonly info: Resource = $r('sys.symbol.info_circle');
  static readonly back: Resource = $r('sys.symbol.arrow_left');
  static readonly arrow: Resource = $r('sys.symbol.chevron_right');
  static readonly dropdown: Resource = $r('sys.symbol.chevron_down');
  static readonly send: Resource = $r('sys.symbol.paperplane_fill');
}
