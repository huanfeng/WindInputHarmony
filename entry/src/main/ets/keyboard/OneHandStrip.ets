// 单手模式让出来的那一条的纯逻辑部分（同安卓 keyboard/OneHandStrip.kt 的 companion）。
//
// 按钮视图（换边 / 退出单手，LinearLayout + 键帽底色）属于 UI 层，不在此移植。

export class OneHandStrip {
  /** 让出一侧占屏宽的比例：再窄按钮点不准，再宽键盘就不够「单手」了 */
  static readonly WIDTH_FRACTION: number = 0.18;

  static readonly OFF: string = 'off';
  static readonly LEFT: string = 'left';
  static readonly RIGHT: string = 'right';

  /** 快捷面板开关：关着时打开到上次的那一侧（没用过 = 右手），开着时关掉 */
  static toggled(current: string, lastSide: string): string {
    if (current === OneHandStrip.LEFT || current === OneHandStrip.RIGHT) {
      return OneHandStrip.OFF;
    }
    return lastSide === OneHandStrip.LEFT ? OneHandStrip.LEFT : OneHandStrip.RIGHT;
  }

  static otherSide(current: string): string {
    return current === OneHandStrip.LEFT ? OneHandStrip.RIGHT : OneHandStrip.LEFT;
  }
}
