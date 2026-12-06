// Kotlin Float（32 位）语义的两个小助手，供皮肤几何与告警文案对齐安卓。
//
// 安卓的几何值全是 Float：解析时 toFloat()、钳制与除 2 都在 32 位精度下进行，告警文案里的数
// 按 Float.toString 输出（整数值带 ".0"）。鸿蒙侧是 double，需要显式收窄、按同一规则格式化，
// 否则「geometry.key_height = 10.0 越界，已钳制为 40.0」会变成「10 … 40」。

/** 收窄到 32 位浮点（Kotlin Float 的取值） */
export function f32(x: number): number {
  return Math.fround(x);
}

/** Float.MAX_VALUE：钳制的「无上限」 */
export const FLOAT_MAX_VALUE: number = 3.4028234663852886e38;

/**
 * 同 Kotlin `Float.toString()`：取能还原回同一个 Float 的最短十进制；整数值补 ".0"。
 * 只覆盖皮肤告警会出现的范围（科学计数法不处理，Float.toString 在 1e7 以上才切换）。
 */
export function floatToString(v: number): string {
  const x = Math.fround(v);
  if (Number.isNaN(x)) {
    return 'NaN';
  }
  if (x === Infinity) {
    return 'Infinity';
  }
  if (x === -Infinity) {
    return '-Infinity';
  }
  if (Number.isInteger(x) && Math.abs(x) < 1e7) {
    return x.toFixed(1);
  }
  for (let p = 1; p <= 9; p++) {
    const s = x.toPrecision(p);
    if (Math.fround(Number(s)) === x) {
      return String(Number(s));
    }
  }
  return String(x);
}

/** 同 Kotlin `Double.toString()` 对「3.0」这类字面量的输出（仅用于整数值常量拼文案） */
export function doubleToString(v: number): string {
  return Number.isInteger(v) ? v.toFixed(1) : String(v);
}
