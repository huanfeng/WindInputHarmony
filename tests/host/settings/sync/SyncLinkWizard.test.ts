// 移植自安卓 app/src/test/java/com/windinput/ime/settings/SyncLinkWizardTest.kt（10 例全部移植）。
// 导入配置文本改成逐步向导：解析带 reveal、预填各步、远端为空走建库步。
import { describe, expect, it } from 'vitest';
import * as SyncKeyModel from '../../../../entry/src/main/ets/settings/sync/SyncKeyModel';
import * as SyncModel from '../../../../entry/src/main/ets/settings/sync/SyncModel';
import {
  BackendKind, CommandStep, KeyState, LinkInspectOk, PlanRun, SyncForm, WizStep,
} from '../../../../entry/src/main/ets/settings/sync/SyncModel';
import type { SyncPlan } from '../../../../entry/src/main/ets/settings/sync/SyncModel';

const key = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567ABCDEFGHIJKLMNOPQRST';
const webdavReply = `{"encrypted":false,"backend":{"type":"webdav","url":"https://dav.example/x","user":"bob"},
  "skip_cert_verify":true,"secret":"pw1","key":"${key}"}`;

const ok = (json: string): LinkInspectOk => SyncModel.parseInspect(json) as LinkInspectOk;
const cmds = (p: SyncPlan): CommandStep[] =>
  (p as PlanRun).steps.filter((s): s is CommandStep => s instanceof CommandStep);

function single(p: SyncPlan): CommandStep {
  const c = cmds(p);
  expect(c.length).toBe(1);
  return c[0];
}

describe('SyncLinkWizardTest', () => {
  it('inspectAsksForRevealAndNeverImportsInOneShot', () => {
    const c = cmds(SyncModel.inspectLinkSteps('windinput-sync#XYZ', ''));
    expect(c.map((s) => s.op)).toEqual(['inspect_link']);
    expect(JSON.parse(c[0].args).reveal).toBe(true);
  });

  it('revealedSecretAndKeyArePrefilled', () => {
    const st = SyncModel.linkStart(ok(webdavReply), new SyncForm({ intervalMin: 77 }));
    expect(st.form.kind).toBe(BackendKind.WEBDAV);
    expect(st.form.wdUrl).toBe('https://dav.example/x');
    expect(st.form.wdUser).toBe('bob');
    expect(st.form.skipCertVerify).toBe(true);
    expect(st.secret).toBe('pw1');
    expect(st.key).toBe(key);
    // 非存储字段沿用已保存的设置
    expect(st.form.intervalMin).toBe(77);
    expect(st.expectAccount).toBeNull();
  });

  it('withoutRevealNothingSecretComesBack', () => {
    const v = ok('{"encrypted":false,"backend":{"type":"webdav","url":"u","user":"a"}}');
    expect(v.secret).toBe('');
    expect(v.key).toBe('');
  });

  it('s3AndOfficialPrefill', () => {
    const s3 = ok(`{"backend":{"type":"s3","endpoint":"https://s3.x","region":"r1","bucket":"b","prefix":"p",
      "access_key_id":"AK","path_style":true},"secret":"","key":"${key}"}`);
    const f = SyncModel.linkStart(s3, new SyncForm()).form;
    expect([f.s3Endpoint, f.s3Region, f.s3Bucket, f.s3Prefix, f.s3AccessKeyId]).toEqual(['https://s3.x', 'r1', 'b', 'p', 'AK']);
    expect(f.s3PathStyle).toBe(true);
    expect(SyncModel.linkStart(s3, new SyncForm()).secret).toBe('');

    const off = ok(`{"backend":{"type":"official","account_id":"u1","account":"a***@x.com"},"key":"${key}"}`);
    const st = SyncModel.linkStart(off, new SyncForm());
    expect(st.form.kind).toBe(BackendKind.OFFICIAL);
    expect(st.expectAccount).toBe('u1');
  });

  it('remoteEmptyGoesToCreateStepWithImportedKey', () => {
    // 测试连接得知远端没有库：不走加入，直接去建库步（内容步在前）
    expect(SyncModel.nextStep(WizStep.TEST, false, 'empty', false)).toBe(WizStep.CONTENT);
    const own = SyncModel.useOwnKey(false, true, key);
    const c = single(SyncModel.wizardKeySteps(false, key, own));
    expect(c.op).toBe('create_key');
    expect(JSON.parse(c.args).key).toBe(key);
  });

  it('remoteEmptyWithClearedKeyIsRandom', () => {
    const own = SyncModel.useOwnKey(false, true, '  ');
    expect(own).toBe(false);
    const c = single(SyncModel.wizardKeySteps(false, '  ', own));
    expect(c.op).toBe('create_key');
    expect(JSON.parse(c.args || '{}')).not.toHaveProperty('key');
  });

  it('remoteInitializedJoinsWithPrefilledKey', () => {
    const c = single(SyncModel.wizardKeySteps(true, key));
    expect(c.op).toBe('import_key');
    expect(JSON.parse(c.args).key).toBe(key);
  });

  it('manualWizardKeepsRandomByDefault', () => {
    expect(SyncModel.useOwnKey(false, false, key)).toBe(false);
    expect(SyncModel.useOwnKey(true, false, key)).toBe(true);
  });

  it('busyNotesAreShort', () => {
    expect(SyncModel.BUSY_NOTES.length).toBeGreaterThanOrEqual(6);
    for (const n of SyncModel.BUSY_NOTES) {
      expect(n.trim().length > 0 && n.length <= 20).toBe(true);
    }
  });

  it('keyEntryShowsForKeyOrHubOnly', () => {
    expect(SyncKeyModel.visible(false, true, KeyState.NONE)).toBe(true);
    expect(SyncKeyModel.visible(false, false, KeyState.FREE)).toBe(true);
    expect(SyncKeyModel.visible(false, false, KeyState.NONE)).toBe(false);
    expect(SyncKeyModel.entryDesc(KeyState.NONE)).toBe(SyncKeyModel.NONE_DESC);
    expect(SyncKeyModel.entryDesc(KeyState.CIRCLE)).toBe(SyncKeyModel.DESC);
  });
});
