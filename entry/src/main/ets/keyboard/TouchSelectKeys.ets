// 「有候选时，触屏逗号 / 句号选候选」设置（ui.android.touch_select_keys）→ 核心的触屏按键绑定文本
// （安卓 keyboard/TouchSelectKeys.kt 同名对应，用例一一对应）。
//
// 设置是几档预设，核心收的是通用的「键=动作」绑定（wind-mobile 的 touch_bindings），预设只在这一处翻译。
// 以后键位自定义支持改「点按」，直接产出同样的绑定文本即可，核心不用动。

export const TOUCH_SELECT_KEY: string = 'ui.android.touch_select_keys';
export const TOUCH_SELECT_OFF: string = 'off';

/** 预设 → 绑定文本；认不出的值当「关」 */
export function touchSelectBindings(preset: string | null): string {
  switch (preset) {
    case 'comma':
      return ',=select:2';
    case 'period':
      return '.=select:2';
    case 'comma_period':
      return ',=select:2 .=select:3';
    default:
      return '';
  }
}
