// 同步页「设备互联」组（设备互联 / 同步剪贴板 / 文件互传三张卡）的纯逻辑（移植自安卓 settings/ClipSyncModel.kt）：
// 与电脑版设置端同一套语义与文案，差别只在手机只有键盘弹出期间收发（引擎由输入法进程按键盘显隐启停，见 SyncHub），
// 所以设置页不列「附近设备」——停在设置页时键盘是收起的，列出来永远是空的。
//
// Kotlin 的 `object ClipSyncModel` 在这里是模块级导出；sealed 类用带 kind 的类族。
// 点通知打开什么（安卓 core/ReceiveOpen.kt）的键、取值与归一也放这里。

import {
  asJsonObject,
  jsonArray,
  jsonBool,
  jsonInt,
  jsonObject,
  JsonObject,
  jsonString,
  parseJsonObject,
} from '../../common/Json';
import { PeerState, PeerUsability } from '../PeerState';
import {
  clampImageMb,
  ClipNotify,
  CommandStep,
  KeyState,
  pair,
  SetSettingsStep,
  SyncClip,
  SyncFlow,
  SyncForm,
  SyncPair,
  SyncStep,
} from './SyncModel';

/** 只有移动数据时打开配对框的提示 */
export const NO_LAN_PAIR = '当前没有连接 Wi-Fi、以太网，也没有开热点，无法在局域网里配对';
/** 总开关（`clip.enabled`）：管引擎、发现、配对 */
export const HUB_TITLE = '设备互联';
export const HUB_DESC = '同步剪贴板、互传文件';
/** 总开关的 ⓘ：关闭后果与收发范围（原卡底灰字） */
export const HUB_INFO = '在你的设备之间同步剪贴板、互传文件；关闭后「同步剪贴板」与「文件互传」都停止工作。' +
  '只在同一局域网内、键盘弹出期间收发；不同网段的设备不会互相同步。';
/** 子开关（`clip.text`）：文字与图片的收发 */
export const TEXT_TITLE = '同步剪贴板';
export const TEXT_DESC = '同步复制的文字与图片';
/** 没有允许读剪贴板时，同步剪贴板的 ⓘ 与首次打开的说明里写明本机内容怎么发出去 */
export const CLIP_READ_LIMIT = '没有允许清风读取剪贴板时，本机复制的内容要在剪贴板面板点「粘贴」才会发出；' +
  '收到的内容照常进剪贴板面板。';
/** 没有允许读剪贴板时，同步剪贴板卡里的一行，点了去授权 */
export const CLIP_READ_OFF = '允许读取剪贴板';
export const CLIP_READ_OFF_DESC = '允许后，复制的内容才会自动发出';
/** 子开关（`clip.files`）：文件互传，含系统分享菜单「发送到」 */
export const FILES_TITLE = '文件互传';
export const FILES_DESC = '收发文件与图片';
/** 鸿蒙的收发时机与安卓不同（系统不留后台的输入法），收到的文件先放在应用内，另存才进「下载」 */
export const FILES_INFO = '收发只在键盘弹出时，或设置里的互传记录页开着时进行，中途离开会中断；收到的文件要在「互传记录」里点「保存」，' +
  '才会放进系统「下载」目录。关闭后系统分享面板里的「发送到」也发不出去。';
/**
 * 点收文件通知打开什么（`ui.android.receive_open`，选项见 RECEIVE_OPEN_LABELS）。鸿蒙点通知固定进「互传记录」页，
 * 设置页不显示这一行；键与文案留着，与安卓的配置互认
 */
export const RECEIVE_OPEN = '点通知打开';
export const RECEIVE_OPEN_INFO = '选「所在目录」会用文件管理器打开接收目录，不同类型的文件打开方式不统一时更省事；' +
  '选「文件」直接用相关应用打开。没有可用的文件管理器时会自动改为打开文件。';
/** 通知不可用时文件互传卡的一行（整行去系统通知设置） */
export const FILES_NOTIFY_OFF = '通知已关闭';
export const FILES_NOTIFY_OFF_DESC = '收到文件时不会提醒';
/** 文件互传卡进「互传记录」子页的一行 */
export const TRANSFER_DESC = '确认待接收的文件、查看进度';
export const INTRO_CONFIRM = '打开设备互联';
export const AUTO_WRITE = '自动写入剪贴板';
export const AUTO_WRITE_DESC = '收到后直接写入';
export const AUTO_WRITE_INFO = '关闭时，收到的内容在键盘的剪贴板面板里取用，不改动本机剪贴板。';
export const IMAGES = '同步图片';
export const IMAGES_DESC = '同步复制的图片';
export const IMAGES_INFO = '仅同一局域网内；单张上限在「更多选项」里设。';
export const NOTIFY = '收到时提示';
export const NOTIFY_DESC = '完整说明怎么取用，简短只说来源';
/** 同步剪贴板卡进「更多选项」子页的一行（标题即 SyncFlow.CLIP_OPTIONS） */
export const ADVANCED_DESC = '收到时提示、图片上限';
export const IMAGE_MAX = '单张图片上限';
export const IMAGE_MAX_HINT = '仅同一局域网内同步；大图传输较慢；手机端最多 50 MB';
export const PAIR = '设备配对';
export const PAIR_DESC = '配对新设备，或加入别的互通圈';
/** 设备配对页顶部的说明 */
export const PAIR_LEAD = '配对后，设备间可同步剪贴板、互传文件';
export const PAIR_LEAD_INFO = '配对就是让两台设备用上同一把同步密钥。在一台设备上「添加设备」显示配对码，' +
  '另一台在「附近的设备」里选中它并输入配对码；两台设备需在同一局域网。';
export const ADD_DEVICE_DESC = '在本机显示配对码';
export const NEARBY = '附近的设备';
export const NEARBY_EMPTY = '请在对方设备上打开「添加设备」';
/** C 态「附近的设备」一组换成的一行 */
export const JOIN_LOCKED_TITLE = '不能加入其他设备';
/** C 态「加入设备」灰掉时，行说明换成这句（原因 + 办法） */
export const JOIN_LOCKED_REASON = '本机已开启文件同步，不能加入别的设备；可在「服务器」的同步密钥里更换为同一把（需重置远端），或先关闭本机的文件同步';
/** C 态加入行的一句话原因；完整说明见 pairInfo */
export const JOIN_LOCKED_SHORT = '密钥属于同步库，在「服务器」里更换';
/** 首次打开的说明（设计稿 §8，加上手机上的取用方式） */
export const INTRO = '复制的文字会端到端加密后，只发给同一局域网内、持有同一把同步密钥的设备，不经过服务器。\n' +
  '系统不标明哪些内容是密码，复制的密码也会发给这些设备。\n' +
  '手机只在键盘弹出期间收发。' +
  '收到的内容默认不写进剪贴板，在键盘的剪贴板面板里取用；打开「自动写入剪贴板」后可直接粘贴。';
/** 首次打开的说明：读不了剪贴板时补上实际做法 */
export function introText(canReadClipboard: boolean): string {
  return canReadClipboard ? INTRO : '复制的文字会端到端加密后，只发给同一局域网内、持有同一把同步密钥的设备，不经过服务器。\n' +
    '手机只在键盘弹出期间收发。' + CLIP_READ_LIMIT;
}

/** B 态加入前的确认（A 态不问：本机密钥没给过别人，换掉不影响任何设备） */
export const REPLACE_WARN = '加入后本机会离开当前互通圈，与原来圈里的设备不再互通。';
/** 发码框里的说明：加入方只拿到密钥 */
export const HOST_NO_CREDENTIALS = '对方只会拿到同步密钥，不会拿到本机的存储设置与密码。';
/** 同一个码最多输错几次（与发码端一致） */
export const MAX_TRIES = 3;
export const EXHAUSTED_TEXT = '这个配对码已作废（输错次数过多）。请在原设备上重新打开「添加设备」，再输入新的码。';
export const CLOSED_TEXT = '对方的配对窗口已关闭（超时、已作废或被取消）。请在原设备上重新打开「添加设备」。';
export const FILES_ON_ADVICE = '这台设备的文件同步正在使用另一把同步密钥，不能被配对码换掉。要让两台设备互通，' +
  '可在「添加设备」的那台设备上导入本机的配置文本（它的存储设置也会一并换成本机的）；或先在本机关闭文件同步再加入（本机会离开原来的同步库）；也可在本机「服务器」的同步密钥里换成对方的密钥（需重置远端）。';
/** C 态的说明行：同库设备不用配对（不替换按钮） */
export const SHARED_KEY_NOTE = '已通过文件同步共用同一把密钥，同一局域网内的设备开启「设备互联」后会自动互通。';
export const ALREADY_SHARED_TEXT = '已在同一个互通圈，无需配对';
export const JOINED_TEXT = '已加入对方的互通圈，本机现在与它互联';
export const HOST_HINT = '在另一台设备上选中本机，输入下面的数字。仅限一次，输错 3 次作废。';
/** 发码窗口没开着时的底部按钮 */
export const HOST_RETRY = '重新生成配对码';
export const HOST_CLOSED = '配对窗口已关闭';

/** 「点通知打开」的配置键与取值；没有或不认识的值按所在目录 */
export const RECEIVE_OPEN_KEY = 'ui.android.receive_open';
export const RECEIVE_OPEN_DIR = 'dir';
export const RECEIVE_OPEN_FILE = 'file';
export const RECEIVE_OPEN_MODES: string[] = [RECEIVE_OPEN_DIR, RECEIVE_OPEN_FILE];
export const RECEIVE_OPEN_LABELS: string[] = ['所在目录', '文件'];

export function normalizeReceiveOpen(raw: string | null): string {
  return raw === RECEIVE_OPEN_FILE ? RECEIVE_OPEN_FILE : RECEIVE_OPEN_DIR;
}

/** 能否加入别的设备：只有 C 态不能（「添加设备」任何状态都可用，C 态发码时对方只拿到密钥） */
export function canJoin(state: KeyState): boolean {
  return state !== KeyState.LOCKED;
}

/** 配对行的说明：C 态换成「为什么不能加入、该怎么办」 */
export function pairDesc(state: KeyState): string {
  return canJoin(state) ? PAIR_DESC : JOIN_LOCKED_SHORT;
}

/** 子页切换时配对要做的事：openHost 开发码窗口、closeHost 关它，search 查找附近设备是否该开着 */
export class PairActs {
  readonly openHost: boolean;
  readonly closeHost: boolean;
  readonly search: boolean;

  constructor(openHost: boolean, closeHost: boolean, search: boolean) {
    this.openHost = openHost;
    this.closeHost = closeHost;
    this.search = search;
  }
}

/**
 * 从子页 old 到 next（不在同步页为 null）：进「添加设备」开窗、离开即关；只在「设备配对」页查找附近设备，
 * 进「添加设备」时本机在发码，查找暂停，回来再恢复
 */
export function pairActs(old: SyncFlow | null, next: SyncFlow | null): PairActs {
  return new PairActs(
    next === SyncFlow.PAIR_HOST && old !== SyncFlow.PAIR_HOST,
    old === SyncFlow.PAIR_HOST && next !== SyncFlow.PAIR_HOST,
    next === SyncFlow.PAIR,
  );
}

/** 「附近的设备」一组显示什么 */
export enum NearbyView { LOCKED, NO_LAN, EMPTY, LIST }

export function nearbyView(state: KeyState, noLan: boolean, found: number): NearbyView {
  if (!canJoin(state)) {
    return NearbyView.LOCKED;
  }
  if (noLan) {
    return NearbyView.NO_LAN;
  }
  return found === 0 ? NearbyView.EMPTY : NearbyView.LIST;
}

/** 配对行 ⓘ：只有 C 态（为什么不能加入、同圈设备怎么互通）；其余为 null */
export function pairInfo(state: KeyState): string | null {
  return state === KeyState.LOCKED ? SHARED_KEY_NOTE + JOIN_LOCKED_REASON + '。' : null;
}

/**
 * 配对行下的附加说明（不替换按钮）：只有 C 态。电脑版在附近已有同圈设备时也说一句，
 * 手机设置页停留时键盘收起、看不到附近设备，故不出
 */
export function pairNote(state: KeyState): string {
  return state === KeyState.LOCKED ? SHARED_KEY_NOTE : '';
}

/** 状态行旁的圈号；没有密钥时为空 */
export function circleLabel(circle: string): string {
  return circle.length === 0 ? '' : '互通圈 ' + circle;
}

/** `pair_join` 的回执 → 提示：核心回 `already_shared` 时说无需配对 */
export function joinedText(reply: string | null): string {
  const o = reply !== null ? parseJsonObject(reply) : null;
  return o !== null && jsonBool(o, 'already_shared') ? ALREADY_SHARED_TEXT : JOINED_TEXT;
}

function fromName(from: string): string {
  return from.trim().length === 0 ? '其他设备' : from;
}

/**
 * 收到剪贴板的提示（不带正文）；null = 不提示。完整：自动写入时说可直接粘贴，否则说去剪贴板面板取；
 * 简短只说来源
 */
export function receivedToast(from: string, notify: ClipNotify, autoWrite: boolean): string | null {
  const head = '收到来自 ' + fromName(from) + ' 的剪贴板';
  if (notify === ClipNotify.OFF) {
    return null;
  }
  if (notify === ClipNotify.BRIEF) {
    return head;
  }
  return autoWrite ? head + '，已写入剪贴板，可直接粘贴' : head + '，可在剪贴板面板取用';
}

/**
 * 键盘内提示行用的短文案（一行约 30 字）；关闭提示的不会走到这里。
 * suggested：下方正显示粘贴建议，不必再说去哪取；count：合并的条数
 */
export function receivedLine(from: string, notify: ClipNotify, autoWrite: boolean, suggested: boolean,
  count: number): string {
  const head = count > 1 ? '收到 ' + count + ' 条剪贴板' : '收到剪贴板';
  let tail = '';
  if (notify === ClipNotify.FULL) {
    if (autoWrite) {
      tail = ' · 可直接粘贴';
    } else if (!(suggested && count === 1)) {
      tail = ' · 在剪贴板面板';
    }
  }
  return head + ' · ' + fromName(from) + tail;
}

/** 状态行（单行；跨网段等较长的说明在卡底另起一行） */
export function statusLine(enabled: boolean): string {
  return enabled ? '已启用 · 仅局域网' : '未启用';
}

/** 图片上限对话框确定：取整夹到 1..手机封顶；不是数字或与已保存的相同为 null（不写） */
export function imageMaxChange(saved: SyncClip, input: string): SyncClip | null {
  const t = input.trim();
  if (!/^[+-]?[0-9]+$/.test(t)) {
    return null;
  }
  const n = Number(t);
  if (n > 2147483647 || n < -2147483648) {
    return null;
  }
  const mb = clampImageMb(n);
  return mb === saved.imageMaxMb ? null : saved.copy({ imageMaxMb: mb });
}

/** 收到时提示的下拉：选了别的才写 */
export function notifyChange(saved: SyncClip, notify: ClipNotify): SyncClip | null {
  return notify === saved.notify ? null : saved.copy({ notify: notify });
}

// ── 开关 ──

/** 子开关即点即存：忙或没变为 null（不写），否则返回要写的新设置 */
export function textToggle(saved: SyncClip, busy: boolean, on: boolean): SyncClip | null {
  return busy || saved.text === on ? null : saved.copy({ text: on });
}

export function filesToggle(saved: SyncClip, busy: boolean, on: boolean): SyncClip | null {
  return busy || saved.files === on ? null : saved.copy({ files: on });
}

export enum SwitchAct { CONFIRM, SEND, NOTHING }

/** 关→开先看说明（确认前什么都不发）；开→关直接写；同态不动 */
export function switchRequest(saved: SyncForm, on: boolean): SwitchAct {
  if (on === saved.clip.enabled) {
    return SwitchAct.NOTHING;
  }
  return on ? SwitchAct.CONFIRM : SwitchAct.SEND;
}

/** 只改 `clip`，其余设置原样（set_settings 是整份覆盖） */
export function optionSteps(saved: SyncForm, clip: SyncClip): SyncStep[] {
  return [new SetSettingsStep(saved.copy({ clip: clip }).toSettingsJson())];
}

/** 确认说明后打开：先写设置，没有同步密钥再在本机生成一把（无存储也行）；已有密钥不重复生成 */
export function enableSteps(saved: SyncForm, hasKey: boolean): SyncStep[] {
  const steps = optionSteps(saved, saved.clip.copy({ enabled: true }));
  if (!hasKey) {
    steps.push(new CommandStep('create_key_local'));
  }
  return steps;
}

// ── 配对窗口 ──

export enum WinState { OPEN, PAIRED, EXHAUSTED, EXPIRED, CLOSED }

export class PairWindow {
  readonly state: WinState;
  readonly attemptsLeft: number;
  /** 剩余秒数 */
  readonly expiresIn: number;

  constructor(state: WinState, attemptsLeft: number, expiresIn: number) {
    this.state = state;
    this.attemptsLeft = attemptsLeft;
    this.expiresIn = expiresIn;
  }
}

/** 同圈在线设备；text / files 为对方收不收文字图片 / 文件互传，compat 为 false 需升级 */
export class ClipPeer {
  readonly dev: string;
  readonly text: boolean;
  readonly files: boolean;
  readonly compat: boolean;

  constructor(dev: string, text: boolean = true, files: boolean = true, compat: boolean = true) {
    this.dev = dev;
    this.text = text;
    this.files = files;
    this.compat = compat;
  }

  state(): PeerUsability {
    return PeerState.of(this.files, this.compat);
  }
}

/** `clip_peers` 的回执：同圈在线设备、正开着配对窗口的设备、本机的配对窗口 */
export class ClipPeers {
  readonly peers: ClipPeer[];
  readonly pairing: string[];
  readonly window: PairWindow | null;

  constructor(peers: ClipPeer[] = [], pairing: string[] = [], window: PairWindow | null = null) {
    this.peers = peers;
    this.pairing = pairing;
    this.window = window;
  }
}

function winStateOf(s: string): WinState {
  switch (s) {
    case 'open':
      return WinState.OPEN;
    case 'paired':
      return WinState.PAIRED;
    case 'exhausted':
      return WinState.EXHAUSTED;
    case 'expired':
      return WinState.EXPIRED;
    default:
      // 不认识的状态按已关处理：页面跟着关，比一直开着一个失效的码稳妥
      return WinState.CLOSED;
  }
}

/** 旧版同步进程不回 text / files / compat：缺省都当 true */
export function parsePeers(json: string): ClipPeers {
  const o = parseJsonObject(json);
  if (o === null) {
    return new ClipPeers();
  }
  const peers: ClipPeer[] = [];
  const pa = jsonArray(o, 'peers');
  if (pa !== null) {
    for (let i = 0; i < pa.length; i++) {
      const e = asJsonObject(pa[i]);
      const dev = e !== null ? jsonString(e, 'dev') : '';
      if (e !== null && dev.length > 0) {
        peers.push(new ClipPeer(dev, jsonBool(e, 'text', true), jsonBool(e, 'files', true), jsonBool(e, 'compat', true)));
      }
    }
  }
  const pairing: string[] = [];
  const wa = jsonArray(o, 'pairing');
  if (wa !== null) {
    for (let i = 0; i < wa.length; i++) {
      const e = asJsonObject(wa[i]);
      const dev = e !== null ? jsonString(e, 'dev') : '';
      if (dev.length > 0) {
        pairing.push(dev);
      }
    }
  }
  const w = jsonObject(o, 'window');
  return new ClipPeers(peers, pairing, w !== null ?
    new PairWindow(winStateOf(jsonString(w, 'state')), jsonInt(w, 'attempts_left'), jsonInt(w, 'expires_in')) : null);
}

export function countdown(secs: number): string {
  return Math.trunc(secs / 60) + ':' + (secs % 60).toString().padStart(2, '0');
}

/** 发码页里的剩余次数提示；没人输错过为空 */
export function attemptsNote(left: number): string {
  return left < MAX_TRIES ? '刚才有人输错了配对码，还剩 ' + left + ' 次机会' : '';
}

/** 配对窗口结束时的提示；null = 用户自己取消或不认识的状态，不提示 */
export function endToast(s: WinState): string | null {
  switch (s) {
    case WinState.PAIRED:
      return '已添加设备';
    case WinState.EXHAUSTED:
      return '配对码输错次数过多，已作废';
    case WinState.EXPIRED:
      return '配对码已过期';
    default:
      return null;
  }
}

/** 配对码分组显示（`482 916`），便于口头念给对方 */
export function spaced(code: string): string {
  return code.length === 6 ? code.substring(0, 3) + ' ' + code.substring(3) : code;
}

export function codeOk(code: string): boolean {
  return /^[0-9]{6}$/.test(code.trim());
}

// ── 加入 ──

export abstract class JoinPlan {
  readonly kind: string;

  constructor(kind: string) {
    this.kind = kind;
  }
}

export class JoinReject extends JoinPlan {
  why: string;

  constructor(why: string) {
    super('reject');
    this.why = why;
  }
}

/** 本机在别的互通圈里（B）：先让用户确认会离开它 */
export class JoinConfirm extends JoinPlan {
  constructor() {
    super('confirm');
  }
}

export class JoinSend extends JoinPlan {
  constructor() {
    super('send');
  }
}

export function joinPlan(state: KeyState, peer: string | null, code: string): JoinPlan {
  // 按钮在 C 态已灰掉；状态在框开着时变了也不发
  if (!canJoin(state)) {
    return new JoinReject(JOIN_LOCKED_REASON);
  }
  if (peer === null) {
    return new JoinReject('请先在列表里选择要加入的设备');
  }
  if (!codeOk(code)) {
    return new JoinReject('请输入对方设备上显示的 6 位数字');
  }
  // 只有 B 要确认：A 的密钥没给过别人，换掉不影响任何设备；对方若本就同圈，核心回「无需配对」
  return state === KeyState.CIRCLE ? new JoinConfirm() : new JoinSend();
}

export function joinStep(peer: string, code: string): SyncStep {
  const a: JsonObject = {};
  a['code'] = code.trim();
  a['peer'] = peer;
  return new CommandStep('pair_join', JSON.stringify(a));
}

export enum JoinFail { WRONG_CODE, CLOSED, NOT_FOUND, FILES_ON, OTHER }

/** 核心的失败原因翻成可操作的话 */
export function joinError(e: string): SyncPair<JoinFail, string> {
  // 次序有讲究：「配对码不对，或对方的配对窗口已关闭」里也含「窗口已关闭」
  if (e.includes('配对码不对')) {
    return pair<JoinFail, string>(JoinFail.WRONG_CODE, '配对码不对，请核对对方设备上显示的 6 位数字后重输。');
  }
  if (e.includes('窗口已关闭') || e.includes('连接配对设备失败')) {
    return pair<JoinFail, string>(JoinFail.CLOSED, CLOSED_TEXT);
  }
  if (e.includes('没找到该设备')) {
    return pair<JoinFail, string>(JoinFail.NOT_FOUND,
      '没找到该设备，请确认对方正开着「添加设备」窗口，且两台设备在同一局域网。');
  }
  if (e.includes('另一把同步密钥') || e.includes('本机已开启文件同步')) {
    return pair<JoinFail, string>(JoinFail.FILES_ON, FILES_ON_ADVICE);
  }
  return pair<JoinFail, string>(JoinFail.OTHER, '加入失败：' + e);
}

/** 连续错码计数：(设备号, 次数) */
export class BadTries {
  readonly dev: string;
  readonly count: number;

  constructor(dev: string = '', count: number = 0) {
    this.dev = dev;
    this.count = count;
  }
}

/**
 * 一次加入失败之后的提示与新的错码计数。加入端收不到「已作废」（宿主作废后撤下公告），
 * 只能靠对同一设备连续错码的次数推断
 */
export function afterJoinFailure(e: string, dev: string, bad: BadTries): SyncPair<string, BadTries> {
  const r = joinError(e);
  if (r.first !== JoinFail.WRONG_CODE) {
    return pair<string, BadTries>(r.second, bad);
  }
  const n = (bad.dev === dev ? bad.count : 0) + 1;
  if (n >= MAX_TRIES) {
    return pair<string, BadTries>(EXHAUSTED_TEXT, new BadTries());
  }
  return pair<string, BadTries>(r.second + '还可再试 ' + (MAX_TRIES - n) + ' 次，之后码会作废。', new BadTries(dev, n));
}

/** 列表更新后：错过码的设备没到 3 次就消失，只能说窗口已关（对方取消、超时或被别人配走都有可能） */
export function vanished(bad: BadTries, pairing: string[]): boolean {
  return bad.count > 0 && bad.dev.length > 0 && !pairing.includes(bad.dev);
}
