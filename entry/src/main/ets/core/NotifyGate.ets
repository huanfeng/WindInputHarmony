// 「收到文件」通知能不能发（移植自安卓 core/NotifyGate.kt 的纯判定）。
// 不能发时调用方静默降级（键盘提示），设置页的文件互传卡据此显示「通知已关闭」与「去开启」。
//
// 与安卓的差异：安卓分「运行时授权（13 起）」与「应用通知总开关」两项、按系统版本判断；鸿蒙只有一项
// （系统的「是否允许通知」），任何版本都要用户授权，所以这里没有 sdk 与 permissionGranted 两个参数。

export class NotifyGate {
  /** 通知渠道被用户关掉时的级别（系统 SlotLevel.LEVEL_NONE） */
  static readonly LEVEL_NONE: number = 0;

  /**
   * @param enabled 系统允许本应用发通知
   * @param slotLevel 渠道当前级别；渠道还没建（null）按可用算，建出来才有用户设置
   */
  static allowed(enabled: boolean, slotLevel: number | null = null): boolean {
    if (!enabled) {
      return false;
    }
    return slotLevel === null || slotLevel !== NotifyGate.LEVEL_NONE;
  }

  /** 开启文件互传时要不要弹授权框：还没授权才弹 */
  static shouldAskPermission(enabled: boolean): boolean {
    return !enabled;
  }
}
