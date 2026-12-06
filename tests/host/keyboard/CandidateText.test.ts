// 移植自安卓 app/src/test/.../keyboard/CandidateTextTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { CandidateText, TextSegment } from '../../../entry/src/main/ets/keyboard/CandidateText';
import { SkinRuntime } from '../../../entry/src/main/ets/skin/SkinRuntime';

describe('CandidateText', () => {
  const pingguo = [
    new TextSegment('苹', null),
    new TextSegment('(ping)', TextSegment.ROLE_PINYIN_HINT),
    new TextSegment('果', null),
  ];

  /** 假笔：正文每字 10、提示每字 1——两支笔要分得开，才验得出逐段换笔 */
  const measure = (text: string, hint: boolean): number => text.length * (hint ? 1 : 10);

  it('displayJoinsSegmentsOrFallsBackToItem', () => {
    expect(CandidateText.display('苹果', pingguo)).toBe('苹(ping)果');
    expect(CandidateText.display('苹果', [])).toBe('苹果');
    expect(CandidateText.display('苹果', null)).toBe('苹果');
  });

  it('widthMeasuresEachSegmentWithItsOwnPaint', () => {
    expect(CandidateText.width('苹果', pingguo, measure)).toBe(10 + 6 + 10);
    expect(CandidateText.width('苹果', null, measure)).toBe(20);
  });

  it('onlyFuzzyHintRoleIsHint', () => {
    expect(CandidateText.isHint(pingguo[1])).toBe(true);
    expect(CandidateText.isHint(pingguo[0])).toBe(false);
    expect(CandidateText.isHint(new TextSegment('x', 'comment'))).toBe(false);
  });

  /** 提示色取强调色的文字形态，深浅两套都与正文色、注释灰（hint）分得开 */
  it('hintColorIsAccentTextDistinctFromBodyAndComment', () => {
    for (const p of [SkinRuntime.DEFAULT.light, SkinRuntime.DEFAULT.dark]) {
      expect(CandidateText.hintColor(p)).toBe(p.accentText);
      expect(CandidateText.hintColor(p)).not.toBe(p.text);
      expect(CandidateText.hintColor(p)).not.toBe(p.hint);
    }
  });

  it('alignPadsOrTruncates', () => {
    expect(CandidateText.align([pingguo], 3, [])).toEqual([pingguo, [], []]);
    expect(CandidateText.align([pingguo, pingguo], 1, [])).toEqual([pingguo]);
  });
});
