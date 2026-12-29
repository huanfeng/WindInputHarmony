// KeyUiState：同步密钥子页的更换步骤（安卓 settings/SyncKeyCard.kt 的 KeyUi 没有单元测试，它和 Compose 写在一起）。
import { describe, expect, it } from 'vitest';
import { ReplyDone } from '../../../../entry/src/main/ets/settings/sync/ClipUiState';
import { KeyHost, KeyUiState, specifyDialogTitle } from '../../../../entry/src/main/ets/settings/sync/KeyUiState';
import { FRAG_CONFIRM, FRAG_LOCKED, SAME_TEXT, SET_OK } from '../../../../entry/src/main/ets/settings/sync/SyncKeyModel';
import { CommandStep, KeyState, SyncStatus, SyncStep } from '../../../../entry/src/main/ets/settings/sync/SyncModel';

const KEY = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567ABCDEFGHIJKLMNOPQRST';

class Host implements KeyHost {
  busy = false;
  status = new SyncStatus();
  runs: Array<{ step: CommandStep; done: ReplyDone }> = [];
  said: string[] = [];
  reloads = 0;
  resets: string[] = [];
  confirms: Array<{ yes: () => void; no: () => void }> = [];
  runSteps(steps: SyncStep[], done: ReplyDone): void { this.runs.push({ step: steps[0] as CommandStep, done }); }
  say(text: string): void { this.said.push(text); }
  reloadKey(): void { this.reloads++; }
  openReset(k: string): void { this.resets.push(k); }
  confirm(_a: string, _b: string, _c: string, _d: boolean, yes: () => void, no: () => void): void {
    this.confirms.push({ yes, no });
  }
}

function setup(state: KeyState) {
  const h = new Host();
  h.status = new SyncStatus({ keyState: state });
  const ui = new KeyUiState();
  ui.bind(h);
  ui.open();
  return { h, ui };
}

describe('KeyUiState', () => {
  it('没有密钥：直接设置，成功关框、提示并重读', () => {
    const { h, ui } = setup(KeyState.NONE);
    expect(ui.submitEnabled).toBe(false);
    ui.edit(KEY);
    expect(ui.submitEnabled).toBe(true);
    ui.submit();
    expect(h.runs[0].step.op).toBe('set_key');
    h.runs[0].done(['{}'], null);
    expect([ui.dialogOpen, ui.input, h.said[0], h.reloads]).toEqual([false, '', SET_OK, 1]);
  });

  it('与现用的相同：说明没改', () => {
    const { h, ui } = setup(KeyState.NONE);
    ui.edit(KEY);
    ui.submit();
    h.runs[0].done(['{"same":true}'], null);
    expect(h.said).toEqual([SAME_TEXT]);
  });

  it('格式不对：框内说明，不发命令；改动即清', () => {
    const { h, ui } = setup(KeyState.NONE);
    ui.edit('abc');
    ui.submit();
    expect(ui.err.length).toBeGreaterThan(0);
    expect(h.runs.length).toBe(0);
    ui.edit('abcd');
    expect(ui.err).toBe('');
  });

  it('在圈里：先确认离开；取消回到对话框，输入还在', () => {
    const { h, ui } = setup(KeyState.CIRCLE);
    ui.edit(KEY);
    ui.submit();
    expect([h.runs.length, ui.dialogOpen]).toEqual([0, false]);
    h.confirms[0].no();
    expect([ui.dialogOpen, ui.input]).toEqual([true, KEY]);
    ui.submit();
    h.confirms[1].yes();
    expect(h.runs[0].step.args).toContain('"confirm":true');
  });

  it('已锁定：带着密钥去重置远端，本页清空', () => {
    const { h, ui } = setup(KeyState.LOCKED);
    ui.edit(KEY);
    ui.submit();
    expect(h.runs.length).toBe(0);
    expect(h.resets).toEqual([KEY]);
    expect(ui.input).toBe('');
  });

  it('核心说状态已变：补问离开，或转去重置', () => {
    const { h, ui } = setup(KeyState.FREE);
    ui.edit(KEY);
    ui.submit();
    h.runs[0].done(null, FRAG_CONFIRM);
    expect(h.confirms.length).toBe(1);
    h.confirms[0].yes();
    h.runs[1].done(null, FRAG_LOCKED);
    expect(h.resets).toEqual([KEY]);
  });

  it('生成：成功重读，失败提示', () => {
    const { h, ui } = setup(KeyState.NONE);
    ui.generate();
    expect(h.runs[0].step.op).toBe('create_key_local');
    h.runs[0].done(['{}'], null);
    expect(h.reloads).toBe(1);
    ui.generate();
    h.runs[1].done(null, '写不进去');
    expect(h.said.length).toBe(1);
  });

  it('对话框标题不带省略号', () => {
    expect(specifyDialogTitle(KeyState.NONE)).toBe('使用已有密钥');
    expect(specifyDialogTitle(KeyState.FREE)).toBe('使用其他密钥');
  });
});
