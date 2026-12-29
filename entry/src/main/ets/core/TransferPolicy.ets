// 互传的纯判定（移植自安卓 core/TransferPolicy.kt）：文案里的大小与剩余时间、通知点过之后的去留。
// 前台服务的起停状态机（FgTracker / serviceStep）不移植：鸿蒙没有前台服务。
import { javaStringHashCode } from '../service/SchemaSubtypes';

/** 通知上点了接受 / 拒绝之后通知怎么办 */
export enum NotifAfterOp {
  CANCEL,
  KEEP_WITH_REASON,
}

export class TransferPolicy {
  /** 成功、或失败但那份已不在待确认（过期、已处理）→ 撤；失败且仍待确认 → 留着并写上原因 */
  static afterNotificationOp(failed: boolean, stillAwaiting: boolean): NotifAfterOp {
    return failed && stillAwaiting ? NotifAfterOp.KEEP_WITH_REASON : NotifAfterOp.CANCEL;
  }

  /** 文件大小（与核心 transfer_size_text 一致）：B / KB 整数 / MB 一位 / GB 两位 */
  static sizeText(n: number): string {
    const k = 1024;
    if (n < k) {
      return `${n} B`;
    }
    if (n < k * k) {
      return `${(n / k).toFixed(0)} KB`;
    }
    if (n < k * k * k) {
      return `${(n / k / k).toFixed(1)} MB`;
    }
    return `${(n / k / k / k).toFixed(2)} GB`;
  }

  /** 进度百分比 0..100；总数未知为 0 */
  static percent(done: number, total: number): number {
    if (total <= 0) {
      return 0;
    }
    return Math.floor(Math.min(Math.max(done, 0), total) * 100 / total);
  }

  /** 待确认还剩多少整秒（向上取整，过了为 0） */
  static secondsLeft(expiresAtMs: number, now: number): number {
    return expiresAtMs <= now ? 0 : Math.ceil((expiresAtMs - now) / 1000);
  }

  /** 通知 id（32 位有符号）：同一份传输的待确认通知与「已收到」通知用不同的号 */
  static pendingNotificationId(id: string): number {
    return javaStringHashCode(id) ^ 0x5f3759df;
  }
}
