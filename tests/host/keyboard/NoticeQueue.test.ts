// 移植自安卓 app/src/test/.../keyboard/NoticeQueueTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import {
  ENGINE_NOTICE_ERROR,
  ENGINE_NOTICE_INFO,
  ENGINE_NOTICE_STATUS,
  ENGINE_NOTICE_SUCCESS,
  engineNotice,
  Notice,
  NoticeKind,
  NoticeQueue,
  noticeWarnColor,
} from '../../../entry/src/main/ets/keyboard/NoticeQueue';

const clip = (from: string = 'desk'): Notice =>
  new Notice(NoticeKind.MESSAGE, `1 ${from}`, `text:${from}`, (n: number): string => `${n} ${from}`);
const done = (t: string = '已加词'): Notice => new Notice(NoticeKind.DONE, t);
const problem = (t: string = '接收失败'): Notice => new Notice(NoticeKind.PROBLEM, t);

describe('NoticeQueue', () => {
  it('showsThenExpires', () => {
    const q = new NoticeQueue();
    q.offer(done(), 0);
    expect(q.text).toBe('已加词');
    expect(q.wakeAt).toBe(2000);
    q.tick(1999);
    expect(q.text).toBe('已加词');
    q.tick(2000);
    expect(q.text).toBeNull();
    expect(q.wakeAt).toBeNull();
  });

  it('resultReplacesResultAndShowsWhileComposing', () => {
    const q = new NoticeQueue();
    q.setComposing(true, 0);
    q.offer(done('a'), 0);
    q.offer(new Notice(NoticeKind.FAILED, 'b'), 100);
    expect(q.text).toBe('b');
    expect(q.warn).toBe(true);
  });

  it('messageWaitsForComposingAndGoesStale', () => {
    const q = new NoticeQueue();
    q.setComposing(true, 0);
    q.offer(clip(), 0);
    expect(q.text).toBeNull();
    q.setComposing(false, 5000);
    expect(q.text).toBe('1 desk');

    const late = new NoticeQueue();
    late.setComposing(true, 0);
    late.offer(clip(), 0);
    late.setComposing(false, 10001);
    expect(late.text).toBeNull();
  });

  it('problemWaitsForComposingWithoutGoingStale', () => {
    const q = new NoticeQueue();
    q.setComposing(true, 0);
    q.offer(problem(), 0);
    q.offer(clip(), 10); // 等待位上的问题不被消息顶掉
    expect(q.text).toBeNull();
    q.setComposing(false, 50000);
    expect(q.text).toBe('接收失败');
    expect(q.warn).toBe(true);
  });

  it('startingToTypeHidesBackgroundNoticeUntilIdle', () => {
    const q = new NoticeQueue();
    q.offer(problem(), 0);
    q.setComposing(true, 500);
    expect(q.text).toBeNull();
    q.setComposing(false, 3000);
    expect(q.text).toBe('接收失败');
  });

  it('displacedProblemComesBackAfterResult', () => {
    const q = new NoticeQueue();
    q.offer(problem(), 0);
    q.offer(done(), 100);
    expect(q.text).toBe('已加词');
    expect(q.warn).toBe(false);
    q.tick(2100);
    expect(q.text).toBe('接收失败');
  });

  it('messageWaitsBehindProblemAndProblemReplacesMessage', () => {
    const q = new NoticeQueue();
    q.offer(clip(), 0);
    q.offer(problem(), 100);
    expect(q.text).toBe('接收失败');
    q.offer(clip('pad'), 200);
    expect(q.text).toBe('接收失败');
    q.tick(4100);
    expect(q.text).toBe('1 pad');
  });

  it('sameGroupCountsInPlace', () => {
    const q = new NoticeQueue();
    q.offer(clip(), 0);
    q.offer(clip(), 1000);
    q.offer(clip(), 2000);
    expect(q.text).toBe('3 desk');
    expect(q.wakeAt).toBe(4500);
  });

  it('sameGroupSoonAfterStaysQuietAndIsCountedNextTime', () => {
    const q = new NoticeQueue();
    q.offer(clip(), 0);
    q.tick(2500);
    q.offer(clip(), 4000);
    q.offer(clip(), 8000);
    expect(q.text).toBeNull();
    q.offer(clip(), 12000);
    expect(q.text).toBe('3 desk');
  });

  /** 一直有消息来：不能一直挂着 */
  it('steadyStreamDoesNotStayForever', () => {
    const q = new NoticeQueue();
    for (let t = 0; t <= 11000; t += 1000) {
      q.offer(clip(), t);
    }
    const wake = q.wakeAt;
    expect(wake === null || wake <= 22000).toBe(true);
    q.tick(9999999);
    expect(q.text).toBeNull();
    const s = new NoticeQueue();
    for (let t = 0; t <= 9000; t += 1000) {
      s.offer(clip(), t);
    }
    expect(s.wakeAt).toBe(10000);
  });

  it('differentDevicesAreNotMerged', () => {
    const q = new NoticeQueue();
    q.offer(clip(), 0);
    q.offer(clip('pad'), 100);
    expect(q.text).toBe('1 pad');
  });

  it('sameProblemReportedOncePerMinuteButFailuresAlwaysAnswer', () => {
    const q = new NoticeQueue();
    q.offer(problem(), 0);
    q.tick(4000);
    q.offer(problem(), 30000);
    expect(q.text).toBeNull();
    q.offer(problem(), 60000);
    expect(q.text).toBe('接收失败');

    const f = new NoticeQueue();
    for (const t of [0, 5000]) {
      f.offer(new Notice(NoticeKind.FAILED, '没有可用的语音输入法'), t);
      expect(f.text).toBe('没有可用的语音输入法');
      f.tick(t + 4000);
      expect(f.text).toBeNull();
    }
  });

  it('hidingDropsMessagesButKeepsUnseenProblem', () => {
    const q = new NoticeQueue();
    q.setComposing(true, 0);
    q.offer(clip(), 0);
    q.onHidden();
    q.tick(100);
    expect(q.text).toBeNull();

    q.setComposing(true, 200);
    q.offer(problem(), 200);
    q.onHidden();
    q.tick(20000);
    expect(q.text).toBe('接收失败');
  });

  it('dismissOnlyMatchingText', () => {
    const q = new NoticeQueue();
    q.offer(done('正在取图片…'), 0);
    q.dismiss('别的', 10);
    expect(q.text).toBe('正在取图片…');
    q.dismiss('正在取图片…', 20);
    expect(q.text).toBeNull();
  });

  // ── 引擎提示：只看核心给的类别 ──

  it('engineNoticeFollowsKindNotText', () => {
    expect(engineNotice(ENGINE_NOTICE_STATUS, '五笔86 。')).toBeNull();
    expect(engineNotice(ENGINE_NOTICE_SUCCESS, '已加词：失败')?.kind).toBe(NoticeKind.DONE);
    expect(engineNotice(ENGINE_NOTICE_INFO, '正在建立词库索引…')?.kind).toBe(NoticeKind.DONE);
    expect(engineNotice(ENGINE_NOTICE_ERROR, '五笔86加载失败')?.kind).toBe(NoticeKind.FAILED);
    expect(engineNotice(ENGINE_NOTICE_ERROR, '配置文件语法错误\n/a/b.toml')?.text).toBe('配置文件语法错误');
    expect(engineNotice(ENGINE_NOTICE_INFO, '  \n')).toBeNull();
  });

  it('warnColorFollowsBarBrightness', () => {
    expect(noticeWarnColor(0xFFFFFFFF)).toBe(0xFFC5221F);
    expect(noticeWarnColor(0xFF202020)).toBe(0xFFF28B82);
  });
});
