// 同圈设备能不能用来「发送到」、旁注什么，以及发送结果对应的提示（移植自安卓 settings/PeerState.kt，纯逻辑）。
// 安卓返回字符串资源 id，这里直接返回文案（与安卓 strings.xml 一致），带数字的已填好。

export enum PeerUsability {
  OK,
  NO_FILES,
  NEED_UPGRADE,
}

/** 与核心 ShareResult 的各分支对应 */
export enum ShareResultKind {
  Ok,
  NoPeer,
  Offline,
  TooLarge,
  TooLong,
  Disabled,
  FilesOff,
  PeerNoFiles,
  PeerIncompatible,
  NotRunning,
  Empty,
  Failed,
}

export class ShareResult {
  readonly kind: ShareResultKind;
  /** TooLarge 时为上限 MB，TooLong 时为上限 KB，其余为 0 */
  readonly limit: number;

  private constructor(kind: ShareResultKind, limit: number) {
    this.kind = kind;
    this.limit = limit;
  }

  /** 不带数字的结果 */
  static of(kind: ShareResultKind): ShareResult {
    return new ShareResult(kind, 0);
  }

  static tooLarge(maxMb: number): ShareResult {
    return new ShareResult(ShareResultKind.TooLarge, maxMb);
  }

  static tooLong(maxKb: number): ShareResult {
    return new ShareResult(ShareResultKind.TooLong, maxKb);
  }
}

export class PeerState {
  /** 版本不兼容优先于没开文件互传（不兼容时对方的 files 本就为 false） */
  static of(files: boolean, compat: boolean): PeerUsability {
    if (!compat) {
      return PeerUsability.NEED_UPGRADE;
    }
    return files ? PeerUsability.OK : PeerUsability.NO_FILES;
  }

  static usable(files: boolean, compat: boolean): boolean {
    return PeerState.of(files, compat) === PeerUsability.OK;
  }

  /** 设备名旁的短标注；可用时为 null */
  static note(s: PeerUsability): string | null {
    switch (s) {
      case PeerUsability.NO_FILES:
        return '未开文件互传';
      case PeerUsability.NEED_UPGRADE:
        return '需升级';
      default:
        return null;
    }
  }

  /** 在线设备全都不可用时的一句说明；有可用的、或没有设备时为 null（没有设备另有原因提示） */
  static allUnusableHint(states: PeerUsability[]): string | null {
    if (states.length === 0 || states.includes(PeerUsability.OK)) {
      return null;
    }
    return states.every((s: PeerUsability): boolean => s === PeerUsability.NEED_UPGRADE) ?
      '附近的设备版本需要升级' : '附近的设备都没有开启文件互传';
  }

  /** 发送结果对应的提示；Ok 无提示，返回空串 */
  static resultText(r: ShareResult): string {
    switch (r.kind) {
      case ShareResultKind.Ok:
        return '';
      case ShareResultKind.NoPeer:
        return '找不到这台设备，请重新选择';
      case ShareResultKind.Offline:
        return '对方不在线';
      case ShareResultKind.TooLarge:
        return `图片超过 ${r.limit} MB 上限`;
      case ShareResultKind.TooLong:
        return `文字超过 ${r.limit} KB，发不了`;
      case ShareResultKind.Disabled:
        return '设备互联已关闭';
      case ShareResultKind.FilesOff:
        return '文件互传已关闭，请在设置里打开';
      case ShareResultKind.PeerNoFiles:
        return '对方未开启文件互传';
      case ShareResultKind.PeerIncompatible:
        return '对方版本不兼容，请升级清风输入法';
      case ShareResultKind.NotRunning:
        return '同步没有运行，请重试';
      case ShareResultKind.Empty:
        return '没有可发送的内容';
      default:
        return '发送失败，请重试';
    }
  }
}
