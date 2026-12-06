// 候选正文的分段排法（同安卓 keyboard/CandidateText.kt）：候选栏与展开面板共用，纯逻辑（量宽靠传入的函数）。
//
// 某条候选的分段为空 = 按原文整段画；非空时各段首尾相接，提示段（ROLE_PINYIN_HINT）
// 只换颜色、字号与正文相同。
import { Palette } from './Palette';

/**
 * 候选正文的一段（安卓 core/ImeSession.kt 的 TextSegment；那个文件属于核心会话区，
 * 这里只放本模块需要的最小形态）。
 */
export class TextSegment {
  static readonly ROLE_PINYIN_HINT: string = 'pinyin_hint';

  text: string;
  role: string | null;

  constructor(text: string, role: string | null) {
    this.text = text;
    this.role = role;
  }
}

export class CandidateText {
  /** 这条候选实际画出来的文字：有分段取分段拼接（「苹(ping)果」），否则原文 */
  static display(item: string, segments: TextSegment[] | null): string {
    if (segments === null || segments.length === 0) {
      return item;
    }
    return segments.map((s: TextSegment): string => s.text).join('');
  }

  static isHint(segment: TextSegment): boolean {
    return segment.role === TextSegment.ROLE_PINYIN_HINT;
  }

  /**
   * 提示段的颜色：强调色的文字形态。不用 palette.hint——那是注释灰，提示要与正文、注释
   * 在色调上都分得开，一眼看出「这段是读音提示」。
   */
  static hintColor(palette: Palette): number {
    return palette.accentText;
  }

  /**
   * 正文宽度：逐段按画它的那支笔量（measure(text, isHint)），与候选栏逐段绘制的
   * 落笔位置一致；没有分段按原文整段量。
   */
  static width(item: string, segments: TextSegment[] | null, measure: (text: string, hint: boolean) => number): number {
    if (segments === null || segments.length === 0) {
      return measure(item, false);
    }
    let w = 0;
    for (let i = 0; i < segments.length; i++) {
      w += measure(segments[i].text, CandidateText.isHint(segments[i]));
    }
    return w;
  }

  /**
   * 把按下标对应的附加数据对齐到 size 条：短了补 filler（前一段没带，中途开了开关），
   * 长了截掉（核心两次返回的条数对不上时不该崩）。
   */
  static align<T>(list: T[], size: number, filler: T): T[] {
    if (list.length >= size) {
      return list.slice(0, size);
    }
    const out = list.slice();
    for (let i = list.length; i < size; i++) {
      out.push(filler);
    }
    return out;
  }
}
