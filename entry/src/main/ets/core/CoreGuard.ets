// 核心调用的兜底（同安卓 core/CoreGuard.kt）：Rust 侧 panic 经绑定层变成 ArkTS 的异常，
// 没人接的话一路抛到主线程，整个输入法进程崩溃、键盘当场消失。
//
// 兜住是有意义的：核心里取锁普遍「中毒也照常取出」，一次 panic 后核心还能接着用。
// 这里把那一下当作「核心没处理」（按键直接交给宿主上屏），记日志，**首次**出错时提示用户一次
// （之后每次照记日志、不再打扰）。
//
// 安卓只兜 Exception、不兜 Error（内存不足等，那不是「核心这一下出错」能糊过去的）。
// ArkTS 没有这个区分，用 CoreFatalError 标记「不兜」的那一类，照常抛出。
// 不依赖平台（日志与提示由调用方注入），host 单测直接跑。

/** 对应 JVM 的 Error：CoreGuard 不吞，原样抛出 */
export class CoreFatalError extends Error {
}

export class CoreGuard {
  private onFailure: (what: string, error: Error, firstTime: boolean) => void;
  private failed: boolean = false;

  constructor(onFailure: (what: string, error: Error, firstTime: boolean) => void) {
    this.onFailure = onFailure;
  }

  /** 执行 block；抛异常则回调 onFailure 并返回 fallback */
  run<T>(what: string, fallback: T, block: () => T): T {
    try {
      return block();
    } catch (e) {
      const err = e as Error;
      if (err instanceof CoreFatalError) {
        throw err;
      }
      const first = !this.failed;
      this.failed = true;
      this.onFailure(what, err, first);
      return fallback;
    }
  }
}
