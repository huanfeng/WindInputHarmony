// 输入法进程里的数据同步句柄与 `sync.*` RPC（纯逻辑，host 上用假句柄测试）。
// 对应安卓 core/SyncHub.kt 的「句柄单例 + 键盘弹出时 syncIfDue」，以及设置页 SyncSection.kt 里对句柄的直接调用：
// 安卓设置页与输入法同进程，直接拿 SyncHub.get() 调；鸿蒙的核心与同步数据都在输入法进程（设置 App 不持核心，
// 见 docs/ipc.md），设置页经 RpcSyncClient 发 `sync.<op>`，在这里落到唯一的句柄上。
//
// 平台部分（构造绑定层 WindSync、取系统设备名、判断设置文件是否存在）由 RpcServer 注入 obtain / settingsExists。
// - 句柄与核心同生命周期、进程内唯一：第一次用到时建（等核心就绪），之后复用；
// - `command` 走绑定层的 commandAsync（工作线程里等回执，最长 60 秒）：输入法进程的 JS 线程同时在处理按键；
// - 回执可能含密钥（export_key / export_link），这里不记日志。

import { ERR_BAD_ARGS, ERR_FAILED, ERR_NO_METHOD, ERR_UNAVAILABLE, RpcError } from './RpcProtocol';
import { shouldSkipSyncKick, SyncKickGate } from '../settings/sync/SyncHub';
import { intervalSecs } from '../settings/sync/SyncModel';

/** 绑定层 WindSync 用到的部分（index.d.ts）；测试里用假实现 */
export interface SyncHandleLike {
  getSettings(): string;
  setSettings(json: string): string;
  status(): string;
  commandAsync(op: string, argsJson: string): Promise<string>;
  syncIfDue(minIntervalSecs: number): boolean;
  shutdown(): void;
}

export const SYNC_OP_GET_SETTINGS: string = 'getSettings';
export const SYNC_OP_SET_SETTINGS: string = 'setSettings';
export const SYNC_OP_STATUS: string = 'status';
export const SYNC_OP_COMMAND: string = 'command';
export const SYNC_OP_SYNC_IF_DUE: string = 'syncIfDue';

function argStr(args: Object[], i: number): string {
  const v = args[i];
  if (typeof v !== 'string') {
    throw new RpcError(ERR_BAD_ARGS, '第 ' + (i + 1) + ' 个参数应为字符串');
  }
  return v as string;
}

function argNum(args: Object[], i: number): number {
  const v = args[i];
  if (typeof v !== 'number') {
    throw new RpcError(ERR_BAD_ARGS, '第 ' + (i + 1) + ' 个参数应为数字');
  }
  return v as number;
}

/** 句柄抛的 Error 是核心给的中文原因（可直接展示），原样带回；RpcError 不再包一层 */
function asRpcError(e: Object): RpcError {
  if (e instanceof RpcError) {
    return e as RpcError;
  }
  const m = (e as Error).message;
  return new RpcError(ERR_FAILED, m !== undefined && m.length > 0 ? m : String(e));
}

/**
 * 输入法进程里唯一的同步句柄持有者。
 * obtain：等核心就绪后建句柄（同一时刻只建一次由本类保证）；核心起不来时 reject（not_ready 等原样带回）。
 */
export class SyncRpcHost {
  private handle: SyncHandleLike | null = null;
  private creating: Promise<SyncHandleLike> | null = null;
  private obtainFn: () => Promise<SyncHandleLike>;
  private gate: SyncKickGate = new SyncKickGate();
  private stopped: boolean = false;

  constructor(obtain: () => Promise<SyncHandleLike>) {
    this.obtainFn = obtain;
  }

  get hasHandle(): boolean {
    return this.handle !== null;
  }

  /** 已建好的句柄；还没用到过为 null */
  current(): SyncHandleLike | null {
    return this.handle;
  }

  /** 取句柄：没有就建（并发的调用共用一次） */
  get(): Promise<SyncHandleLike> {
    if (this.stopped) {
      return Promise.reject(new RpcError(ERR_UNAVAILABLE, '输入法正在退出，同步不可用'));
    }
    const h = this.handle;
    if (h !== null) {
      return Promise.resolve(h);
    }
    if (this.creating === null) {
      this.creating = this.obtainFn().then((made: SyncHandleLike): SyncHandleLike => {
        this.handle = made;
        return made;
      }).finally((): void => {
        this.creating = null;
      });
    }
    return this.creating;
  }

  /** `sync.<op>` 的分派：参数为位置参数数组（同 RpcSyncClient），结果交给 RPC 层转 JSON */
  call(op: string, args: Object[]): Promise<Object | null> {
    let run: (h: SyncHandleLike) => Object | Promise<Object>;
    try {
      run = this.op(op, args);
    } catch (e) {
      return Promise.reject(asRpcError(e as Object));
    }
    return this.get().then((h: SyncHandleLike): Object | Promise<Object> => run(h))
      .catch((e: Object): Promise<Object | null> => Promise.reject(asRpcError(e)));
  }

  /** 先校验参数（不合法时不建句柄），返回在句柄上要做的事 */
  private op(op: string, args: Object[]): (h: SyncHandleLike) => Object | Promise<Object> {
    switch (op) {
      case SYNC_OP_GET_SETTINGS:
        return (h: SyncHandleLike): Object => h.getSettings();
      case SYNC_OP_SET_SETTINGS: {
        const json = argStr(args, 0);
        return (h: SyncHandleLike): Object => h.setSettings(json);
      }
      case SYNC_OP_STATUS:
        return (h: SyncHandleLike): Object => h.status();
      case SYNC_OP_COMMAND: {
        const name = argStr(args, 0);
        const argsJson = argStr(args, 1);
        return (h: SyncHandleLike): Promise<Object> => h.commandAsync(name, argsJson)
          .then((reply: string): Object => reply);
      }
      case SYNC_OP_SYNC_IF_DUE: {
        const secs = argNum(args, 0);
        return (h: SyncHandleLike): Object => h.syncIfDue(secs);
      }
      default:
        throw new RpcError(ERR_NO_METHOD, '没有这个同步方法：' + op);
    }
  }

  /**
   * 键盘弹出时调（安卓 SyncHub.syncIfDue）：距上次满同步间隔就起一轮。不阻塞调用方，失败不影响输入。
   * 从没进过同步设置页（没有句柄、也没有设置文件）时零开销返回；上一次还没结束时略过。
   * 返回本次的结果（测试用）：null = 略过。
   */
  kick(settingsExists: () => boolean): Promise<boolean | null> {
    if (this.stopped || shouldSkipSyncKick(this.handle !== null, this.handle === null && settingsExists())) {
      return Promise.resolve(null);
    }
    if (!this.gate.tryAcquire()) {
      return Promise.resolve(null);
    }
    // 核心可能还在构造：取句柄会等它，所以整个是异步的
    return this.get()
      .then((h: SyncHandleLike): boolean => h.syncIfDue(intervalSecs(h.getSettings())))
      .catch((): null => null)
      .finally((): void => this.gate.release());
  }

  /** 输入法进程退出：停同步线程（幂等），之后的调用回「不可用」 */
  shutdown(): void {
    this.stopped = true;
    const h = this.handle;
    this.handle = null;
    if (h !== null) {
      try {
        h.shutdown();
      } catch (e) {
        // 退出路径上不抛
      }
    }
  }
}
