// 电脑形态（鸿蒙 PC / 二合一）工具栏的纯逻辑（host 上可测）：显示哪些格、每格写什么、放哪。
// 格的集合与配置同电脑版（wind_ui_types::ToolbarItem、ui.toolbar.items）。

/**
 * 本端支持的格，也是「留空 = 全部显示」时的顺序。电脑版另有 t2s（繁入简出，移动端核心没有这个开关）与
 * custom:*（自定义按钮），这里跳过。
 */
export const TOOLBAR_SUPPORTED: string[] = ['mode', 'punct', 'full_width', 's2t', 'soft_keyboard', 'settings'];

/** ui.toolbar.items → 要显示的格（按配置顺序）；`-` 前缀的不显示；一个都不剩回落成全部 */
export function toolbarItems(cfg: string[]): string[] {
  const out: string[] = [];
  for (const k of cfg) {
    if (!k.startsWith('-') && TOOLBAR_SUPPORTED.includes(k) && !out.includes(k)) {
      out.push(k);
    }
  }
  return out.length > 0 ? out : TOOLBAR_SUPPORTED.slice();
}

/** 工具栏要的输入状态（核心 InputStatus 的投影） */
export class ToolbarStatus {
  chineseMode: boolean = true;
  /** 按拉丁字母直出（英文方案 / 英文模式）：此时 chineseMode 可能仍为真，「有效中文」要两个一起看 */
  latinInput: boolean = false;
  iconLabel: string = '';
  fullWidth: boolean = false;
  chinesePunct: boolean = true;
  s2tEnabled: boolean = false;
}

/** 一格：key 回指点击动作；label 是格内文字（icon 非空时画图标）；active = 高亮 */
export class ToolbarCell {
  key: string;
  label: string;
  icon: string;
  active: boolean;

  constructor(key: string, label: string, icon: string, active: boolean) {
    this.key = key;
    this.label = label;
    this.icon = icon;
    this.active = active;
  }
}

/** 各格的显示：字与高亮同电脑版（简繁格关着显「简」、开着显「繁」高亮） */
export function toolbarCells(items: string[], st: ToolbarStatus, softKeyboardShown: boolean): ToolbarCell[] {
  const out: ToolbarCell[] = [];
  // 同电脑版：模式格「高亮表示有效中文」
  const chinese = st.chineseMode && !st.latinInput;
  for (const k of items) {
    if (k === 'mode') {
      const label = st.iconLabel.length > 0 ? st.iconLabel : (chinese ? '中' : '英');
      out.push(new ToolbarCell(k, label, '', chinese));
    } else if (k === 'punct') {
      const zh = chinese && st.chinesePunct;
      out.push(new ToolbarCell(k, zh ? '。，' : '.,', '', zh));
    } else if (k === 'full_width') {
      out.push(new ToolbarCell(k, st.fullWidth ? '全' : '半', '', st.fullWidth));
    } else if (k === 's2t') {
      out.push(new ToolbarCell(k, st.s2tEnabled ? '繁' : '简', '', st.s2tEnabled));
    } else if (k === 'soft_keyboard') {
      out.push(new ToolbarCell(k, '', 'keyboard', softKeyboardShown));
    } else if (k === 'settings') {
      out.push(new ToolbarCell(k, '', 'settings', false));
    }
  }
  return out;
}

/** 屏幕上的一点（px） */
export interface ToolbarPos {
  x: number;
  y: number;
}

/**
 * 拖到的位置，记成离可用区右下角的距离（vp）：同小艺贴右下角，换分辨率、缩放或格数变宽后仍挨着同一个角
 */
export interface ToolbarAnchor {
  right: number;
  bottom: number;
}

/**
 * 工具栏放哪（px）：默认（anchor 为 null）贴可用区右下角（同小艺：右缘贴屏、底边贴任务栏）；拖过就按离右下角
 * 的距离放。都钳在可用区内：不出屏、不压底部任务栏（bottomInset）
 */
export function toolbarPlace(anchor: ToolbarAnchor | null, w: number, h: number, screenW: number, screenH: number,
  bottomInset: number, density: number): ToolbarPos {
  const right = anchor === null ? 0 : anchor.right * density;
  const bottom = anchor === null ? 0 : anchor.bottom * density;
  return toolbarClamp({ x: screenW - w - right, y: screenH - bottomInset - h - bottom }, w, h, screenW, screenH,
    bottomInset);
}

/** 钳在可用区内（px） */
export function toolbarClamp(p: ToolbarPos, w: number, h: number, screenW: number, screenH: number,
  bottomInset: number): ToolbarPos {
  return {
    x: Math.round(Math.max(0, Math.min(p.x, screenW - w))),
    y: Math.round(Math.max(0, Math.min(p.y, screenH - bottomInset - h))),
  };
}

/** 屏上位置（px）→ 离可用区右下角的距离（vp） */
export function toolbarAnchorOf(p: ToolbarPos, w: number, h: number, screenW: number, screenH: number,
  bottomInset: number, density: number): ToolbarAnchor {
  const d = density > 0 ? density : 1;
  return {
    right: Math.round((screenW - w - p.x) / d),
    bottom: Math.round((screenH - bottomInset - h - p.y) / d),
  };
}
