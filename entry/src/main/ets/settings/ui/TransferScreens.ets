// 互传记录页的内容（移植自安卓 settings/TransferActivity.kt 的 TransferContent / TransferRow）。
//
// 开着期间每秒向输入法进程取一次列表，引擎靠它知道页面还在（ipc/LinkHub 的 LINK_LEASE_MS）。
// 与安卓的差异：
// - 收到的文件先在输入法进程的私有目录里，多一组「待保存」：点「保存」才写进公共下载目录（系统只让带界面的
//   应用写）；
// - 没有「打开接收文件夹」：系统没有打开指定目录的接口，改为写明存在哪。
import { common, Want, wantConstant } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { ShareReason } from '../../core/ClipGate';
import { TransferItem, TransferState } from '../../core/TransferBoard';
import {
  TransferAction, TransferFileKind, TransferGroupItems, TransferMenu,
} from '../../core/TransferMenu';
import { TransferPolicy } from '../../core/TransferPolicy';
import { ReceivedFile, TransferList } from '../../ipc/LinkHub';
import { LinkClient } from '../LinkClient';
import { shareEmptyHint } from '../sync/ShareModel';
import { NoteCard, ROW_PAD, SCard, SmallTitle, SUMMARY_FP, TITLE_FP } from './SettingsChrome';
import { DangerRow, MiniButton } from './SyncParts';

const POLL_MS = 1000;
const PEER_UNKNOWN = '对方设备';
const RISKY = '可能是可执行文件，请确认来源后再接受';
const SAVED_WHERE = '保存后在文件管理的「下载」里，清风输入法的目录下。';

function stateLabel(s: TransferState): string {
  switch (s) {
    case TransferState.PENDING:
      return '待确认';
    case TransferState.ACTIVE:
      return '传输中';
    case TransferState.DONE:
      return '已完成';
    case TransferState.REJECTED:
      return '已拒绝';
    case TransferState.CANCELLED:
      return '已取消';
    default:
      return '失败';
  }
}

function fileSymbol(name: string): Resource {
  switch (TransferMenu.kindOf(name)) {
    case TransferFileKind.IMAGE:
      return $r('sys.symbol.picture');
    case TransferFileKind.AUDIO:
      return $r('sys.symbol.music');
    case TransferFileKind.VIDEO:
      return $r('sys.symbol.play');
    default:
      return $r('sys.symbol.doc_plaintext');
  }
}

/** 引擎起不来的原因；正常或正在起为空 */
function reasonText(r: ShareReason): string {
  return r === ShareReason.Ok || r === ShareReason.NotRunning ? '' : shareEmptyHint(r, 0);
}

function errText(e: Error): string {
  return e.message !== undefined && e.message.length > 0 ? e.message : '未知错误';
}

@Component
export struct TransferRecords {
  @State private items: TransferItem[] = [];
  @State private received: ReceivedFile[] = [];
  @State private hint: string = '';
  @State private now: number = Date.now();
  @State private busy: string[] = [];
  /** 正在保存的那份与进度 */
  @State private saving: string = '';
  @State private savePct: number = 0;
  private link: LinkClient = new LinkClient();
  private timer: number = -1;
  private open: boolean = false;

  aboutToAppear(): void {
    this.open = true;
    this.poll();
  }

  aboutToDisappear(): void {
    this.open = false;
    if (this.timer >= 0) {
      clearTimeout(this.timer);
    }
    this.link.call<Object | null>('pageClose').catch((): null => null);
  }

  private async poll(): Promise<void> {
    try {
      const l: TransferList = await this.link.transfers();
      this.items = l.items;
      this.received = l.received;
      this.hint = reasonText(l.reason);
    } catch (e) {
      this.hint = errText(e as Error);
    }
    this.now = Date.now();
    if (this.open) {
      this.timer = setTimeout((): void => {
        this.timer = -1;
        this.poll();
      }, POLL_MS);
    }
  }

  private toast(text: string): void {
    this.getUIContext().getPromptAction().showToast({ message: text, duration: 2500 });
  }

  private act(op: string, id: string): void {
    if (this.busy.includes(id)) {
      return;
    }
    this.busy = this.busy.concat([id]);
    this.link.op(op, id).catch((e: Error): string => errText(e)).then((err: string | null): void => {
      this.busy = this.busy.filter((x: string): boolean => x !== id);
      if (err !== null) {
        this.toast('操作失败：' + err);
      }
    });
  }

  private save(f: ReceivedFile): void {
    if (this.saving.length > 0) {
      return;
    }
    this.saving = f.id;
    this.savePct = 0;
    this.link.save(this.getUIContext().getHostContext() as common.UIAbilityContext, f, (pct: number): void => {
      this.savePct = pct;
    }).then((name: string): void => {
      this.received = this.received.filter((r: ReceivedFile): boolean => r.id !== f.id);
      this.toast('已保存 ' + name);
    }).catch((e: Error): void => this.toast('保存失败：' + errText(e))).finally((): void => {
      this.saving = '';
    });
  }

  private discard(f: ReceivedFile): void {
    this.confirm('删除文件', '「' + f.name + '」还没保存，删除后要请对方重新发送。', '删除', (): void => {
      this.link.discard(f.id).catch((e: Error): void => this.toast('操作失败：' + errText(e)));
    });
  }

  private confirm(title: string, text: string, yes: string, act: () => void): void {
    this.getUIContext().showAlertDialog({
      title: title,
      message: text,
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: { value: '取消', action: (): void => {} },
      secondaryButton: { value: yes, fontColor: $r('app.color.s_error'), action: act },
    });
  }

  private clearEnded(): void {
    this.confirm(TransferMenu.CLEAR_TITLE, TransferMenu.CLEAR_TEXT, TransferMenu.CLEAR, (): void => {
      this.link.call<number>('clearEnded').then((): void => {
        this.items = this.items.filter((i: TransferItem): boolean => i.live);
      }).catch((e: Error): void => this.toast('操作失败：' + errText(e)));
    });
  }

  private actionsOf(i: TransferItem): TransferAction[] {
    return TransferMenu.actions(i).filter((a: TransferAction): boolean => a !== TransferAction.OPEN_FOLDER);
  }

  private menu(i: TransferItem): void {
    const acts = this.actionsOf(i);
    this.getUIContext().getPromptAction().showActionMenu({
      title: i.name,
      buttons: acts.map((a: TransferAction): ActionMenuButton => new ActionMenuButton(a.label)) as
        [ActionMenuButton, ActionMenuButton?],
    }).then((r): void => {
      const a = acts[r.index];
      if (a === TransferAction.OPEN_FILE) {
        this.openFile(i);
      } else if (a === TransferAction.COPY_NAME) {
        pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, i.name))
          .then((): void => this.toast(TransferMenu.NAME_COPIED));
      }
    }).catch((): void => {
      // 点了取消
    });
  }

  private openFile(i: TransferItem): void {
    const want: Want = {
      action: 'ohos.want.action.viewData',
      uri: i.openUri,
      type: i.openMime.length > 0 ? i.openMime : '*/*',
      flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION,
    };
    (this.getUIContext().getHostContext() as common.UIAbilityContext).startAbility(want).catch((): void =>
      this.toast('没有能打开的应用，请到文件管理的「下载」里找'));
  }

  private peerOf(name: string): string {
    return name.trim().length > 0 ? name : PEER_UNKNOWN;
  }

  /** 收妥还没保存的在「待保存」里，不在「最近」里再列一遍 */
  private groups(): TransferGroupItems[] {
    const waiting = this.received.map((r: ReceivedFile): string => r.id);
    return TransferMenu.groups(this.items.filter((i: TransferItem): boolean => !waiting.includes(i.id)));
  }

  @Builder
  rowHead(name: string, summary: string, failed: boolean) {
    SymbolGlyph(fileSymbol(name)).fontSize(24).fontColor([$r('app.color.s_title')]).margin({ right: 14 })
    Column() {
      Text(name).fontSize(TITLE_FP).fontWeight(FontWeight.Medium).fontColor($r('app.color.s_title'))
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(summary).fontSize(SUMMARY_FP)
        .fontColor(failed ? $r('app.color.s_error') : $r('app.color.s_summary')).margin({ top: 2 })
    }
    .alignItems(HorizontalAlign.Start)
    .layoutWeight(1)
  }

  @Builder
  receivedRow(f: ReceivedFile) {
    Column({ space: 8 }) {
      Row() {
        this.rowHead(f.name, '来自 ' + this.peerOf(f.from) + ' · ' + TransferPolicy.sizeText(f.size) +
          (this.saving === f.id ? ' · 正在保存 ' + this.savePct + '%' : ''), false)
      }
      .width('100%')
      Row({ space: 8 }) {
        MiniButton({ text: '删除', enabledBtn: this.saving !== f.id, onTap: (): void => this.discard(f) })
        MiniButton({ text: '保存', enabledBtn: this.saving.length === 0, onTap: (): void => this.save(f) })
      }
      .width('100%')
      .justifyContent(FlexAlign.End)
    }
    .width('100%')
    .padding(ROW_PAD)
  }

  @Builder
  itemRow(i: TransferItem) {
    Column({ space: 8 }) {
      Row() {
        this.rowHead(i.name, TransferMenu.subtitle(i, this.now, this.peerOf(i.peer), stateLabel),
          !i.live && i.state !== TransferState.DONE)
        if (i.live && !i.awaitingUser) {
          MiniButton({ text: '取消', enabledBtn: !this.busy.includes(i.id),
            onTap: (): void => this.act('cancel', i.id) })
        }
      }
      .width('100%')
      if (i.awaitingUser) {
        if (i.risky) {
          Text(RISKY).fontSize(SUMMARY_FP).fontColor($r('app.color.s_error')).width('100%')
        }
        Row({ space: 8 }) {
          MiniButton({ text: '拒绝', enabledBtn: !this.busy.includes(i.id),
            onTap: (): void => this.act('reject', i.id) })
          MiniButton({ text: '接受', enabledBtn: !this.busy.includes(i.id),
            onTap: (): void => this.act('accept', i.id) })
        }
        .width('100%')
        .justifyContent(FlexAlign.End)
      } else if (i.state === TransferState.ACTIVE) {
        Progress({ value: TransferPolicy.percent(i.done, i.size), total: 100, type: ProgressType.Linear })
          .color($r('app.color.s_primary'))
          .width('100%')
      }
    }
    .width('100%')
    .padding(ROW_PAD)
    .onClick((): void => {
      if (!i.live && this.actionsOf(i).length > 0) {
        this.menu(i);
      }
    })
  }

  build() {
    Column({ space: 12 }) {
      if (this.hint.length > 0) {
        NoteCard({ text: this.hint })
      }
      if (this.received.length > 0) {
        SmallTitle({ text: '待保存' })
        SCard() {
          ForEach(this.received, (f: ReceivedFile) => {
            this.receivedRow(f)
          }, (f: ReceivedFile): string => f.id + (this.saving === f.id ? this.savePct : -1) + this.saving)
        }
        Text(SAVED_WHERE).fontSize(13).fontColor($r('app.color.s_summary')).width('100%')
          .padding({ left: ROW_PAD, right: ROW_PAD })
      }
      if (this.items.length === 0 && this.received.length === 0) {
        Text(TransferMenu.EMPTY).fontColor($r('app.color.s_summary')).width('100%').textAlign(TextAlign.Center)
          .padding({ top: 24, bottom: 24 })
      }
      ForEach(this.groups(), (g: TransferGroupItems) => {
        SmallTitle({ text: g.group.title })
        SCard() {
          ForEach(g.items, (i: TransferItem) => {
            this.itemRow(i)
          }, (i: TransferItem): string => i.id + ':' + i.state + ':' + i.done + ':' + i.openUri +
            (i.awaitingUser ? this.now : 0) + this.busy.includes(i.id))
        }
      }, (g: TransferGroupItems): string => g.group.title + JSON.stringify(g.items) + this.busy.join() +
        (g.items.some((i: TransferItem): boolean => i.awaitingUser) ? this.now : 0))
      if (TransferMenu.canClear(this.items)) {
        SCard() {
          DangerRow({ title: TransferMenu.CLEAR_ROW, onTap: (): void => this.clearEnded() })
        }
      }
    }
    .width('100%')
  }
}

class ActionMenuButton {
  text: string;
  color: Resource = $r('app.color.s_title');

  constructor(text: string) {
    this.text = text;
  }
}
