// 电脑形态候选窗的模型（键盘页在候选窗状态下只画它）：当前帧的 PixelMap 与尺寸（px）。
import { image } from '@kit.ImageKit';

export const DESKTOP_CANDIDATE_KEY = 'windDesktopCandidate';

@Observed
export class DesktopCandidateModel {
  pixelMap: image.PixelMap | undefined = undefined;
  widthPx: number = 0;
  heightPx: number = 0;
  /** 键盘页已加载（之后才能用画布量字，见 HostCanvas） */
  uiReady: boolean = false;
  /** 面板处于候选窗状态：键盘页只贴这张位图 */
  active: boolean = false;
}
