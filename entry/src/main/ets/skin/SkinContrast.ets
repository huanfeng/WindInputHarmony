// 皮肤配色的可读性检查（移植自安卓 skin/SkinContrast.kt，纯函数）。
// 只给警告，不阻塞加载：用户可能就是喜欢低对比。比值按 WCAG 相对亮度；半透明前景先按背景合成。
import { Palette } from '../keyboard/Palette';
import { doubleToString } from './KotlinFloat';

/** 文字与底色低于它就警告 */
export const MIN_CONTRAST_RATIO: number = 3.0;

/** 前景（含透明度）压在不透明背景上的合成色 */
function over(fg: number, bg: number): number {
  const a = (fg >>> 24) / 255.0;
  const mix = (shift: number): number => {
    const v = Math.trunc(((fg >>> shift) & 0xFF) * a + ((bg >>> shift) & 0xFF) * (1 - a));
    return Math.min(255, Math.max(0, v));
  };
  return ((0xFF << 24) | (mix(16) << 16) | (mix(8) << 8) | mix(0)) >>> 0;
}

function luminance(c: number): number {
  const ch = (shift: number): number => {
    const v = ((c >>> shift) & 0xFF) / 255.0;
    return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
  };
  return 0.2126 * ch(16) + 0.7152 * ch(8) + 0.0722 * ch(0);
}

export function contrastRatio(fg: number, bg: number): number {
  const solidBg = (bg | (0xFF << 24)) >>> 0;
  const l1 = luminance(over(fg, solidBg));
  const l2 = luminance(solidBg);
  const hi = Math.max(l1, l2);
  const lo = Math.min(l1, l2);
  return (hi + 0.05) / (lo + 0.05);
}

/** 关键「字 / 底」配对：键面字、功能键字、强调键字、候选字、气泡字 */
export function contrastWarnings(p: Palette, label: string): string[] {
  const out: string[] = [];
  const check = (what: string, fg: number, bg: number): void => {
    const r = contrastRatio(fg, bg);
    if (r < MIN_CONTRAST_RATIO) {
      out.push(`${label}：${what} 对比度 ${r.toFixed(1)}:1，低于 ${doubleToString(MIN_CONTRAST_RATIO)}:1，可能难以辨认`);
    }
  };
  check('键面文字', p.keyText, p.key);
  check('功能键文字', p.keySpecialText, p.keySpecial);
  check('强调键文字', p.onAccent, p.keyAccent);
  check('候选文字', p.candidateText, p.barBackground);
  check('气泡文字', p.popupText, p.popupBackground);
  return out;
}
