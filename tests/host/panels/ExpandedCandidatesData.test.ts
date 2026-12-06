// 无安卓对应单测：按 ExpandedCandidatesWindow.kt 的 CandidateAdapter 与预取判据。
import { describe, expect, it } from 'vitest';
import { ExpandedCandidatesData } from '../../../entry/src/main/ets/panels/ExpandedCandidatesData';
import { TextSegment } from '../../../entry/src/main/ets/keyboard/CandidateText';

function seg(text: string, hint: boolean): TextSegment {
  return new TextSegment(text, hint ? TextSegment.ROLE_PINYIN_HINT : null);
}

describe('ExpandedCandidatesData 数据', () => {
  it('submit 整份替换并清掉在途请求', () => {
    const d = new ExpandedCandidatesData();
    d.loadingMore = true;
    d.submit(['a', 'b'], ['x'], []);
    expect(d.items).toEqual(['a', 'b']);
    expect(d.loadingMore).toBe(false);
  });

  it('append 返回新增起点；无新增返回 -1 但仍放行续取', () => {
    const d = new ExpandedCandidatesData();
    d.submit(['a', 'b'], [], []);
    d.loadingMore = true;
    expect(d.append([], [], [])).toBe(-1);
    expect(d.loadingMore).toBe(false);
    expect(d.append(['c', 'd'], [], [])).toBe(2);
    expect(d.items).toEqual(['a', 'b', 'c', 'd']);
  });

  it('前段没带注释、后段带了：前面补空串对齐', () => {
    const d = new ExpandedCandidatesData();
    d.submit(['a', 'b'], [], []);
    d.append(['c'], ['zz'], []);
    expect(d.comments).toEqual(['', '', 'zz']);
    expect(d.commentAt(2)).toBe('zz');
    expect(d.commentAt(0)).toBe('');
    expect(d.commentAt(9)).toBe('');
  });

  it('后段没带注释时不动前面的，越界取空串', () => {
    const d = new ExpandedCandidatesData();
    d.submit(['a'], ['p'], []);
    d.append(['b'], [], []);
    expect(d.comments).toEqual(['p']);
    expect(d.commentAt(1)).toBe('');
  });

  it('分段：缺的与空的按原文（null），续取时补空段对齐', () => {
    const d = new ExpandedCandidatesData();
    d.submit(['苹果'], [], [[seg('苹', false), seg('ping', true), seg('果', false)]]);
    d.append(['香蕉', '橘子'], [], [[seg('香蕉', false)], []]);
    expect(d.segmentsAt(0)?.length).toBe(3);
    expect(d.segmentsAt(1)?.length).toBe(1);
    expect(d.segmentsAt(2)).toBeNull();
    expect(d.segmentsAt(7)).toBeNull();
  });
});

describe('ExpandedCandidatesData 预取', () => {
  function filled(n: number): ExpandedCandidatesData {
    const d = new ExpandedCandidatesData();
    d.submit(Array.from({ length: n }, (_v, i) => 'c' + i), [], []);
    return d;
  }

  it('最后可见项进入距底 3 行内就请求，且只请求一次', () => {
    const d = filled(60); // 4 列：阈值 = 60 - 12 = 48
    expect(d.takePrefetch(47, 5, 4)).toBe(false);
    expect(d.takePrefetch(48, 5, 4)).toBe(true);
    expect(d.loadingMore).toBe(true);
    expect(d.takePrefetch(59, 5, 4)).toBe(false);
  });

  it('有读法栏（3 列）阈值按 3 列算', () => {
    const d = filled(60); // 阈值 = 60 - 9 = 51
    expect(d.takePrefetch(50, 5, 3)).toBe(false);
    expect(d.takePrefetch(51, 5, 3)).toBe(true);
  });

  it('向上滚（dy <= 0）不请求', () => {
    const d = filled(60);
    expect(d.takePrefetch(59, 0, 4)).toBe(false);
    expect(d.takePrefetch(59, -3, 4)).toBe(false);
  });

  it('到货后可再次请求', () => {
    const d = filled(60);
    expect(d.takePrefetch(55, 1, 4)).toBe(true);
    d.append(['x'], [], []);
    expect(d.takePrefetch(60, 1, 4)).toBe(true);
  });
});
