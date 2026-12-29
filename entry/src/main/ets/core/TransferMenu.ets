// 互传记录页上的分组、副标题与操作可用性（移植自安卓 core/TransferMenu.kt，纯判定）。
import { isBlank } from './ClipEntries';
import { TransferItem, TransferState } from './TransferBoard';
import { TransferPolicy } from './TransferPolicy';

/** 列表分组：待本机确认的、进行中的（含等对方接收）、已结束的 */
export class TransferGroup {
  static readonly AWAITING: TransferGroup = new TransferGroup('待接收');
  static readonly LIVE: TransferGroup = new TransferGroup('传输中');
  static readonly RECENT: TransferGroup = new TransferGroup('最近');

  readonly title: string;

  private constructor(title: string) {
    this.title = title;
  }

  /** 按显示顺序 */
  static entries(): TransferGroup[] {
    return [TransferGroup.AWAITING, TransferGroup.LIVE, TransferGroup.RECENT];
  }
}

/** 一组及其条目 */
export class TransferGroupItems {
  readonly group: TransferGroup;
  readonly items: TransferItem[];

  constructor(group: TransferGroup, items: TransferItem[]) {
    this.group = group;
    this.items = items;
  }
}

/** 已结束项点开后的操作 */
export class TransferAction {
  static readonly OPEN_FILE: TransferAction = new TransferAction('打开');
  static readonly OPEN_FOLDER: TransferAction = new TransferAction('打开所在文件夹');
  static readonly COPY_NAME: TransferAction = new TransferAction('复制文件名');

  readonly label: string;

  private constructor(label: string) {
    this.label = label;
  }
}

/** 行首图标的文件类别：按扩展名粗分 */
export enum TransferFileKind {
  IMAGE,
  AUDIO,
  VIDEO,
  DOC,
  OTHER,
}

const IMAGE_EXT: string[] = ['jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic', 'heif', 'svg', 'avif'];
const AUDIO_EXT: string[] = ['mp3', 'wav', 'flac', 'aac', 'm4a', 'ogg', 'opus', 'amr', 'wma'];
const VIDEO_EXT: string[] = ['mp4', 'mkv', 'mov', 'avi', 'webm', '3gp', 'm4v', 'wmv', 'flv'];
const DOC_EXT: string[] = [
  'txt', 'md', 'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'csv', 'json', 'xml', 'log', 'rtf', 'odt', 'toml',
  'yaml', 'yml',
];

export class TransferMenu {
  static readonly CLEAR: string = '清空记录';
  static readonly CLEAR_ROW: string = '清空记录…';
  static readonly CLEAR_TITLE: string = '清空记录';
  static readonly CLEAR_TEXT: string = '只清掉已结束的记录，不删文件；进行中的保留。';
  static readonly OPEN_FOLDER: string = '打开接收文件夹';
  static readonly EMPTY: string = '暂无互传记录';
  static readonly FROM: string = '来自';
  static readonly TO: string = '发给';
  static readonly EXPIRES: string = '秒后过期';
  static readonly WAITING_PEER: string = '等待对方接收';
  static readonly NAME_COPIED: string = '已复制文件名';

  /** 「清空记录」：至少有一条已结束的才可点；进行中与待确认的不算 */
  static canClear(items: TransferItem[]): boolean {
    return items.some((i: TransferItem): boolean => !i.live);
  }

  /** 收到并已完成的记录才有所在文件夹可开 */
  static canOpenFolder(item: TransferItem): boolean {
    return !item.outgoing && item.state === TransferState.DONE;
  }

  /** 还要有转存后的 URI 才能直接打开文件（没转存成功或重启后丢失则没有） */
  static canOpenFile(item: TransferItem): boolean {
    return TransferMenu.canOpenFolder(item) && !isBlank(item.openUri);
  }

  static groupOf(item: TransferItem): TransferGroup {
    if (item.awaitingUser) {
      return TransferGroup.AWAITING;
    }
    return item.live ? TransferGroup.LIVE : TransferGroup.RECENT;
  }

  /** 按组排好、只留非空的组；组内保持原顺序（新到旧） */
  static groups(items: TransferItem[]): TransferGroupItems[] {
    const out: TransferGroupItems[] = [];
    for (const g of TransferGroup.entries()) {
      const mine = items.filter((i: TransferItem): boolean => TransferMenu.groupOf(i) === g);
      if (mine.length > 0) {
        out.push(new TransferGroupItems(g, mine));
      }
    }
    return out;
  }

  /**
   * 行的副标题「来自 / 发给 X · 大小 · 状态」。peer 是已兜底的对方名，stateLabel 给已结束项的状态名。
   * 待确认的状态写剩余秒数，传输中写百分比。
   */
  static subtitle(item: TransferItem, now: number, peer: string, stateLabel: (s: TransferState) => string): string {
    const who = item.outgoing ? `${TransferMenu.TO} ${peer}` : `${TransferMenu.FROM} ${peer}`;
    let state: string;
    if (item.awaitingUser) {
      state = `${TransferPolicy.secondsLeft(item.expiresAtMs, now)} ${TransferMenu.EXPIRES}`;
    } else if (item.state === TransferState.ACTIVE) {
      state = `${TransferPolicy.percent(item.done, item.size)}%`;
    } else if (item.live) {
      state = TransferMenu.WAITING_PEER;
    } else if (isBlank(item.reason)) {
      state = stateLabel(item.state);
    } else {
      state = `${stateLabel(item.state)}：${item.reason}`;
    }
    return `${who} · ${TransferPolicy.sizeText(item.size)} · ${state}`;
  }

  /** 已结束项可用的操作；进行中与待确认的没有（它们的操作直接在行上） */
  static actions(item: TransferItem): TransferAction[] {
    const out: TransferAction[] = [];
    if (item.live) {
      return out;
    }
    if (TransferMenu.canOpenFile(item)) {
      out.push(TransferAction.OPEN_FILE);
    }
    if (TransferMenu.canOpenFolder(item)) {
      out.push(TransferAction.OPEN_FOLDER);
    }
    out.push(TransferAction.COPY_NAME);
    return out;
  }

  static kindOf(name: string): TransferFileKind {
    const dot = name.lastIndexOf('.');
    const ext = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
    if (IMAGE_EXT.includes(ext)) {
      return TransferFileKind.IMAGE;
    }
    if (AUDIO_EXT.includes(ext)) {
      return TransferFileKind.AUDIO;
    }
    if (VIDEO_EXT.includes(ext)) {
      return TransferFileKind.VIDEO;
    }
    return DOC_EXT.includes(ext) ? TransferFileKind.DOC : TransferFileKind.OTHER;
  }
}
