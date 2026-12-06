// 按键振动的平台部分（移植自安卓 keyboard/KeyHaptics.kt 的 tap / init；强度换算在纯模块 KeyHaptics.ets）。
//
// 安卓按机器能力从细到粗三档：振动原语 PRIMITIVE_CLICK 按强度缩放 → 短脉冲调幅 → 只缩时长。
// 鸿蒙对应：
// 1. 支持预置效果 haptic.effect.soft（API 12+）：VibratePreset 带 intensity（0–100）= 强度百分比；
// 2. 否则 VibrateTime，时长按 KeyHaptics.durationFor 换算（与安卓「不能调幅」档同一公式）。
// 振动标明 usage = 'touch'（同安卓 USAGE_TOUCH）：系统据此套用「触摸振动」开关与勿扰规则。
// 需要权限 ohos.permission.VIBRATE（module.json5）。
import { vibrator } from '@kit.SensorServiceKit';
import { KeyHaptics } from './KeyHaptics';

const SOFT_EFFECT = 'haptic.effect.soft';

export class KeyVibrator {
  static enabled: boolean = true;

  private static _strength: number = KeyHaptics.DEFAULT_STRENGTH;
  /** 能力只探测一次，不在每次按键时跨进程问 */
  private static probed: boolean = false;
  private static hasPreset: boolean = false;

  /** 强度 5–100（百分比） */
  static get strength(): number {
    return KeyVibrator._strength;
  }

  static set strength(value: number) {
    KeyVibrator._strength = KeyHaptics.coerceStrength(value);
  }

  private static probe(): void {
    if (KeyVibrator.probed) {
      return;
    }
    KeyVibrator.probed = true;
    try {
      KeyVibrator.hasPreset = vibrator.isSupportEffectSync(SOFT_EFFECT);
    } catch (e) {
      KeyVibrator.hasPreset = false;
    }
  }

  /** 按键按下的一下 */
  static tap(): void {
    if (!KeyVibrator.enabled) {
      return;
    }
    KeyVibrator.probe();
    const attr: vibrator.VibrateAttribute = { usage: 'touch' };
    try {
      if (KeyVibrator.hasPreset) {
        const effect: vibrator.VibratePreset = {
          type: 'preset', effectId: SOFT_EFFECT, count: 1, intensity: KeyVibrator._strength,
        };
        vibrator.startVibration(effect, attr).catch((): void => {
        });
      } else {
        const effect: vibrator.VibrateTime = { type: 'time', duration: KeyHaptics.durationFor(KeyVibrator._strength) };
        vibrator.startVibration(effect, attr).catch((): void => {
        });
      }
    } catch (e) {
      // 没有振动器 / 没有权限：静默（安卓拿不到振动器时退到系统反馈，鸿蒙无对应兜底）
    }
  }
}
