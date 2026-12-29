// 「设备互联」组（设备互联 / 同步剪贴板 / 文件互传三张卡）的界面状态（移植自安卓 settings/ClipSyncCard.kt 的 ClipUi）：
// 总开关（首次打开先看说明）、两个子开关、更多选项、设备配对页（查找附近设备、输码加入）与添加设备页（发码）、
// 换圈确认。判定与文案在 ClipSyncModel，命令经宿主（SyncUiState）发出，平台能力经 ClipPlatform 注入。
//
// 配对相关的子页开着时持有组播能力（holdMulticast），离开即放；配对码只在页里，离开即清，不进日志与提示。
// 起停跟着路由走（onFlow），离开同步页、设置页销毁由 dispose 收尾。
// 安卓的「点通知打开」（RECEIVE_OPEN）没有对应物：鸿蒙点通知固定进「互传记录」页。

import { JsonObject, jsonInt, jsonString, parseJsonObject } from '../../common/Json';
import {
  afterJoinFailure, attemptsNote, BadTries, canJoin, CLOSED_TEXT, ClipPeers, countdown, enableSteps, endToast,
  filesToggle, HOST_CLOSED, HUB_TITLE, imageMaxChange, INTRO_CONFIRM, introText, JoinPlan, joinedText, joinPlan,
  JoinReject, joinStep, NO_LAN_PAIR, notifyChange, optionSteps, pairActs, PairWindow, parsePeers,
  REPLACE_WARN, SwitchAct, switchRequest, textToggle, vanished, WinState,
} from './ClipSyncModel';
import {
  ClipNotify, failureText, SyncClip, SyncDevice, SyncFlow, SyncForm, SyncPair, SyncStatus, SyncStep,
} from './SyncModel';

/** 配对页开着时读附近设备与窗口状态的间隔 */
export const PAIR_POLL_MS = 1000;

/** 有别的命令在途时，配对相关操作的提示 */
export const PAIR_BUSY = '有操作正在进行，请稍后再试';

/** 命令回执：replies 非空即成功，否则 error 是原因 */
export type ReplyDone = (replies: string[] | null, error: string | null) => void;

/** 一条命令的回执 */
export type OneDone = (reply: string | null, error: string | null) => void;

/** 设备互联用到的平台能力 */
export interface ClipPlatform {
  /** 此刻有局域网（Wi-Fi、以太网或开着热点） */
  lanAvailable(): boolean;
  /** 配对页开着时持有组播能力（mDNS 发现要用）；重复持有、重复放开都无副作用 */
  holdMulticast(on: boolean): void;
  /** 有读剪贴板的权限（没有时本机复制的内容要用户点「粘贴」才发得出去） */
  canReadClipboard(): boolean;
}

/** 宿主（SyncUiState）给设备互联组的能力 */
export interface ClipHost {
  busy: boolean;
  status: SyncStatus;
  saved: SyncForm;
  devices: SyncDevice[];
  readonly flow: SyncFlow | null;
  /** 占 busy、遇错即停的一串命令；忙时不发也不回调 */
  runSteps(steps: SyncStep[], done: ReplyDone): void;
  /** 不占 busy 的单条命令；界面作废后不再回调 */
  quietCommand(op: string, done: OneDone): void;
  /** 同上，但界面作废后照样回调（配对窗口靠它收尾） */
  detachedCommand(op: string, done: OneDone): void;
  clipSaved(c: SyncClip): void;
  say(text: string, error: boolean): void;
  /** 关当前子页，回上一层 */
  closeFlow(): void;
  confirm(title: string, text: string, confirmText: string, danger: boolean, onConfirm: () => void,
    onDismiss: () => void): void;
}

const NOTHING: OneDone = (): void => {};

export class ClipUiState {
  private host: ClipHost | null = null;
  private platform: ClipPlatform | null = null;

  /** 首次打开的说明开着 */
  introOpen: boolean = false;

  // 添加设备页（发码端）
  hostOpen: boolean = false;
  hostCode: string = '';
  /** 倒计时（m:ss），或「正在生成配对码…」 */
  hostLeft: string = '';
  /** 剩余次数提示 */
  hostNote: string = '';
  /** 发码窗口没开成或已结束的原因 */
  hostErr: string = '';

  // 设备配对页（输码端）
  searching: boolean = false;
  /** 进配对页时没有局域网 */
  noLan: boolean = false;
  /** 正开着配对窗口的设备号 */
  pairing: string[] = [];
  /** 输码框开着（对 joinDev） */
  codeOpen: boolean = false;
  /** 点选的设备号（列表怎么重排都认它） */
  joinDev: string = '';
  joinCode: string = '';
  joinErr: string = '';
  /** 换圈确认框开着 */
  replaceOpen: boolean = false;

  /** 图片上限对话框开着 */
  imageEditing: boolean = false;
  /** 有读剪贴板的权限；没有时界面显示 CLIP_READ_LIMIT */
  canReadClipboard: boolean = true;

  private bad: BadTries = new BadTries();
  /** 每次新码回来加一：旧轮询带回的上一个窗口的收尾状态不算数 */
  private epoch: number = 0;
  private pollTimer: number = -1;

  /** 接上宿主与平台（SyncUiState.attach 里调） */
  bind(host: ClipHost, platform: ClipPlatform): void {
    this.host = host;
    this.platform = platform;
  }

  /** 离开同步页或设置页销毁：停止查找、关掉发码窗口、放开组播 */
  dispose(): void {
    this.introOpen = false;
    this.imageEditing = false;
    this.closeHost();
    this.stopSearch();
    this.stopPoll();
  }

  /** 设备显示名：名册里有（开着文件同步）用名册的名字，否则设备号 */
  title(dev: string): string {
    const devs = this.host !== null ? this.host.devices : [];
    for (let i = 0; i < devs.length; i++) {
      if (devs[i].id === dev && devs[i].name.trim().length > 0) {
        return devs[i].name;
      }
    }
    return dev;
  }

  /** 页面打开、回到前台时重读平台状态（用户可能刚在系统设置里改过授权） */
  refreshPlatform(): void {
    if (this.platform !== null) {
      this.canReadClipboard = this.platform.canReadClipboard();
    }
  }

  // ── 开关（即点即存） ──

  /** 总开关：开先弹说明，关直接写 */
  setSwitch(on: boolean): void {
    const h = this.host;
    if (h === null) {
      return;
    }
    switch (switchRequest(h.saved, on)) {
      case SwitchAct.CONFIRM:
        this.introOpen = true;
        h.confirm(HUB_TITLE, introText(this.canReadClipboard), INTRO_CONFIRM, false, (): void => this.confirmIntro(),
          (): void => this.cancelIntro());
        break;
      case SwitchAct.SEND: {
        const c = h.saved.clip.copy({ enabled: false });
        this.save(c, '关闭设备互联');
        break;
      }
      default:
        break;
    }
  }

  cancelIntro(): void {
    this.introOpen = false;
  }

  confirmIntro(): void {
    const h = this.host;
    if (h === null || !this.introOpen) {
      return;
    }
    this.introOpen = false;
    if (h.busy) {
      h.say('有操作正在进行，请稍后再打开', true);
      return;
    }
    const saved = h.saved;
    const c = saved.clip.copy({ enabled: true });
    h.runSteps(enableSteps(saved, h.status.hasKey), (r: string[] | null, e: string | null): void => {
      if (e === null) {
        h.clipSaved(c);
        h.say('已打开设备互联', false);
      } else {
        h.say(failureText('开启设备互联', e).first, true);
        // 设置可能已写下而密钥没生成：收回，不再另报一条
        h.runSteps(optionSteps(saved, saved.clip), (): void => {});
      }
    });
  }

  setText(on: boolean): void {
    if (this.host !== null) {
      this.saveOption(textToggle(this.host.saved.clip, this.host.busy, on));
    }
  }

  setFiles(on: boolean): void {
    if (this.host !== null) {
      this.saveOption(filesToggle(this.host.saved.clip, this.host.busy, on));
    }
  }

  setAutoWrite(on: boolean): void {
    if (this.host !== null && this.host.saved.clip.autoWrite !== on) {
      this.saveOption(this.host.saved.clip.copy({ autoWrite: on }));
    }
  }

  setImages(on: boolean): void {
    if (this.host !== null && this.host.saved.clip.images !== on) {
      this.saveOption(this.host.saved.clip.copy({ images: on }));
    }
  }

  setNotify(n: ClipNotify): void {
    if (this.host !== null) {
      this.saveOption(notifyChange(this.host.saved.clip, n));
    }
  }

  openImageMax(): void {
    if (this.host !== null && !this.host.busy) {
      this.imageEditing = true;
    }
  }

  closeImageMax(): void {
    this.imageEditing = false;
  }

  /** 图片上限对话框「确定」：不是数字或没变只关框 */
  saveImageMax(input: string): void {
    this.imageEditing = false;
    if (this.host !== null) {
      this.saveOption(imageMaxChange(this.host.saved.clip, input));
    }
  }

  private saveOption(c: SyncClip | null): void {
    if (c !== null) {
      this.save(c, '保存设备互联设置');
    }
  }

  private save(c: SyncClip, label: string): void {
    const h = this.host;
    if (h === null || h.busy) {
      return;
    }
    h.runSteps(optionSteps(h.saved, c), (r: string[] | null, e: string | null): void => {
      if (e === null) {
        h.clipSaved(c);
      } else {
        h.say(failureText(label, e).first, true);
      }
    });
  }

  // ── 路由 ──

  /** 同步页内的子页切换：配对页查找、添加设备页发码 */
  onFlow(old: SyncFlow | null, next: SyncFlow | null): void {
    const a = pairActs(old, next);
    // 先开窗再停查找：组播不在两者之间放掉又拿
    if (a.openHost) {
      this.openHost();
    }
    if (a.closeHost) {
      this.closeHost();
    }
    if (a.search) {
      this.startSearch();
    } else {
      this.stopSearch();
    }
  }

  // ── 轮询（只在配对页开着时） ──

  private ensurePoll(): void {
    if (this.pollTimer < 0) {
      this.tick();
    }
  }

  private stopPoll(): void {
    if (this.pollTimer >= 0) {
      clearTimeout(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  private tick(): void {
    this.pollTimer = -1;
    if (this.host === null || (!this.hostOpen && !this.searching)) {
      return;
    }
    const ep = this.epoch;
    this.pollTimer = setTimeout((): void => this.tick(), PAIR_POLL_MS);
    this.host.quietCommand('clip_peers', (r: string | null): void => {
      if (r !== null) {
        this.onPeers(ep, parsePeers(r));
      }
    });
  }

  private onPeers(ep: number, p: ClipPeers): void {
    if (this.searching) {
      this.pairing = p.pairing;
      this.trackJoinDevice();
    }
    if (ep === this.epoch && p.window !== null) {
      this.applyHostWindow(p.window);
    }
  }

  private hold(): void {
    if (this.platform !== null) {
      this.platform.holdMulticast(true);
    }
  }

  private releaseIfIdle(): void {
    if (this.platform !== null && !this.hostOpen && !this.searching) {
      this.platform.holdMulticast(false);
    }
  }

  // ── 添加设备（发码端） ──

  /** 进添加设备页、或页内「重新生成」：开配对窗口；只有移动数据时连不上，说清楚不开 */
  openHost(): void {
    const h = this.host;
    if (h === null || this.platform === null || this.hostOpen) {
      return;
    }
    this.hostCode = '';
    this.hostNote = '';
    if (h.busy) {
      this.hostErr = PAIR_BUSY;
      return;
    }
    if (!this.platform.lanAvailable()) {
      this.hostErr = NO_LAN_PAIR;
      return;
    }
    this.hostErr = '';
    this.hostLeft = '正在生成配对码…';
    this.hostOpen = true;
    this.hold();
    // 等回执期间离开页面，回执到了照样要把窗口关掉，否则会开满 5 分钟
    h.detachedCommand('pair_open', (r: string | null, e: string | null): void => {
      const o: JsonObject | null = r !== null ? parseJsonObject(r) : null;
      const code = o !== null ? jsonString(o, 'code') : '';
      if (e === null && o !== null && code.length > 0) {
        if (!this.hostOpen) {
          h.detachedCommand('pair_close', NOTHING);
          return;
        }
        this.epoch++;
        this.hostCode = code;
        this.hostLeft = countdown(jsonInt(o, 'expires_in', 300));
        this.hostNote = '';
        this.ensurePoll();
      } else if (this.hostOpen) {
        this.hostOpen = false;
        this.releaseIfIdle();
        this.hostErr = failureText('打开配对窗口', e !== null ? e : '没有返回配对码').first;
      }
    });
  }

  /** 窗口状态落到添加设备页：还开着就更新倒计时与剩余次数；配对成功回上一页，作废、过期留在页里说明 */
  private applyHostWindow(w: PairWindow): void {
    if (!this.hostOpen || this.hostCode.length === 0 || this.host === null) {
      return;
    }
    if (w.state === WinState.OPEN) {
      this.hostLeft = countdown(w.expiresIn);
      this.hostNote = attemptsNote(w.attemptsLeft);
      return;
    }
    this.hostOpen = false;
    this.hostCode = '';
    this.hostNote = '';
    this.releaseIfIdle();
    const text = endToast(w.state);
    if (w.state === WinState.PAIRED) {
      if (this.host.flow === SyncFlow.PAIR_HOST) {
        this.host.closeFlow();
      }
      if (text !== null) {
        this.host.say(text, false);
      }
    } else {
      this.hostErr = text !== null ? text : HOST_CLOSED;
    }
  }

  /** 离开添加设备页：关窗口，码不留 */
  private closeHost(): void {
    const wasOpen = this.hostCode.length > 0;
    this.hostOpen = false;
    this.hostCode = '';
    this.hostNote = '';
    this.hostErr = '';
    this.releaseIfIdle();
    if (wasOpen && this.host !== null) {
      this.host.detachedCommand('pair_close', NOTHING);
    }
  }

  // ── 附近的设备（输码端） ──

  private startSearch(): void {
    if (this.searching || this.host === null || this.platform === null) {
      return;
    }
    this.pairing = [];
    // 本机不能加入别人时（C 态）页里只有一行说明，不用查找
    if (!canJoin(this.host.status.keyState)) {
      return;
    }
    this.noLan = !this.platform.lanAvailable();
    if (this.noLan) {
      return;
    }
    this.searching = true;
    this.hold();
    this.ensurePoll();
  }

  private stopSearch(): void {
    this.noLan = false;
    this.closeCode();
    this.bad = new BadTries();
    if (!this.searching) {
      return;
    }
    this.searching = false;
    this.releaseIfIdle();
  }

  /** 点了附近的某台设备：弹输码框 */
  pick(dev: string): void {
    if (this.host === null || !canJoin(this.host.status.keyState)) {
      return;
    }
    this.joinDev = dev;
    this.joinCode = '';
    this.joinErr = '';
    this.codeOpen = true;
  }

  /** 输码框里的改动：只留数字，最多 6 位 */
  editCode(v: string): void {
    this.joinCode = v.replace(/[^0-9]/g, '').substring(0, 6);
  }

  closeCode(): void {
    this.codeOpen = false;
    this.replaceOpen = false;
    this.joinCode = '';
    this.joinErr = '';
  }

  /** 每轮列表更新后：错过码的设备从列表消失 = 对方窗口已关 */
  private trackJoinDevice(): void {
    if (vanished(this.bad, this.pairing)) {
      this.bad = new BadTries();
      if (this.codeOpen) {
        this.joinErr = CLOSED_TEXT;
      }
    }
  }

  /** 选中且仍在列表里的设备；已消失为 null（码不能发给别的设备） */
  private joinPeer(): string | null {
    return this.joinDev.length > 0 && this.pairing.includes(this.joinDev) ? this.joinDev : null;
  }

  /** 输码框「加入」 */
  requestJoin(): void {
    const h = this.host;
    if (h === null) {
      return;
    }
    const peer = this.joinPeer();
    if (peer === null && this.joinDev.length > 0) {
      this.joinErr = CLOSED_TEXT;
      return;
    }
    const p: JoinPlan = joinPlan(h.status.keyState, peer, this.joinCode);
    if (p instanceof JoinReject) {
      this.joinErr = (p as JoinReject).why;
    } else if (p.kind === 'confirm') {
      this.joinErr = '';
      this.replaceOpen = true;
      h.confirm('离开当前互通圈', REPLACE_WARN, '加入', true, (): void => this.confirmReplace(), (): void => {
        this.replaceOpen = false;
      });
    } else {
      this.sendJoin();
    }
  }

  confirmReplace(): void {
    if (!this.replaceOpen) {
      return;
    }
    this.replaceOpen = false;
    this.sendJoin();
  }

  private sendJoin(): void {
    const h = this.host;
    const peer = this.joinPeer();
    if (h === null || peer === null) {
      return;
    }
    if (h.busy) {
      this.joinErr = PAIR_BUSY;
      return;
    }
    this.joinErr = '';
    h.runSteps([joinStep(peer, this.joinCode)], (r: string[] | null, e: string | null): void => {
      this.replaceOpen = false;
      if (e === null) {
        this.closeCode();
        h.say(joinedText(r !== null && r.length > 0 ? r[r.length - 1] : null), false);
        return;
      }
      // 错码要重输，作废的码没有用：码都清掉
      this.joinCode = '';
      const f: SyncPair<string, BadTries> = afterJoinFailure(e, peer, this.bad);
      this.bad = f.second;
      this.joinErr = f.first;
    });
  }
}
