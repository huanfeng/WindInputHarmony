// 按键振动强度的纯换算（同安卓 keyboard/KeyHaptics.kt 的 amplitudeFor / durationFor 与常量）。
//
// 振动器本身（能力探测、VibrationEffect、标「触摸反馈」用途）属于 UI / 平台层，不在此移植；
// 鸿蒙侧用 @kit.SensorServiceKit 的 vibrator 时按下面的换算取幅度 / 时长。

export class KeyHaptics {
  static readonly DEFAULT_STRENGTH: number = 30;

  /** 与设置项 ui.android.haptic_strength 的 min 一致 */
  static readonly MIN_STRENGTH: number = 5;

  /** 能调幅时的单次脉冲时长（毫秒） */
  static readonly PULSE_MS: number = 12;

  /** 强度 5–100（百分比）夹取，同安卓 strength 属性的 setter */
  static coerceStrength(value: number): number {
    return Math.min(100, Math.max(KeyHaptics.MIN_STRENGTH, value));
  }

  /** 强度 → 幅度 1..255 */
  static amplitudeFor(strength: number): number {
    const s = Math.min(100, Math.max(1, strength));
    return Math.min(255, Math.max(1, Math.trunc(s * 255 / 100)));
  }

  /** 不能调幅时强度 → 时长：4ms（几乎只是一下颤）到 20ms */
  static durationFor(strength: number): number {
    const s = Math.min(100, Math.max(1, strength));
    return 4 + Math.trunc(s * 16 / 100);
  }
}
