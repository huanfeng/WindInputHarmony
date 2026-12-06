// 电脑形态候选窗的模型（键盘页在候选窗状态下只画它）：当前帧的 PixelMap 与尺寸（px）。
import { image } from '@kit.ImageKit';

export const DESKTOP_CANDIDATE_KEY = 'windDesktopCandidate';

/** 右键菜单的一项（核心 candidateMenu 的投影） */
export class DesktopMenuItem {
  label: string;
  action: string;
  enabled: boolean;

  constructor(label: string, action: string, enabled: boolean) {
    this.label = label;
    this.action = action;
    this.enabled = enabled;
  }
}

@Observed
export class DesktopCandidateModel {
  pixelMap: image.PixelMap | undefined = undefined;
  widthPx: number = 0;
  heightPx: number = 0;
  /** 键盘页已加载（之后才能用画布量字，见 HostCanvas） */
  uiReady: boolean = false;
  /** 面板处于候选窗状态：键盘页只贴这张位图 */
  active: boolean = false;
  /** 右键菜单的项；空 = 菜单没开 */
  menuItems: DesktopMenuItem[] = [];
  /** 深色（跟候选窗同一个深浅） */
  menuDark: boolean = false;
  /** 位图与菜单在面板里的左上角（px）：菜单开着时面板扩成两者的并集 */
  bitmapX: number = 0;
  bitmapY: number = 0;
  menuX: number = 0;
  menuY: number = 0;
}
