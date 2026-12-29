// 「发送到」页面（安卓 settings/ShareToActivity.kt 的 ShareScreen / PickBody）：选设备、发送进度、结果。
import { showToast, SCard, TITLE_FP, SUMMARY_FP } from '../settings/ui/SettingsChrome';
import {
  SHARE_CANCEL, SHARE_CANCEL_SEND, SHARE_CLOSE, SHARE_RETRY, SHARE_TITLE, SharePeer, sharePeerNote, sharePeerUsable,
  SharePhase,
} from '../settings/sync/ShareModel';
import { ObservedShare, SharePageModel } from '../shareability/SharePageModel';

@Component
struct ShareButton {
  @Prop text: string = '';
  onTap: () => void = (): void => {};

  build() {
    Text(this.text)
      .fontSize(16)
      .fontColor($r('app.color.s_primary'))
      .textAlign(TextAlign.Center)
      .height(44)
      .borderRadius(12)
      .backgroundColor($r('app.color.s_chip_bg'))
      .id('share-btn:' + this.text)
      .onClick((): void => this.onTap())
  }
}

@Component
struct ShareBody {
  @ObjectLink share: ObservedShare;
  @Prop problem: string = '';
  close: () => void = (): void => {};

  @Builder
  peerRow(p: SharePeer) {
    Column() {
      Text(p.name).fontSize(TITLE_FP).fontColor($r('app.color.s_title'))
      if (sharePeerNote(p) !== null) {
        Text(sharePeerNote(p) ?? '').fontSize(SUMMARY_FP).fontColor($r('app.color.s_summary'))
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding({ top: 14, bottom: 14 })
    .opacity(sharePeerUsable(p) ? 1 : 0.4)
    .id('share-peer:' + p.name)
    .onClick((): void => this.share.onPeerClick(p))
  }

  @Builder
  pick() {
    Text(this.share.ui.message).fontSize(SUMMARY_FP).fontColor($r('app.color.s_summary')).width('100%')
    if (this.share.ui.hint.length > 0) {
      Text(this.problem.length > 0 ? this.problem : this.share.ui.hint).fontSize(16)
        .fontColor($r('app.color.s_title')).width('100%')
    }
    ForEach(this.share.ui.peers, (p: SharePeer) => {
      this.peerRow(p)
    }, (p: SharePeer): string => p.key + p.name + p.files + p.compat)
    ShareButton({ text: SHARE_CANCEL, onTap: (): void => this.close() }).width('100%')
  }

  @Builder
  sending() {
    Text(this.share.ui.message).fontSize(16).fontColor($r('app.color.s_title')).width('100%')
    if (this.share.ui.progress >= 0) {
      Progress({ value: this.share.ui.progress * 100, total: 100, type: ProgressType.Linear })
        .color($r('app.color.s_primary')).width('100%')
    } else {
      LoadingProgress().width(32).height(32).color($r('app.color.s_primary'))
    }
    if (this.share.ui.transferId.length > 0) {
      // 文件已交给引擎：取消即取消这次传输（对方随之得知），页面留着看结局
      ShareButton({ text: SHARE_CANCEL_SEND, onTap: (): void => {
        this.share.cancelTransfer();
      } }).width('100%')
    } else if (this.share.ui.cancellable) {
      ShareButton({ text: SHARE_CANCEL, onTap: (): void => {
        this.share.cancelPrepare();
        this.close();
      } }).width('100%')
    }
  }

  @Builder
  ended() {
    Text(this.share.ui.message).fontSize(16).width('100%')
      .fontColor(this.share.ui.phase === SharePhase.SENT ? $r('app.color.s_title') : $r('app.color.s_error'))
    if (this.share.ui.phase === SharePhase.FAILED) {
      Row({ space: 8 }) {
        ShareButton({ text: SHARE_CANCEL, onTap: (): void => this.close() }).layoutWeight(1)
        ShareButton({ text: SHARE_RETRY, onTap: (): void => this.share.retry() }).layoutWeight(1)
      }
      .width('100%')
    } else {
      ShareButton({ text: SHARE_CLOSE, onTap: (): void => this.close() }).width('100%')
        .onAppear((): void => {
          if (this.share.ui.phase === SharePhase.SENT) {
            setTimeout((): void => this.close(), this.share.ui.autoCloseMs);
          }
        })
    }
  }

  build() {
    SCard() {
      Column({ space: 12 }) {
        Text(SHARE_TITLE).fontSize(20).fontWeight(FontWeight.Medium).fontColor($r('app.color.s_title')).width('100%')
        if (this.share.ui.phase === SharePhase.PICK) {
          this.pick()
        } else if (this.share.ui.phase === SharePhase.LOADING || this.share.ui.phase === SharePhase.SENDING) {
          this.sending()
        } else {
          this.ended()
        }
      }
      .padding(16)
    }
  }
}

@Entry({ useSharedStorage: true })
@Component
struct ShareTo {
  @LocalStorageProp('model') model: SharePageModel | null = null;
  @State problem: string = '';

  aboutToAppear(): void {
    const m = this.model;
    if (m !== null) {
      m.setToast((t: string): void => showToast(this.getUIContext(), t));
      m.onProblem = (t: string): void => {
        this.problem = t;
      };
    }
  }

  onBackPress(): boolean {
    // 准备中（读取 / 转码）先取消再关；已交给引擎的发送取消不了，关了仍会收尾
    this.model?.share.cancelPrepare();
    this.model?.close();
    return true;
  }

  build() {
    Scroll() {
      Column() {
        if (this.model !== null) {
          ShareBody({ share: this.model.share, problem: this.problem, close: (): void => this.model?.close() })
        }
      }
      .padding(12)
      .width('100%')
    }
    .align(Alignment.Bottom)
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.s_page_bg'))
  }
}
