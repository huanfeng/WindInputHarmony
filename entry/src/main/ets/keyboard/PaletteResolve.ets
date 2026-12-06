// 调色板的取用与深浅色选择（移植自安卓 keyboard/Palette.kt 的 companion）。
//
// 与 Palette.ets 分开：本文件要读 SkinRuntime.DEFAULT / active，而 SkinRuntime 的静态初始化要
// 构造 Palette——把两者放同一模块会形成加载环（安卓为此把 light/dark 做成取值函数）。
//
// 平台部分（读 Resources.getSystem().configuration.uiMode 判断系统是否深色）留给 UI 层：
// 调用方把 systemNight 当入参传入。安卓的取值次序（系统全局配置优先、未定义才退回 Service 自己的）
// 属于「systemNight 怎么来」，也在调用方。
import { Palette } from './Palette';
import { SkinRuntime } from '../skin/SkinRuntime';

let applied: Palette | null = null;

/** 内置浅色套的取值（与 SkinRuntime.DEFAULT.light 同一实例：Service 靠 !== 判断配色有没有变） */
export function paletteLight(): Palette {
  return SkinRuntime.DEFAULT.light;
}

export function paletteDark(): Palette {
  return SkinRuntime.DEFAULT.dark;
}

/** 当前生效的调色板：由 Service 在创建输入视图时设定，视图层只读 */
export function currentPalette(): Palette {
  return applied !== null ? applied : paletteLight();
}

/**
 * 按设置与系统深浅色算出该用哪套，不改 current。
 * mode 来自设置项 ui.android.theme：`light` / `dark` / 其它 = 跟随系统（systemNight 为准）。
 */
export function resolvePalette(mode: string, systemNight: boolean): Palette {
  if (mode === 'light') {
    return SkinRuntime.active.light;
  }
  if (mode === 'dark') {
    return SkinRuntime.active.dark;
  }
  return SkinRuntime.active.palette(systemNight);
}

/** 选一套设为当前 */
export function applyPalette(mode: string, systemNight: boolean): Palette {
  const p = resolvePalette(mode, systemNight);
  applied = p;
  return p;
}

/** 仅测试用：清掉已设定的当前调色板 */
export function resetAppliedPalette(): void {
  applied = null;
}
