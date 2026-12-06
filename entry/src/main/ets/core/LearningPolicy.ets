// 这个输入框里要不要暂停学习（无痕）（同安卓 core/LearningPolicy.kt 的 suspendsLearning）。
//
// - 应用明确要求：安卓 IME_FLAG_NO_PERSONALIZED_LEARNING（浏览器无痕窗口、部分聊天的私密输入框）。
// - 密码类输入框：文本密码框本来就直输、不经引擎，但数字密码框（支付密码、锁屏 PIN）
//   走的是数字层，按键可能经过引擎——一律暂停，不赌哪条路不记东西。
//
// 安卓按 inputType 的 class / variation 位判密码类（文本 / 可见 / 网页密码、数字密码）；
// 鸿蒙没有同样的位掩码，由 UI 层按平台的输入类型枚举（如 NUMBER_PASSWORD / VISIBLE_PASSWORD…）
// 判好后以布尔传入，这里的判据（二者任一为真即暂停）不变。

/**
 * @param noPersonalizedLearning 应用要求不做个性化学习
 * @param isPasswordField 密码类输入框（文本密码 / 可见密码 / 网页密码 / 数字密码）
 */
export function suspendsLearning(noPersonalizedLearning: boolean, isPasswordField: boolean): boolean {
  return noPersonalizedLearning || isPasswordField;
}
