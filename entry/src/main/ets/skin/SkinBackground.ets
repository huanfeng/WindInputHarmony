// 键盘整体的背景（移植自安卓 skin/SkinBackground.kt）。
//
// 阶段 0 的目的只是收口：根视图只画这一个背景，将来的渐变 / 图片背景换这里的实现即可。
// 现在只有纯色。安卓的 toDrawable()（ColorDrawable）是平台部分，留给 UI 层：
// 拿 color（0xAARRGGBB）去设 ArkUI 的 backgroundColor 即可。
export class SkinBackground {
  readonly color: number;

  private constructor(color: number) {
    this.color = color;
  }

  /** 纯色背景（安卓 SkinBackground.Solid） */
  static solid(color: number): SkinBackground {
    return new SkinBackground(color);
  }
}
