// 移植自安卓 app/src/test/.../core/ClipGateTest.kt（用例一一对应）
// 局域网剪贴板引擎的启停判定：键盘收起延迟停、熄屏与销毁立即停、只在 Wi-Fi / 以太网上跑
import { beforeEach, describe, expect, it } from 'vitest';
import {
  ClipEffect, ClipEffectKind, ClipGate, ClipIface, ClipNet, ClipTransport, ClipWants, ShareReason,
} from '../../../entry/src/main/ets/core/ClipGate';

const delay = ClipGate.STOP_DELAY_MS;
const lease = ClipGate.SHARE_LEASE_MS;
const poll = ClipGate.SHARE_POLL_MS;
const tail = ClipGate.SHARE_TAIL_MS;
const ended = [ClipEffect.cancelLease(), ClipEffect.stop(), ClipEffect.watch(false)];

let now = 0;

function lanGate(): ClipGate {
  const g = new ClipGate();
  g.onNetwork(ClipNet.LAN);
  return g;
}

function shareGate(): ClipGate {
  const g = new ClipGate((): number => now);
  g.onNetwork(ClipNet.LAN);
  return g;
}

function noLanShareGate(): ClipGate {
  const g = new ClipGate((): number => now);
  g.onNetwork(ClipNet.NO_LAN);
  return g;
}

function lo(name: string, up: boolean = true, v4: boolean = true): ClipIface {
  return new ClipIface(name, up, v4);
}

function seqOf(e: ClipEffect[]): number {
  const last = e[e.length - 1];
  expect(last.kind).toBe(ClipEffectKind.SCHEDULE_DRAIN);
  return last.seq;
}

describe('ClipGate', () => {
  beforeEach(() => {
    now = 0;
  });

  // 弹出即起引擎并挂上监听
  it('shownStartsEngine', () => {
    const g = lanGate();
    expect(g.onShown()).toEqual([ClipEffect.start(), ClipEffect.watch(true)]);
    expect(g.running).toBe(true);
  });

  // 收起后延迟内再弹出：撤掉延迟停止，沿用在跑的引擎（不重建）
  it('reshowWithinDelayReusesEngine', () => {
    const g = lanGate();
    g.onShown();
    expect(g.onHidden()).toEqual([ClipEffect.scheduleStop(delay)]);
    expect(g.running).toBe(true);
    expect(g.onShown()).toEqual([ClipEffect.cancelStop()]);
    // 撤掉之后旧的到点回调（已排进队列的）不算数
    expect(g.onStopTimer()).toEqual([]);
    expect(g.running).toBe(true);
  });

  // 延迟到点还没弹出：真停，撤掉监听
  it('hiddenPastDelayStops', () => {
    const g = lanGate();
    g.onShown();
    g.onHidden();
    expect(g.onStopTimer()).toEqual([ClipEffect.stop(), ClipEffect.watch(false)]);
    expect(g.running).toBe(false);
    // 再弹出重新起
    expect(g.onShown()).toEqual([ClipEffect.start(), ClipEffect.watch(true)]);
  });

  // 连续收起只排一次延迟停止
  it('repeatedHideSchedulesOnce', () => {
    const g = lanGate();
    g.onShown();
    g.onHidden();
    expect(g.onHidden()).toEqual([]);
  });

  // 熄屏立即停（不等延迟），键盘还显示着时监听留着，亮屏即重起
  it('screenOffStopsImmediately', () => {
    const g = lanGate();
    g.onShown();
    expect(g.onScreen(false)).toEqual([ClipEffect.stop()]);
    expect(g.running).toBe(false);
    expect(g.watching).toBe(true);
    expect(g.onScreen(true)).toEqual([ClipEffect.start()]);
  });

  // 收起后的延迟期间熄屏：撤掉延迟、立即停、撤掉监听
  it('screenOffDuringDelayStopsNow', () => {
    const g = lanGate();
    g.onShown();
    g.onHidden();
    expect(g.onScreen(false)).toEqual([ClipEffect.cancelStop(), ClipEffect.stop(), ClipEffect.watch(false)]);
    // 键盘没显示，亮屏也不起
    expect(g.onScreen(true)).toEqual([]);
  });

  // 输入法服务销毁：不论是否在延迟期，立即停
  it('destroyStopsImmediately', () => {
    const g = lanGate();
    g.onShown();
    g.onHidden();
    expect(g.onDestroy()).toEqual([ClipEffect.cancelStop(), ClipEffect.stop(), ClipEffect.watch(false)]);
    const h = lanGate();
    h.onShown();
    expect(h.onDestroy()).toEqual([ClipEffect.stop(), ClipEffect.watch(false)]);
    // 判定对象随进程常驻：新的输入法服务实例弹出键盘照常起
    expect(h.onShown()).toEqual([ClipEffect.start(), ClipEffect.watch(true)]);
  });

  // 只有移动数据：键盘弹出也不起（只挂监听），连上 Wi-Fi 才起；断回移动数据立即停
  it('startsOnlyOnLan', () => {
    const g = new ClipGate();
    g.onNetwork(ClipNet.NO_LAN);
    expect(g.onShown()).toEqual([ClipEffect.watch(true)]);
    expect(g.running).toBe(false);
    expect(g.onNetwork(ClipNet.LAN)).toEqual([ClipEffect.start()]);
    expect(g.onNetwork(ClipNet.NO_LAN)).toEqual([ClipEffect.stop()]);
    expect(g.running).toBe(false);
  });

  // 查不了网络时不拦
  it('unknownNetworkIsAllowed', () => {
    const g = new ClipGate();
    g.onNetwork(ClipNet.UNKNOWN);
    expect(g.onShown()).toEqual([ClipEffect.start(), ClipEffect.watch(true)]);
  });

  it('netOfTransports', () => {
    expect(ClipGate.netOf([[ClipTransport.WIFI]])).toEqual(ClipNet.LAN);
    expect(ClipGate.netOf([[ClipTransport.ETHERNET]])).toEqual(ClipNet.LAN);
    // VPN 叠在 Wi-Fi 上：Wi-Fi 那个网络照样在
    expect(ClipGate.netOf([[ClipTransport.VPN], [ClipTransport.WIFI]])).toEqual(ClipNet.LAN);
    expect(ClipGate.netOf([[ClipTransport.CELLULAR], [ClipTransport.WIFI]])).toEqual(ClipNet.LAN);
    expect(ClipGate.netOf([[ClipTransport.CELLULAR]])).toEqual(ClipNet.NO_LAN);
    expect(ClipGate.netOf([[ClipTransport.VPN, ClipTransport.CELLULAR]])).toEqual(ClipNet.NO_LAN);
    expect(ClipGate.netOf([])).toEqual(ClipNet.NO_LAN);
    expect(ClipGate.netOf(null)).toEqual(ClipNet.UNKNOWN);
  });

  // 收起延迟期内熄屏（监听随之撤掉、收不到亮屏广播），之后直接弹键盘：键盘在显示屏幕必然亮着，照常起
  it('showAfterScreenOffWithoutScreenOnEventStarts', () => {
    const g = lanGate();
    g.onShown();
    g.onHidden();
    g.onScreen(false);
    expect(g.watching).toBe(false);
    expect(g.onShown()).toEqual([ClipEffect.start(), ClipEffect.watch(true)]);
  });

  // 键盘显示中熄屏、锁屏又收起了键盘（监听撤掉），亮屏后再弹出：照常起
  it('lockWhileShownThenShowAgainStarts', () => {
    const g = lanGate();
    g.onShown();
    g.onScreen(false);
    g.onHidden();
    expect(g.watching).toBe(false);
    expect(g.onShown()).toEqual([ClipEffect.start(), ClipEffect.watch(true)]);
  });

  // 熄屏后服务销毁，新实例弹键盘：不卡在熄屏状态
  it('destroyAfterScreenOffDoesNotStick', () => {
    const g = lanGate();
    g.onShown();
    g.onScreen(false);
    g.onDestroy();
    expect(g.onShown()).toEqual([ClipEffect.start(), ClipEffect.watch(true)]);
  });

  // 手机自己开热点 / USB 共享：网络列表里只有蜂窝，但热点网卡带私网 IPv4，算局域网
  it('hotspotCountsAsLan', () => {
    const cell = [[ClipTransport.CELLULAR]];
    for (const n of ['ap0', 'swlan0', 'wlan1', 'rndis0', 'usb0', 'eth0']) {
      expect(ClipGate.netOf(cell, [lo('rmnet_data0'), lo(n)]), n).toEqual(ClipNet.LAN);
    }
    expect(ClipGate.netOf(cell, [lo('rmnet_data0')])).toEqual(ClipNet.NO_LAN);
    expect(ClipGate.netOf(cell, [lo('ap0', true, false)])).toEqual(ClipNet.NO_LAN);
    expect(ClipGate.netOf(cell, [lo('ap0', false)])).toEqual(ClipNet.NO_LAN);
    // 移动数据、VPN、Wi-Fi 直连不算
    for (const n of ['rmnet0', 'tun0', 'p2p-wlan0-0', 'ccmni0']) {
      expect(ClipGate.netOf(cell, [lo(n)]), n).toEqual(ClipNet.NO_LAN);
    }
    // 查不了网络列表时照旧不拦
    expect(ClipGate.netOf(null, [])).toEqual(ClipNet.UNKNOWN);
  });

  it('privateV4Ranges', () => {
    const b = (...x: number[]): number[] => x;
    expect(ClipGate.isPrivateV4(b(192, 168, 43, 1))).toBe(true);
    expect(ClipGate.isPrivateV4(b(10, 0, 0, 2))).toBe(true);
    expect(ClipGate.isPrivateV4(b(172, 16, 0, 1))).toBe(true);
    expect(ClipGate.isPrivateV4(b(172, 31, 255, 1))).toBe(true);
    expect(ClipGate.isPrivateV4(b(172, 32, 0, 1))).toBe(false);
    expect(ClipGate.isPrivateV4(b(100, 64, 0, 1))).toBe(false);
    expect(ClipGate.isPrivateV4(b(8, 8, 8, 8))).toBe(false);
    expect(ClipGate.isPrivateV4(new Array<number>(16).fill(0))).toBe(false);
  });

  // 弹出时屏幕并未交互（锁屏界面等）：不白起一次再停，只挂监听；亮屏后再起
  it('shownWhileNotInteractiveDoesNotStart', () => {
    const g = lanGate();
    expect(g.onShown(false)).toEqual([ClipEffect.watch(true)]);
    expect(g.running).toBe(false);
    expect(g.onScreen(true)).toEqual([ClipEffect.start()]);
  });

  // ── 「发送到」分享会话 ──

  // 键盘没显示也能拉起引擎，并排租期
  it('shareStartRunsWithoutKeyboard', () => {
    const g = shareGate();
    expect(g.onShareStart()).toEqual([ClipEffect.scheduleLease(lease), ClipEffect.start(), ClipEffect.watch(true)]);
    expect(g.running).toBe(true);
  });

  // 键盘没显示时分享结束立即停，没有 15 秒去抖
  it('shareEndStopsImmediately', () => {
    const g = shareGate();
    g.onShareStart();
    expect(g.onShareEnd()).toEqual([ClipEffect.cancelLease(), ClipEffect.stop(), ClipEffect.watch(false)]);
    expect(g.running).toBe(false);
  });

  // 与键盘叠加：分享结束时键盘还显示，引擎继续跑
  it('shareEndKeepsEngineWhenKeyboardShown', () => {
    const g = shareGate();
    g.onShown();
    g.onShareStart();
    expect(g.onShareEnd()).toEqual([ClipEffect.cancelLease()]);
    expect(g.running).toBe(true);
  });

  // 分享期间键盘收起：不排延迟停止，分享结束才停
  it('hideDuringShareDoesNotSchedule', () => {
    const g = shareGate();
    g.onShown();
    g.onShareStart();
    expect(g.onHidden()).toEqual([]);
    expect(g.onShareEnd()).toEqual([ClipEffect.cancelLease(), ClipEffect.stop(), ClipEffect.watch(false)]);
  });

  // 熄屏立即停；亮屏回来分享仍在就重起
  it('screenOffStopsShare', () => {
    const g = shareGate();
    g.onShareStart();
    expect(g.onScreen(false)).toEqual([ClipEffect.stop()]);
    expect(g.onScreen(true)).toEqual([ClipEffect.start()]);
  });

  // 无局域网：不起，原因是 NoLan
  it('shareNoLanDoesNotStart', () => {
    const g = noLanShareGate();
    expect(g.onShareStart()).toEqual([ClipEffect.scheduleLease(lease), ClipEffect.watch(true)]);
    expect(g.running).toBe(false);
    expect(g.shareReason(true, true)).toEqual(ShareReason.NoLan);
  });

  // 租期到点强制结束；中途续租后旧到点不算数
  it('leaseExpiryForcesEnd', () => {
    const g = shareGate();
    g.onShareStart();
    now = lease - 1;
    expect(g.onShareLeaseTimer()).toEqual([ClipEffect.scheduleLease(1)]);
    expect(g.running).toBe(true);
    now = lease;
    expect(g.onShareLeaseTimer()).toEqual([ClipEffect.cancelLease(), ClipEffect.stop(), ClipEffect.watch(false)]);
    expect(g.shareSession).toBe(false);
  });

  it('renewalExtendsLease', () => {
    const g = shareGate();
    g.onShareStart();
    now = lease - 10;
    expect(g.onShareStart()).toEqual([ClipEffect.scheduleLease(lease)]);
    now = lease + 5;
    expect(g.onShareLeaseTimer()).toEqual([ClipEffect.scheduleLease(lease - 15)]);
    expect(g.running).toBe(true);
  });

  // 同一会话不得并发再发
  it('noConcurrentSend', () => {
    const g = shareGate();
    expect(g.tryBeginSend()).toBeNull(); // 没有会话
    g.onShareStart();
    const t = g.tryBeginSend() as number;
    expect(t).not.toBeNull();
    expect(g.sending).toBe(true);
    expect(g.tryBeginSend()).toBeNull();
    g.onSendDone(t, true);
    expect(g.sending).toBe(false);
    expect(g.tryBeginSend()).not.toBeNull();
  });

  // 空列表原因的优先级
  it('shareReasons', () => {
    const g = shareGate();
    g.onShareStart();
    expect(g.shareReason(false, false)).toEqual(ShareReason.SyncClipDisabled);
    expect(g.shareReason(true, false)).toEqual(ShareReason.NoKey);
    expect(g.shareReason(true, true)).toEqual(ShareReason.Ok);
    g.onScreen(false);
    expect(g.shareReason(true, true)).toEqual(ShareReason.NotRunning);
  });

  // 服务销毁只收键盘一路，分享会话（属于 Activity）不动
  it('destroyKeepsShare', () => {
    const g = shareGate();
    g.onShown();
    g.onShareStart();
    g.onDestroy();
    expect(g.shareSession).toBe(true);
    expect(g.running).toBe(true);
    expect(g.wants()).toEqual(new ClipWants(false, true));
  });

  // 服务销毁时没有分享会话：照旧立即停
  it('destroyWithoutShareStops', () => {
    const g = shareGate();
    g.onShown();
    expect(g.onDestroy()).toEqual([ClipEffect.stop(), ClipEffect.watch(false)]);
  });

  // 同步剪贴板已关：连分享会话一起收，销毁时在途发送作废
  it('disabledEndsShareAndInvalidatesSend', () => {
    const g = shareGate();
    g.onShareStart();
    const t = g.tryBeginSend() as number;
    expect(g.onDisabled()).toEqual([ClipEffect.cancelLease(), ClipEffect.stop(), ClipEffect.watch(false)]);
    expect(g.shareSession).toBe(false);
    expect(g.sending).toBe(false);
    expect(g.onSendDone(t, true)).toEqual([]);
  });

  // ── 会话代数、租期与两路期望 ──

  // 旧会话的发送完成不影响新会话
  it('staleSendDoesNotAffectNewSession', () => {
    const g = shareGate();
    g.onShareStart();
    const old = g.tryBeginSend() as number;
    g.onDisabled(); // 会话结束，sending 随之重置
    expect(g.sending).toBe(false);
    g.onShareStart();
    const fresh = g.tryBeginSend() as number;
    expect(g.onSendDone(old, true)).toEqual([]);
    expect(g.sending).toBe(true);
    expect(g.shareSession).toBe(true);
    expect(old != fresh).toBe(true);
  });

  // 租期早到（被续租过）：补排剩余时间
  it('earlyLeaseTimerReschedulesRemainder', () => {
    const g = shareGate();
    g.onShareStart();
    now = 100000;
    g.onShareStart();
    now = lease; // 旧定时器到点，新租期还剩 100 秒
    expect(g.onShareLeaseTimer()).toEqual([ClipEffect.scheduleLease(100000)]);
    expect(g.running).toBe(true);
  });

  // kb / share 两路各自的期望
  it('wantsKeyboardAndShareOverlap', () => {
    const g = shareGate();
    expect(g.wants()).toEqual(new ClipWants(false, false));
    g.onShown();
    expect(g.wants()).toEqual(new ClipWants(true, false));
    g.onShareStart();
    expect(g.wants()).toEqual(new ClipWants(true, true));
    g.onShareEnd();
    expect(g.wants()).toEqual(new ClipWants(true, false));
    g.onShareStart();
    g.onHidden(); // 分享在，不排延迟停止
    expect(g.wants()).toEqual(new ClipWants(false, true));
    g.onShareEnd();
    expect(g.wants()).toEqual(new ClipWants(false, false));
  });

  // 键盘收起排着延迟停止时，分享并存：到点后只剩分享
  it('stopPendingFiresWithShare', () => {
    const g = shareGate();
    g.onShown();
    g.onHidden();
    expect(g.wants()).toEqual(new ClipWants(true, false));
    g.onShareStart(); // 撤掉延迟停止
    expect(g.onStopTimer()).toEqual([]);
    expect(g.wants()).toEqual(new ClipWants(false, true));
  });

  // 引擎没在跑（熄屏）：两路都不要
  it('wantsNothingWhenNotRunning', () => {
    const g = shareGate();
    g.onShown();
    g.onShareStart();
    g.onScreen(false);
    expect(g.wants()).toEqual(new ClipWants(false, false));
  });

  // 核心一侧对齐的空操作判定：两路都关且组播锁还持有时不能早退
  it('reconcileNoopKeepsMulticastRelease', () => {
    expect(ClipGate.reconcileNoop(new ClipWants(true, false), true, false, true)).toBe(true);
    expect(ClipGate.reconcileNoop(new ClipWants(false, false), false, false, true)).toBe(false);
    expect(ClipGate.reconcileNoop(new ClipWants(false, false), false, false, false)).toBe(true);
    expect(ClipGate.reconcileNoop(new ClipWants(false, true), false, false, false)).toBe(false);
  });

  // ── 多图连发 ──

  // 租期在发送中到点：不收，发送完成时才收
  it('leaseExpiresDuringSend', () => {
    const g = shareGate();
    g.onShareStart();
    const t = g.tryBeginSend() as number;
    now = lease;
    expect(g.onShareLeaseTimer()).toEqual([]);
    expect(g.running).toBe(true);
    now = lease + 1000;
    expect(g.onSendDone(t, true)).toEqual([ClipEffect.cancelLease(), ClipEffect.stop(), ClipEffect.watch(false)]);
  });

  // 开始发送顺带续租：租期从此刻重算
  it('beginSendRenewsLease', () => {
    const g = shareGate();
    g.onShareStart();
    now = lease - 1000;
    g.tryBeginSend();
    now = lease;
    expect(g.onShareLeaseTimer()).toEqual([ClipEffect.scheduleLease(lease - 1000)]);
    expect(g.running).toBe(true);
  });

  // 同步剪贴板已关：键盘与分享一起收，两路期望都为空
  it('disabledClearsBothWants', () => {
    const g = shareGate();
    g.onShown();
    g.onShareStart();
    g.onDisabled();
    expect(g.wants()).toEqual(new ClipWants(false, false));
    expect(g.shareSession).toBe(false);
    expect(g.shown).toBe(false);
  });

  // ── 发送后的收尾：对方取完（在途归零）再留 2 秒，最长到租期 ──

  // 会话里从没成功过：失败立即结束（文字图片一样）
  it('failureWithoutSuccessEndsImmediately', () => {
    const g = shareGate();
    g.onShareStart();
    const t = g.tryBeginSend() as number;
    expect(g.onSendDone(t, false)).toEqual(ended);
  });

  // 文本成功、对方还没取完：一直保活，页面关闭也不收
  it('textSuccessWithPendingStaysAlive', () => {
    const g = shareGate();
    g.onShareStart();
    const t = g.tryBeginSend() as number;
    let e: ClipEffect[] = g.onSendDone(t, true);
    expect(e).toEqual([ClipEffect.scheduleDrain(poll, seqOf(e))]);
    expect(g.onShareEnd()).toEqual([]);
    for (let i = 1; i <= 60; i++) {
      now = i * poll;
      e = g.onShareDrainTimer(seqOf(e), 1);
      expect(e).toEqual([ClipEffect.scheduleDrain(poll, seqOf(e))]);
    }
    expect(g.running).toBe(true);
    expect(g.shareSession).toBe(true);
  });

  // 在途归零后满 2 秒才收；中途又有在途则重新计
  it('zeroPendingEndsAfterTail', () => {
    const g = shareGate();
    g.onShareStart();
    const t = g.tryBeginSend() as number;
    let e: ClipEffect[] = g.onSendDone(t, true);
    g.onShareEnd();
    now = 1000;
    e = g.onShareDrainTimer(seqOf(e), 0); // 从此刻起为 0
    now = 2000;
    e = g.onShareDrainTimer(seqOf(e), 1); // 又在途：清零
    now = 3000;
    e = g.onShareDrainTimer(seqOf(e), 0);
    now = 3000 + tail - 1;
    e = g.onShareDrainTimer(seqOf(e), 0);
    expect(g.running).toBe(true);
    now = 3000 + tail;
    expect(g.onShareDrainTimer(seqOf(e), 0)).toEqual(ended);
    expect(g.shareSession).toBe(false);
  });

  // 一直有在途：到租期上限强制收（轮询或租期定时器先到都一样）
  it('leaseCapForcesEndWhilePending', () => {
    const g = shareGate();
    g.onShareStart();
    const t = g.tryBeginSend() as number;
    const e = g.onSendDone(t, true);
    now = lease;
    expect(g.onShareDrainTimer(seqOf(e), 3)).toEqual(ended);

    const g2 = shareGate();
    now = 0;
    g2.onShareStart();
    const t2 = g2.tryBeginSend() as number;
    g2.onSendDone(t2, true);
    now = lease;
    expect(g2.onShareLeaseTimer()).toEqual([
      ClipEffect.cancelLease(), ClipEffect.cancelDrain(), ClipEffect.stop(), ClipEffect.watch(false),
    ]);
  });

  // 多张连发：每张成功都重新计，收尾中途开始的发送期间不收
  it('eachSuccessRestartsDrain', () => {
    const g = shareGate();
    g.onShareStart();
    let e: ClipEffect[] = g.onSendDone(g.tryBeginSend() as number, true);
    now = 1000;
    e = g.onShareDrainTimer(seqOf(e), 0);
    now = 2000;
    e = g.onShareDrainTimer(seqOf(e), 0);
    const s = seqOf(e);
    now = 2500;
    const t = g.tryBeginSend() as number; // 收尾轮询还排着
    now = 3000;
    expect(g.onShareDrainTimer(s, 0)).toEqual([]); // 发送中不收
    now = 3500;
    e = g.onSendDone(t, true);
    expect(e).toEqual([ClipEffect.scheduleDrain(poll, seqOf(e))]);
    now = 4500;
    e = g.onShareDrainTimer(seqOf(e), 0);
    now = 4500 + tail - 1;
    e = g.onShareDrainTimer(seqOf(e), 0);
    expect(g.running).toBe(true);
    now = 4500 + tail;
    expect(g.onShareDrainTimer(seqOf(e), 0)).toEqual(ended);
  });

  // 收尾轮询还没到点就又发成功一张：撤掉旧的再排
  it('successWhileDrainPendingReschedules', () => {
    const g = shareGate();
    g.onShareStart();
    const first = g.onSendDone(g.tryBeginSend() as number, true);
    const e = g.onSendDone(g.tryBeginSend() as number, true);
    expect(e).toEqual([ClipEffect.cancelDrain(), ClipEffect.scheduleDrain(poll, seqOf(e))]);
    expect(g.onShareDrainTimer(seqOf(first), 0)).toEqual([]); // 旧序号不算数
  });

  // 成功过之后某张失败：前面的可能还在取，收尾而不是立即结束
  it('failureAfterSuccessDrains', () => {
    const g = shareGate();
    g.onShareStart();
    g.onSendDone(g.tryBeginSend() as number, true);
    const e = g.onSendDone(g.tryBeginSend() as number, false);
    expect(e).toEqual([ClipEffect.cancelDrain(), ClipEffect.scheduleDrain(poll, seqOf(e))]);
    expect(g.running).toBe(true);
  });

  // 重进页面撤掉收尾；再离开重新收尾，迟到的旧轮询结果不算数
  it('reenterCancelsDrainAndLeaveRestartsIt', () => {
    const g = shareGate();
    g.onShareStart();
    const old = g.onSendDone(g.tryBeginSend() as number, true);
    expect(g.onShareStart()).toEqual([ClipEffect.scheduleLease(lease), ClipEffect.cancelDrain()]);
    expect(g.onShareDrainTimer(seqOf(old), 0)).toEqual([]);
    const e = g.onShareEnd();
    expect(e).toEqual([ClipEffect.scheduleDrain(poll, seqOf(e))]);
    expect(g.onShareDrainTimer(seqOf(old), 0)).toEqual([]);
    expect(g.running).toBe(true);
  });

  // 发送中页面关闭：成功进入收尾，失败（之前没成功过）立即结束
  it('endDuringSendingWaitsForResult', () => {
    for (const ok of [true, false]) {
      const g = shareGate();
      g.onShareStart();
      const t = g.tryBeginSend() as number;
      expect(g.onShareEnd()).toEqual([]);
      const e = g.onSendDone(t, ok);
      if (ok) {
        expect(e).toEqual([ClipEffect.scheduleDrain(poll, seqOf(e))]);
      } else {
        expect(e).toEqual(ended);
      }
    }
  });

  // 收尾结束后下一张被拒（页面要重新 start）
  it('drainEndRejectsNextSend', () => {
    const g = shareGate();
    g.onShareStart();
    let e: ClipEffect[] = g.onSendDone(g.tryBeginSend() as number, true);
    now = 1000;
    e = g.onShareDrainTimer(seqOf(e), 0);
    now = 1000 + tail;
    expect(g.onShareDrainTimer(seqOf(e), 0)).toEqual(ended);
    expect(g.tryBeginSend()).toBeNull();
  });

  // 在途份数查不出（null）：当作仍有在途，不收；租期到了照样强制收
  it('unknownPendingKeepsAliveUntilLease', () => {
    const g = shareGate();
    g.onShareStart();
    let e: ClipEffect[] = g.onSendDone(g.tryBeginSend() as number, true);
    g.onShareEnd();
    for (let i = 1; i <= 10; i++) {
      now = i * poll;
      e = g.onShareDrainTimer(seqOf(e), null);
      expect(e).toEqual([ClipEffect.scheduleDrain(poll, seqOf(e))]);
    }
    // 归零之前的「未知」不算归零：之后归零仍要再等满收尾
    now = 11 * poll;
    e = g.onShareDrainTimer(seqOf(e), 0);
    now = 11 * poll + tail - 1;
    e = g.onShareDrainTimer(seqOf(e), null);
    now = 11 * poll + tail;
    e = g.onShareDrainTimer(seqOf(e), 0);
    expect(g.running).toBe(true);
    now = lease;
    expect(g.onShareDrainTimer(seqOf(e), null)).toEqual(ended);
    expect(g.shareSession).toBe(false);
  });

  // 收尾期间同步剪贴板被关：立即收，并撤掉收尾轮询
  it('disabledDuringDrainEndsImmediately', () => {
    const g = shareGate();
    g.onShareStart();
    const e = g.onSendDone(g.tryBeginSend() as number, true);
    g.onShareEnd();
    expect(g.onDisabled()).toEqual([
      ClipEffect.cancelLease(), ClipEffect.cancelDrain(), ClipEffect.stop(), ClipEffect.watch(false),
    ]);
    expect(g.shareSession).toBe(false);
    expect(g.onShareDrainTimer(seqOf(e), 0)).toEqual([]);
  });

  // 收尾期间租期定时器先到（在途一直不归零）：强制收，迟到的轮询结果不再起作用
  it('leaseTimerFirstDuringDrainForcesEnd', () => {
    const g = shareGate();
    g.onShareStart();
    let e: ClipEffect[] = g.onSendDone(g.tryBeginSend() as number, true);
    g.onShareEnd();
    now = poll;
    e = g.onShareDrainTimer(seqOf(e), 2);
    now = lease;
    expect(g.onShareLeaseTimer()).toEqual([
      ClipEffect.cancelLease(), ClipEffect.cancelDrain(), ClipEffect.stop(), ClipEffect.watch(false),
    ]);
    expect(g.onShareDrainTimer(seqOf(e), 2)).toEqual([]);
    expect(g.running).toBe(false);
  });

  // ── 互传文件（开关 any-file）：接收页与传输保活 ──

  // 有传输没结束：键盘收起不排延迟停止、熄屏也不停，交给核心的是分享那一路；都结束了立即停
  it('transferHoldKeepsEngineThroughHideAndScreenOff', () => {
    const g = lanGate();
    g.onShown();
    expect(g.onTransferHold(true)).toEqual([]);
    expect(g.wants()).toEqual(new ClipWants(true, true));
    expect(g.onHidden()).toEqual([]);
    expect(g.onScreen(false)).toEqual([]);
    expect(g.running).toBe(true);
    expect(g.wants()).toEqual(new ClipWants(false, true));
    // 重复报同一状态什么也不做
    expect(g.onTransferHold(true)).toEqual([]);
    expect(g.onTransferHold(false)).toEqual([ClipEffect.stop(), ClipEffect.watch(false)]);
    expect(g.running).toBe(false);
  });

  // 键盘没显示时来了待确认（核心在分享会话里报来）：保活拉起；没有局域网时不起
  it('transferHoldStartsEngineButNotWithoutLan', () => {
    const g = lanGate();
    expect(g.onTransferHold(true)).toEqual([ClipEffect.start(), ClipEffect.watch(true)]);
    g.onNetwork(ClipNet.NO_LAN);
    expect(g.running).toBe(false);
    expect(g.watching).toBe(true);
    expect(g.onNetwork(ClipNet.LAN)).toEqual([ClipEffect.start()]);
  });

  // 分享页发出的文件还在传：页面关了、租期到了会话收掉，引擎仍由传输保活；传完才停
  it('outgoingTransferOutlivesShareLease', () => {
    const g = shareGate();
    g.onShareStart();
    const token = g.tryBeginSend() as number;
    g.onSendDone(token, true);
    g.onTransferHold(true);
    g.onShareEnd();
    now += lease;
    // 租期到：会话结束（撤租期、撤收尾），引擎不停
    const e = g.onShareLeaseTimer();
    expect(e.some((x) => x.kind === ClipEffectKind.STOP)).toBe(false);
    expect(g.shareSession).toBe(false);
    expect(g.running).toBe(true);
    expect(g.wants()).toEqual(new ClipWants(false, true));
    // 传输结束（完成或取消）：立即停
    expect(g.onTransferHold(false)).toEqual([ClipEffect.stop(), ClipEffect.watch(false)]);
  });

  // 接收页开着：同分享页，要亮屏；关掉没有别的理由就立即停
  it('transferPageRunsEngineWhileOpen', () => {
    const g = lanGate();
    expect(g.onTransferPage(true)).toEqual([ClipEffect.start(), ClipEffect.watch(true)]);
    expect(g.wants()).toEqual(new ClipWants(false, true));
    expect(g.onScreen(false)).toEqual([ClipEffect.stop()]);
    expect(g.onScreen(true)).toEqual([ClipEffect.start()]);
    expect(g.onTransferPage(false)).toEqual([ClipEffect.stop(), ClipEffect.watch(false)]);
    // 页面开着时键盘收起不排延迟停止
    g.onShown();
    g.onTransferPage(true);
    expect(g.onHidden()).toEqual([]);
    expect(g.onTransferPage(false)).toEqual([ClipEffect.stop(), ClipEffect.watch(false)]);
  });

  // 同步剪贴板关了：接收页与保活一起收，不会因为它们又起引擎
  it('disabledClearsTransferPageAndHold', () => {
    const g = lanGate();
    g.onTransferPage(true);
    g.onTransferHold(true);
    expect(g.onDisabled()).toEqual([ClipEffect.stop(), ClipEffect.watch(false)]);
    expect(g.transferPage).toBe(false);
    expect(g.transferHold).toBe(false);
    expect(g.running).toBe(false);
    expect(g.wants()).toEqual(new ClipWants(false, false));
  });
});
