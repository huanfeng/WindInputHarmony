// 面板图标的名称表（移植自安卓 keyboard/PanelIcon.kt 中与绘制无关的数据）。
//
// 调用方只认枚举，具体长什么样由 IconSet 决定，所以换图标集或主题自定义都不动调用方。
// 留给 UI 层：PanelIcon 控件本身、GlyphPainter 的绘制、KeyIcons.kt 的功能键图标
// （后者是按比例手写的路径坐标，与绘制 API 纠缠，不单列数据）。

export enum Glyph {
  /** 返回（左箭头） */
  BACK = 'back',
  /** 快捷功能（田字格） */
  GRID = 'grid',
  /** 表情（笑脸） */
  EMOJI = 'emoji',
  /** 剪贴板 */
  CLIPBOARD = 'clipboard',
  /** 文本编辑（光标 I 形 + 方向） */
  TEXT_EDIT = 'text_edit',
  /** 设置（齿轮简化：圆 + 六向短齿） */
  SETTINGS = 'settings',
  /** 收起键盘（下箭头） */
  COLLAPSE = 'collapse',
  /** 展开候选（下三角） */
  EXPAND = 'expand',
  /** 关闭（叉） */
  CLOSE = 'close',
  /** 无痕（礼帽 + 眼镜） */
  INCOGNITO = 'incognito',
  /** 语音（话筒） */
  MIC = 'mic',
  /** 切换输入法（地球） */
  GLOBE = 'globe',
  /** 单手（手机 + 侧向箭头） */
  ONE_HAND = 'one_hand',
  /** 键盘（键盘轮廓）：键盘选择面板的入口 */
  KEYBOARD = 'keyboard',
  /** 置顶（实心图钉） */
  PIN = 'pin',
  /** 未置顶（空心图钉） */
  PIN_OUTLINE = 'pin_outline',
  /** 最近（钟） */
  CLOCK = 'clock',
  /** 方向键 */
  ARROW_UP = 'arrow_up',
  ARROW_DOWN = 'arrow_down',
  ARROW_LEFT = 'arrow_left',
  ARROW_RIGHT = 'arrow_right',
  /** 锁定（挂锁，锁梁合上） */
  LOCK = 'lock',
  /** 未锁定（挂锁，锁梁打开） */
  UNLOCK = 'unlock',
  /** 快捷输入（闪电）：计算、日期、金额大写、重复上屏都是「一键出结果」 */
  QUICK_INPUT = 'quick_input',
}

/** 全部图标，顺序同安卓枚举声明（Glyph.values()） */
export const ALL_GLYPHS: Glyph[] = [
  Glyph.BACK, Glyph.GRID, Glyph.EMOJI, Glyph.CLIPBOARD, Glyph.TEXT_EDIT, Glyph.SETTINGS,
  Glyph.COLLAPSE, Glyph.EXPAND, Glyph.CLOSE, Glyph.INCOGNITO, Glyph.MIC, Glyph.GLOBE,
  Glyph.ONE_HAND, Glyph.KEYBOARD, Glyph.PIN, Glyph.PIN_OUTLINE, Glyph.CLOCK, Glyph.ARROW_UP,
  Glyph.ARROW_DOWN, Glyph.ARROW_LEFT, Glyph.ARROW_RIGHT, Glyph.LOCK, Glyph.UNLOCK, Glyph.QUICK_INPUT,
];

/** 语义名，也是图标文件名（TEXT_EDIT → icons/text_edit.svg）= 安卓 name.lowercase()；枚举值直接取这个名字 */
export function glyphIconName(g: Glyph): string {
  return g as string;
}

/** 描边之外再填充（「已置顶」的实心图钉）。其余图标一律只描边 */
export function glyphFilled(g: Glyph): boolean {
  return g === Glyph.PIN;
}

/** 读屏念的说法（也让 uiautomator 能按描述找到它们）；LOCK / UNLOCK 安卓没有登记，返回 null */
export function glyphLabel(g: Glyph): string | null {
  switch (g) {
    case Glyph.BACK: return '返回';
    case Glyph.GRID: return '快捷功能';
    case Glyph.EMOJI: return '表情';
    case Glyph.CLIPBOARD: return '剪贴板';
    case Glyph.TEXT_EDIT: return '文本编辑';
    case Glyph.SETTINGS: return '设置';
    case Glyph.COLLAPSE: return '收起键盘';
    case Glyph.EXPAND: return '展开候选';
    case Glyph.CLOSE: return '关闭';
    case Glyph.INCOGNITO: return '无痕';
    case Glyph.MIC: return '语音输入';
    case Glyph.GLOBE: return '切换输入法';
    case Glyph.ONE_HAND: return '单手';
    case Glyph.KEYBOARD: return '键盘';
    case Glyph.PIN: return '取消置顶';
    case Glyph.PIN_OUTLINE: return '置顶';
    case Glyph.CLOCK: return '最近';
    case Glyph.ARROW_UP: return '上';
    case Glyph.ARROW_DOWN: return '下';
    case Glyph.ARROW_LEFT: return '左';
    case Glyph.ARROW_RIGHT: return '右';
    case Glyph.QUICK_INPUT: return '快捷输入';
    default: return null;
  }
}
