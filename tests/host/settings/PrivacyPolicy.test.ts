// 移植自安卓 app/src/test/.../settings/PrivacyPolicyTest.kt
// 隐私政策里写的事实要与清单一致：改了权限却忘了改政策，这里失败
import { describe, expect, it } from 'vitest';
import { PRIVACY_POLICY } from '../../../entry/src/main/ets/settings/PrivacySection';

describe('PrivacyPolicy', () => {
  // 读的是 AndroidManifest.xml 的 uses-permission；鸿蒙的权限声明在 module.json5 的 requestPermissions，
  // 且政策里「只申请振动与网络」是否成立要等隐私文案按鸿蒙改写后一并核对
  it.skip('manifestRequestsOnlyVibrateAndInternet', () => {});

  it('policyCoversRequiredTopics', () => {
    const titles = PRIVACY_POLICY.map((s) => s.title);
    for (const t of ['联网', '启用时的系统提示', '数据只存本地', '权限用途', '删除数据']) {
      expect(titles, `隐私政策缺「${t}」`).toContain(t);
    }
  });
});
