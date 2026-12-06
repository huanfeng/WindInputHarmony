// 代码画的区块（皮肤、键位、数字键盘符号）共用的小工具：等设置会话把输入法进程连上、配置读完。
// 安卓无对应：安卓设置页与服务同进程，进页面就能读文件；这里要先连输入法进程才有 RPC 可用。
import { SettingsSession } from './SettingsSession';

export function sleepMs(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void): void => {
    setTimeout(resolve, ms);
  });
}

/** 等到会话 loaded（设置页进入时 connect 一次）；超时返回 false，区块留着「正在连接」提示 */
export async function waitLoaded(timeoutMs: number = 40000): Promise<boolean> {
  const s = SettingsSession.get();
  const t0 = Date.now();
  while (!s.state.loaded) {
    if (Date.now() - t0 > timeoutMs) {
      return false;
    }
    await sleepMs(150);
  }
  return true;
}
