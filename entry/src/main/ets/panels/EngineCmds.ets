// 面板往上报的引擎命令（安卓 core/EngineCmd 的几个无参命令；kind 编码见 libwind_harmony 的 EngineCommand 注释）。
import type { EngineCommand } from 'libwind_harmony.so';

export class EngineCmds {
  /** 切英文（英文直输） */
  static english(): EngineCommand {
    const c: EngineCommand = { kind: 0, index: 0, id: '' };
    return c;
  }

  /** 中英标点开关 */
  static togglePunct(): EngineCommand {
    const c: EngineCommand = { kind: 2, index: 0, id: '' };
    return c;
  }

  /** 全 / 半角开关 */
  static toggleWidth(): EngineCommand {
    const c: EngineCommand = { kind: 3, index: 0, id: '' };
    return c;
  }

  /** 简入繁出开关 */
  static toggleS2t(): EngineCommand {
    const c: EngineCommand = { kind: 4, index: 0, id: '' };
    return c;
  }
}
