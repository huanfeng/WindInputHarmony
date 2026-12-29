// 移植自安卓 app/src/test/java/com/windinput/ime/settings/ClipSyncModelTest.kt（33 例全部移植）。
import { describe, expect, it } from 'vitest';
import { PeerUsability } from '../../../../entry/src/main/ets/settings/PeerState';
import { ClipImages } from '../../../../entry/src/main/ets/core/ClipImages';
import * as ClipSyncModel from '../../../../entry/src/main/ets/settings/sync/ClipSyncModel';
import {
  BadTries, ClipPeer, JoinConfirm, JoinFail, JoinReject, JoinSend, NearbyView, PairActs, SwitchAct, WinState,
} from '../../../../entry/src/main/ets/settings/sync/ClipSyncModel';
import * as SyncModel from '../../../../entry/src/main/ets/settings/sync/SyncModel';
import {
  ClipNotify, CommandStep, KEY_STATES, KeyState, SetSettingsStep, SyncClip, SyncFlow, SyncForm,
} from '../../../../entry/src/main/ets/settings/sync/SyncModel';
import type { SyncStep } from '../../../../entry/src/main/ets/settings/sync/SyncModel';

const webdav = new SyncForm({ enabled: true, wdUrl: 'https://dav.example.com/w', wdUser: 'u', raw: '{}' });

const obj = (json: string): Record<string, any> => JSON.parse(json);
const clipOf = (f: SyncForm): Record<string, any> => obj(f.toSettingsJson()).clip;
const parseClip = (clip: string): SyncClip => SyncModel.parseForm(`{"settings":{"clip":${clip}}}`).clip;

function single(steps: SyncStep[]): Record<string, any> {
  expect(steps.length).toBe(1);
  return obj((steps[0] as SetSettingsStep).json);
}

describe('ClipSyncModelTest', () => {
  it('clipSettingsRoundTripAndSurviveOtherWrites', () => {
    const f = SyncModel.parseForm('{"settings":{"enabled":false,"clip":{"enabled":true,"auto_write":true}}}');
    expect(f.clip).toEqual(new SyncClip({ enabled: true, autoWrite: true }));
    // 改间隔等其他写入不会把剪贴板开关冲掉
    const c = clipOf(f.copy({ intervalMin: 30 }));
    expect(c.enabled).toBe(true);
    expect(c.auto_write).toBe(true);
    // 全关是缺省，不写出
    expect(obj(f.copy({ clip: new SyncClip() }).toSettingsJson())).not.toHaveProperty('clip');
    // 提示方式、单张上限是缺省值时不写出
    expect(c).not.toHaveProperty('notify');
    expect(c).not.toHaveProperty('image_max_mb');
  });

  it('notifyAndImageLimitRoundTripAndClamp', () => {
    const f = SyncModel.parseForm('{"settings":{"clip":{"enabled":true,"notify":"off","image_max_mb":30}}}');
    expect(f.clip.notify).toBe(ClipNotify.OFF);
    expect(f.clip.imageMaxMb).toBe(30);
    const c = clipOf(f.copy({ intervalMin: 30 }));
    expect(c.notify).toBe('off');
    expect(c.image_max_mb).toBe(30);
    const b = SyncModel.parseForm('{"settings":{"clip":{"notify":"brief"}}}');
    expect(b.clip.notify).toBe(ClipNotify.BRIEF);
    expect(clipOf(b).notify).toBe('brief');
    const odd = parseClip('{"notify":"loud","image_max_mb":999}');
    expect(odd.notify).toBe(ClipNotify.FULL);
    expect(odd.imageMaxMb).toBe(50);
    expect(parseClip('{"image_max_mb":0}').imageMaxMb).toBe(1);
    expect(parseClip('{"image_max_mb":"x"}').imageMaxMb).toBe(50);
    // 只改了提示方式（开关全关）也要写出
    expect(clipOf(new SyncForm({ clip: new SyncClip({ notify: ClipNotify.BRIEF }) }))).toBeDefined();
  });

  // 互传的两个上限手机上没有设置项：读进来要原样写回，缺省不写出，越界夹到 1..2048
  it('transferLimitsSurviveWritesAndClamp', () => {
    const f = SyncModel.parseForm('{"settings":{"clip":{"enabled":true,"auto_accept_mb":5,"file_max_mb":100}}}');
    expect(f.clip.autoAcceptMb).toBe(5);
    expect(f.clip.fileMaxMb).toBe(100);
    const c = clipOf(f.copy({ clip: f.clip.copy({ autoWrite: true }) }));
    expect(c.auto_accept_mb).toBe(5);
    expect(c.file_max_mb).toBe(100);
    const d = clipOf(new SyncForm({ clip: new SyncClip({ enabled: true }) }));
    expect(d).not.toHaveProperty('auto_accept_mb');
    expect(d).not.toHaveProperty('file_max_mb');
    const odd = parseClip('{"auto_accept_mb":0,"file_max_mb":99999}');
    expect(odd.autoAcceptMb).toBe(1);
    expect(odd.fileMaxMb).toBe(2048);
    expect(parseClip('{"auto_accept_mb":"x"}').autoAcceptMb).toBe(20);
  });

  it('optionStepsCarryNotifyAndImageLimit', () => {
    const saved = webdav.copy({ clip: new SyncClip({ enabled: true, notify: ClipNotify.BRIEF, imageMaxMb: 8 }) });
    const c = single(ClipSyncModel.optionSteps(saved, saved.clip.copy({ autoWrite: true }))).clip;
    expect(c.notify).toBe('brief');
    expect(c.image_max_mb).toBe(8);
    expect(c.auto_write).toBe(true);
  });

  it('imageMaxClampsAndSkipsUnchanged', () => {
    const saved = new SyncClip({ enabled: true });
    expect(ClipSyncModel.imageMaxChange(saved, '30')?.imageMaxMb).toBe(30);
    // 手机封顶 50，等于已保存值
    expect(ClipSyncModel.imageMaxChange(saved, '500')).toBeNull();
    expect(ClipSyncModel.imageMaxChange(saved, '0')?.imageMaxMb).toBe(1);
    expect(ClipSyncModel.imageMaxChange(saved, ' 12 ')?.imageMaxMb).toBe(12);
    expect(ClipSyncModel.imageMaxChange(saved, '50')).toBeNull();
    expect(ClipSyncModel.imageMaxChange(saved, '')).toBeNull();
    expect(ClipSyncModel.imageMaxChange(saved, 'x')).toBeNull();
    // 其余字段原样
    expect(ClipSyncModel.imageMaxChange(saved.copy({ autoWrite: true }), '8')!.autoWrite).toBe(true);
    expect(ClipSyncModel.IMAGE_MAX_HINT).not.toContain('帧');
    expect(ClipSyncModel.IMAGE_MAX_HINT).toContain('大图');
  });

  it('notifyChangeOnlyWhenDifferent', () => {
    const saved = new SyncClip({ enabled: true, autoWrite: true });
    const brief = ClipSyncModel.notifyChange(saved, ClipNotify.BRIEF)!;
    expect(brief.notify).toBe(ClipNotify.BRIEF);
    expect(brief.enabled && brief.autoWrite && brief.imageMaxMb === saved.imageMaxMb).toBe(true);
    expect(ClipSyncModel.notifyChange(saved, ClipNotify.FULL)).toBeNull();
  });

  it('textAndFilesDefaultOnAndOnlyWrittenWhenOff', () => {
    const old = parseClip('{"enabled":true}');
    expect(old.text && old.files).toBe(true);
    const none = SyncModel.parseForm('{"settings":{}}').clip;
    expect(none.text && none.files).toBe(true);
    const on = clipOf(new SyncForm({ clip: new SyncClip({ enabled: true }) }));
    expect(on).not.toHaveProperty('text');
    expect(on).not.toHaveProperty('files');
    const off = new SyncForm({ clip: new SyncClip({ enabled: true, text: false, files: false }) });
    expect(clipOf(off).text).toBe(false);
    expect(clipOf(off).files).toBe(false);
    const back = SyncModel.parseForm(`{"settings":${off.toSettingsJson()}}`).clip;
    expect(back.text).toBe(false);
    expect(back.files).toBe(false);
  });

  it('optionStepsKeepOtherFieldsWhenTogglingSubSwitch', () => {
    const saved = webdav.copy({ clip: new SyncClip({ enabled: true, autoWrite: true, imageMaxMb: 8 }) });
    const c = single(ClipSyncModel.optionSteps(saved, saved.clip.copy({ files: false }))).clip;
    expect(c.files).toBe(false);
    expect(c).not.toHaveProperty('text');
    expect(c.enabled && c.auto_write).toBe(true);
    expect(c.image_max_mb).toBe(8);
  });

  it('subSwitchesSkipWhenBusyOrUnchanged', () => {
    const c = new SyncClip({ enabled: true });
    expect(ClipSyncModel.textToggle(c, true, false)).toBeNull();
    expect(ClipSyncModel.textToggle(c, false, true)).toBeNull();
    expect(ClipSyncModel.textToggle(c, false, false)?.text).toBe(false);
    expect(ClipSyncModel.filesToggle(c, true, false)).toBeNull();
    expect(ClipSyncModel.filesToggle(c, false, true)).toBeNull();
    const f = ClipSyncModel.filesToggle(c, false, false)!;
    expect(f.files).toBe(false);
    expect(f.text && f.enabled).toBe(true);
  });

  it('textsNoLongerCallSubFeatureByMasterName', () => {
    expect(ClipSyncModel.HUB_TITLE).toBe('设备互联');
    expect(ClipSyncModel.TEXT_TITLE).toBe('同步剪贴板');
    expect(ClipSyncModel.SHARED_KEY_NOTE).not.toContain('同步剪贴板');
    expect(ClipSyncModel.SHARED_KEY_NOTE).toContain('设备互联');
    expect(ClipSyncModel.JOINED_TEXT).not.toContain('同步剪贴板');
    expect(ClipSyncModel.IMAGES_INFO).not.toContain('高级选项');
    expect(ClipSyncModel.IMAGES_INFO).toContain('更多选项');
    expect(ClipSyncModel.INTRO_CONFIRM).toContain('设备互联');
  });

  // 副标题一行内（约 20 字）；长话进 ⓘ
  it('summariesAreShort', () => {
    for (const t of [ClipSyncModel.HUB_DESC, ClipSyncModel.TEXT_DESC, ClipSyncModel.FILES_DESC,
      ClipSyncModel.AUTO_WRITE_DESC, ClipSyncModel.IMAGES_DESC, ClipSyncModel.ADVANCED_DESC, ClipSyncModel.PAIR_DESC,
      ClipSyncModel.JOIN_LOCKED_SHORT]) {
      expect(t.length, t).toBeLessThanOrEqual(20);
    }
  });

  it('statusLineIsOneShortLine', () => {
    expect(ClipSyncModel.statusLine(true)).toBe('已启用 · 仅局域网');
    expect(ClipSyncModel.statusLine(true)).not.toContain('\n');
    expect(ClipSyncModel.INTRO).toContain('自动写入');
    expect(ClipSyncModel.INTRO).toContain('剪贴板面板');
  });

  it('statusParsesHasKeySeparatelyFromJoined', () => {
    const s = SyncModel.parseStatus('{"joined":false,"has_key":true}');
    expect(s.hasKey).toBe(true);
    expect(s.joined).toBe(false);
  });

  it('turningOnAsksFirstTurningOffWritesDirectly', () => {
    const off = new SyncForm();
    const on = off.copy({ clip: new SyncClip({ enabled: true }) });
    expect(ClipSyncModel.switchRequest(off, true)).toBe(SwitchAct.CONFIRM);
    expect(ClipSyncModel.switchRequest(on, false)).toBe(SwitchAct.SEND);
    expect(ClipSyncModel.switchRequest(on, true)).toBe(SwitchAct.NOTHING);
  });

  it('enablingWritesSettingsThenCreatesALocalKeyOnlyWithoutOne', () => {
    const steps = ClipSyncModel.enableSteps(new SyncForm(), false);
    expect(steps.length).toBe(2);
    expect(obj((steps[0] as SetSettingsStep).json).clip.enabled).toBe(true);
    expect(steps[1]).toEqual(new CommandStep('create_key_local'));
    expect(ClipSyncModel.enableSteps(new SyncForm(), true).length).toBe(1);
  });

  it('enablingKeepsStorageSettings', () => {
    const o = single(ClipSyncModel.enableSteps(webdav, true));
    expect(o.backend.type).toBe('webdav');
    expect(o.enabled).toBe(true);
  });

  it('peersAndWindowParse', () => {
    const p = ClipSyncModel.parsePeers(
      '{"peers":[{"dev":"desk"}],"pairing":[{"dev":"pc2"}],"window":{"state":"open","attempts_left":2,"expires_in":281}}');
    expect(p.peers).toEqual([new ClipPeer('desk')]);
    expect(p.pairing).toEqual(['pc2']);
    expect(p.window!.state).toBe(WinState.OPEN);
    expect(p.window!.attemptsLeft).toBe(2);
    expect(ClipSyncModel.countdown(p.window!.expiresIn)).toBe('4:41');
    expect(ClipSyncModel.parsePeers('{"peers":[],"pairing":[],"window":null}').window).toBeNull();
    expect(ClipSyncModel.parsePeers('{"window":{"state":"weird"}}').window!.state).toBe(WinState.CLOSED);
  });

  it('peerFlagsParseWithDefaults', () => {
    const p = ClipSyncModel.parsePeers('{"peers":[{"dev":"old"},{"dev":"nf","text":true,"files":false,"compat":true},' +
      '{"dev":"up","text":false,"files":false,"compat":false}]}');
    expect(p.peers[0]).toEqual(new ClipPeer('old', true, true, true));
    expect(p.peers[0].state()).toBe(PeerUsability.OK);
    expect(p.peers[1].state()).toBe(PeerUsability.NO_FILES);
    expect(p.peers[2].text).toBe(false);
    expect(p.peers[2].state()).toBe(PeerUsability.NEED_UPGRADE);
  });

  it('hostDialogNotesAndEndToasts', () => {
    expect(ClipSyncModel.attemptsNote(3)).toBe('');
    expect(ClipSyncModel.attemptsNote(1)).toBe('刚才有人输错了配对码，还剩 1 次机会');
    expect(ClipSyncModel.endToast(WinState.PAIRED)).toBe('已添加设备');
    expect(ClipSyncModel.endToast(WinState.CLOSED)).toBeNull();
    expect(ClipSyncModel.spaced('482916')).toBe('482 916');
  });

  it('joinPlanChecksPeerCodeAndKeyState', () => {
    const free = KeyState.FREE;
    expect(ClipSyncModel.joinPlan(free, null, '123456')).toBeInstanceOf(JoinReject);
    expect(ClipSyncModel.joinPlan(free, 'pc', '12345')).toBeInstanceOf(JoinReject);
    expect(ClipSyncModel.joinPlan(free, 'pc', ' 123456 ')).toBeInstanceOf(JoinSend);
    // 三态：无密钥 / A 直接发，B 先确认，C 拒绝（按钮本该已灰掉）
    expect(ClipSyncModel.joinPlan(KeyState.NONE, 'pc', '123456')).toBeInstanceOf(JoinSend);
    expect(ClipSyncModel.joinPlan(KeyState.FREE, 'pc', '123456')).toBeInstanceOf(JoinSend);
    expect(ClipSyncModel.joinPlan(KeyState.CIRCLE, 'pc', '123456')).toBeInstanceOf(JoinConfirm);
    expect(ClipSyncModel.joinPlan(KeyState.LOCKED, 'pc', '123456')).toEqual(new JoinReject(ClipSyncModel.JOIN_LOCKED_REASON));
    expect(ClipSyncModel.REPLACE_WARN).toBe('加入后本机会离开当前互通圈，与原来圈里的设备不再互通。');
    const step = ClipSyncModel.joinStep('pc', ' 123456 ') as CommandStep;
    expect(step.op).toBe('pair_join');
    expect(obj(step.args)).toEqual({ code: '123456', peer: 'pc' });
  });

  it('joinErrorsMapToActionableText', () => {
    expect(ClipSyncModel.joinError('配对码不对，或对方的配对窗口已关闭').first).toBe(JoinFail.WRONG_CODE);
    expect(ClipSyncModel.joinError('连接配对设备失败: refused').first).toBe(JoinFail.CLOSED);
    expect(ClipSyncModel.joinError('没找到该设备，请确认对方已打开配对窗口').first).toBe(JoinFail.NOT_FOUND);
    const r = ClipSyncModel.joinError('这台设备的文件同步正在使用另一把同步密钥，不能被配对码换掉。');
    expect(r.first).toBe(JoinFail.FILES_ON);
    const t = r.second;
    expect(t.includes('配置文本') && t.includes('存储设置')).toBe(true);
    // 先给导入配置文本，其次关闭文件同步；不提重置
    expect(t.indexOf('关闭文件同步') > t.indexOf('配置文本') && !t.includes('重置同步')).toBe(true);
    expect(ClipSyncModel.joinError('x').second).toBe('加入失败：x');
  });

  // 只在 C 态不能加入别的设备，此时配对行说明换成原因与办法
  it('canJoinPerState', () => {
    for (const s of KEY_STATES) {
      expect(ClipSyncModel.canJoin(s)).toBe(s !== KeyState.LOCKED);
      expect(ClipSyncModel.pairDesc(s) === ClipSyncModel.JOIN_LOCKED_SHORT).toBe(s === KeyState.LOCKED);
      expect(ClipSyncModel.pairInfo(s) !== null).toBe(s === KeyState.LOCKED);
    }
    const why = ClipSyncModel.JOIN_LOCKED_REASON;
    expect(why.includes('同步密钥') && why.includes('关闭本机的文件同步')).toBe(true);
    expect(why).not.toContain('\n');
  });

  // 说明行只在 C 出（手机设置页看不到附近设备），且不替换按钮
  it('pairNoteOnlyWhenLocked', () => {
    for (const s of KEY_STATES) {
      expect(ClipSyncModel.pairNote(s)).toBe(s === KeyState.LOCKED ? ClipSyncModel.SHARED_KEY_NOTE : '');
    }
    expect(ClipSyncModel.SHARED_KEY_NOTE).toBe('已通过文件同步共用同一把密钥，同一局域网内的设备开启「设备互联」后会自动互通。');
  });

  it('circleLabelAndStatusParse', () => {
    expect(ClipSyncModel.circleLabel('ab12cd')).toBe('互通圈 ab12cd');
    expect(ClipSyncModel.circleLabel('')).toBe('');
    const s = SyncModel.parseStatus('{"has_key":true,"key_state":"circle","circle":"ab12cd"}');
    expect(s.keyState).toBe(KeyState.CIRCLE);
    expect(s.circle).toBe('ab12cd');
    const st = (json: string): KeyState => SyncModel.parseStatus(json).keyState;
    expect(st('{"key_state":"locked"}')).toBe(KeyState.LOCKED);
    expect(st('{"key_state":"free"}')).toBe(KeyState.FREE);
    expect(st('{}')).toBe(KeyState.NONE);
    // 旧原生库不报 key_state：有密钥就按「在圈里」处理，加入前宁可多确认一次
    expect(st('{"has_key":true}')).toBe(KeyState.CIRCLE);
    expect(st('{"has_key":true,"key_state":""}')).toBe(KeyState.CIRCLE);
    expect(st('{"has_key":false}')).toBe(KeyState.NONE);
    expect(st('{"has_key":true,"key_state":"free"}')).toBe(KeyState.FREE);
    expect(ClipSyncModel.statusLine(true)).not.toContain('互通圈');
    expect(ClipSyncModel.HOST_NO_CREDENTIALS).toContain('同步密钥');
    expect(ClipSyncModel.HOST_NO_CREDENTIALS).toContain('存储');
  });

  // 加入回执：已是同一把密钥时说无需配对，否则照旧
  it('joinedTextHandlesAlreadyShared', () => {
    expect(ClipSyncModel.joinedText('{"ok":true,"already_shared":true}')).toBe(ClipSyncModel.ALREADY_SHARED_TEXT);
    expect(ClipSyncModel.joinedText('{"ok":true}').startsWith('已加入')).toBe(true);
    expect(ClipSyncModel.joinedText(null).startsWith('已加入')).toBe(true);
  });

  it('thirdWrongCodeSaysDiscarded', () => {
    const r1 = ClipSyncModel.afterJoinFailure('配对码不对', 'pc', new BadTries());
    expect(r1.first.endsWith('还可再试 2 次，之后码会作废。')).toBe(true);
    const r2 = ClipSyncModel.afterJoinFailure('配对码不对', 'pc', r1.second);
    expect(r2.first.endsWith('还可再试 1 次，之后码会作废。')).toBe(true);
    const r3 = ClipSyncModel.afterJoinFailure('配对码不对', 'pc', r2.second);
    expect(r3.first).toBe(ClipSyncModel.EXHAUSTED_TEXT);
    expect(r3.second).toEqual(new BadTries());
    // 换了设备重新计数
    expect(ClipSyncModel.afterJoinFailure('配对码不对', 'other', r2.second).second.count).toBe(1);
  });

  it('deviceVanishingAfterAWrongCodeMeansClosed', () => {
    expect(ClipSyncModel.vanished(new BadTries('pc', 1), ['x'])).toBe(true);
    expect(ClipSyncModel.vanished(new BadTries('pc', 1), ['pc'])).toBe(false);
    expect(ClipSyncModel.vanished(new BadTries(), [])).toBe(false);
  });

  it('receivedToastNamesDeviceWithoutContent', () => {
    expect(ClipSyncModel.receivedToast('desk', ClipNotify.FULL, false)).toBe('收到来自 desk 的剪贴板，可在剪贴板面板取用');
    expect(ClipSyncModel.receivedToast('', ClipNotify.FULL, false)).toBe('收到来自 其他设备 的剪贴板，可在剪贴板面板取用');
  });

  // 提示方式 × 自动写入
  it('receivedToastMatrix', () => {
    expect(ClipSyncModel.receivedToast('desk', ClipNotify.FULL, true)).toBe('收到来自 desk 的剪贴板，已写入剪贴板，可直接粘贴');
    for (const w of [false, true]) {
      expect(ClipSyncModel.receivedToast('desk', ClipNotify.BRIEF, w)).toBe('收到来自 desk 的剪贴板');
      expect(ClipSyncModel.receivedToast('desk', ClipNotify.OFF, w)).toBeNull();
    }
    expect(ClipImages.receivedToast('desk', ClipNotify.FULL)).toBe('收到来自 desk 的图片，可在剪贴板面板取用');
    expect(ClipImages.receivedToast('desk', ClipNotify.BRIEF)).toBe('收到来自 desk 的图片');
    expect(ClipImages.receivedToast('desk', ClipNotify.OFF)).toBeNull();
  });

  // 键盘内提示行的短文案
  it('receivedLineIsShort', () => {
    const line = (n: ClipNotify, auto: boolean, suggested: boolean, count: number = 1, from: string = 'desk'): string =>
      ClipSyncModel.receivedLine(from, n, auto, suggested, count);
    expect(line(ClipNotify.FULL, true, true)).toBe('收到剪贴板 · desk · 可直接粘贴');
    expect(line(ClipNotify.FULL, false, true)).toBe('收到剪贴板 · desk');
    expect(line(ClipNotify.FULL, false, false, 1, '')).toBe('收到剪贴板 · 其他设备 · 在剪贴板面板');
    expect(line(ClipNotify.FULL, false, true, 3)).toBe('收到 3 条剪贴板 · desk · 在剪贴板面板');
    expect(line(ClipNotify.BRIEF, true, false)).toBe('收到剪贴板 · desk');
    expect(ClipImages.receivedLine('desk', ClipNotify.FULL, 1)).toBe('收到图片 · desk · 在剪贴板面板');
    expect(ClipImages.receivedLine('desk', ClipNotify.BRIEF, 2)).toBe('收到 2 张图片 · desk');
  });

  // ── 设备配对页 ──

  it('pairActsFollowRoute', () => {
    expect(ClipSyncModel.pairActs(null, SyncFlow.PAIR)).toEqual(new PairActs(false, false, true));
    // 进添加设备：开窗、查找暂停
    expect(ClipSyncModel.pairActs(SyncFlow.PAIR, SyncFlow.PAIR_HOST)).toEqual(new PairActs(true, false, false));
    // 返回配对页：关窗、恢复查找
    expect(ClipSyncModel.pairActs(SyncFlow.PAIR_HOST, SyncFlow.PAIR)).toEqual(new PairActs(false, true, true));
    // 离开同步页或回主页面：都停
    expect(ClipSyncModel.pairActs(SyncFlow.PAIR_HOST, null)).toEqual(new PairActs(false, true, false));
    expect(ClipSyncModel.pairActs(SyncFlow.PAIR, null)).toEqual(new PairActs(false, false, false));
    // 同一页重报不重开窗
    expect(ClipSyncModel.pairActs(SyncFlow.PAIR_HOST, SyncFlow.PAIR_HOST).openHost).toBe(false);
    expect(ClipSyncModel.pairActs(SyncFlow.GROUP, SyncFlow.KEY_VIEW).search).toBe(false);
  });

  it('nearbyViewPriority', () => {
    expect(ClipSyncModel.nearbyView(KeyState.LOCKED, true, 3)).toBe(NearbyView.LOCKED);
    expect(ClipSyncModel.nearbyView(KeyState.FREE, true, 3)).toBe(NearbyView.NO_LAN);
    expect(ClipSyncModel.nearbyView(KeyState.CIRCLE, false, 0)).toBe(NearbyView.EMPTY);
    expect(ClipSyncModel.nearbyView(KeyState.NONE, false, 1)).toBe(NearbyView.LIST);
  });

  it('pairPageTextsAreShort', () => {
    for (const t of [ClipSyncModel.PAIR_LEAD, ClipSyncModel.ADD_DEVICE_DESC, ClipSyncModel.NEARBY_EMPTY,
      ClipSyncModel.TRANSFER_DESC, ClipSyncModel.FILES_NOTIFY_OFF_DESC]) {
      expect(t.length, t).toBeLessThanOrEqual(20);
    }
    expect(ClipSyncModel.PAIR_LEAD_INFO.length).toBeLessThanOrEqual(100);
    expect(SyncFlow.PAIR_HOST.title).toBe('添加设备');
    expect(ClipSyncModel.NEARBY_EMPTY).toContain('添加设备');
  });
});
