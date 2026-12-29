// 局域网剪贴板引擎该不该跑（移植自安卓 core/ClipGate.kt，纯逻辑，主线程上用）。
//
// 引擎只在「键盘显示 + 亮屏 + 连着 Wi-Fi、以太网或开着热点」时运行。键盘收起后延迟 stopDelayMs 才真停：
// 切应用、换输入框时键盘收起又弹出，不必每次拆掉重建监听与 mDNS；延迟内再弹出就接着用。熄屏、输入法服务销毁、
// 网络换成移动数据时立即停。每个事件返回要做的动作，调用方按序执行。
//
// 网络与熄屏的监听只在「键盘显示中或引擎还在跑」时挂着（WATCH），其余时间零开销。
//
// 互传文件另有两路：接收页开着（onTransferPage，同分享页，要亮屏）与有传输没结束（onTransferHold：
// 待确认或进行中，熄屏也不停）。两路都按分享会话交给核心。

/** 分享页「为什么没有设备列表」的原因，按优先级给出第一个不满足的条件 */
export enum ShareReason {
  Ok,
  NoLan,
  SyncClipDisabled,
  NoKey,
  NotRunning,
}

/** 当前网络对局域网同步合不合适 */
export enum ClipNet {
  /** 有已连上的 Wi-Fi 或以太网 */
  LAN,
  /** 只有移动数据、VPN 之类，或没有网络 */
  NO_LAN,
  /** 查不了（没有权限、系统服务拿不到）：不拦 */
  UNKNOWN,
}

/** 网络的传输类型（由系统的网络能力换算，纯逻辑不碰平台类） */
export enum ClipTransport {
  WIFI,
  ETHERNET,
  CELLULAR,
  VPN,
  OTHER,
}

/** 本机网卡：名字、是否 up、是否带私网 IPv4 */
export class ClipIface {
  readonly name: string;
  readonly up: boolean;
  readonly privateV4: boolean;

  constructor(name: string, up: boolean, privateV4: boolean) {
    this.name = name;
    this.up = up;
    this.privateV4 = privateV4;
  }
}

export enum ClipEffectKind {
  /** 起引擎（并持有组播锁） */
  START,
  /** 停引擎（并放开组播锁） */
  STOP,
  /** delayMs 后回调 onStopTimer */
  SCHEDULE_STOP,
  /** 撤掉还没到点的 SCHEDULE_STOP */
  CANCEL_STOP,
  /** 挂上（on = true）/ 撤掉（false）网络与熄屏监听 */
  WATCH,
  /** delayMs 后回调 onShareLeaseTimer（先撤掉旧的，即续租） */
  SCHEDULE_LEASE,
  CANCEL_LEASE,
  /** delayMs 后查在途份数，带 seq 回调 onShareDrainTimer（先撤掉旧的） */
  SCHEDULE_DRAIN,
  CANCEL_DRAIN,
}

/** 要做的一个动作；用不到的字段为 0 / false */
export class ClipEffect {
  readonly kind: ClipEffectKind;
  readonly delayMs: number;
  readonly seq: number;
  readonly on: boolean;

  private constructor(kind: ClipEffectKind, delayMs: number, seq: number, on: boolean) {
    this.kind = kind;
    this.delayMs = delayMs;
    this.seq = seq;
    this.on = on;
  }

  static start(): ClipEffect {
    return new ClipEffect(ClipEffectKind.START, 0, 0, false);
  }

  static stop(): ClipEffect {
    return new ClipEffect(ClipEffectKind.STOP, 0, 0, false);
  }

  static scheduleStop(delayMs: number): ClipEffect {
    return new ClipEffect(ClipEffectKind.SCHEDULE_STOP, delayMs, 0, false);
  }

  static cancelStop(): ClipEffect {
    return new ClipEffect(ClipEffectKind.CANCEL_STOP, 0, 0, false);
  }

  static watch(on: boolean): ClipEffect {
    return new ClipEffect(ClipEffectKind.WATCH, 0, 0, on);
  }

  static scheduleLease(delayMs: number): ClipEffect {
    return new ClipEffect(ClipEffectKind.SCHEDULE_LEASE, delayMs, 0, false);
  }

  static cancelLease(): ClipEffect {
    return new ClipEffect(ClipEffectKind.CANCEL_LEASE, 0, 0, false);
  }

  static scheduleDrain(delayMs: number, seq: number): ClipEffect {
    return new ClipEffect(ClipEffectKind.SCHEDULE_DRAIN, delayMs, seq, false);
  }

  static cancelDrain(): ClipEffect {
    return new ClipEffect(ClipEffectKind.CANCEL_DRAIN, 0, 0, false);
  }
}

/** 核心一侧两路的期望：键盘（含延迟停止排着）与分享会话（含接收页与互传保活） */
export class ClipWants {
  readonly kb: boolean;
  readonly share: boolean;

  constructor(kb: boolean, share: boolean) {
    this.kb = kb;
    this.share = share;
  }
}

/** 热点 / USB 共享 / 有线常见的网卡名前缀；移动数据、VPN、Wi-Fi 直连的名字不在其中 */
const TETHER_PREFIXES: string[] = ['ap', 'swlan', 'wlan', 'rndis', 'usb', 'eth'];

export class ClipGate {
  /** 键盘收起后多久停引擎 */
  static readonly STOP_DELAY_MS: number = 15000;
  /** 分享会话最长租期 */
  static readonly SHARE_LEASE_MS: number = 5 * 60000;
  /** 成功发出后多久查一次在途份数 */
  static readonly SHARE_POLL_MS: number = 1000;
  /** 在途归零后引擎再留多久（让对方写完记录） */
  static readonly SHARE_TAIL_MS: number = 2000;

  private readonly clock: () => number;
  private readonly stopDelayMs: number;
  private readonly shareLeaseMs: number;
  private readonly sharePollMs: number;
  private readonly shareTailMs: number;

  private shownNow: boolean = false;
  private runningNow: boolean = false;
  private screenOn: boolean = true;
  private net: ClipNet = ClipNet.UNKNOWN;
  private stopPendingNow: boolean = false;
  private watchingNow: boolean = false;
  private shareSessionNow: boolean = false;
  private leaseDeadline: number = 0;
  private leasePending: boolean = false;
  /** 收尾轮询排着：成功发出后等对方取完（在途份数归零）再多留 SHARE_TAIL_MS */
  private draining: boolean = false;
  /** 本会话有过成功的发送：页面关闭时先收尾再结束 */
  private drainArmed: boolean = false;
  /** 在途份数从何时起为 0；有在途或又发成功一份时清空 */
  private zeroSince: number | null = null;
  /** 收尾轮询的序号：迟到的旧轮询结果不算数 */
  private drainSeq: number = 0;
  private generation: number = 0;
  private sendingNow: boolean = false;
  private transferPageNow: boolean = false;
  private transferHoldNow: boolean = false;

  /**
   * @param clock 单调毫秒时钟。默认的 Date.now 会随系统校时跳动，接线时应传系统运行时长
   */
  constructor(clock: () => number = (): number => Date.now(),
    stopDelayMs: number = ClipGate.STOP_DELAY_MS,
    shareLeaseMs: number = ClipGate.SHARE_LEASE_MS,
    sharePollMs: number = ClipGate.SHARE_POLL_MS,
    shareTailMs: number = ClipGate.SHARE_TAIL_MS) {
    this.clock = clock;
    this.stopDelayMs = stopDelayMs;
    this.shareLeaseMs = shareLeaseMs;
    this.sharePollMs = sharePollMs;
    this.shareTailMs = shareTailMs;
  }

  get shown(): boolean {
    return this.shownNow;
  }

  get running(): boolean {
    return this.runningNow;
  }

  /** 键盘收起后的延迟停止排着 */
  get stopPending(): boolean {
    return this.stopPendingNow;
  }

  /** 网络与熄屏监听挂着（挂着时网络状态由回调保持最新，没挂时调用方应先查一次再 onShown） */
  get watching(): boolean {
    return this.watchingNow;
  }

  /** 「发送到」页打开中（可与键盘显示叠加） */
  get shareSession(): boolean {
    return this.shareSessionNow;
  }

  /** 一次发送正在进行（同一会话不得并发再发，UI 据此禁用按钮） */
  get sending(): boolean {
    return this.sendingNow;
  }

  /** 接收页开着 */
  get transferPage(): boolean {
    return this.transferPageNow;
  }

  /** 有互传没结束（待确认或进行中） */
  get transferHold(): boolean {
    return this.transferHoldNow;
  }

  private wanted(): boolean {
    return ((this.shownNow || this.shareSessionNow || this.transferPageNow) && this.screenOn || this.transferHoldNow) &&
      this.net !== ClipNet.NO_LAN;
  }

  /**
   * 键盘弹出。interactive 是此刻屏幕是否可交互（调用方先查好再传）：熄屏期间监听可能已撤掉、收不到亮屏事件，
   * 亮屏状态以这里为准；不可交互（锁屏界面等）时不起，免得白起一次再停。
   */
  onShown(interactive: boolean = true): ClipEffect[] {
    this.shownNow = true;
    this.screenOn = interactive;
    return this.settle();
  }

  /** 键盘收起：引擎在跑就延迟停 */
  onHidden(): ClipEffect[] {
    this.shownNow = false;
    const out: ClipEffect[] = [];
    if (this.runningNow && !this.stopPendingNow && !this.shareSessionNow && !this.transferPageNow &&
      !this.transferHoldNow) {
      this.stopPendingNow = true;
      out.push(ClipEffect.scheduleStop(this.stopDelayMs));
    }
    return out.concat(this.settle());
  }

  /**
   * 「发送到」页打开或续租（interactive 同 onShown）。会话最长 SHARE_LEASE_MS，到期强制结束，
   * 防页面被杀后会话泄漏；收尾中再开则停掉收尾轮询（再离开时重新收尾）。
   */
  onShareStart(interactive: boolean = true): ClipEffect[] {
    const out: ClipEffect[] = [];
    this.shareSessionNow = true;
    this.screenOn = interactive;
    this.leaseDeadline = this.clock() + this.shareLeaseMs;
    this.leasePending = true;
    out.push(ClipEffect.scheduleLease(this.shareLeaseMs));
    if (this.draining) {
      this.draining = false;
      out.push(ClipEffect.cancelDrain());
    }
    return out.concat(this.settle());
  }

  /**
   * 「发送到」页关闭：键盘没显示就立即停（无去抖）。发送进行中不收（等 onSendDone 决定）；
   * 收尾中照旧收尾；本会话发成功过则先收尾（对方可能还在取）。
   */
  onShareEnd(): ClipEffect[] {
    if (!this.shareSessionNow || this.draining || this.sendingNow) {
      return [];
    }
    if (this.drainArmed) {
      return this.startDrain();
    }
    return this.endShare();
  }

  private startDrain(): ClipEffect[] {
    this.draining = true;
    this.drainSeq++;
    return [ClipEffect.scheduleDrain(this.sharePollMs, this.drainSeq)];
  }

  private endShare(): ClipEffect[] {
    const out: ClipEffect[] = [];
    this.shareSessionNow = false;
    // 在途发送作废：新会话不受旧发送完成回调影响
    this.sendingNow = false;
    this.generation++;
    this.drainArmed = false;
    this.zeroSince = null;
    if (this.leasePending) {
      this.leasePending = false;
      out.push(ClipEffect.cancelLease());
    }
    if (this.draining) {
      this.draining = false;
      out.push(ClipEffect.cancelDrain());
    }
    return out.concat(this.settle());
  }

  /** 租期到点：没被续租就强制结束；到早了（续租过）补排剩余时间 */
  onShareLeaseTimer(): ClipEffect[] {
    if (!this.shareSessionNow || !this.leasePending) {
      return [];
    }
    const left = this.leaseDeadline - this.clock();
    if (left > 0) {
      return [ClipEffect.scheduleLease(left)];
    }
    // 发送进行中不收，由 onSendDone 判（那时租期仍过期就收）
    if (this.sendingNow) {
      return [];
    }
    return this.endShare();
  }

  /**
   * 收尾轮询到点，pending 是此刻「发送到」在途份数（调用方查好；null 为查不出，当作仍有在途）。
   * 在途就接着轮询；归零满 SHARE_TAIL_MS 才收；租期（发送时续过）到了强制收。
   * 发送进行中不收，交给 onSendDone。seq 不是最新一次排程的则忽略。
   */
  onShareDrainTimer(seq: number, pending: number | null): ClipEffect[] {
    if (!this.draining || seq !== this.drainSeq) {
      return [];
    }
    this.draining = false;
    if (this.sendingNow) {
      return [];
    }
    const now = this.clock();
    if (now >= this.leaseDeadline) {
      return this.endShare();
    }
    if (pending === null || pending > 0) {
      this.zeroSince = null;
      return this.startDrain();
    }
    const since: number = this.zeroSince === null ? now : this.zeroSince;
    this.zeroSince = since;
    if (now - since >= this.shareTailMs) {
      return this.endShare();
    }
    return this.startDrain();
  }

  /** 要开始一次发送：已有发送在进行、或没有会话时返回 null；否则返回会话代数（可能是 0），交回 onSendDone */
  tryBeginSend(): number | null {
    if (this.sendingNow || !this.shareSessionNow) {
      return null;
    }
    this.sendingNow = true;
    // 发送期间视为续租
    this.leaseDeadline = this.clock() + this.shareLeaseMs;
    return this.generation;
  }

  /**
   * 一次发送结束（token 是 tryBeginSend 给的代数，会话已换过则忽略）。成功（文字或图片）进入收尾：
   * 对方取完正文前引擎不能停，见 onShareDrainTimer；多张连发每张成功都重新计。失败时本会话没有
   * 成功过就立即结束，成功过（前面的可能还在取）则收尾。发送期间页面已关闭的也在这里收口。
   */
  onSendDone(token: number, ok: boolean): ClipEffect[] {
    if (token !== this.generation || !this.shareSessionNow) {
      return [];
    }
    this.sendingNow = false;
    // 发送中租期到点没收，这里补收
    if (this.clock() >= this.leaseDeadline) {
      return this.endShare();
    }
    if (ok) {
      this.drainArmed = true;
      this.zeroSince = null;
    }
    if (!this.drainArmed) {
      return this.endShare();
    }
    const out: ClipEffect[] = [];
    if (this.draining) {
      out.push(ClipEffect.cancelDrain());
    }
    return out.concat(this.startDrain());
  }

  /** 接收页打开 / 关闭（interactive 同 onShown）。关闭后没有别的理由就立即停 */
  onTransferPage(open: boolean, interactive: boolean = true): ClipEffect[] {
    this.transferPageNow = open;
    if (open) {
      this.screenOn = interactive;
    }
    return this.settle();
  }

  /** 有没有互传没结束：有就保持引擎（熄屏也不停）；都结束了没有别的理由就立即停 */
  onTransferHold(hold: boolean): ClipEffect[] {
    if (hold === this.transferHoldNow) {
      return [];
    }
    this.transferHoldNow = hold;
    return this.settle();
  }

  wants(): ClipWants {
    return new ClipWants(this.runningNow && (this.shownNow || this.stopPendingNow),
      this.runningNow && (this.shareSessionNow || this.transferPageNow || this.transferHoldNow));
  }

  /** 分享页空列表时的原因；clipEnabled、hasKey 由调用方读设置与状态传入 */
  shareReason(clipEnabled: boolean, hasKey: boolean): ShareReason {
    if (this.net === ClipNet.NO_LAN) {
      return ShareReason.NoLan;
    }
    if (!clipEnabled) {
      return ShareReason.SyncClipDisabled;
    }
    if (!hasKey) {
      return ShareReason.NoKey;
    }
    return this.runningNow ? ShareReason.Ok : ShareReason.NotRunning;
  }

  /** 延迟停止到点 */
  onStopTimer(): ClipEffect[] {
    if (!this.stopPendingNow) {
      return [];
    }
    this.stopPendingNow = false;
    return this.settle();
  }

  /** 亮屏 / 熄屏 */
  onScreen(on: boolean): ClipEffect[] {
    this.screenOn = on;
    return this.settle();
  }

  /** 网络变了 */
  onNetwork(n: ClipNet): ClipEffect[] {
    this.net = n;
    return this.settle();
  }

  /** 输入法服务销毁：不等延迟，键盘一路立即收。分享会话属于页面，不动 */
  onDestroy(): ClipEffect[] {
    this.shownNow = false;
    const out = this.settle(true);
    // 判定对象随进程常驻：亮屏状态复位，下次弹出时再定
    if (!this.shareSessionNow) {
      this.screenOn = true;
    }
    return out;
  }

  /** 同步剪贴板已关：键盘、分享会话、接收页与互传保活一起收，撤掉监听 */
  onDisabled(): ClipEffect[] {
    this.shownNow = false;
    this.transferPageNow = false;
    this.transferHoldNow = false;
    const ended = this.endShare();
    const out = ended.concat(this.settle(true));
    this.screenOn = true;
    return out;
  }

  /**
   * 按现状收拢：该跑没跑就起、撤掉多余的延迟停止；不该跑时，键盘刚收起的等延迟，
   * 其余（熄屏、销毁、没有局域网）立即停。
   */
  private settle(immediate: boolean = false): ClipEffect[] {
    const out: ClipEffect[] = [];
    if (this.wanted()) {
      if (this.stopPendingNow) {
        this.stopPendingNow = false;
        out.push(ClipEffect.cancelStop());
      }
      if (!this.runningNow) {
        this.runningNow = true;
        out.push(ClipEffect.start());
      }
    } else if (this.runningNow &&
      (immediate || !(this.stopPendingNow && this.screenOn && this.net !== ClipNet.NO_LAN))) {
      if (this.stopPendingNow) {
        this.stopPendingNow = false;
        out.push(ClipEffect.cancelStop());
      }
      this.runningNow = false;
      out.push(ClipEffect.stop());
    }
    const watch = this.shownNow || this.shareSessionNow || this.transferPageNow || this.transferHoldNow ||
      this.runningNow;
    if (watch !== this.watchingNow) {
      this.watchingNow = watch;
      out.push(ClipEffect.watch(watch));
    }
    return out;
  }

  /** 私网 IPv4（10/8、172.16/12、192.168/16），入参是逐字节的地址；不是 4 字节的不算 */
  static isPrivateV4(addr: number[]): boolean {
    if (addr.length !== 4) {
      return false;
    }
    const a = addr[0] & 0xff;
    const b = addr[1] & 0xff;
    return a === 10 || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168);
  }

  /** 这块网卡算不算局域网：名字像热点 / 共享 / 有线，up，且带私网 IPv4 */
  static isLanIface(i: ClipIface): boolean {
    const name = i.name.toLowerCase();
    return i.up && i.privateV4 && TETHER_PREFIXES.some((p: string): boolean => name.startsWith(p));
  }

  /** 核心一侧已对齐且没有组播锁要放：本次对齐什么都不用做 */
  static reconcileNoop(w: ClipWants, coreKb: boolean, coreShare: boolean, multicastHeld: boolean): boolean {
    return w.kb === coreKb && w.share === coreShare && (w.kb || w.share || !multicastHeld);
  }

  /**
   * 局域网同步合不合适：任一已连上的网络是 Wi-Fi 或以太网（VPN 叠在 Wi-Fi 上时 Wi-Fi 那个网络照样在列表里），
   * 或本机开着热点 / USB 共享（这时网络列表里只有蜂窝，看网卡 isLanIface）。networks 每项是一个网络的传输类型；
   * 为 null 表示查不了。
   */
  static netOf(networks: ClipTransport[][] | null, ifaces: ClipIface[] = []): ClipNet {
    if (networks === null) {
      return ClipNet.UNKNOWN;
    }
    if (networks.some((n: ClipTransport[]): boolean =>
      n.includes(ClipTransport.WIFI) || n.includes(ClipTransport.ETHERNET))) {
      return ClipNet.LAN;
    }
    return ifaces.some((i: ClipIface): boolean => ClipGate.isLanIface(i)) ? ClipNet.LAN : ClipNet.NO_LAN;
  }
}
