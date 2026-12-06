// 键盘视图的模型（往下的状态）：服务改它，KeyboardView（键区）与 KeyboardPopupLayer（气泡覆盖层）重绘。
//
// 对应安卓 KeyboardView 被 Service 调用的那些属性与方法，全部继承自纯逻辑 KeyboardLogic
// （host 可测）；本文件只注入平台能力：计时器、振动、测字宽、日志。
// 两个组件共享同一个模型实例：气泡状态在模型里，覆盖层按两组件的相对位置平移后画。
import { hilog } from '@kit.PerformanceAnalysisKit';
import { KeyboardLogic, KeyboardPlatform, KeySoundKind } from './KeyboardLogic';
import { KeyVibrator } from './KeyVibrator';
import { Palette } from './Palette';
import { currentPalette } from './PaletteResolve';

const DOMAIN = 0x0057;

/** 测字宽用的离屏画布（竖排菜单按最长项定宽） */
let measureCtx: OffscreenCanvasRenderingContext2D | null = null;

function measureTextVp(text: string, sizeFp: number): number {
  if (measureCtx === null) {
    measureCtx = new OffscreenCanvas(4, 4).getContext('2d');
  }
  measureCtx.font = `${sizeFp}vp sans-serif`;
  return measureCtx.measureText(text).width;
}

class ArkKeyboardPlatform implements KeyboardPlatform {
  /** 键区在窗口里的位置（vp），竖排菜单日志换算成窗口坐标用 */
  originY: number = 0;

  now(): number {
    return Date.now();
  }

  setTimer(fn: () => void, delayMs: number): number {
    return setTimeout(fn, delayMs);
  }

  clearTimer(id: number): void {
    clearTimeout(id);
  }

  haptic(): void {
    KeyVibrator.tap();
  }

  /**
   * 按键音：鸿蒙没有安卓 AudioManager.playSoundEffect(FX_KEYPRESS_*) 那样的系统键音接口，
   * 暂不出声（平台差异，见 docs/parity.md）。
   */
  keySound(kind: KeySoundKind): void {
  }

  measureText(text: string, sizeFp: number): number {
    return measureTextVp(text, sizeFp);
  }

  /** 同安卓 WindMenu 日志：各项「标签@行中线 y」，y 换成窗口坐标（vp），e2e 据此按文字选项 */
  menuShown(labels: string[], centersY: number[]): void {
    const parts: string[] = [];
    for (let i = 0; i < labels.length; i++) {
      parts.push(`${labels[i]}@${Math.round(this.originY + centersY[i])}`);
    }
    hilog.info(DOMAIN, 'WindMenu', '%{public}s', parts.join('|'));
  }

  warn(msg: string): void {
    hilog.warn(DOMAIN, 'WindKeyboard', '%{public}s', msg);
  }
}

@Observed
export class KeyboardModel extends KeyboardLogic {
  /** 覆盖层画气泡时的平移：键区左上角在覆盖层里的位置（vp） */
  overlayDx: number = 0;
  overlayDy: number = 0;

  private kbX: number = 0;
  private kbY: number = 0;
  private ovX: number = 0;
  private ovY: number = 0;
  private ark: ArkKeyboardPlatform;

  constructor(palette: Palette = currentPalette()) {
    super(new ArkKeyboardPlatform(), palette);
    this.ark = this.platform as ArkKeyboardPlatform;
  }

  /** 键区组件的窗口位置与宽（KeyboardView 的 onAreaChange 调） */
  setKeyboardArea(x: number, y: number, width: number): void {
    this.kbX = x;
    this.kbY = y;
    this.ark.originY = y;
    this.updateOffsets();
    this.setWidth(width);
  }

  /** 覆盖层组件的窗口位置（KeyboardPopupLayer 的 onAreaChange 调） */
  setOverlayArea(x: number, y: number): void {
    this.ovX = x;
    this.ovY = y;
    this.updateOffsets();
    this.invalidate();
  }

  private updateOffsets(): void {
    this.overlayDx = this.kbX - this.ovX;
    this.overlayDy = this.kbY - this.ovY;
    // 气泡最高到覆盖层上沿（键区坐标）
    this.setOverlayTop(-this.overlayDy);
  }
}
