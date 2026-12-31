// 首次使用的隐私提示：文案与取舍（纯逻辑，host 可测）。界面见 pages/PrivacyConsentPage，存取见 settings/ui/ConsentGate。
// 同意之前不加载设置页与分享页、不连输入法进程、不申请权限。
import { SyncForm } from './sync/SyncModel';

/** 隐私政策有实质变化（新增收集项、改变用途）时加一，已同意过旧版的会再提示一次 */
export const CONSENT_VERSION: number = 1;

export const CONSENT_TITLE: string = '欢迎使用清风输入法';
export const CONSENT_LEAD: string = '使用前，请阅读并同意';
export const CONSENT_POLICY: string = '《隐私政策》';
export const CONSENT_POINTS: string[] = [
  '你输入的内容、个人词库与统计只保存在本机，没有云输入、广告或统计上报。',
  '「数据同步」与「设备互联」默认关闭，你启用后才联网。使用官方同步时，会处理你的登录账号与已授权设备信息，同步内容先在本机加密再上传。',
  '剪贴板、通知等权限只在用到对应功能时申请，不允许也不影响打字。',
];
export const CONSENT_AGREE: string = '同意';
export const CONSENT_DECLINE: string = '不同意并退出';

export const REVOKE_TITLE: string = '撤回同意';
export const REVOKE_SUMMARY: string = '同时关闭数据同步与设备互联';
export const REVOKE_TEXT: string = '撤回后，数据同步与设备互联会关闭，再次使用设置需要重新同意隐私政策。本机的设置与词库不受影响。';
export const REVOKE_FAILED_TITLE: string = '没能关闭同步与互联';
export const REVOKE_FAILED_TEXT: string = '清风不是当前输入法，或输入法没有响应。如果启用过数据同步或设备互联，请先切换到清风再撤回，否则它们在你下次使用清风时仍会联网。';
export const REVOKE_ANYWAY: string = '仍然撤回';

/** 只有明确同意过现行版本才算 */
export function consentValid(agreedVersion: number): boolean {
  return agreedVersion >= CONSENT_VERSION;
}

/** 开发调试页不拦（只供自动化测试直接打开） */
export function needsConsent(page: string, agreedVersion: number): boolean {
  return !page.startsWith('pages/dev/') && !consentValid(agreedVersion);
}

/** 撤回同意时要写回的同步设置；本来就都关着返回 null */
export function offlineForm(saved: SyncForm): SyncForm | null {
  if (!saved.enabled && !saved.clip.enabled) {
    return null;
  }
  return saved.copy({ enabled: false, clip: saved.clip.copy({ enabled: false }) });
}
