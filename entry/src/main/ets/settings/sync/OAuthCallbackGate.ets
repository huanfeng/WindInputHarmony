// 官方同步授权回跳的门禁（移植自安卓 settings/OAuthCallbackActivity.kt 里的纯逻辑部分）。
//
// 门禁记着当前存活的同步页界面状态（register）和等回跳的那次应用内登录属于谁（arm）。
// 只有等回跳的会话仍是存活的那个时才转交，且只转交一次；界面状态重建或被回收后，遗留会话由新的界面状态清掉。
//
// 留给平台层的部分：接收回跳 Intent（安卓 OAuthCallbackActivity 的 onCreate / onNewIntent）、
// 把回跳地址交给核心（`login_callback`）、回到设置页。回跳地址带授权码，不写日志。
// 安卓的 @Synchronized 在这里不需要：ArkTS 单线程模型下方法天然串行（若放到多个 Worker 里共享，需要自己加锁）。

import { isOAuthCallback } from './SyncModel';

export enum Delivery {
  /** 转交给核心 */
  DELIVER,
  /** 有等回跳的登录，但发起它的界面状态已不在：不转交，回到设置页由新的界面状态收拾 */
  INTERRUPTED,
  /** 没有等回跳的登录：什么也不做 */
  IGNORE,
}

export class OAuthCallbackGate {
  private alive: number | null = null;
  private pending: number | null = null;

  /** 界面状态建立；返回有没有不属于它的遗留会话（已清掉，调用方要发 login_cancel 并提示） */
  register(owner: number): boolean {
    this.alive = owner;
    const stale = this.pending !== null && this.pending !== owner;
    if (stale) {
      this.pending = null;
    }
    return stale;
  }

  unregister(owner: number): void {
    if (this.alive === owner) {
      this.alive = null;
    }
  }

  /** `app` 方式的 `login_start` 回执已到，开始等回跳 */
  arm(owner: number): void {
    this.pending = owner;
  }

  /** 登录告一段落 */
  disarm(owner: number): void {
    if (this.pending === owner) {
      this.pending = null;
    }
  }

  /** 收到回跳：会话仍存活就转交并清掉（一次性） */
  take(): Delivery {
    if (this.pending === null) {
      return Delivery.IGNORE;
    }
    if (this.pending === this.alive) {
      this.pending = null;
      return Delivery.DELIVER;
    }
    return Delivery.INTERRUPTED;
  }
}

/** 回跳地址合格时门禁的判定（take 只在此时调用）；不是回跳返回 null，什么也不做 */
export function callbackDelivery(url: string | null, take: () => Delivery): Delivery | null {
  if (url === null || !isOAuthCallback(url)) {
    return null;
  }
  return take();
}

/** 进程内唯一的回跳门禁与界面状态编号 */
export class OAuthCallback {
  static readonly gate: OAuthCallbackGate = new OAuthCallbackGate();
  private static seq: number = 0;

  static nextOwner(): number {
    OAuthCallback.seq += 1;
    return OAuthCallback.seq;
  }
}
