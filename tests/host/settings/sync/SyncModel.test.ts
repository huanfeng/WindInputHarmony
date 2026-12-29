// 移植自安卓 app/src/test/java/com/windinput/ime/settings/SyncModelTest.kt（121 例全部移植）。
// Kotlin 的 `SyncModel.xxx` 在这里是模块级导出，用 `import * as SyncModel` 保持原写法；
// data class 的命名参数 / copy 对应 init 对象。
import { mkdirSync, mkdtempSync, readdirSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import * as SyncModel from '../../../../entry/src/main/ets/settings/sync/SyncModel';
import {
  BackendKind, CommandStep, EditField, ErrorKind, GroupJoin, GroupNewGroup, GroupRename, IdentityJoin, IdentityNewDevice,
  IdentityNewGroup, IdentityRestore, LinkInspectBad, LinkInspectNeedPassphrase, LinkInspectOk, LoginEventExpired,
  LoginEventFailed, LoginEventNone, LoginEventOk, LoginPhase, PlanInvalid, PlanRun, ProviderUsage, ReadStatusStep,
  ResourceUsage, SetSettingsStep, SyncContent, SyncDevice, SyncFlow, SyncForm, SyncLogin, SyncOfficial,
  SyncStatus, SyncUsage, WizStep, pair,
} from '../../../../entry/src/main/ets/settings/sync/SyncModel';
import type { DeviceInit, IdentityChoice, SyncPlan, SyncStep } from '../../../../entry/src/main/ets/settings/sync/SyncModel';
import { LocalDate, SyncZone } from '../../../../entry/src/main/ets/settings/sync/SyncTime';

const webdav = new SyncForm({ wdUrl: 'https://dav.example.com/w', wdUser: 'u', raw: '{}' });

function runSteps(p: SyncPlan): SyncStep[] {
  return (p as PlanRun).steps;
}

function only(p: SyncPlan): SyncStep {
  const s = runSteps(p);
  expect(s.length).toBe(1);
  return s[0];
}

function cmd(s: SyncStep): CommandStep {
  return s as CommandStep;
}

function args(s: SyncStep): Record<string, any> {
  return JSON.parse(cmd(s).args);
}

function dev(id: string, init: DeviceInit = {}): SyncDevice {
  return new SyncDevice(id, init);
}

function obj(json: string): Record<string, any> {
  return JSON.parse(json);
}

function wizNum(s: WizStep, contentFirst: boolean): number | null {
  return SyncModel.wizStepNumber(s, contentFirst);
}

describe('SyncModelTest', () => {
  // ── 状态 ──

  it('phaseTextMapsKnownAndKeepsUnknown', () => {
    expect(SyncModel.phaseText('idle')).toBe('空闲，已是最新');
    expect(SyncModel.phaseText('needs_setup')).toBe('需要生成或粘贴同步密钥');
    expect(SyncModel.phaseText('x')).toBe('状态：x');
    expect(SyncModel.phaseText('')).toBe('状态未知');
  });

  it('errorClassification', () => {
    expect(SyncModel.classifyError('idle', '')).toBe(ErrorKind.NONE);
    expect(SyncModel.classifyError('halted', '为防误删已暂停：删了 50 个')).toBe(ErrorKind.MASS_DELETE);
    expect(SyncModel.classifyError('error', 'a.toml 正在被编辑，本轮暂不同步')).toBe(ErrorKind.NOTICE);
    expect(SyncModel.classifyError('error', '401')).toBe(ErrorKind.DANGER);
    expect(SyncModel.classifyError('halted', '别的原因')).toBe(ErrorKind.DANGER);
  });

  const updateRead = '远端同步库已被新版本升级，请把清风输入法更新到最新版本后继续同步';
  const updateRecvOnly = '只能接收其他设备的改动；把清风输入法更新到最新版本后才能上传本机改动';

  it('updateNoticeParsesAndWinsClassification', () => {
    const s = SyncModel.parseStatus(`{"phase":"error","last_error":"${updateRead}","update_notice":"${updateRead}"}`);
    expect(s.updateNotice).toBe(updateRead);
    expect(s.errorKind).toBe(ErrorKind.UPDATE);
    expect(SyncModel.statusValue(s)).toBe('需要更新清风输入法');
    // 优先于其它归类
    expect(SyncModel.classifyError('halted', '为防误删已暂停：删了 50 个', updateRead)).toBe(ErrorKind.UPDATE);
    expect(SyncModel.classifyError('error', 'a.toml 正在被编辑，本轮暂不同步', updateRead)).toBe(ErrorKind.UPDATE);
  });

  it('updateNoticeShowsWithoutLastError', () => {
    const s = SyncModel.parseStatus(`{"phase":"idle","last_error":null,"update_notice":"${updateRecvOnly}"}`);
    expect(s.lastError).toBe('');
    expect(s.errorKind).toBe(ErrorKind.UPDATE);
    expect(s.updateNotice).toBe(updateRecvOnly);
  });

  it('updateNoticeAbsentKeepsOldBehavior', () => {
    const s = SyncModel.parseStatus('{"phase":"error","last_error":"401"}');
    expect(s.updateNotice).toBe('');
    expect(s.errorKind).toBe(ErrorKind.DANGER);
    expect(SyncModel.parseStatus('{"phase":"idle","update_notice":null}').errorKind).toBe(ErrorKind.NONE);
    expect(SyncModel.statusValue(SyncModel.parseStatus('{"phase":"idle"}'))).toBe('空闲，已是最新');
  });

  it('statusParsesIdentityFieldsAndConfigured', () => {
    const s = SyncModel.parseStatus(
      `{"installed":true,"enabled":true,"phase":"idle","last_ok":1700000000,"last_error":null,"pending":2,"conflicts":1,
               "has_secret":true,"joined":true,"device":"pixel","group":"g1","group_name":"手机","needs_identity":true}`,
    );
    expect(s.configured && s.hasSecret && s.needsIdentity).toBe(true);
    expect(s.device).toBe('pixel');
    expect(s.groupName).toBe('手机');
    expect(s.lastError).toBe('');
    expect(SyncModel.parseStatus('{"joined":false}').configured).toBe(false);
    expect(SyncModel.parseStatus('不是 JSON').phase).toBe('');
  });

  it('statusValueAndSyncNowRespectIdentityAndDuplicate', () => {
    const idle = new SyncStatus({ enabled: true, phase: 'idle', joined: true });
    expect(SyncModel.statusValue(idle)).toBe('空闲，已是最新');
    expect(SyncModel.canSyncNow(idle)).toBe(true);
    expect(SyncModel.statusValue(idle.copy({ needsIdentity: true }))).toBe('需要确认本机身份');
    expect(SyncModel.canSyncNow(idle.copy({ needsIdentity: true }))).toBe(false);
    const dup = idle.copy({ phase: 'error', lastError: '另一台设备在用相同设备号' });
    expect(dup.duplicateDevice).toBe(true);
    expect(SyncModel.statusValue(dup)).toBe('需要给本机改号');
    expect(SyncModel.canSyncNow(dup)).toBe(false);
    // 总开关关了不能立即同步
    expect(SyncModel.canSyncNow(idle.copy({ enabled: false }))).toBe(false);
  });

  it('busyFailureIsNoticeOthersCarryLabel', () => {
    expect(SyncModel.failureText('立即同步', '正在同步，请稍后再试')).toEqual(pair('正在同步，请稍后再试', true));
    expect(SyncModel.failureText('移除设备', '网络错误')).toEqual(pair('移除设备失败：网络错误', false));
    expect(SyncModel.keyErrorText('加入同步库', '同步密钥不对')).toBe('同步密钥不对');
    expect(SyncModel.keyErrorText('加入同步库', '超时')).toBe('加入同步库失败：超时');
  });

  // ── 设置 JSON ──

  it('settingsRoundTripKeepsUnknownFieldsAndSkipCert', () => {
    const json = `{"settings":{"enabled":true,"backend":{"type":"webdav","url":"https://x/y","user":"u"},
            "interval_min":30,"device_name":"Pixel","skip_cert_verify":true,"future":1},"has_secret":true}`;
    const f = SyncModel.parseForm(json);
    expect(f.skipCertVerify && f.enabled && !f.s3).toBe(true);
    expect(f.intervalMin).toBe(30);
    const outText = f.toSettingsJson();
    const out = obj(outText);
    expect(out.skip_cert_verify).toBe(true);
    expect(out.future).toBe(1);
    expect(out.backend.url).toBe('https://x/y');
    expect(f.copy({ raw: JSON.stringify(out) })).toEqual(SyncModel.parseForm(JSON.stringify(out)));
    // 关掉时不写该字段（核心默认 false）
    expect(obj(f.copy({ skipCertVerify: false }).toSettingsJson())).not.toHaveProperty('skip_cert_verify');
    // 不得包含任何机密字段
    expect(JSON.stringify(out)).not.toContain('password');
  });

  it('unknownBackendIsReadOnlyAndKeptOnWrite', () => {
    const json = '{"settings":{"enabled":false,"backend":{"type":"unknown"},"interval_min":20},"has_secret":true}';
    const f = SyncModel.parseForm(json);
    expect(f.kind).toBe(BackendKind.UNKNOWN);
    // 核心以外的写法（不认识的 type）同样算未知，不能落成空白 WebDAV
    expect(SyncModel.parseForm('{"settings":{"backend":{"type":"future"}}}').kind).toBe(BackendKind.UNKNOWN);
    expect(SyncModel.hasResidue(false, f)).toBe(true);
    // 未知类型不发机密
    const steps = SyncModel.wizardTestSteps(f, 'pw');
    expect(steps.some((s) => s instanceof CommandStep && s.op === 'set_secret')).toBe(false);
    // 核心拒绝只改设置的回绝原文显示
    expect(SyncModel.failureText('保存同步间隔', SyncModel.BACKEND_UNKNOWN)).toEqual(pair(SyncModel.BACKEND_UNKNOWN, false));
    expect(f.backendBlank).toBe(false);
    expect(SyncModel.storageBrief(f)).toBe(SyncModel.UNKNOWN_BACKEND_TEXT);
    expect(SyncModel.storageSummary(f)).toBe(SyncModel.UNKNOWN_BACKEND_TEXT);
    // 改别的设置时后端写 unknown（核心会拒绝），不落成 WebDAV
    const b = obj(f.copy({ intervalMin: 30 }).toSettingsJson()).backend;
    expect(b.type).toBe('unknown');
    expect(Object.keys(b).length).toBe(1);
    // 向导默认选官方同步；改选 WebDAV 从空表单开始，算换了位置，要填密码
    const w = SyncModel.wizardForm(f);
    expect(w.kind).toBe(BackendKind.OFFICIAL);
    expect(w.backendBlank).toBe(true);
    const filled = w.copy({ kind: BackendKind.WEBDAV, wdUrl: 'https://dav', wdUser: 'u' });
    expect(SyncModel.backendLocationChanged(f, filled)).toBe(true);
    expect(SyncModel.checkWizardStorage(f, filled, true, '')).toBe('请填写密码');
  });

  it('unknownBackendOverridesStaleJoinedStatus', () => {
    const unknown = SyncModel.parseForm('{"settings":{"backend":{"type":"unknown"}}}');
    // 降级后快照里还留着 joined=true：仍走只读态
    expect(SyncModel.pageMode(true, unknown)).toBe(SyncModel.PageMode.UNKNOWN_BACKEND);
    expect(SyncModel.pageMode(false, unknown)).toBe(SyncModel.PageMode.UNKNOWN_BACKEND);
    expect(SyncModel.pageMode(true, webdav)).toBe(SyncModel.PageMode.CONFIGURED);
    expect(SyncModel.pageMode(false, webdav)).toBe(SyncModel.PageMode.SETUP);
  });

  it('backendKindFromType', () => {
    expect(BackendKind.of('webdav')).toBe(BackendKind.WEBDAV);
    expect(BackendKind.of('s3')).toBe(BackendKind.S3);
    expect(BackendKind.of('unknown')).toBe(BackendKind.UNKNOWN);
    expect(BackendKind.selectable).toEqual([BackendKind.OFFICIAL, BackendKind.WEBDAV, BackendKind.S3]);
  });

  it('settingsDefaultsAndDropsLegacyScope', () => {
    const f = SyncModel.parseForm('{"settings":{"enabled":false,"scope":{"config":true}}}');
    expect(f.intervalMin).toBe(15);
    expect(f.skipCertVerify).toBe(false);
    const out = obj(f.toSettingsJson());
    expect(out).not.toHaveProperty('scope');
    // 没启用且后端全空：不写后端
    expect(out).not.toHaveProperty('backend');
  });

  it('s3BackendParsesAndWrites', () => {
    const json = '{"settings":{"enabled":true,"backend":{"type":"s3","endpoint":"https://h","bucket":"b","access_key_id":"k","path_style":true,"region":"","prefix":"p"}}}';
    const f = SyncModel.parseForm(json);
    expect(f.s3 && f.s3PathStyle && !f.backendBlank).toBe(true);
    const b = obj(f.toSettingsJson()).backend;
    expect(b.type).toBe('s3');
    expect(b.prefix).toBe('p');
    expect(b.path_style).toBe(true);
  });

  it('storageSummaryMarksSkipCert', () => {
    expect(SyncModel.storageSummary(webdav)).toBe('WebDAV · https://dav.example.com/w*** · 用户 u***');
    expect(SyncModel.storageSummary(webdav.copy({ skipCertVerify: true })))
      .toBe('WebDAV · https://dav.example.com/w*** · 用户 u*** · 跳过证书验证');
    expect(SyncModel.storageSummary(new SyncForm({ skipCertVerify: true }))).toBe('未设置');
  });

  it('intervalClampsTo1Through1440', () => {
    expect(SyncModel.clampInterval(0.0)).toBe(1);
    expect(SyncModel.clampInterval(99999.0)).toBe(1440);
    expect(SyncModel.clampInterval(NaN)).toBe(15);
    expect(SyncModel.clampInterval('abc')).toBe(15);
    expect(SyncModel.clampInterval(' 30 ')).toBe(30);
    expect(SyncModel.intervalChange(webdav, 15.0)).toBeNull();
    expect(SyncModel.intervalChange(webdav, 60.0)?.intervalMin).toBe(60);
  });

  it('secretArgsAndPlaceholderNeverCarryContent', () => {
    expect(SyncModel.secretArgs('')).toBeNull();
    expect(obj(SyncModel.secretArgs('pw')!).password).toBe('pw');
    expect(SyncModel.secretPlaceholder(true, true)).toBe('已保存，留空则不修改');
    expect(SyncModel.secretPlaceholder(false, true)).toBe('如已保存过密码可留空');
    expect(SyncModel.secretPlaceholder(false, false)).toBe('未设置');
  });

  // ── 存储位置 ──

  it('storageBriefShowsTypeHostAndBucket', () => {
    expect(SyncModel.storageBrief(webdav)).toBe('WebDAV · dav.example.com');
    expect(SyncModel.storageBrief(new SyncForm({ wdUrl: 'https://me@h:8080/dav/?x', wdUser: 'u' }))).toBe('WebDAV · h:8080');
    expect(SyncModel.storageBrief(new SyncForm({ kind: BackendKind.S3, s3Endpoint: 'https://s3.example.com/', s3Bucket: ' b ' })))
      .toBe('S3 · s3.example.com · b***');
    expect(SyncModel.storageBrief(new SyncForm())).toBe('未设置');
  });

  it('trailingSlashIsSameLocation', () => {
    expect(SyncModel.backendLocationChanged(webdav, webdav.copy({ wdUrl: 'https://dav.example.com/w/' }))).toBe(false);
    const s3 = new SyncForm({ kind: BackendKind.S3, s3Endpoint: 'https://h:9000', s3Bucket: 'b', s3AccessKeyId: 'k' });
    expect(SyncModel.backendLocationChanged(s3, s3.copy({ s3Endpoint: 'https://h:9000//' }))).toBe(false);
    expect(SyncModel.backendLocationChanged(s3, s3.copy({ s3Bucket: 'c' }))).toBe(true);
    expect(SyncModel.backendLocationChanged(s3, s3.copy({ s3AccessKeyId: 'k2' }))).toBe(true);
    // 与核心指纹一致：区域、前缀、寻址方式不算换位置
    expect(SyncModel.backendLocationChanged(s3, s3.copy({ s3Region: 'auto', s3Prefix: 'p', s3PathStyle: true }))).toBe(false);
    expect(SyncModel.backendLocationChanged(webdav, webdav.copy({ wdUser: 'v' }))).toBe(true);
    // 切换后端类型也算换位置
    expect(SyncModel.backendLocationChanged(webdav, webdav.copy({ kind: BackendKind.S3, s3Endpoint: 'https://s3' }))).toBe(true);
  });

  it('relocatedHintOnlyWhenMovedWithoutSecret', () => {
    const moved = webdav.copy({ wdUrl: 'https://other.example.com/w' });
    expect(SyncModel.relocatedWithoutSecret(webdav, moved, '')).toBe(true);
    expect(SyncModel.relocatedWithoutSecret(webdav, moved, 'pw')).toBe(false);
    // 只切换证书校验、首次配置都不算
    expect(SyncModel.relocatedWithoutSecret(webdav, webdav.copy({ skipCertVerify: true }), '')).toBe(false);
    expect(SyncModel.relocatedWithoutSecret(new SyncForm(), webdav, '')).toBe(false);
    expect(SyncModel.checkWizardStorage(webdav, moved, true, '')).toBe('请填写密码');
  });

  it('connectionTextFollowsTestReply', () => {
    expect(SyncModel.connectionText('{"remote_initialized":true,"joined":true}')).toBe('连接成功，本机已加入');
    expect(SyncModel.connectionText('{"remote_initialized":false}')).toBe('连接成功，存储里还没有同步库，下一步生成同步密钥');
  });

  // ── 清除配置与重置远端 ──

  it('clearConfigSendsConfirm', () => {
    const steps = SyncModel.clearConfigSteps();
    expect(steps.length).toBe(1);
    expect(cmd(steps[0]).op).toBe('clear_config');
    expect(args(steps[0]).confirm).toBe(true);
    // 正在清除时其他命令被拒：只是提示
    expect(SyncModel.failureText('立即同步', '正在清除同步配置，请稍后')).toEqual(pair('正在清除同步配置，请稍后', true));
  });

  it('clearUnknownIsNoticeOthersCarryLabel', () => {
    expect(SyncModel.clearFailure(' 清除仍在进行，结果未知，请稍后刷新同步状态 ')).toEqual(pair(SyncModel.CLEAR_UNKNOWN, true));
    expect(SyncModel.clearFailure('正在同步，请稍后再试')).toEqual(pair('正在同步，请稍后再试', true));
    expect(SyncModel.clearFailure('删不掉')).toEqual(pair('清除同步配置失败：删不掉', false));
  });

  it('residueIsSecretOrSavedBackendNotDeviceId', () => {
    expect(SyncModel.hasResidue(false, new SyncForm())).toBe(false);
    expect(SyncModel.hasResidue(true, new SyncForm())).toBe(true);
    expect(SyncModel.hasResidue(false, webdav)).toBe(true);
    expect(SyncModel.residueText(webdav)).toBe('WebDAV · dav.example.com · 未加入同步');
    expect(SyncModel.residueText(new SyncForm())).toBe('本机留有部分同步配置，可重新配置或清除');
  });

  it('resetNeedsTypedWord', () => {
    expect(SyncModel.resetWordOk(' 重置远端 ')).toBe(true);
    expect(SyncModel.resetWordOk('重置')).toBe(false);
    expect(SyncModel.resetWordOk('')).toBe(false);
  });

  it('maskedKeyHidesLengthAndGroups', () => {
    const masked = SyncModel.maskKey('a-b-c-d-e-f-g-h-i');
    expect(SyncModel.maskKey('abcd-efgh')).toBe(masked);
    expect(masked).not.toContain('-');
    expect(masked).not.toContain('\n');
  });

  // ── 子页路由 ──

  it('flowRoutes', () => {
    expect(SyncFlow.openFrom(SyncFlow.LINK_IMPORT)).toEqual(pair(SyncFlow.LINK_IMPORT.title, null));
    // 二级子页挂在上级下面，返回回到上级；当前页取最深一层
    expect(SyncFlow.openFrom(SyncFlow.PAIR_HOST)).toEqual(pair(SyncFlow.PAIR.title, SyncFlow.PAIR_HOST.title));
    expect(SyncFlow.current(SyncFlow.PAIR.title, SyncFlow.PAIR_HOST.title)).toBe(SyncFlow.PAIR_HOST);
    expect(SyncFlow.current(SyncFlow.PAIR.title, null)).toBe(SyncFlow.PAIR);
    expect(SyncFlow.up(SyncFlow.PAIR.title, SyncFlow.PAIR_HOST.title)).toEqual(pair(SyncFlow.PAIR.title, null));
    expect(SyncFlow.up(SyncFlow.PAIR.title, null)).toEqual(pair(null, null));
    // 上级只有一层：二级子页的上级本身是一级子页
    for (const f of SyncFlow.entries) {
      expect(f.parent?.parent ?? null, f.title).toBeNull();
    }
    expect(SyncFlow.current(null, SyncFlow.LINK_EXPORT.title)).toBe(SyncFlow.LINK_EXPORT);
    expect(SyncFlow.current(null, null)).toBeNull();
    expect(SyncFlow.current('别的页', null)).toBeNull();
    expect(SyncFlow.up(SyncFlow.WIZARD.title, null)).toEqual(pair(null, null));
    expect(SyncFlow.up(SyncFlow.RESET.title, SyncFlow.LINK_IMPORT.title)).toEqual(pair(SyncFlow.RESET.title, null));
  });

  it('serverCardTitleAndSubtitle', () => {
    expect(SyncModel.serverTitle(webdav)).toBe('已配置 · WebDAV');
    expect(SyncModel.serverSubtitle(webdav)).toBe('https://dav.example.com/w*** · 用户 u***');
    expect(SyncModel.serverSubtitle(webdav.copy({ skipCertVerify: true }))).toBe('https://dav.example.com/w*** · 用户 u*** · 跳过证书验证');
    const s3 = new SyncForm({ kind: BackendKind.S3, s3Endpoint: 'https://s3.example.com', s3Bucket: 'b', s3Prefix: 'p' });
    expect(SyncModel.serverTitle(s3)).toBe('已配置 · S3');
    expect(SyncModel.serverSubtitle(s3)).toBe('https://s3.example.com · b***/p***');
    expect(SyncModel.serverSubtitle(s3.copy({ s3Prefix: '', skipCertVerify: true }))).toBe('https://s3.example.com · b*** · 跳过证书验证');
    const o = new SyncForm({ kind: BackendKind.OFFICIAL, officialAccountId: 'u1', officialAccount: 'a***@example.com', skipCertVerify: true });
    expect(SyncModel.serverTitle(o)).toBe('已配置 · 官方同步');
    expect(SyncModel.serverSubtitle(o)).toBe('账号 a***@example.com');
    expect(SyncModel.serverSubtitle(o.copy({ officialAccount: '' }))).toBe('');
  });

  it('flowTitlesAreDistinct', () => {
    expect(new Set(SyncFlow.entries.map((f) => f.title)).size).toBe(SyncFlow.entries.length);
  });

  // ── 同步密钥 ──

  it('keyStepsAndReplies', () => {
    expect(SyncModel.createKeySteps()).toEqual([new CommandStep('create_key')]);
    expect(SyncModel.importKeySteps('  ')).toEqual(new PlanInvalid('请粘贴同步密钥'));
    const steps = runSteps(SyncModel.importKeySteps('abcd-efgh'));
    expect(cmd(steps[0]).op).toBe('import_key');
    expect(args(steps[0]).key).toBe('abcd-efgh');
    expect(steps[1]).toEqual(new ReadStatusStep());
    expect(SyncModel.keyFromReply('{"ok":true,"key":"k"}')).toBe('k');
    expect(SyncModel.keyFromReply('{"key":""}')).toBeNull();
    expect(SyncModel.keyLines('a-b-c-d-e-f-g-h-i')).toBe('a-b-c-d-e-f-g\nh-i');
    expect(SyncModel.keyLines('a-b')).toBe('a-b');
  });

  // ── 向导 ──

  it('wizardStepFlow', () => {
    expect(SyncModel.nextStep(WizStep.STORAGE, false, '', false)).toBe(WizStep.TEST);
    expect(SyncModel.nextStep(WizStep.TEST, false, '', false)).toBe(WizStep.KEY);
    // 已加入、或远端还没有库：先选内容；选完去哪由界面状态记着
    expect(SyncModel.nextStep(WizStep.TEST, true, '', true)).toBe(WizStep.CONTENT);
    expect(SyncModel.nextStep(WizStep.TEST, false, 'empty', false)).toBe(WizStep.CONTENT);
    expect(SyncModel.nextStep(WizStep.CONTENT, true, '', true)).toBe(WizStep.IDENTITY);
    expect(SyncModel.nextStep(WizStep.CONTENT, true, '', false)).toBe(WizStep.DONE);
    // 首台设备生成同步密钥后跳过身份步骤；粘贴加入后先选内容再选身份
    expect(SyncModel.nextStep(WizStep.KEY, false, 'init', false)).toBe(WizStep.DONE);
    expect(SyncModel.nextStep(WizStep.KEY, false, 'import', false)).toBe(WizStep.CONTENT);
    expect(SyncModel.backStep(WizStep.CONTENT)).toBeNull();
    expect(SyncModel.backStep(WizStep.KEY)).toBe(WizStep.STORAGE);
    expect(SyncModel.backStep(WizStep.IDENTITY)).toBeNull();
  });

  it('wizardStorageCheck', () => {
    expect(SyncModel.checkWizardStorage(new SyncForm(), new SyncForm(), false, '')).toBe('请填写存储地址');
    expect(SyncModel.checkWizardStorage(new SyncForm(), webdav, false, '')).toBe('请填写密码');
    expect(SyncModel.checkWizardStorage(new SyncForm(), new SyncForm({ kind: BackendKind.S3, s3Endpoint: 'https://s3' }), false, ''))
      .toBe('请填写 Secret');
    // 已有存储参数、位置没变：可留空用已存密码
    expect(SyncModel.checkWizardStorage(webdav, webdav, false, '')).toBeNull();
    expect(SyncModel.checkWizardStorage(new SyncForm(), webdav, false, 'pw')).toBeNull();
  });

  it('wizardTestStepsEnableAndEndWithStatus', () => {
    const steps = SyncModel.wizardTestSteps(webdav, 'pw');
    expect(obj((steps[0] as SetSettingsStep).json).enabled).toBe(true);
    expect(steps.slice(1, 3).map((s) => cmd(s).op)).toEqual(['set_secret', 'test_connection']);
    expect(steps[steps.length - 1]).toEqual(new ReadStatusStep());
    expect(SyncModel.wizardTestSteps(webdav, '').length).toBe(3);
    expect(SyncModel.canRetryTest(null, 0)).toBe(true);
    expect(SyncModel.canRetryTest(1, 1)).toBe(false);
    expect(SyncModel.canRetryTest(1, 2)).toBe(true);
  });

  // ── 设备与身份 ──

  const devs: SyncDevice[] = [
    dev('pc', { name: '台式机', platform: 'windows', lastSeen: 300, group: 'pc' }),
    dev('pixel', { name: 'Pixel', platform: 'android', lastSeen: 200, group: 'phones', groupName: '手机' }),
    dev('mi', { name: '小米', platform: 'android', lastSeen: 100, group: 'phones' }),
    dev('ipad', { name: 'iPad', platform: 'ios', lastSeen: 400, group: 'ipad' }),
    dev('bad', { readable: false, lastSeen: 500 }),
  ];

  it('currentGroupAndJoinable', () => {
    expect(SyncModel.currentGroupLine('phones', '手机', devs)).toBe('手机 · 2 台');
    expect(SyncModel.currentGroupLine('phones', '', [])).toBe('phones');
    expect(SyncModel.joinableSummary(0)).toBe('没有可加入的其他组');
    expect(SyncModel.joinableSummary(2)).toBe('2 个组可加入');
  });

  it('identityOptionsOnlyListAndroidDevicesAndGroups', () => {
    const r = SyncModel.identityOptions('newphone', devs);
    expect(r.first).toEqual([new IdentityRestore('pixel'), new IdentityRestore('mi'), new IdentityJoin('phones'), new IdentityNewGroup()]);
    expect(r.second).toEqual(new IdentityNewGroup());
  });

  it('identityOptionsForReinstalledDeviceDefaultToRestore', () => {
    const r = SyncModel.identityOptions('pixel', devs, SyncModel.SAME_ID_RESTORE);
    expect(r.first).toEqual([new IdentityRestore('pixel'), new IdentityNewDevice()]);
    expect(r.second).toEqual(new IdentityRestore('pixel'));
  });

  it('sameModelPhoneDefaultsToNewDeviceButStillOffersRestore', () => {
    const st = SyncModel.parseStatus('{"device":"pixel","same_id_default":"new_device"}');
    expect(st.sameIdDefault).toBe(SyncModel.SAME_ID_NEW_DEVICE);
    const r = SyncModel.identityOptions('pixel', devs, st.sameIdDefault);
    expect(r.first).toEqual([new IdentityRestore('pixel'), new IdentityNewDevice()]);
    expect(r.second).toEqual(new IdentityNewDevice());
    // 直接确定 = confirm_identity，核心给本机分 <号>-2
    expect(SyncModel.identityCommands(r.second)).toEqual([new CommandStep('confirm_identity')]);
    const v = SyncModel.identityView(r.first, r.second, 'pixel', devs, LocalDate.of(2026, 1, 2), SyncZone.UTC);
    expect(v.defaultMode).toBe(1);
    expect(v.mine.startsWith('恢复为 pixel')).toBe(true);
  });

  it('sameIdDefaultRestoreOnlyWhenCoreSaysSo', () => {
    // 缺省按作为新设备：宁可多出一台，不顶替别人
    expect(SyncModel.parseStatus('{"device":"pixel"}').sameIdDefault).toBe(SyncModel.SAME_ID_NEW_DEVICE);
    expect(SyncModel.identityOptions('pixel', devs).second).toEqual(new IdentityNewDevice());
    const d = SyncModel.identityOptions('pixel', devs, SyncModel.SAME_ID_RESTORE).second;
    expect(d).toEqual(new IdentityRestore('pixel'));
  });

  it('importBusyIsNoticeForAnyCommand', () => {
    expect(SyncModel.failureText('保存同步间隔', '正在导入配置文本，请稍后')).toEqual(pair('正在导入配置文本，请稍后', true));
    expect(SyncModel.importLinkFailure('正在导入配置文本，请稍后')).toEqual(pair('正在导入配置文本，请稍后', true));
    expect(SyncModel.IMPORT_UNKNOWN).toBe('导入仍在进行，结果未知，请稍后刷新同步状态');
  });

  it('tooNewEncryptedShowsOnlyUpgradeHint', () => {
    const v = SyncModel.parseInspect('{"encrypted":true,"error_code":"too_new","error":"配置文本来自更新版本的清风输入法，请先升级本机"}');
    expect(v).toEqual(new LinkInspectBad(SyncModel.LINK_ERR_TOO_NEW));
    expect((v as LinkInspectBad).message).not.toContain('口令');
  });

  it('invalidSettingsInspectStaysOnFormWithReason', () => {
    const v = SyncModel.parseInspect(
      '{"encrypted":false,"error_code":"invalid_settings","error":"WebDAV 明文 http 只允许内网地址","backend":{"type":"webdav","url":"http://***@1.2.3.4/","user":"u"}}',
    );
    expect(v).toEqual(new LinkInspectBad('WebDAV 明文 http 只允许内网地址'));
  });

  it('selfComesFromIsSelfNotFromId', () => {
    // 未确认身份时同号条目 is_self=false：不算本机，但核心标为不可移除
    const list = SyncModel.parseDevices('{"devices":[{"id":"pixel","name":"A","is_self":false,"removable":false}]}');
    expect(list.length).toBe(1);
    expect(list[0].isSelf).toBe(false);
    expect(list[0].removable).toBe(false);
    // 缺 removable 按不可移除
    const old = SyncModel.parseDevices('{"devices":[{"id":"a","is_self":true},{"id":"b"},{"id":"c","removable":true}]}');
    expect(old.slice().sort((a, b) => (a.id < b.id ? -1 : 1)).map((d) => d.removable)).toEqual([false, false, true]);
  });

  it('identityChoiceMapsToCommands', () => {
    const claim = SyncModel.identityCommands(new IdentityRestore('pixel'))[0];
    expect(claim.op).toBe('claim_device');
    expect(args(claim).dev).toBe('pixel');
    const join = SyncModel.identityCommands(new IdentityJoin('phones'))[0];
    expect(join.op).toBe('join_group');
    expect(args(join).mode).toBe('theirs');
    expect(SyncModel.identityCommands(new IdentityNewGroup())).toEqual([new CommandStep('confirm_identity')]);
    expect(SyncModel.identityCommands(new IdentityNewDevice())).toEqual([new CommandStep('confirm_identity')]);
  });

  it('identityViewAndPick', () => {
    const today = LocalDate.of(2026, 1, 2);
    const r = SyncModel.identityOptions('newphone', devs);
    const v = SyncModel.identityView(r.first, r.second, 'newphone', devs, today, SyncZone.UTC);
    expect(v.devices.map((p) => p.first)).toEqual(['pixel', 'mi']);
    expect(v.groups.length).toBe(1);
    expect(v.groups[0].second).toBe('手机 · 2 台');
    expect(v.defaultMode).toBe(2);
    expect(SyncModel.identityPick(v, 0, 1, 0)).toEqual(new IdentityRestore('mi'));
    expect(SyncModel.identityPick(v, 1, 0, 0)).toEqual(new IdentityJoin('phones'));
    expect(SyncModel.identityPick(v, 2, 0, 0)).toEqual(new IdentityNewGroup());
    expect(SyncModel.identityPick(v, 0, 9, 0)).toBeNull();
    const m = SyncModel.identityOptions('pixel', devs);
    const mine = SyncModel.identityView(m.first, m.second, 'pixel', devs, today, SyncZone.UTC);
    expect(mine.mine.startsWith('恢复为 pixel')).toBe(true);
    expect(SyncModel.identityPick(mine, 1, 0, 0)).toEqual(new IdentityNewDevice());
  });

  it('groupDevicesPutsMineFirstAndNamesGroups', () => {
    const groups = SyncModel.groupDevices(devs, 'phones');
    expect(groups[0].id).toBe('phones');
    expect(groups[0].name).toBe('手机');
    expect(groups[0].devices.map((d) => d.id)).toEqual(['pixel', 'mi']);
    expect(SyncModel.groupLine('phones', '手机', devs)).toBe('手机 · 2 台设备');
    expect(SyncModel.groupLine('g', '', [])).toBe('g');
  });

  it('joinableGroupsOnlyAndroidAndNotMine', () => {
    const more = devs.concat([dev('tab', { name: '平板', platform: 'android', lastSeen: 50, group: 'tabs' })]);
    expect(SyncModel.joinableGroups('tabs', more).map((g) => g.id)).toEqual(['phones']);
    expect(SyncModel.joinableGroups('phones', more).map((g) => g.id)).toEqual(['tabs']);
  });

  it('groupChangeCommands', () => {
    const join = SyncModel.groupChangeCommands(new GroupJoin('phones', false))[0];
    expect(join.op).toBe('join_group');
    expect(args(join).mode).toBe('mine');
    expect(SyncModel.groupChangeCommands(new GroupNewGroup(''))).toEqual([new CommandStep('leave_group', '{}')]);
    expect(args(SyncModel.groupChangeCommands(new GroupNewGroup('新组'))[0]).name).toBe('新组');
    const rename = SyncModel.groupChangeCommands(new GroupRename('家里'))[0];
    expect(rename.op).toBe('set_group_name');
    expect(args(rename).name).toBe('家里');
  });

  it('deviceIdAndNameStepsOnlySendChanges', () => {
    const saved = webdav.copy({ deviceName: 'Pixel' });
    expect(SyncModel.deviceIdSteps('pixel', 'Pixel')).toEqual(new PlanInvalid('设备号只能用小写字母、数字和短横线'));
    expect(SyncModel.deviceIdSteps('pixel', '-p')).toEqual(new PlanInvalid('设备号不能以短横线开头或结尾'));
    expect(SyncModel.deviceIdSteps('pixel', ' pixel ')).toEqual(new PlanRun([]));
    const id = only(SyncModel.deviceIdSteps('pixel', 'pixel-2'));
    expect(cmd(id).op).toBe('rename_device');
    expect(args(id).id).toBe('pixel-2');
    expect(SyncModel.deviceNameSteps(saved, ' Pixel ')).toEqual(new PlanRun([]));
    const name = only(SyncModel.deviceNameSteps(saved, '新名'));
    expect(obj((name as SetSettingsStep).json).device_name).toBe('新名');
    expect(SyncModel.deviceNameSteps(saved, '长'.repeat(SyncModel.DEVICE_NAME_MAX + 1))).toBeInstanceOf(PlanInvalid);
  });

  // 四种对话框：初值、没变直接关、不合法给原因、合法给对应命令
  it('fieldDialogPlans', () => {
    const saved = webdav.copy({ deviceName: 'Pixel' });
    expect(SyncModel.fieldInitial(EditField.NAME, 'pixel', saved, '家里')).toBe('Pixel');
    expect(SyncModel.fieldInitial(EditField.DEVICE_ID, 'pixel', saved, '家里')).toBe('pixel');
    expect(SyncModel.fieldInitial(EditField.GROUP_NEW, 'pixel', saved, '家里')).toBe('');
    expect(SyncModel.fieldInitial(EditField.GROUP_RENAME, 'pixel', saved, '家里')).toBe('家里');

    // 还没读到本机设备号时不发改号
    expect(SyncModel.fieldPlan(EditField.DEVICE_ID, 'pixel-2', '', saved, '')).toBeInstanceOf(PlanInvalid);
    expect(cmd(only(SyncModel.fieldPlan(EditField.DEVICE_ID, 'pixel-2', 'pixel', saved, ''))).op).toBe('rename_device');
    expect(SyncModel.fieldPlan(EditField.NAME, 'Pixel', 'pixel', saved, '')).toEqual(new PlanRun([]));

    // 新建组：组名可空
    const leave = only(SyncModel.fieldPlan(EditField.GROUP_NEW, ' ', 'pixel', saved, '家里'));
    expect(cmd(leave).op).toBe('leave_group');
    expect(cmd(leave).args).toBe('{}');
    expect(args(only(SyncModel.fieldPlan(EditField.GROUP_NEW, '办公室', 'pixel', saved, ''))).name).toBe('办公室');

    // 重命名：不能为空，与现名相同不发
    expect(SyncModel.fieldPlan(EditField.GROUP_RENAME, '  ', 'pixel', saved, '家里')).toEqual(new PlanInvalid('组名不能为空'));
    expect(SyncModel.fieldPlan(EditField.GROUP_RENAME, ' 家里 ', 'pixel', saved, '家里')).toEqual(new PlanRun([]));
    expect(cmd(only(SyncModel.fieldPlan(EditField.GROUP_RENAME, '公司', 'pixel', saved, '家里'))).op).toBe('set_group_name');
  });

  // 对话框里的说明一行写得下
  it('fieldHintsAreShort', () => {
    for (const f of EditField.entries) {
      expect(f.hint.length, f.title).toBeLessThanOrEqual(28);
    }
  });

  it('resetReadyNeedsWordKeyAndIdle', () => {
    expect(SyncModel.resetReady('', '', false)).toBe(false);
    expect(SyncModel.resetReady(' 重置远端 ', '', false)).toBe(true);
    // 忙时不可点
    expect(SyncModel.resetReady('重置远端', '', true)).toBe(false);
    // 指定的密钥不合法
    expect(SyncModel.resetReady('重置远端', 'abc', false)).toBe(false);
    expect(SyncModel.resetReady('重置远端', 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567ABCDEFGHIJKLMNOPQRST', false)).toBe(true);
  });

  it('usageValuePlacement', () => {
    expect(SyncModel.usageValueInline('12.5 MB')).toBe(true);
    expect(SyncModel.usageValueInline(SyncModel.UNREFERENCED_UNKNOWN)).toBe(true);
    expect(SyncModel.usageValueInline('学习数据 1.0 KB · 打字统计 2.0 KB')).toBe(false);
    expect(SyncModel.purgeConfirmText(2)).toBe('将清除 2 台设备留在存储里的数据，无法恢复。');
  });

  it('groupNameChecks', () => {
    expect(SyncModel.checkGroupName(' ', true).second).toBe('组名不能为空');
    expect(SyncModel.checkGroupName(' ', false).second).toBeNull();
    expect(SyncModel.checkGroupName('字'.repeat(65), false).second).toBe('组名不能超过 64 个字');
  });

  it('deviceDetailAndLastSeen', () => {
    const zone = SyncZone.UTC;
    const today = LocalDate.of(2026, 1, 2);
    const noon = today.epochSecondAt(12, 30, zone);
    expect(SyncModel.lastSeenText(noon, today, zone)).toBe('今天 12:30');
    expect(SyncModel.lastSeenText(noon - 86400, today, zone)).toBe('昨天 12:30');
    expect(SyncModel.lastSeenText(0, today, zone)).toBe('最后在线未知');
    expect(dev('p', { name: 'P', platform: 'android', appVersion: 'v1.2', lastSeen: noon }).detail(today, zone)).toBe('Android · v1.2 · 今天 12:30');
    expect(dev('x', { readable: false }).title).toBe('未知设备（无法解密）');
  });

  it('outdatedDeviceDetailAndParse', () => {
    const zone = SyncZone.UTC;
    const today = LocalDate.of(2026, 1, 2);
    const noon = today.epochSecondAt(12, 30, zone);
    expect(dev('w', { name: 'W', platform: 'windows', appVersion: '0.1', lastSeen: noon, outdated: true }).detail(today, zone))
      .toBe('Windows · v0.1 · 需要更新 · 今天 12:30');
    // 不可读设备不加「需要更新」
    expect(dev('x', { readable: false, outdated: true }).detail(today, zone)).toBe('最后在线未知');
    const list = SyncModel.parseDevices('{"devices":[{"id":"a","level":1,"outdated":true},{"id":"b","level":2}]}');
    expect(list.filter((d) => d.id === 'a')[0].outdated).toBe(true);
    expect(list.filter((d) => d.id === 'b')[0].outdated).toBe(false);
  });

  it('parseDevicesSortsSelfFirst', () => {
    const list = SyncModel.parseDevices(
      '{"devices":[{"id":"a","last_seen":5},{"id":"me","is_self":true,"last_seen":1,"group":"g","group_name":"组"},{"id":"","last_seen":9}]}',
    );
    expect(list.map((d) => d.id)).toEqual(['me', 'a']);
    expect(list[0].groupName).toBe('组');
  });

  it('keyboardSyncIntervalFollowsSettings', () => {
    expect(SyncModel.intervalSecs('{"settings":{"enabled":true}}')).toBe(15 * 60);
    expect(SyncModel.intervalSecs('{"settings":{"interval_min":30}}')).toBe(30 * 60);
    expect(SyncModel.intervalSecs('{"settings":{"interval_min":99999}}')).toBe(1440 * 60);
    expect(SyncModel.intervalSecs('{"settings":{"interval_min":0}}')).toBe(60);
    expect(SyncModel.intervalSecs('不是 JSON')).toBe(15 * 60);
  });

  // ── 同步内容、已移除设备、空间占用 ──

  const usageJson = `
        {"installed":true,"joined":true,
         "removed_with_data":["old1","old2"],
         "usage":{"computed_at":1000,"total":1536,"blobs":2048,"blobs_unreferenced":512,
           "devices":[{"id":"d1","learned":1024,"stats":10},{"id":"gone","learned":0,"stats":2048}],
           "other":100,
           "provider":{"used":3145728,"available":1073741824}},
         "usage_busy":true,"usage_error":"超时"}
    `;

  it('statusParsesRemovedAndUsage', () => {
    const s = SyncModel.parseStatus(usageJson);
    expect(s.removedWithData).toEqual(['old1', 'old2']);
    expect(s.usageBusy).toBe(true);
    expect(s.usageError).toBe('超时');
    const u = s.usage!;
    expect(u.total).toBe(1536);
    expect(u.blobsUnreferenced).toBe(512);
    expect(u.devices.map((d) => d.id)).toEqual(['d1', 'gone']);
    expect(u.provider!.available).toBe(1073741824);
    expect(u.provider!.quota).toBeNull();
  });

  it('statusWithoutNewFieldsIsEmpty', () => {
    const s = SyncModel.parseStatus('{"joined":true}');
    expect(s.removedWithData.length).toBe(0);
    expect(s.usage).toBeNull();
    expect(s.usageBusy).toBe(false);
    expect(s.usageError).toBeNull();
  });

  it('usageSizeUnits', () => {
    expect(SyncModel.usageSize(0)).toBe('0 B');
    expect(SyncModel.usageSize(1023)).toBe('1023 B');
    expect(SyncModel.usageSize(1024)).toBe('1.0 KB');
    expect(SyncModel.usageSize(1536)).toBe('1.5 KB');
    expect(SyncModel.usageSize(3 * 1024 * 1024)).toBe('3.0 MB');
    expect(SyncModel.usageSize(2 * 1024 * 1024 * 1024)).toBe('2.0 GB');
    expect(SyncModel.usageSize(2048 * 1024 * 1024 * 1024)).toBe('2048.0 GB');
  });

  it('usageLineRules', () => {
    const base = SyncModel.parseStatus(usageJson);
    expect(SyncModel.usageLine(base)).toBe('统计中…');
    const idle = base.copy({ usageBusy: false });
    expect(SyncModel.usageLine(idle)).toBe('已用 1.5 KB · 网盘剩余 1.0 GB');
    expect(SyncModel.usageLine(idle.copy({ usage: null }))).toBe('未统计');
    // 没有剩余：只给已用
    const noFree = idle.copy({ usage: idle.usage!.copy({ provider: null }) });
    expect(SyncModel.usageLine(noFree)).toBe('已用 1.5 KB');
    // 只有总容量：剩余 = 容量 - 已用
    const quota = idle.usage!.copy({ provider: new ProviderUsage(1024, null, 3072) });
    expect(SyncModel.usageLine(idle.copy({ usage: quota }))).toBe('已用 1.5 KB · 网盘剩余 2.0 KB');
  });

  it('usageDescShowsTimeAndError', () => {
    const zone = SyncZone.UTC;
    const today = LocalDate.of(2026, 1, 2);
    const noon = today.epochSecondAt(12, 30, zone);
    const s0 = SyncModel.parseStatus(usageJson);
    const s = s0.copy({ usage: s0.usage!.copy({ computedAt: noon }) });
    expect(SyncModel.usageDesc(s, today, zone)).toBe('统计于今天 12:30；上次统计失败：超时');
    expect(SyncModel.usageDesc(s.copy({ usageError: null }), today, zone)).toBe('统计于今天 12:30');
    expect(SyncModel.usageDesc(s.copy({ usage: null }), today, zone)).toBe('上次统计失败：超时');
    expect(SyncModel.usageDesc(s.copy({ usage: null, usageError: null }), today, zone)).toBe('');
  });

  it('officialUsageRowsMatchAccountLine', () => {
    const o = new SyncOfficial({ used: 3 * 1024 * 1024, quota: 500 * 1024 * 1024 });
    expect(SyncModel.officialUsageLine(o)).toBe('3.0 MB / 500.0 MB');
    expect(SyncModel.officialUsageRows(o)).toEqual([
      pair('已用', '3.0 MB'), pair('剩余', '497.0 MB'), pair('总容量', '500.0 MB'),
    ]);
  });

  it('usageRowsFullDetail', () => {
    const u = SyncModel.parseStatus(usageJson).usage!;
    const roster = [dev('d1', { name: '我的手机' })];
    expect(SyncModel.usageRows(u, roster)).toEqual([
      pair('合计', '1.5 KB'),
      pair('文件数据', '2.0 KB'),
      pair('其中等待回收的旧版本', '512 B'),
      pair('我的手机', '学习数据 1.0 KB · 打字统计 10 B'),
      pair('已移除的设备（gone）', '学习数据 0 B · 打字统计 2.0 KB'),
      pair('其他', '100 B'),
      pair('此目录已用', '3.0 MB'),
      pair('网盘剩余', '1.0 GB'),
    ]);
  });

  it('usageRowsUnknownUnreferencedAndNoProvider', () => {
    const u = new SyncUsage({ total: 1, blobs: 1, blobsUnreferenced: null, devices: [], other: 0, provider: null });
    const rows = SyncModel.usageRows(u, []);
    expect(rows.filter((r) => r.first === '其中等待回收的旧版本')[0].second).toBe('暂时无法统计');
    expect(rows.some((r) => r.first === '此目录已用')).toBe(false);
  });

  it('usageRowsWebdavOnlyUsedAndFree', () => {
    const wd = new SyncUsage({ provider: new ProviderUsage(1024, 2048, null) });
    const labels = SyncModel.usageRows(wd, []).map((r) => r.first);
    expect(labels.includes('此目录已用') && labels.includes('网盘剩余')).toBe(true);
    expect(labels.includes('总容量')).toBe(false);
    const official = new SyncUsage({ provider: new ProviderUsage(1024, null, 4096) });
    const rows = SyncModel.usageRows(official, []);
    expect(rows[rows.length - 1].first).toBe('总容量');
  });

  it('deviceUsageLabelRules', () => {
    const roster = [dev('a', { name: '手机' }), dev('b', { name: '', readable: false }), dev('c', { name: '  ' })];
    expect(SyncModel.deviceUsageLabel('a', roster)).toBe('手机');
    expect(SyncModel.deviceUsageLabel('b', roster)).toBe('b');
    expect(SyncModel.deviceUsageLabel('c', roster)).toBe('c');
    expect(SyncModel.deviceUsageLabel('x', roster)).toBe('已移除的设备（x）');
    // 名册没取到：只显示设备号
    expect(SyncModel.deviceUsageLabel('x', [])).toBe('x');
  });

  it('devicesSummaryCountsGroupsAndPurge', () => {
    const d = new SyncDevice('a', { group: 'g1' });
    expect(SyncModel.devicesSummary([], '', 0)).toBe('读取中…');
    expect(SyncModel.devicesSummary([], '超时', 0)).toBe('读取失败');
    expect(SyncModel.devicesSummary([d], '超时', 0)).toBe('共 1 台');
    const two = [d, new SyncDevice('b', { group: 'g1' }), new SyncDevice('c', { group: 'g2' })];
    expect(SyncModel.devicesSummary(two, '', 0)).toBe('共 3 台 · 2 组');
    expect(SyncModel.devicesSummary(two, '', 1)).toBe('共 3 台 · 2 组 · 有数据待清理');
    for (const t of [SyncModel.devicesSummary(two, '', 12), SyncModel.RECONFIGURE_DESC, SyncModel.ACCOUNT_CENTER_DESC,
      SyncModel.RELOGIN_DESC]) {
      expect(t.length, t).toBeLessThanOrEqual(20);
    }
  });

  it('accountCenterOnlyForOfficialHttps', () => {
    const official = new SyncForm({ kind: BackendKind.OFFICIAL });
    const st = new SyncStatus({ official: new SyncOfficial({ manageUrl: 'https://x.example/m' }) });
    expect(SyncModel.accountCenterUrl(official, st)).toBe('https://x.example/m');
    // 非官方不出；只开 https；还没取到账号状态不出
    expect(SyncModel.accountCenterUrl(webdav, st)).toBeNull();
    expect(SyncModel.accountCenterUrl(official,
      new SyncStatus({ official: new SyncOfficial({ manageUrl: 'http://x.example/m' }) }))).toBeNull();
    expect(SyncModel.accountCenterUrl(official, new SyncStatus())).toBeNull();
  });

  it('usageDetailOnlyAfterCounted', () => {
    expect(SyncModel.usageHasDetail(new SyncStatus())).toBe(false);
    expect(SyncModel.usageHasDetail(SyncModel.parseStatus(usageJson))).toBe(true);
  });

  it('purgeNestsUnderDevices', () => {
    expect(SyncFlow.openFrom(SyncFlow.PURGE)).toEqual(pair(SyncFlow.DEVICES.title, SyncFlow.PURGE.title));
    expect(SyncFlow.up(SyncFlow.DEVICES.title, SyncFlow.PURGE.title)).toEqual(pair(SyncFlow.DEVICES.title, null));
    expect(SyncFlow.openFrom(SyncFlow.GROUP_JOIN)).toEqual(pair(SyncFlow.GROUP.title, SyncFlow.GROUP_JOIN.title));
    expect(SyncFlow.current(SyncFlow.GROUP.title, SyncFlow.GROUP_JOIN.title)).toBe(SyncFlow.GROUP_JOIN);
  });

  it('purgeSummaryHidesWhenEmpty', () => {
    expect(SyncModel.purgeSummary([])).toBe('');
    expect(SyncModel.purgeSummary(['a', 'b'])).toBe('已移除设备的数据：2 台');
  });

  it('purgeCommandsOnePerDevice', () => {
    const steps = SyncModel.purgeSteps(['a', 'b']);
    expect(steps.map((s) => cmd(s).op)).toEqual(['purge_device', 'purge_device']);
    expect(steps.map((s) => args(s).device)).toEqual(['a', 'b']);
    expect(SyncModel.PURGE_WARN).toContain('无法恢复');
  });

  it('purgeFailureTextNamesProgressAndDevice', () => {
    const ds = ['old-a', 'old-b', 'old-c'];
    expect(SyncModel.purgeFailure(1, ds, '网络错误')).toBe('已清除 1 台，old-b 失败：网络错误');
    expect(SyncModel.purgeFailure(0, ds, 'x')).toBe('已清除 0 台，old-a 失败：x');
    expect(SyncModel.purgeFailure(0, [], 'x')).toBe('已清除 0 台，? 失败：x');
  });

  it('refreshUsageEnabledOnlyWhenIdle', () => {
    const idle = new SyncStatus({ phase: 'idle' });
    expect(SyncModel.canRefreshUsage(idle, false)).toBe(true);
    expect(SyncModel.canRefreshUsage(idle, true)).toBe(false);
    expect(SyncModel.canRefreshUsage(idle.copy({ usageBusy: true }), false)).toBe(false);
    expect(SyncModel.canRefreshUsage(idle.copy({ phase: 'syncing' }), false)).toBe(false);
  });

  it('intervalDescMentionsLearnedLimit', () => {
    expect(SyncModel.INTERVAL_DESC.endsWith('学习数据最多每 30 分钟同步一次')).toBe(true);
  });

  it('contentDefaultsAllOnAndIsOmittedWhenAllOn', () => {
    const f = SyncModel.parseForm('{"settings":{"enabled":true}}');
    expect(f.content).toEqual(new SyncContent());
    expect(obj(f.toSettingsJson())).not.toHaveProperty('content');
    // 全开时原先写过的 content 也被清掉
    const withOld = SyncModel.parseForm('{"settings":{"content":{"learned":false}}}');
    expect(withOld.content.learned).toBe(false);
    expect(obj(withOld.copy({ content: new SyncContent() }).toSettingsJson())).not.toHaveProperty('content');
  });

  it('contentSwitchOnlyChangesContent', () => {
    const saved = SyncModel.parseForm(
      '{"settings":{"enabled":true,"interval_min":20,"device_name":"我的手机","future":1,"backend":{"type":"webdav","url":"https://d/","user":"u"}}}',
    );
    const steps = SyncModel.contentSwitchSteps(saved, new SyncContent({ stats: false }));
    expect(steps.length).toBe(1);
    const out = obj((steps[0] as SetSettingsStep).json);
    const c = out.content;
    expect(c.learned && c.completion).toBe(true);
    expect(c.stats).toBe(false);
    expect(out.interval_min).toBe(20);
    expect(out.device_name).toBe('我的手机');
    expect(out.future).toBe(1);
    expect(out.backend.url).toBe('https://d/');
    // 保存后读回
    expect(SyncModel.parseForm(JSON.stringify(out)).content.stats).toBe(false);
  });

  // ───────────── 设备名与配置文本 ─────────────

  it('displayNamePrefersRosterNameThenSetting', () => {
    const saved = new SyncForm({ deviceName: '设置里的名字' });
    const st = SyncModel.parseStatus('{"device":"pixel-8","device_name":"小明的 Pixel"}');
    expect(st.deviceName).toBe('小明的 Pixel');
    expect(SyncModel.displayName(st, saved)).toBe('小明的 Pixel');
    expect(SyncModel.displayName(new SyncStatus(), saved)).toBe('设置里的名字');
    expect(SyncModel.displayName(new SyncStatus(), new SyncForm())).toBe('未设置');
  });

  it('deviceModelDoesNotRepeatManufacturer', () => {
    expect(SyncModel.deviceModel('Google', 'Pixel 8')).toBe('Google Pixel 8');
    expect(SyncModel.deviceModel('Xiaomi', 'xiaomi 14')).toBe('xiaomi 14');
    expect(SyncModel.deviceModel('', 'sdk_gphone64_x86_64')).toBe('sdk_gphone64_x86_64');
    expect(SyncModel.deviceModel(' HUAWEI ', '')).toBe('HUAWEI');
  });

  it('linkPassphraseDetectionToleratesChatNoise', () => {
    expect(SyncModel.linkNeedsPassphrase('windinput-sync#AAAA')).toBe(false);
    expect(SyncModel.linkNeedsPassphrase('windinput-sync#e1.AAAA')).toBe(true);
    // 前缀前有别的文字、大小写不同、中间插了空格换行与零宽字符
    expect(SyncModel.linkNeedsPassphrase('配置：WindInput-Sync #\n e​1.AAAA')).toBe(true);
    expect(SyncModel.linkNeedsPassphrase('e1.AAAA')).toBe(false);
    expect(SyncModel.linkNeedsPassphrase('')).toBe(false);
  });

  it('inspectValidatesBeforeSendingAndImportPassesTextThrough', () => {
    expect(SyncModel.inspectLinkSteps('  ', '')).toEqual(new PlanInvalid('请粘贴配置文本'));
    expect(SyncModel.inspectLinkSteps('abcd-efgh', '')).toEqual(new PlanInvalid(SyncModel.LINK_ERR_BROKEN));

    const plain = runSteps(SyncModel.inspectLinkSteps(' windinput-sync#XYZ\n', ''));
    expect(plain.length).toBe(1);
    expect(cmd(plain[0]).op).toBe('inspect_link');
    // 原文交给核心解析，不加口令时不带该字段
    expect(args(plain[0]).link).toBe(' windinput-sync#XYZ\n');
    expect(args(plain[0])).not.toHaveProperty('passphrase');

    // 口令原样透传；解析一律带 reveal，用来预填向导
    const withPass = runSteps(SyncModel.inspectLinkSteps('windinput-sync#e1.XYZ', ' p w '));
    expect(args(withPass[0]).passphrase).toBe(' p w ');
    expect(args(withPass[0]).reveal).toBe(true);
  });

  it('inspectReplyDecidesPassphraseOrConfirm', () => {
    const need = SyncModel.parseInspect('{"encrypted":true,"error_code":"need_passphrase","error":"这段配置文本设了口令，请输入口令"}');
    expect(need).toEqual(new LinkInspectNeedPassphrase(SyncModel.LINK_ERR_NEED_PASSPHRASE));
    const bad = SyncModel.parseInspect('{"encrypted":true,"error_code":"bad_passphrase","error":"口令不对"}');
    expect(bad).toEqual(new LinkInspectNeedPassphrase('口令不对'));
    expect(SyncModel.parseInspect('{"error_code":"broken","error":"配置文本不完整或已损坏，请重新复制完整内容"}'))
      .toEqual(new LinkInspectBad(SyncModel.LINK_ERR_BROKEN));
    expect(SyncModel.parseInspect('{"encrypted":false,"error_code":"too_new","error":"x"}') instanceof LinkInspectBad).toBe(true);
    expect(SyncModel.parseInspect('坏的') instanceof LinkInspectBad).toBe(true);
    // 核心没报 too_new 的未知类型也按版本过新提示
    expect(SyncModel.parseInspect('{"encrypted":false,"backend":{"type":"future"}}'))
      .toEqual(new LinkInspectBad(SyncModel.LINK_ERR_TOO_NEW));

    const dav = SyncModel.parseInspect(
      '{"encrypted":true,"backend":{"type":"webdav","url":"https://dav.example.com/d/","user":"u1"},"skip_cert_verify":true}',
    ) as LinkInspectOk;
    expect(dav).toEqual(new LinkInspectOk(true, BackendKind.WEBDAV, 'https://dav.example.com/d/', 'u1', true));
    const s3 = SyncModel.parseInspect(
      '{"encrypted":false,"backend":{"type":"s3","endpoint":"https://s3.x","region":"","bucket":"b","prefix":"p","access_key_id":"AK","path_style":false},"skip_cert_verify":false}',
    ) as LinkInspectOk;
    expect(s3.location).toBe('https://s3.x · b/p');
    expect(s3.account).toBe('AK');
  });

  it('importConfirmShowsStorageAndWarnsWhenReplacing', () => {
    const p = new LinkInspectOk(true, BackendKind.WEBDAV, 'https://dav.example.com/d/', 'u1', true);
    const fresh = SyncModel.importConfirmText(p, false);
    expect(fresh.includes('https://dav.example.com/d/') && fresh.includes('u1') && fresh.includes('跳过证书验证')).toBe(true);
    expect(fresh).toContain(SyncModel.LINK_TRUST_WARN);
    expect(fresh).not.toContain(SyncModel.LINK_REPLACE_WARN);
    expect(SyncModel.importConfirmText(p, true)).toContain(SyncModel.LINK_REPLACE_WARN);
    expect(SyncModel.importConfirmText(p.withSkipCertVerify(false), false)).not.toContain('跳过证书验证');
  });

  it('exportChecksPassphraseLengthAndReadsEncryptedFlag', () => {
    expect(obj(SyncModel.exportLinkArgs(''))).not.toHaveProperty('passphrase');
    expect(obj(SyncModel.exportLinkArgs('   '))).not.toHaveProperty('passphrase');
    expect(SyncModel.exportLinkSteps('1234567')).toEqual(new PlanInvalid('口令至少 8 个字符'));
    expect(args(runSteps(SyncModel.exportLinkSteps('12345678'))[0]).passphrase).toBe('12345678');
    // 中文按字符计；先去首尾空白再数
    expect(SyncModel.checkPassphrase('八个汉字的口令啊')).toBeNull();
    expect(SyncModel.checkPassphrase('  1234567  ')).toBe('口令至少 8 个字符');
    expect(SyncModel.checkPassphrase(' 12345678 ')).toBeNull();
    expect(SyncModel.exportCopiedText(true).endsWith('粘贴后请清空剪贴板')).toBe(true);
    expect(args(runSteps(SyncModel.exportLinkSteps(''))[0])).not.toHaveProperty('passphrase');
    expect(SyncModel.exportReply('{"link":"windinput-sync#e1.X","encrypted":true}')).toEqual(pair('windinput-sync#e1.X', true));
    expect(SyncModel.exportReply('{"link":""}')).toBeNull();
    expect(SyncModel.exportReply('坏的')).toBeNull();
    expect(SyncModel.exportCopiedText(true)).toContain('已加口令');
    expect(SyncModel.exportCopiedText(false)).toContain('未加口令');
  });

  it('importFailuresUnknownIsNoticeOthersShownAsIs', () => {
    expect(SyncModel.importLinkFailure(SyncModel.IMPORT_UNKNOWN)).toEqual(pair(SyncModel.IMPORT_UNKNOWN, true));
    expect(SyncModel.importLinkFailure('正在同步，请稍后再试')).toEqual(pair('正在同步，请稍后再试', true));
    expect(SyncModel.importLinkFailure('口令不对')).toEqual(pair('口令不对', false));
    expect(SyncModel.importLinkFailure('同步密钥不对')).toEqual(pair('同步密钥不对', false));
    expect(SyncModel.importLinkFailure('认证失败：401')).toEqual(pair('导入配置文本失败：认证失败：401', false));
    const adopt = '配置已导入，但读取同步设置失败：权限不足';
    expect(SyncModel.importLinkFailure(adopt)).toEqual(pair(adopt, false));
  });

  // ───────────── 官方同步 ─────────────

  const zone = SyncZone.UTC;
  const today = LocalDate.of(2026, 1, 10);

  it('selectableHasOfficialFirst', () => {
    expect(BackendKind.selectable[0]).toBe(BackendKind.OFFICIAL);
    expect(BackendKind.OFFICIAL.label).toBe('官方同步');
    expect(BackendKind.OFFICIAL.desc).toBe('用清风账号登录，空间由清风托管');
    expect(BackendKind.of('official')).toBe(BackendKind.OFFICIAL);
  });

  it('officialFormRoundTrip', () => {
    const f = SyncModel.parseForm('{"settings":{"enabled":true,"backend":{"type":"official","account_id":" u1 ","account":"a***@example.com"},"x_new":1}}');
    expect(f.kind).toBe(BackendKind.OFFICIAL);
    expect(f.officialAccountId).toBe(' u1 ');
    expect(f.backendBlank).toBe(false);
    const b = obj(f.toSettingsJson()).backend;
    expect(b.type).toBe('official');
    expect(b.account_id).toBe('u1');
    expect(b.account).toBe('a***@example.com');
    expect(obj(f.toSettingsJson()).x_new).toBe(1);
    // 没登录过：账号号为空算未配置
    expect(new SyncForm({ kind: BackendKind.OFFICIAL }).backendBlank).toBe(true);
    expect(SyncModel.storageBrief(f.copy({ officialAccountId: 'u1' }))).toBe('官方同步 · a***@example.com');
    expect(SyncModel.storageBrief(f.copy({ officialAccount: '' }))).toBe('官方同步');
  });

  it('parseStatusOfficialAndLogin', () => {
    const s = SyncModel.parseStatus(
      `{"phase":"idle","official":{"account":"a***@example.com","used":1048576,"quota":5242880,"state":"active","expires_at":1800000000,"manage_url":"https://x.example/m"},
            "login":{"id":3,"state":"waiting","method":"app","url":"https://x.example/auth","user_code":"","expires_at":1800000300,"account_id":"","error":""}}`,
    );
    const o = s.official!;
    expect(o.used).toBe(1048576);
    expect(o.quota).toBe(5242880);
    expect(o.expiresAt).toBe(1800000000);
    expect(o.purgeAt).toBeNull();
    expect(o.manageUrl).toBe('https://x.example/m');
    expect(s.login!.state).toBe('waiting');
    expect(s.login!.url).toBe('https://x.example/auth');
    expect(s.login!.id).toBe(3);
    expect(s.login!.expiresAt).toBe(1800000300);
    const none = SyncModel.parseStatus('{"phase":"idle"}');
    expect(none.official).toBeNull();
    expect(none.login).toBeNull();
  });

  it('officialUsageDescStates', () => {
    const base = new SyncOfficial({ used: 1024, quota: 4096, state: 'active', expiresAt: 1800000000, purgeAt: 1800086400 });
    expect(SyncModel.officialUsageLine(base)).toBe('1.0 KB / 4.0 KB');
    expect(SyncModel.officialUsageDesc(base, today, zone)).toBe('到期日 2027-01-15');
    expect(SyncModel.officialUsageDesc(base.copy({ expiresAt: null }), today, zone)).toBe('');
    expect(SyncModel.officialUsageDesc(base.copy({ used: 4096 }), today, zone)).toBe('云端空间已满，新改动暂不上传');
    expect(SyncModel.officialUsageDesc(base.copy({ state: 'read_only' }), today, zone)).toBe('官方同步已到期，云端数据只读，2027-01-16 删除');
    expect(SyncModel.officialUsageDesc(base.copy({ state: 'read_only', purgeAt: null }), today, zone)).toBe('官方同步已到期，云端数据只读');
    expect(SyncModel.officialUsageDesc(base.copy({ state: 'none' }), today, zone)).toBe('尚未开通官方同步，请到账号中心查看');
    expect(SyncModel.officialUsageDesc(base.copy({ state: 'purged' }), today, zone)).toBe('');
    expect(SyncModel.officialUsageWarns(base.copy({ state: 'read_only' }))).toBe(true);
    expect(SyncModel.officialUsageWarns(base.copy({ used: 4096 }))).toBe(true);
    expect(SyncModel.officialUsageWarns(base)).toBe(false);
    expect(SyncModel.officialWritable(base)).toBe(true);
    for (const st of ['read_only', 'purged', 'none']) {
      expect(SyncModel.officialWritable(base.copy({ state: st }))).toBe(false);
    }
  });

  it('loginStartStepsUseAppMethod', () => {
    const a = args(SyncModel.loginStartSteps(null)[0]);
    expect(cmd(SyncModel.loginStartSteps(null)[0]).op).toBe('login_start');
    expect(a.method).toBe('app');
    expect(a).not.toHaveProperty('expect_account');
    expect(args(SyncModel.loginStartSteps('')[0])).not.toHaveProperty('expect_account');
    expect(args(SyncModel.loginStartSteps('u1')[0]).expect_account).toBe('u1');
  });

  it('bindStepsSaveEnabledThenTest', () => {
    const steps = SyncModel.bindSteps(new SyncForm({ raw: '{"x":1}' }), 'u1', 'a***@example.com');
    expect(steps.length).toBe(3);
    const j = obj((steps[0] as SetSettingsStep).json);
    expect(j.enabled).toBe(true);
    expect(j.backend.account_id).toBe('u1');
    expect(cmd(steps[1]).op).toBe('test_connection');
    expect(steps[2]).toEqual(new ReadStatusStep());
  });

  it('bindStepsKeepEnabledSkipsTest', () => {
    const steps = SyncModel.bindSteps(new SyncForm({ enabled: false, kind: BackendKind.OFFICIAL, officialAccountId: 'old' }), 'u2', 'b***@example.com', true);
    expect(steps.length).toBe(1);
    const j = obj((steps[0] as SetSettingsStep).json);
    expect(j.enabled).toBe(false);
    expect(j.backend.account_id).toBe('u2');
  });

  it('needsLoginWhenNoSecretOrReloginError', () => {
    const saved = new SyncForm({ kind: BackendKind.OFFICIAL, officialAccountId: 'u1' });
    expect(SyncModel.needsLogin(saved, new SyncStatus({ hasSecret: false }))).toBe(true);
    expect(SyncModel.needsLogin(saved, new SyncStatus({ hasSecret: true }))).toBe(false);
    expect(SyncModel.needsLogin(saved, new SyncStatus({ hasSecret: true, lastError: SyncModel.RELOGIN }))).toBe(true);
    // 整串比对，与设置端一致
    expect(SyncModel.needsLogin(saved, new SyncStatus({ hasSecret: true, lastError: ` ${SyncModel.RELOGIN} ` }))).toBe(false);
    expect(SyncModel.needsLogin(new SyncForm(), new SyncStatus({ hasSecret: false }))).toBe(false);
  });

  it('callbackUriAccepted', () => {
    expect(SyncModel.isOAuthCallback('com.windinput.ime:/oauth/callback')).toBe(true);
    expect(SyncModel.isOAuthCallback('com.windinput.ime:/oauth/callback?code=c&state=s')).toBe(true);
    expect(SyncModel.isOAuthCallback('com.windinput.ime:/oauth/callback?error=access_denied&state=s')).toBe(true);
    for (const bad of [
      '',
      '坏的 地址',
      'https://windinput.com/oauth/callback?code=c',
      'com.windinput.imex:/oauth/callback?code=c',
      'com.windinput.ime:/oauth/callback2?code=c',
      'com.windinput.ime:/oauth/callback/x?code=c',
      'com.windinput.ime:/oauth?code=c',
      'com.windinput.ime:/other',
      'com.windinput.ime:oauth/callback?code=c',
      'com.windinput.ime://oauth/callback?code=c',
      'com.windinput.ime://evil.example.com/oauth/callback?code=c',
      'com.windinput.ime:/oauth/../oauth/callback?code=c',
    ]) {
      expect(SyncModel.isOAuthCallback(bad), bad).toBe(false);
    }
  });

  it('officialWizardGoesThroughLogin', () => {
    expect(SyncModel.nextStep(WizStep.STORAGE, false, 'official', false)).toBe(WizStep.LOGIN);
    expect(wizNum(WizStep.LOGIN, false)).toBe(2);
    expect(SyncModel.nextStep(WizStep.LOGIN, false, '', false)).toBe(WizStep.KEY);
    expect(SyncModel.nextStep(WizStep.LOGIN, true, '', true)).toBe(WizStep.CONTENT);
    expect(SyncModel.nextStep(WizStep.LOGIN, true, '', false)).toBe(WizStep.CONTENT);
    expect(SyncModel.backStep(WizStep.LOGIN)).toBe(WizStep.STORAGE);
    expect(SyncModel.doneText(WizStep.LOGIN, '')).toBe('本机此前已加入，同步已重新开启。');
    expect(SyncModel.doneText(WizStep.LOGIN, 'relogin_off')).toContain('仍处于关闭');
    expect(SyncModel.doneText(WizStep.LOGIN, 'relogin')).toBe('已重新登录，同步会继续。');
    // 官方同步没有地址与密码要填
    expect(SyncModel.checkWizardStorage(new SyncForm(), new SyncForm({ kind: BackendKind.OFFICIAL }), false, '')).toBeNull();
  });

  it('officialNeverSendsSecret', () => {
    const f = new SyncForm({ kind: BackendKind.OFFICIAL, officialAccountId: 'u1', officialAccount: 'a***@x.com' });
    const steps = SyncModel.wizardTestSteps(f, 'pw');
    expect(steps.every((s) => !(s instanceof CommandStep && s.op === 'set_secret'))).toBe(true);
    expect(steps).toEqual(SyncModel.bindSteps(f, 'u1', 'a***@x.com'));
  });

  it('loginStartStepsDeviceMethod', () => {
    const a = args(SyncModel.loginStartSteps('u1', 'device')[0]);
    expect(a.method).toBe('device');
    expect(a.expect_account).toBe('u1');
  });

  it('loginEventOnlyForOwnWaitingLogin', () => {
    const ok = new SyncLogin({ state: 'ok', method: 'app', accountId: 'u1', account: 'a***@x.com' });
    const waiting = LoginPhase.WAITING;
    expect(SyncModel.loginEvent(waiting, 'app', ok, false)).toEqual(new LoginEventOk('u1', 'a***@x.com'));
    // 有命令在途先不动；不是这次发起的方式、不在等待中都不看
    expect(SyncModel.loginEvent(waiting, 'app', ok, true)).toEqual(new LoginEventNone());
    expect(SyncModel.loginEvent(waiting, 'device', ok, false)).toEqual(new LoginEventNone());
    expect(SyncModel.loginEvent(LoginPhase.STARTING, 'app', ok, false)).toEqual(new LoginEventNone());
    expect(SyncModel.loginEvent(waiting, 'app', null, false)).toEqual(new LoginEventNone());
    const err = new SyncLogin({ state: 'error', method: 'app', error: '已取消' });
    expect(SyncModel.loginEvent(waiting, 'app', err, true)).toEqual(new LoginEventFailed('已取消'));
    expect(SyncModel.loginEvent(waiting, 'app', ok.copy({ state: 'waiting' }), false)).toEqual(new LoginEventNone());
  });

  it('otherAccountHintOnlyWhenReconfiguringOfficial', () => {
    const saved = new SyncForm({ kind: BackendKind.OFFICIAL, officialAccountId: 'u1' });
    expect(SyncModel.loginErrorHint(saved, SyncModel.LINK_ERR_OTHER_ACCOUNT, false)).toBe(SyncModel.SWITCH_ACCOUNT_HINT);
    expect(SyncModel.loginErrorHint(saved, SyncModel.LINK_ERR_OTHER_ACCOUNT, true)).toBe('');
    expect(SyncModel.loginErrorHint(webdav, SyncModel.LINK_ERR_OTHER_ACCOUNT, false)).toBe('');
    expect(SyncModel.loginErrorHint(saved, '已取消', false)).toBe('');
    expect(SyncModel.SWITCH_ACCOUNT_HINT).toBe('要换用其他账号，请先在同步页清除同步配置');
  });

  it('parseInspectOfficial', () => {
    const v = SyncModel.parseInspect(
      '{"encrypted":false,"backend":{"type":"official","account_id":"u1","account":"a***@x.com"},"skip_cert_verify":false}',
    ) as LinkInspectOk;
    expect(v.backendKind).toBe(BackendKind.OFFICIAL);
    expect(v.location).toBe('a***@x.com');
    expect(v.accountId).toBe('u1');
    expect(v.account).toBe('');
    const text = SyncModel.importConfirmText(v, false);
    expect(text).toContain('官方同步：a***@x.com');
    expect(text).not.toContain('用户名');
  });

  it('officialLinkErrorsShownAsIs', () => {
    expect(SyncModel.importLinkFailure(SyncModel.LINK_NEED_LOGIN)).toEqual(pair(SyncModel.LINK_NEED_LOGIN, false));
    expect(SyncModel.importLinkFailure(SyncModel.LINK_ERR_OTHER_ACCOUNT)).toEqual(pair(SyncModel.LINK_ERR_OTHER_ACCOUNT, false));
  });

  it('accountCenterOnlyHttps', () => {
    expect(SyncModel.isHttpsUrl('https://account.example.com/sync')).toBe(true);
    expect(SyncModel.isHttpsUrl('HTTPS://account.example.com')).toBe(true);
    expect(SyncModel.isHttpsUrl('http://account.example.com')).toBe(false);
    expect(SyncModel.isHttpsUrl('javascript:alert(1)')).toBe(false);
    expect(SyncModel.isHttpsUrl('intent://x#Intent;end')).toBe(false);
    expect(SyncModel.isHttpsUrl('https://')).toBe(false);
    expect(SyncModel.isHttpsUrl('')).toBe(false);
  });

  it('fingerprintByAccountId', () => {
    const a = new SyncForm({ kind: BackendKind.OFFICIAL, officialAccountId: 'u1', officialAccount: 'a***@x.com' });
    // 只换显示邮箱不算换位置；换账号号才算
    expect(SyncModel.backendLocationChanged(a, a.copy({ officialAccount: 'b***@x.com' }))).toBe(false);
    expect(SyncModel.backendLocationChanged(a, a.copy({ officialAccountId: 'u2' }))).toBe(true);
    expect(SyncModel.backendLocationChanged(a, new SyncForm({ kind: BackendKind.WEBDAV, wdUrl: 'https://d' }))).toBe(true);
  });

  it('loginEventMatchesReplyIdAndExpires', () => {
    const waiting = LoginPhase.WAITING;
    const ok = new SyncLogin({ id: 5, state: 'ok', method: 'app', accountId: 'u1', account: 'a***' });
    expect(SyncModel.loginEvent(waiting, 'app', ok, false, 5)).toEqual(new LoginEventOk('u1', 'a***'));
    // 编号不同（上一次登录的 ok / error）不看
    expect(SyncModel.loginEvent(waiting, 'app', ok, false, 6)).toEqual(new LoginEventNone());
    const err = new SyncLogin({ id: 4, state: 'error', method: 'app', error: '已取消登录' });
    expect(SyncModel.loginEvent(waiting, 'app', err, false, 5)).toEqual(new LoginEventNone());
    // 截止时间已过仍在等：超时
    const w = new SyncLogin({ id: 5, state: 'waiting', method: 'app', expiresAt: 100 });
    expect(SyncModel.loginEvent(waiting, 'app', w, false, 5, 100)).toEqual(new LoginEventExpired());
    expect(SyncModel.loginEvent(waiting, 'app', w, false, 5, 99)).toEqual(new LoginEventNone());
    expect(SyncModel.loginEvent(waiting, 'app', w.copy({ expiresAt: 0 }), false, 5, 1000)).toEqual(new LoginEventNone());
    expect(SyncModel.LOGIN_TIMED_OUT).toBe('登录已超时，请重试');
  });

  it('linkOfOtherOfficialAccountRefusedBeforeLogin', () => {
    const p = SyncModel.parseInspect(
      '{"encrypted":false,"backend":{"type":"official","account_id":"u2","account":"b***@x.com"}}',
    ) as LinkInspectOk;
    const saved = new SyncForm({ kind: BackendKind.OFFICIAL, officialAccountId: 'u1' });
    expect(SyncModel.linkSwitchesAccount(saved, p)).toBe(true);
    expect(SyncModel.linkSwitchesAccount(saved.copy({ officialAccountId: 'u2' }), p)).toBe(false);
    expect(SyncModel.linkSwitchesAccount(webdav, p)).toBe(false);
    expect(SyncModel.linkSwitchesAccount(new SyncForm({ kind: BackendKind.OFFICIAL }), p)).toBe(false);
    expect(SyncModel.LINK_SWITCH_ACCOUNT).toBe('配置文本属于另一个账号。要换用其他账号，请先在同步页清除同步配置');
  });

  it('officialIgnoresSkipCert', () => {
    const steps = SyncModel.bindSteps(webdav.copy({ skipCertVerify: true }), 'u1', 'a***');
    expect(obj((steps[0] as SetSettingsStep).json)).not.toHaveProperty('skip_cert_verify');
    const f = new SyncForm({ kind: BackendKind.OFFICIAL, officialAccountId: 'u1', officialAccount: 'a***', skipCertVerify: true });
    expect(SyncModel.storageSummary(f)).toBe('官方同步 · a***');
    const p = SyncModel.parseInspect(
      '{"encrypted":false,"backend":{"type":"official","account_id":"u1","account":"a***"},"skip_cert_verify":true}',
    ) as LinkInspectOk;
    expect(SyncModel.importConfirmText(p, false)).not.toContain('跳过证书验证');
  });

  it('wizardDefaultsToOfficialWhenUnconfigured', () => {
    expect(SyncModel.wizardForm(new SyncForm()).kind).toBe(BackendKind.OFFICIAL);
    expect(SyncModel.wizardForm(webdav).kind).toBe(BackendKind.WEBDAV);
    const official = new SyncForm({ kind: BackendKind.OFFICIAL, officialAccountId: 'u1' });
    expect(SyncModel.wizardForm(official)).toEqual(official);
  });

  it('browserOpenFailureCarriesReason', () => {
    expect(SyncModel.browserOpenFailed('没有可用的浏览器')).toBe('无法打开浏览器（没有可用的浏览器），可改用验证码登录');
  });

  // ── 同步内容：资源类开关 ──

  it('resourceSwitchesDefaultOnRoundTripAndKeepOlderSettings', () => {
    const old = SyncModel.parseForm('{"settings":{"content":{"stats":false}}}');
    expect(old.content.schemas && old.content.themes && old.content.extensions).toBe(true);
    const off = new SyncForm({ content: new SyncContent({ themes: false, schemas: false }) });
    const c = obj(off.toSettingsJson()).content;
    expect(c.themes || c.schemas).toBe(false);
    expect(c.extensions && c.learned).toBe(true);
    expect(SyncModel.parseForm(off.toSettingsJson()).content).toEqual(off.content);
  });

  it('wizardStepNumbersFollowWhereContentSits', () => {
    // 加入已有库：密钥 → 内容 → 身份
    expect([WizStep.STORAGE, WizStep.TEST, WizStep.KEY, WizStep.CONTENT, WizStep.IDENTITY].map((s) => wizNum(s, false)))
      .toEqual([1, 2, 3, 4, 5]);
    // 远端为空或已加入：内容在密钥、身份之前
    expect(wizNum(WizStep.CONTENT, true)).toBe(3);
    expect(wizNum(WizStep.KEY, true)).toBe(4);
    expect(wizNum(WizStep.IDENTITY, true)).toBe(4);
    expect(wizNum(WizStep.DONE, true)).toBeNull();
  });

  it('maskKeepsHostAndHidesPathAndAccount', () => {
    expect(SyncModel.maskWord('me')).toBe('m***');
    expect(SyncModel.maskWord('alice@example.com')).toBe('a***@example.com');
    expect(SyncModel.maskWord('')).toBe('');
    expect(SyncModel.maskUrl('https://dav.jianguoyun.com/dav/WindInput')).toBe('https://dav.jianguoyun.com/d***/W***');
    expect(SyncModel.maskUrl('http://192.168.1.10:8080')).toBe('http://192.168.1.10:8080');
    expect(SyncModel.maskUrl('https://u:pw@host.example.com/x?token=1')).toBe('https://host.example.com/x***');
    expect(SyncModel.maskUrl('https://u:pw@host.example.com/x?token=1')).not.toContain('pw');
  });

  it('cloudContentLineCoversWaitingEmptyAndKnown', () => {
    expect(SyncModel.cloudContentLine(null, false)).toContain('正在统计');
    expect(SyncModel.cloudContentLine(new SyncUsage({ total: 1 }), true)).toContain('正在统计');
    expect(SyncModel.cloudContentLine(new SyncUsage(), false)).toContain('还没有数据');
    expect(SyncModel.cloudContentLine(new SyncUsage({ total: 4096 }), false)).toBe('云端已占用 4.0 KB。');
    const l = SyncModel.cloudContentLine(new SyncUsage({ total: 4096, resources: new ResourceUsage(1, 2048) }), false);
    expect(l.includes('方案 1 B') && l.includes('主题 2.0 KB') && l.includes('扩展 0 B')).toBe(true);
  });

  it('usageParsesResourcesAndRowsListThem', () => {
    const st = SyncModel.parseStatus('{"usage":{"total":3000,"blobs":2000,"resources":{"themes":2000,"schemas":10}}}');
    const r = st.usage!.resources!;
    expect(r.themes).toBe(2000);
    expect(r.extensions).toBe(0);
    const labels = SyncModel.usageRows(st.usage!, []).map((x) => x.first);
    expect(labels.includes('其中方案') && labels.includes('其中主题')).toBe(true);
    expect(SyncModel.parseStatus('{"usage":{"total":1}}').usage!.resources).toBeNull();
  });

  it('localSizesSumResourceDirsIncludingMobileSkins', () => {
    const root = mkdtempSync(join(tmpdir(), 'sync-sizes'));
    const sizeOf = (p: string): number => {
      let st;
      try {
        st = statSync(p);
      } catch {
        return 0;
      }
      if (!st.isDirectory()) {
        return st.size;
      }
      return readdirSync(p).reduce((acc, n) => acc + sizeOf(join(p, n)), 0);
    };
    const reader = { dirSize: (rel: string): number => sizeOf(join(root, rel)) };
    const w = (path: string, n: number): void => {
      const full = join(root, path);
      mkdirSync(join(full, '..'), { recursive: true });
      writeFileSync(full, Buffer.alloc(n));
    };
    try {
      w('themes/a/theme.toml', 100);
      w('mobile/skins/x/skin.toml', 400);
      w('schemas/w.schema.yaml', 7);
      w('data/wubi/user.dict.yaml', 9999);
      expect(SyncModel.localSizes(reader)).toEqual(new SyncModel.LocalSizes(7, 500, 0));
      expect(SyncModel.localSizes({ dirSize: (rel: string): number => sizeOf(join(root, 'missing', rel)) }))
        .toEqual(new SyncModel.LocalSizes());
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  it('resourceDescMarksLargeOnes', () => {
    expect(SyncModel.resourceDesc('说明', 2048)).toBe('说明 · 本机 2.0 KB');
    expect(SyncModel.resourceDesc('说明', SyncModel.LARGE_LOCAL_BYTES).endsWith('，较大')).toBe(true);
  });
});

describe('手机平台归类（鸿蒙与安卓同属移动端）', () => {
  it('android、harmonyos 是同类，电脑平台不是', () => {
    expect(SyncModel.isSameClass('android')).toBe(true);
    expect(SyncModel.isSameClass('harmonyos')).toBe(true);
    expect(SyncModel.isSameClass('harmonyos_pc')).toBe(true);
    for (const p of ['windows', 'macos', 'linux', '']) {
      expect(SyncModel.isSameClass(p)).toBe(false);
    }
  });

  it('harmonyos 显示为 HarmonyOS', () => {
    expect(SyncModel.platformText('harmonyos')).toBe('HarmonyOS');
    expect(SyncModel.platformText('harmonyos_pc')).toBe('HarmonyOS 电脑');
  });

  // ── 向导页顶与按钮 ──

  it('wizHeadNumbersAndTitles', () => {
    const first = SyncModel.wizHead(WizStep.STORAGE, false, false, false, false);
    expect(first.heading).toBe('第 1/5 步 · 连接存储');
    expect(first.info).toBe(SyncModel.WIZ_INFO_FIRST);
    expect(SyncModel.wizHead(WizStep.STORAGE, false, false, false, true).info).toBe(SyncModel.WIZ_INFO_RECONFIGURE);
    expect(SyncModel.wizHead(WizStep.LOGIN, false, false, false, false).heading).toBe('第 2/5 步 · 登录清风账号');
    // 内容步与密钥步的顺序随远端有无库变化
    expect(SyncModel.wizHead(WizStep.CONTENT, true, false, false, false).heading).toBe('第 3/5 步 · 同步内容');
    expect(SyncModel.wizHead(WizStep.KEY, false, false, true, false).heading).toBe('第 3/5 步 · 加入同步库');
    expect(SyncModel.wizHead(WizStep.KEY, true, false, false, false).heading).toBe('第 4/5 步 · 生成同步密钥');
    expect(SyncModel.wizHead(WizStep.KEY, true, true, false, false).heading).toBe('第 4/5 步 · 创建同步库');
    const done = SyncModel.wizHead(WizStep.DONE, false, false, false, false);
    expect(done.heading).toBe('设置完成');
    expect(done.lead).toBeNull();
  });

  // 页顶说明一行写得下，长的进 ⓘ
  it('wizLeadsAreShort', () => {
    for (const step of SyncModel.WIZ_STEPS) {
      for (const remoteInit of [false, true]) {
        const lead = SyncModel.wizHead(step, false, false, remoteInit, false).lead;
        expect((lead ?? '').length, `${step} ${lead}`).toBeLessThanOrEqual(20);
      }
    }
    for (const t of [SyncModel.ID_MINE_DESC, SyncModel.ID_RESTORE_DESC, SyncModel.ID_JOIN_DESC,
      SyncModel.ID_NEW_GROUP_DESC, SyncModel.idNewDeviceDesc('pixel')]) {
      expect(t.length, t).toBeLessThanOrEqual(24);
    }
  });

  it('wizPrimaryPerStep', () => {
    // 登录步自动往下走
    expect(SyncModel.wizPrimaryText(WizStep.LOGIN, false, false, false, false)).toBeNull();
    expect(SyncModel.wizPrimaryText(WizStep.STORAGE, false, false, false, false)).toBe('下一步');
    expect(SyncModel.wizPrimaryText(WizStep.IDENTITY, false, false, false, false)).toBe('确定');
    expect(SyncModel.wizPrimaryText(WizStep.DONE, false, false, false, false)).toBe('完成');
    expect(SyncModel.wizPrimaryText(WizStep.KEY, false, false, false, false)).toBe('生成同步密钥');
    expect(SyncModel.wizPrimaryText(WizStep.KEY, false, false, true, false)).toBe('用这把密钥建库');
    expect(SyncModel.wizPrimaryText(WizStep.KEY, false, false, false, true)).toBe('创建同步库');
    expect(SyncModel.wizPrimaryText(WizStep.KEY, false, true, false, false)).toBe('下一步');
    expect(SyncModel.wizPrimaryText(WizStep.KEY, true, false, false, false)).toBe('下一步');
  });

  it('wizPrimaryEnabledRules', () => {
    interface En { busy?: boolean; testOk?: boolean; remoteInit?: boolean; newKey?: boolean; ack?: boolean; id?: boolean }
    const en = (step: WizStep, o: En = {}): boolean => SyncModel.wizPrimaryEnabled(step, o.busy ?? false,
      o.testOk ?? false, o.remoteInit ?? false, o.newKey ?? false, o.ack ?? false, o.id ?? false);
    expect(en(WizStep.STORAGE)).toBe(true);
    // 忙时都不可点
    expect(en(WizStep.STORAGE, { busy: true })).toBe(false);
    expect(en(WizStep.TEST)).toBe(false);
    expect(en(WizStep.TEST, { testOk: true })).toBe(true);
    expect(en(WizStep.LOGIN)).toBe(false);
    // 还没生成：主按钮就是生成；生成后没勾已保存不可点
    expect(en(WizStep.KEY)).toBe(true);
    expect(en(WizStep.KEY, { newKey: true })).toBe(false);
    expect(en(WizStep.KEY, { newKey: true, ack: true })).toBe(true);
    expect(en(WizStep.KEY, { remoteInit: true })).toBe(true);
    expect(en(WizStep.IDENTITY)).toBe(false);
    expect(en(WizStep.IDENTITY, { id: true })).toBe(true);
    expect(SyncModel.wizShowBack(WizStep.TEST, false)).toBe(true);
    // 显示新密钥时只能往前
    expect(SyncModel.wizShowBack(WizStep.KEY, true)).toBe(false);
    expect(SyncModel.wizShowBack(WizStep.STORAGE, false)).toBe(false);
    expect(SyncModel.wizShowBack(WizStep.DONE, false)).toBe(false);
  });
});
