// 条区 / 提示卡的文字辅助（纯逻辑，量宽靠传入的函数）。

/**
 * 编码行：长编码保留末尾（正在打的那几码），超宽时前面换成「…」
 * （安卓 TextView.ellipsize = START）。按码点截，不把代理对劈开。
 */
export function truncateStart(text: string, maxWidth: number, measure: (s: string) => number): string {
  if (text.length === 0 || measure(text) <= maxWidth) {
    return text;
  }
  const cps: string[] = Array.from(text);
  const ell = '…';
  // 逐个丢掉开头的码点，直到「…」+ 余下的放得进去；最差只剩「…」
  for (let i = 1; i < cps.length; i++) {
    const s = ell + cps.slice(i).join('');
    if (measure(s) <= maxWidth) {
      return s;
    }
  }
  return ell;
}

/**
 * 编码字号：基准 16；行高由设备字体决定，字体比 Roboto 高时固定 16 会把 g/j/p/q/y 的下伸裁掉，
 * 按字体 ascent+descent 收字号，让整行字形落在行内、上下各留 1。
 * lineEm = (descent - ascent) / 字号（ascent 取负值，即字体实测行高与字号之比）。
 */
export function preeditFontSize(lineEm: number, barPreeditDp: number): number {
  if (!(lineEm > 0)) {
    return 16;
  }
  const fit = (barPreeditDp - 2) / lineEm;
  return fit < 16 ? fit : 16;
}

/** 字根字体（私用区）：BMP 的 E000–F8FF 与补充私用区 A/B */
export function isPua(cp: number): boolean {
  return (cp >= 0xE000 && cp <= 0xF8FF) || (cp >= 0xF0000 && cp <= 0x10FFFD);
}

export class FontRun {
  readonly text: string;
  readonly pua: boolean;

  constructor(text: string, pua: boolean) {
    this.text = text;
    this.pua = pua;
  }
}

/** 把文字按「是否私用区字符」切成连续的段：只给私用区那段套字根字体，其余用系统字体 */
export function splitPua(text: string): FontRun[] {
  const out: FontRun[] = [];
  let cur = '';
  let curPua = false;
  for (const ch of Array.from(text)) {
    const cp = ch.codePointAt(0) as number;
    const p = isPua(cp);
    if (cur.length > 0 && p !== curPua) {
      out.push(new FontRun(cur, curPua));
      cur = '';
    }
    curPua = p;
    cur += ch;
  }
  if (cur.length > 0) {
    out.push(new FontRun(cur, curPua));
  }
  return out;
}

/** 0xAARRGGBB（无符号）→ Canvas 的 rgba() 颜色串；alphaMul 再乘一道透明度（图标按下态的 140/255） */
export function argbToCss(color: number, alphaMul: number = 1): string {
  const a = ((color >>> 24) & 0xFF) / 255 * alphaMul;
  const r = (color >>> 16) & 0xFF;
  const g = (color >>> 8) & 0xFF;
  const b = color & 0xFF;
  return `rgba(${r},${g},${b},${Math.round(a * 1000) / 1000})`;
}
