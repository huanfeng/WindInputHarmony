// 「读取剪贴板」授权的文案与取舍（纯逻辑，host 可测）。
// 系统授权框只在用户主动点了才弹；拒绝过一次后系统不再弹，改走系统的权限设置半屏页。

export const CLIP_ACCESS_SECTION: string = '读取剪贴板';
export const CLIP_ACCESS_TITLE: string = '自动读取复制的内容';
export const CLIP_ACCESS_ON: string = '已允许，可在系统设置里收回';
export const CLIP_ACCESS_OFF: string = '未允许，只能在剪贴板面板里手动读入';
export const CLIP_ACCESS_DETAIL: string =
  '允许后，在其他应用里复制的内容会自动进入剪贴板历史，并用于粘贴建议；打开了「同步剪贴板」时也会发给你的其他设备。' +
    '系统不标明哪些内容是密码，复制的密码也会被读到。';

export function clipAccessSummary(granted: boolean): string {
  return granted ? CLIP_ACCESS_ON : CLIP_ACCESS_OFF;
}

/**
 * 授权框没有给出授权时，要不要接着打开系统的权限设置：只有系统这次没弹框（以前拒绝过）才需要；
 * 弹了而用户拒绝的，尊重这次选择，不再追问。
 */
export function shouldOpenSetting(granted: boolean, dialogShown: boolean): boolean {
  return !granted && !dialogShown;
}
