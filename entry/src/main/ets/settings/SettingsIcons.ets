// 设置页图标名的登记表（移植自安卓 settings/SettingsIcons.kt 里的两个名字集合）。
//
// 清单的 `icon` 与二级入口名都靠名字找图标，写错就是一行落回通用图标；宿主单测用这两个集合核对清单。
// 图标本身（安卓是 Miuix 矢量图）留给 UI 层，名字集合要与 UI 层的映射表同步。

/** 清单 `icon` 可写的名字 */
export const PAGE_ICON_NAMES: Set<string> = new Set<string>([
  'Layers', 'Tune', 'Theme', 'Months', 'Notes', 'GridView', 'Tasks', 'Paste', 'Settings', 'Info', 'Backup',
]);

/** 有专属图标的二级入口名 */
export const SECTION_ICON_NAMES: Set<string> = new Set<string>([
  '码表', '拼音', '模糊音', '双拼', '混输', '英文',
  '默认状态', '字符与标点', '标点配对', '快捷输入', '临时拼音', '临时英文', '智能符号', '特殊输入', '短语匹配', '联想输入',
  '简繁转换', 'Emoji/OpenCC', '纠错与提示',
]);
