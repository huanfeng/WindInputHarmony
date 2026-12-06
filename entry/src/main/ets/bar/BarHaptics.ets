// 条区触感钩子：振动器属于平台层，由服务在创建输入视图时把实现挂进来（换算见 keyboard/KeyHaptics）。
// 视图只调这两个，没挂时是空操作。
export class BarHaptics {
  /** 按下的一下（安卓 KeyHaptics.tap） */
  static tap: () => void = (): void => {
  };

  /** 长按触发（安卓 HapticFeedbackConstants.LONG_PRESS） */
  static longPress: () => void = (): void => {
  };
}
