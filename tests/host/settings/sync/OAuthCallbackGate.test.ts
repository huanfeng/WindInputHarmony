// 移植自安卓 app/src/test/java/com/windinput/ime/settings/OAuthCallbackGateTest.kt
import { describe, expect, it } from 'vitest';
import {
  callbackDelivery, Delivery, OAuthCallback, OAuthCallbackGate,
} from '../../../../entry/src/main/ets/settings/sync/OAuthCallbackGate';

describe('OAuthCallbackGateTest', () => {
  it('liveSessionGetsCallbackOnce', () => {
    const g = new OAuthCallbackGate();
    expect(g.register(1)).toBe(false);
    g.arm(1);
    expect(g.take()).toBe(Delivery.DELIVER);
    // 重复投递：第二次不转交
    expect(g.take()).toBe(Delivery.IGNORE);
  });

  it('nothingPendingIgnored', () => {
    const g = new OAuthCallbackGate();
    g.register(1);
    expect(g.take()).toBe(Delivery.IGNORE);
    g.arm(1);
    g.disarm(1);
    expect(g.take()).toBe(Delivery.IGNORE);
  });

  it('sessionGoneIsInterruptedAndNextOwnerClearsIt', () => {
    const g = new OAuthCallbackGate();
    g.register(1);
    g.arm(1);
    // 设置页被回收或重建：旧界面状态注销，回跳不转交
    g.unregister(1);
    expect(g.take()).toBe(Delivery.INTERRUPTED);
    // 新界面状态发现遗留会话：清掉（调用方发 login_cancel 并提示）
    expect(g.register(2)).toBe(true);
    expect(g.take()).toBe(Delivery.IGNORE);
    expect(g.register(3)).toBe(false);
  });

  it('rebuiltWithoutUnregisterStillStale', () => {
    const g = new OAuthCallbackGate();
    g.register(1);
    g.arm(1);
    expect(g.register(2)).toBe(true);
    expect(g.take()).toBe(Delivery.IGNORE);
  });

  it('othersCannotDisarmOrUnregister', () => {
    const g = new OAuthCallbackGate();
    g.register(1);
    g.arm(1);
    g.disarm(2);
    g.unregister(2);
    expect(g.take()).toBe(Delivery.DELIVER);
  });

  // 回跳路径合格才问门禁（之后都回到设置页，含 IGNORE）；路径不对什么也不做
  it('callbackDeliveryOnlyForValidPath', () => {
    let asked = 0;
    const take = (): Delivery => {
      asked++;
      return Delivery.IGNORE;
    };
    expect(callbackDelivery('com.windinput.ime:/oauth/callback?code=c&state=s', take)).toBe(Delivery.IGNORE);
    expect(asked).toBe(1);
    expect(callbackDelivery('com.windinput.ime:/other', take)).toBeNull();
    expect(callbackDelivery(null, take)).toBeNull();
    expect(asked).toBe(1);
  });

  // 安卓无对应用例：OAuthCallback.nextOwner 是进程内自增编号
  it('nextOwnerIncrements', () => {
    const a = OAuthCallback.nextOwner();
    expect(OAuthCallback.nextOwner()).toBe(a + 1);
  });
});
