// 日志级别（设置项 `debug.log_level`）→ Rust 日志过滤串（同安卓 core/LogLevel.kt）。
//
// 核心的调试日志里有用户文字（自造词原文、上屏内容），所以出厂是 `warn`
// （安卓出厂 config.toml 有意与电脑版的 `info` 不同）。
//
// 核心构造前就要定日志级别，这时拿不到核心的配置快照，只能自己读两层文件：核心用户层
// （设置页写的）优先、出厂层兜底，都没有或值不认识就用 FALLBACK。
// 日志订阅器整个进程只装一次，改了设置要等输入法进程重启才生效。
//
// 读盘（安卓的 read(engineConfig, dataDir)，经 UserConfig 读两个 config.toml）依赖文件系统与
// TOML 绑定，留给调用方：读到两层的 debug.log_level 字符串后交给 resolve。

/** 与设置清单 `debug.log_level` 的选项一致 */
const LEVELS: string[] = ['off', 'error', 'warn', 'info', 'debug', 'trace'];

export class LogLevel {
  static readonly FALLBACK: string = 'warn';

  static readonly KEY: string = 'debug.log_level';

  /** 用户层优先、出厂层兜底；认不出的值（手改写错）不采用 */
  static resolve(user: string | null, factory: string | null): string {
    if (user !== null && LEVELS.indexOf(user) >= 0) {
      return user;
    }
    if (factory !== null && LEVELS.indexOf(factory) >= 0) {
      return factory;
    }
    return LogLevel.FALLBACK;
  }

  /** 调试 / 跟踪级别：此时 K 侧也记带文字的逐键日志 */
  static verbose(level: string): boolean {
    return level === 'debug' || level === 'trace';
  }
}
