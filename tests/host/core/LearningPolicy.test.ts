// 移植自安卓 app/src/test/.../core/LearningPolicyTest.kt（用例一一对应）
// 安卓按 InputType 的 class / variation 位与 IME_FLAG_NO_PERSONALIZED_LEARNING 判定；
// 这里入参已换成「应用要求不学习」「是否密码类输入框」两个布尔（平台输入类型 → 布尔在 UI 层换算），
// 各用例的场景与期望不变。
import { describe, expect, it } from 'vitest';
import { suspendsLearning } from '../../../entry/src/main/ets/core/LearningPolicy';

describe('LearningPolicy', () => {
  it('appRequestSuspendsEvenInPlainText', () => {
    expect(suspendsLearning(true, false)).toBe(true);
  });

  it('passwordFieldsSuspend', () => {
    // 文本密码 / 可见密码 / 网页密码 / 数字密码：UI 层都归为 isPasswordField = true
    for (const kind of ['TEXT_PASSWORD', 'TEXT_VISIBLE_PASSWORD', 'TEXT_WEB_PASSWORD', 'NUMBER_PASSWORD']) {
      expect(suspendsLearning(false, true), `变体 ${kind}`).toBe(true);
    }
  });

  /** 普通框必须是 false：开关不落盘，靠每个框显式复位 */
  it('ordinaryFieldsLearn', () => {
    expect(suspendsLearning(false, false)).toBe(false);   // 文本框
    expect(suspendsLearning(false, false)).toBe(false);   // URI 文本框
    expect(suspendsLearning(false, false)).toBe(false);   // 数字框
    expect(suspendsLearning(false, false)).toBe(false);   // 无类型
  });
});
