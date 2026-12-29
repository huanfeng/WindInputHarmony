// 移植自安卓 app/src/test/java/com/windinput/ime/settings/SyncKeyModelTest.kt（13 例全部移植）。
import { describe, expect, it } from 'vitest';
import * as SyncKeyModel from '../../../../entry/src/main/ets/settings/sync/SyncKeyModel';
import {
  ChangeRow, CheckBad, CheckOk, KeyFail, SpecifyAskLeave, SpecifyInvalid, SpecifySend, SpecifyToReset,
} from '../../../../entry/src/main/ets/settings/sync/SyncKeyModel';
import * as SyncModel from '../../../../entry/src/main/ets/settings/sync/SyncModel';
import { CommandStep, KeyState, KEY_STATES, PlanInvalid, PlanRun } from '../../../../entry/src/main/ets/settings/sync/SyncModel';

const raw = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567ABCDEFGHIJKLMNOPQRST';
const chunked = (n: number): string[] => raw.match(new RegExp(`.{1,${n}}`, 'g'))!;
const grouped = chunked(4).join('-');

describe('SyncKeyModelTest', () => {
  it('rawKeyIs52Chars', () => {
    expect(raw.length).toBe(52);
  });

  it('precheckTolleratesSpacesHyphensAndCase', () => {
    expect(SyncKeyModel.precheck(grouped)).toEqual(new CheckOk(raw));
    expect(SyncKeyModel.precheck(`  ${raw.toLowerCase()}\n`)).toEqual(new CheckOk(raw));
    expect(SyncKeyModel.precheck(chunked(13).join(' '))).toEqual(new CheckOk(raw));
  });

  it('precheckRejectsBadInput', () => {
    expect(SyncKeyModel.precheck('')).toBeInstanceOf(CheckBad);
    expect(SyncKeyModel.precheck('   ')).toBeInstanceOf(CheckBad);
    expect((SyncKeyModel.precheck(raw.slice(0, -1)) as CheckBad).reason).toContain(SyncKeyModel.FRAG_LEN);
    expect((SyncKeyModel.precheck(raw.slice(0, -1) + '1') as CheckBad).reason).toContain(SyncKeyModel.FRAG_CHARS);
  });

  it('visibleWhenAnyOnOrHasKey', () => {
    expect(SyncKeyModel.visible(false, false, KeyState.NONE)).toBe(false);
    expect(SyncKeyModel.visible(true, false, KeyState.NONE)).toBe(true);
    expect(SyncKeyModel.visible(false, true, KeyState.NONE)).toBe(true);
    for (const s of KEY_STATES.filter((k) => k !== KeyState.NONE)) {
      expect(SyncKeyModel.visible(false, false, s)).toBe(true);
    }
  });

  it('actionsPerState', () => {
    const none = SyncKeyModel.actions(KeyState.NONE);
    expect(none.generate && none.specify && !none.reveal && !none.copy && !none.specifyViaReset).toBe(true);
    for (const s of [KeyState.FREE, KeyState.CIRCLE]) {
      const a = SyncKeyModel.actions(s);
      expect(a.reveal && a.copy && a.specify && !a.generate && !a.specifyViaReset).toBe(true);
    }
    const locked = SyncKeyModel.actions(KeyState.LOCKED);
    expect(locked.reveal && locked.copy && locked.specifyViaReset).toBe(true);
    expect(locked.specify).toBe(false);
  });

  it('lockedNeverCallsSetKeyDirectly', () => {
    expect(SyncKeyModel.planSpecify(KeyState.LOCKED, grouped)).toEqual(new SpecifyToReset(raw));
    expect(SyncKeyModel.planSpecify(KeyState.CIRCLE, grouped)).toEqual(new SpecifyAskLeave(raw));
    expect(SyncKeyModel.planSpecify(KeyState.FREE, grouped)).toEqual(new SpecifySend(raw, false));
    expect(SyncKeyModel.planSpecify(KeyState.NONE, grouped)).toEqual(new SpecifySend(raw, false));
    expect(SyncKeyModel.planSpecify(KeyState.LOCKED, 'x')).toBeInstanceOf(SpecifyInvalid);
  });

  it('coreErrorSubstringsMapToActions', () => {
    expect(SyncKeyModel.classify('设置后本机会离开当前互联圈，请确认（confirm_leave_circle）')).toBe(KeyFail.NEED_CONFIRM);
    expect(SyncKeyModel.classify('本机已在用同步库，请到「重置远端」里使用指定密钥，或先关闭文件同步')).toBe(KeyFail.LOCKED);
    expect(SyncKeyModel.classify('这把密钥太规律，请用随机生成的')).toBe(KeyFail.WEAK);
    expect(SyncKeyModel.classify('同步密钥长度不对')).toBe(KeyFail.FORMAT);
    expect(SyncKeyModel.classify('同步密钥含非法字符')).toBe(KeyFail.FORMAT);
    expect(SyncKeyModel.classify('同步线程没有响应')).toBe(KeyFail.OTHER);
  });

  it('argsShapes', () => {
    expect(JSON.parse(SyncKeyModel.setKeyArgs(raw, true))).toEqual({ key: raw, confirm: true });
    expect(JSON.parse(SyncKeyModel.setKeyArgs(raw, false))).not.toHaveProperty('confirm');
    expect(JSON.parse(SyncKeyModel.resetArgs(raw))).toEqual({ confirm: true, key: raw });
    // 留空 = 随机
    expect(JSON.parse(SyncKeyModel.resetArgs(''))).not.toHaveProperty('key');
    expect(JSON.parse(SyncKeyModel.resetArgs(null))).not.toHaveProperty('key');
    expect(SyncKeyModel.resetKeyCheck('  ')).toEqual(new CheckOk(''));
    expect(SyncKeyModel.resetKeyCheck('abc')).toBeInstanceOf(CheckBad);
  });

  it('wizardOwnKeyUsesCreateKeyWithKey', () => {
    const own = (SyncModel.wizardKeySteps(false, grouped, true) as PlanRun).steps;
    expect(own.length).toBe(1);
    const c = own[0] as CommandStep;
    expect(c.op).toBe('create_key');
    expect(JSON.parse(c.args).key).toBe(raw);
    expect(SyncModel.wizardKeySteps(false, 'x', true)).toBeInstanceOf(PlanInvalid);
    // 默认仍是随机生成，不带 key
    const rnd = (SyncModel.wizardKeySteps(false, 'ignored') as PlanRun).steps;
    expect(rnd.length).toBe(1);
    expect((rnd[0] as CommandStep).op).toBe('create_key');
    expect(JSON.parse((rnd[0] as CommandStep).args || '{}')).not.toHaveProperty('key');
  });

  it('setResultAndMask', () => {
    expect(SyncKeyModel.setResultText('{"ok":true,"same":true}')).toBe(SyncKeyModel.SAME_TEXT);
    expect(SyncKeyModel.setResultText('{"ok":true,"same":false}')).toBe(SyncKeyModel.SET_OK);
    expect(SyncKeyModel.setResultText(null)).toBe(SyncKeyModel.SET_OK);
    expect(SyncKeyModel.mask(raw)).not.toContain(raw);
  });

  it('summariesAreShort', () => {
    for (const t of [SyncKeyModel.DESC, SyncKeyModel.NONE_DESC, SyncKeyModel.SAVE_NOTE, SyncKeyModel.RESET_ROW_DESC]) {
      expect(t.length).toBeLessThanOrEqual(20);
    }
    expect(SyncModel.keyFromReply('{}')).toBeNull();
  });

  // 没密钥：生成或用已有的；有密钥：用其他的；已锁定只能重置远端
  it('changeRowsPerState', () => {
    expect(SyncKeyModel.changeRows(KeyState.NONE)).toEqual([ChangeRow.GENERATE, ChangeRow.SPECIFY]);
    expect(SyncKeyModel.changeRows(KeyState.FREE)).toEqual([ChangeRow.SPECIFY]);
    expect(SyncKeyModel.changeRows(KeyState.CIRCLE)).toEqual([ChangeRow.SPECIFY]);
    expect(SyncKeyModel.changeRows(KeyState.LOCKED)).toEqual([ChangeRow.RESET]);
  });

  // 显示时 4 位一组、空格隔开，原有连字符不论有无都一样
  it('groupedKeyInFours', () => {
    expect(SyncKeyModel.grouped('ABCD-EFGH-IJ')).toBe('ABCD EFGH IJ');
    expect(SyncKeyModel.grouped('ABCDEFGHIJ')).toBe('ABCD EFGH IJ');
    const g = SyncKeyModel.grouped(raw);
    expect(g.replace(/ /g, '')).toBe(raw);
    expect(g.split(' ').slice(0, -1).every((p) => p.length === 4)).toBe(true);
  });
});
