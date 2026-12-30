// 移植自安卓 app/src/test/.../settings/PrivacyPolicyTest.kt
// 隐私政策里写的事实要与清单一致：改了权限却忘了改政策，这里失败
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { PRIVACY_POLICY } from '../../../entry/src/main/ets/settings/PrivacySection';

describe('PrivacyPolicy', () => {
  // 安卓读 AndroidManifest.xml，这里读 module.json5
  it('manifestRequestsOnlyDeclaredPermissions', () => {
    const text = readFileSync(join(__dirname, '../../../entry/src/main/module.json5'), 'utf8');
    const names = [...text.matchAll(/"ohos\.permission\.(\w+)"/g)].map((m) => m[1]);
    expect(names).toEqual(['VIBRATE', 'INTERNET', 'GET_NETWORK_INFO', 'READ_PASTEBOARD']);
    const uses = PRIVACY_POLICY.find((s) => s.title === '权限用途')!.body;
    for (const t of ['振动', '网络：', '网络状态：', '读取剪贴板']) {
      expect(uses).toContain(t);
    }
  });

  it('noAndroidOnlyWording', () => {
    const all = PRIVACY_POLICY.map((s) => s.body).join('\n');
    for (const t of ['logcat', 'Google 备份', '安卓']) {
      expect(all).not.toContain(t);
    }
  });

  it('policyCoversRequiredTopics', () => {
    const titles = PRIVACY_POLICY.map((s) => s.title);
    for (const t of ['联网', '启用时的系统提示', '数据只存本地', '权限用途', '删除数据']) {
      expect(titles, `隐私政策缺「${t}」`).toContain(t);
    }
  });
});
