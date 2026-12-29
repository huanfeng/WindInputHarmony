// ClipUiState：设备互联组的状态流转（安卓 settings/ClipSyncCard.kt 的 ClipUi 没有单元测试，它和 Compose 写在一起）。
// 用假宿主与假平台测：总开关、发码窗口的开与关、轮询节奏、查找与输码加入、换圈确认。
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { ClipHost, ClipPlatform, ClipUiState, OneDone, PAIR_BUSY, PAIR_POLL_MS, ReplyDone } from '../../../../entry/src/main/ets/settings/sync/ClipUiState';
import { CLIP_READ_LIMIT, CLOSED_TEXT, FILES_INFO, INTRO, NO_LAN_PAIR } from '../../../../entry/src/main/ets/settings/sync/ClipSyncModel';
import { CommandStep, KeyState, SyncClip, SyncDevice, SyncFlow, SyncForm, SyncStatus, SyncStep } from '../../../../entry/src/main/ets/settings/sync/SyncModel';

class Host implements ClipHost {
  busy = false;
  status = new SyncStatus();
  saved = new SyncForm();
  devices: SyncDevice[] = [];
  flow: SyncFlow | null = null;
  runs: Array<{ steps: SyncStep[]; done: ReplyDone }> = [];
  cmds: Array<{ op: string; done: OneDone }> = [];
  said: string[] = [];
  closed = 0;
  confirms: Array<{ title: string; text: string; yes: () => void; no: () => void }> = [];
  runSteps(steps: SyncStep[], done: ReplyDone): void { this.runs.push({ steps, done }); }
  quietCommand(op: string, done: OneDone): void { this.cmds.push({ op, done }); }
  detachedCommand(op: string, done: OneDone): void { this.cmds.push({ op, done }); }
  clipSaved(c: SyncClip): void { this.saved = this.saved.copy({ clip: c }); }
  say(text: string, _error: boolean): void { this.said.push(text); }
  closeFlow(): void { this.closed++; }
  confirm(title: string, text: string, _c: string, _d: boolean, yes: () => void, no: () => void): void {
    this.confirms.push({ title, text, yes, no });
  }
  ops(): string[] { return this.cmds.map((c) => c.op); }
  last(op: string): OneDone { return this.cmds.filter((c) => c.op === op).pop()!.done; }
}

class Platform implements ClipPlatform {
  lan = true;
  held = false;
  lanAvailable(): boolean { return this.lan; }
  holdMulticast(on: boolean): void { this.held = on; }
  canRead = true;
  canReadClipboard(): boolean { return this.canRead; }
}

function setup(state: KeyState = KeyState.NONE) {
  const h = new Host();
  const p = new Platform();
  h.status = new SyncStatus({ keyState: state });
  const ui = new ClipUiState();
  ui.bind(h, p);
  return { h, p, ui };
}

beforeEach(() => { vi.useFakeTimers(); });
afterEach(() => { vi.useRealTimers(); });

describe('开关', () => {
  it('打开先看说明，确认后写设置；失败收回', () => {
    const { h, ui } = setup();
    ui.setSwitch(true);
    expect(h.runs.length).toBe(0);
    h.confirms[0].yes();
    expect(h.runs.length).toBe(1);
    h.runs[0].done(null, '写不进去');
    expect(h.saved.clip.enabled).toBe(false);
    expect(h.runs.length).toBe(2);
    expect(h.said.length).toBe(1);
  });

  it('打开成功：记下新设置；关闭直接写', () => {
    const { h, ui } = setup();
    ui.setSwitch(true);
    ui.confirmIntro();
    h.runs[0].done([], null);
    expect(h.saved.clip.enabled).toBe(true);
    expect(h.said).toEqual(['已打开设备互联']);
    ui.setSwitch(false);
    h.runs[1].done([], null);
    expect(h.saved.clip.enabled).toBe(false);
  });

  it('没有读剪贴板权限时，首次说明写明要点「粘贴」', () => {
    const { h, p, ui } = setup();
    ui.setSwitch(true);
    expect(h.confirms[0].text).toBe(INTRO);
    h.confirms[0].no();
    p.canRead = false;
    ui.refreshPlatform();
    expect(ui.canReadClipboard).toBe(false);
    ui.setSwitch(true);
    expect(h.confirms[1].text).toContain(CLIP_READ_LIMIT);
    expect(h.confirms[1].text).not.toContain('10 分钟');
  });

  it('ⓘ 不超过 100 字', () => {
    expect(CLIP_READ_LIMIT.length).toBeLessThanOrEqual(100);
    expect(FILES_INFO.length).toBeLessThanOrEqual(100);
  });
});

describe('添加设备页', () => {
  it('没有局域网、有命令在途时不开窗并说明', () => {
    const { h, p, ui } = setup();
    p.lan = false;
    ui.openHost();
    expect(ui.hostErr).toBe(NO_LAN_PAIR);
    h.busy = true;
    ui.openHost();
    expect(ui.hostErr).toBe(PAIR_BUSY);
    expect(h.cmds.length).toBe(0);
  });

  it('开窗后每秒轮询，倒计时跟着走；配对成功关页并提示', () => {
    const { h, p, ui } = setup();
    h.flow = SyncFlow.PAIR_HOST;
    ui.onFlow(SyncFlow.PAIR, SyncFlow.PAIR_HOST);
    expect(ui.hostLeft).toBe('正在生成配对码…');
    expect(p.held).toBe(true);
    h.last('pair_open')('{"code":"123456","expires_in":300}', null);
    expect([ui.hostCode, ui.hostLeft]).toEqual(['123456', '5:00']);
    expect(h.ops().filter((o) => o === 'clip_peers').length).toBe(1);
    vi.advanceTimersByTime(PAIR_POLL_MS);
    expect(h.ops().filter((o) => o === 'clip_peers').length).toBe(2);
    h.last('clip_peers')('{"window":{"state":"open","expires_in":61,"attempts_left":5}}', null);
    expect(ui.hostLeft).toBe('1:01');
    h.last('clip_peers')('{"window":{"state":"paired","expires_in":0,"attempts_left":5}}', null);
    expect(ui.hostOpen).toBe(false);
    expect(h.closed).toBe(1);
    expect(h.said.length).toBe(1);
    expect(p.held).toBe(false);
    const n = h.cmds.length;
    vi.advanceTimersByTime(PAIR_POLL_MS * 3);
    expect(h.cmds.length).toBe(n);
  });

  it('等配对码期间离开：回执到了补关窗口，码不留', () => {
    const { h, ui } = setup();
    ui.onFlow(SyncFlow.PAIR, SyncFlow.PAIR_HOST);
    ui.onFlow(SyncFlow.PAIR_HOST, null);
    expect(h.ops()).not.toContain('pair_close');
    h.last('pair_open')('{"code":"123456","expires_in":300}', null);
    expect(h.ops()).toContain('pair_close');
    expect(ui.hostCode).toBe('');
  });
});

describe('设备配对页', () => {
  function searching(state: KeyState) {
    const s = setup(state);
    s.ui.onFlow(null, SyncFlow.PAIR);
    s.h.last('clip_peers')('{"pairing":[{"dev":"pc-1"}]}', null);
    return s;
  }

  it('进页查找、离页停止并放开组播', () => {
    const { h, p, ui } = searching(KeyState.NONE);
    expect(ui.pairing).toEqual(['pc-1']);
    expect(p.held).toBe(true);
    ui.onFlow(SyncFlow.PAIR, null);
    expect([p.held, ui.searching]).toEqual([false, false]);
    const n = h.cmds.length;
    vi.advanceTimersByTime(PAIR_POLL_MS * 2);
    expect(h.cmds.length).toBe(n);
  });

  it('已锁定（不能加入别人）与没有局域网时不查找', () => {
    const a = setup(KeyState.LOCKED);
    a.ui.onFlow(null, SyncFlow.PAIR);
    expect(a.ui.searching).toBe(false);
    const b = setup();
    b.p.lan = false;
    b.ui.onFlow(null, SyncFlow.PAIR);
    expect([b.ui.searching, b.ui.noLan]).toEqual([false, true]);
  });

  it('没有密钥：输码直接加入；失败清码留框', () => {
    const { h, ui } = searching(KeyState.NONE);
    ui.pick('pc-1');
    ui.editCode('12 34a567');
    expect(ui.joinCode).toBe('123456');
    ui.requestJoin();
    expect((h.runs[0].steps[0] as CommandStep).op).toBe('pair_join');
    h.runs[0].done(null, '网络不通');
    expect([ui.codeOpen, ui.joinCode]).toEqual([true, '']);
    expect(ui.joinErr.length).toBeGreaterThan(0);
    ui.editCode('123456');
    ui.requestJoin();
    h.runs[1].done(['{}'], null);
    expect(ui.codeOpen).toBe(false);
  });

  it('已在圈里：先确认离开再加入；取消不发', () => {
    const { h, ui } = searching(KeyState.CIRCLE);
    ui.pick('pc-1');
    ui.editCode('123456');
    ui.requestJoin();
    expect([ui.replaceOpen, h.runs.length]).toEqual([true, 0]);
    h.confirms[0].no();
    expect(ui.replaceOpen).toBe(false);
    ui.requestJoin();
    h.confirms[1].yes();
    expect(h.runs.length).toBe(1);
  });

  it('选中的设备从列表消失：不发给别的设备', () => {
    const { h, ui } = searching(KeyState.NONE);
    ui.pick('pc-1');
    ui.editCode('123456');
    h.last('clip_peers')('{"pairing":[{"dev":"pc-2"}]}', null);
    ui.requestJoin();
    expect(ui.joinErr).toBe(CLOSED_TEXT);
    expect(h.runs.length).toBe(0);
  });
});
