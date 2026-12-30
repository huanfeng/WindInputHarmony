// 设备互联组（安卓 settings/ClipSyncCard.kt 的界面部分）：「设备互联」卡常显，「同步剪贴板」「文件互传」两张卡只在
// 总开关开着时出现；以及它的子页：更多选项、设备配对、添加设备。不需要存储，未配置同步时也显示。
//
// 与安卓的差别：没有「点通知打开」一行——鸿蒙点收文件通知固定进「互传记录」页；没有读剪贴板权限时，
// 「同步剪贴板」的 ⓘ 写明本机内容要点「粘贴」才发得出去。
import {
  ADD_DEVICE_DESC, ADVANCED_DESC, AUTO_WRITE, AUTO_WRITE_DESC, AUTO_WRITE_INFO, circleLabel, CLIP_READ_LIMIT,
  CLIP_READ_OFF, CLIP_READ_OFF_DESC,
  FILES_DESC, FILES_INFO, FILES_NOTIFY_OFF, FILES_NOTIFY_OFF_DESC, FILES_TITLE, HOST_CLOSED, HOST_HINT,
  HOST_NO_CREDENTIALS, HUB_DESC, HUB_INFO, HUB_TITLE, IMAGE_MAX, IMAGE_MAX_HINT, IMAGES, IMAGES_DESC, IMAGES_INFO,
  JOIN_LOCKED_SHORT, JOIN_LOCKED_TITLE, NEARBY, NEARBY_EMPTY, NearbyView, nearbyView, NO_LAN_PAIR, NOTIFY, NOTIFY_DESC,
  PAIR, PAIR_LEAD, PAIR_LEAD_INFO, pairDesc, pairInfo, statusLine, TEXT_DESC, TEXT_TITLE, TRANSFER_DESC,
} from '../sync/ClipSyncModel';
import { ClipNotify, SyncFlow } from '../sync/SyncModel';
import { hostCodeText, hostLeftText, nearbySummary } from '../sync/SyncPageModel';
import { SettingItem, SettingOption, SettingSource } from '../SettingsManifest';
import { SelectRow } from './ItemRows';
import { NavRow, SCard, SmallTitle, SUMMARY_FP, ToggleLine } from './SettingsChrome';
import { askClipAccess } from './ClipAccessSection';
import {
  askTransferNotify, ObservedClipUi, ObservedSyncUi, openNotifySettings, SyncHolder, transferNotifyOk,
} from './SyncHost';
import { ErrLine, ListRow, MessageLine, Muted, PageIntro } from './SyncParts';

@Component
export struct ClipCards {
  @State ui: ObservedSyncUi = SyncHolder.current();

  build() {
    Column({ space: 12 }) {
      HubCard()
      if (this.ui.saved.clip.enabled) {
        TextCard()
        FilesCard()
      }
    }
    .width('100%')
  }
}

@Component
struct HubCard {
  @State ui: ObservedSyncUi = SyncHolder.current();
  @State clipUi: ObservedClipUi = SyncHolder.currentClip();

  build() {
    Column({ space: 12 }) {
      SmallTitle({ text: HUB_TITLE })
      SCard() {
        ToggleLine({
          title: HUB_TITLE,
          summary: HUB_DESC,
          detail: HUB_INFO,
          checked: this.ui.saved.clip.enabled,
          enabledRow: !this.ui.busy,
          onChange: (on: boolean): void => this.clipUi.setSwitch(on),
        })
        if (this.ui.saved.clip.enabled) {
          // 圈号放在行尾，不给单行的状态加第二行
          ListRow({ title: '状态', summary: statusLine(true), endText: circleLabel(this.ui.status.circle) })
          ListRow({
            title: PAIR,
            summary: pairDesc(this.ui.status.keyState),
            detail: pairInfo(this.ui.status.keyState) ?? '',
            tappable: true,
            arrow: true,
            onTap: (): void => this.ui.openSub(SyncFlow.PAIR),
          })
        }
      }
    }
    .width('100%')
  }
}

@Component
struct TextCard {
  @State ui: ObservedSyncUi = SyncHolder.current();
  @State clipUi: ObservedClipUi = SyncHolder.currentClip();
  /** 窗口重新获得焦点（用户可能刚在系统设置里改过）时重读授权 */
  @StorageProp('settingsFocus') @Watch('refreshAccess') focusCount: number = 0;

  refreshAccess(): void {
    this.clipUi.refreshPlatform();
  }

  private askAccess(): void {
    askClipAccess().then((): void => this.clipUi.refreshPlatform());
  }

  private setText(on: boolean): void {
    this.clipUi.setText(on);
    if (on) {
      this.askAccess();
    }
  }

  build() {
    Column({ space: 12 }) {
      SmallTitle({ text: TEXT_TITLE })
      SCard() {
        ToggleLine({
          title: TEXT_TITLE,
          summary: TEXT_DESC,
          detail: this.clipUi.canReadClipboard ? '' : CLIP_READ_LIMIT,
          checked: this.ui.saved.clip.text,
          enabledRow: !this.ui.busy,
          onChange: (on: boolean): void => this.setText(on),
        })
        if (this.ui.saved.clip.text) {
          if (!this.clipUi.canReadClipboard) {
            NavRow({
              title: CLIP_READ_OFF,
              summary: CLIP_READ_OFF_DESC,
              highlight: true,
              onTap: (): void => this.askAccess(),
            })
          }
          ToggleLine({
            title: AUTO_WRITE,
            summary: AUTO_WRITE_DESC,
            detail: AUTO_WRITE_INFO,
            checked: this.ui.saved.clip.autoWrite,
            enabledRow: !this.ui.busy,
            onChange: (on: boolean): void => this.clipUi.setAutoWrite(on),
          })
          ToggleLine({
            title: IMAGES,
            summary: IMAGES_DESC,
            detail: IMAGES_INFO,
            checked: this.ui.saved.clip.images,
            enabledRow: !this.ui.busy,
            onChange: (on: boolean): void => this.clipUi.setImages(on),
          })
          NavRow({
            title: SyncFlow.CLIP_OPTIONS.title,
            summary: ADVANCED_DESC,
            onTap: (): void => this.ui.openSub(SyncFlow.CLIP_OPTIONS),
          })
        }
      }
    }
    .width('100%')
  }
}

@Component
struct FilesCard {
  @State ui: ObservedSyncUi = SyncHolder.current();
  @State clipUi: ObservedClipUi = SyncHolder.currentClip();
  @State notifyOk: boolean = true;
  /** 窗口重新获得焦点（用户可能刚在系统设置里改过）时重读通知状态 */
  @StorageProp('settingsFocus') @Watch('checkNotify') focusCount: number = 0;

  aboutToAppear(): void {
    this.checkNotify();
  }

  checkNotify(): void {
    transferNotifyOk().then((ok: boolean): void => {
      this.notifyOk = ok;
    });
  }

  private setFiles(on: boolean): void {
    this.clipUi.setFiles(on);
    if (on) {
      askTransferNotify().then((ok: boolean): void => {
        this.notifyOk = ok;
      });
    }
  }

  build() {
    Column({ space: 12 }) {
      SmallTitle({ text: FILES_TITLE })
      SCard() {
        ToggleLine({
          title: FILES_TITLE,
          summary: FILES_DESC,
          detail: FILES_INFO,
          checked: this.ui.saved.clip.files,
          enabledRow: !this.ui.busy,
          onChange: (on: boolean): void => this.setFiles(on),
        })
        if (this.ui.saved.clip.files) {
          // 通知被关时整行去系统通知设置
          if (!this.notifyOk) {
            NavRow({
              title: FILES_NOTIFY_OFF,
              summary: FILES_NOTIFY_OFF_DESC,
              highlight: true,
              onTap: (): void => openNotifySettings(),
            })
          }
          NavRow({
            title: SyncFlow.TRANSFER.title,
            summary: TRANSFER_DESC,
            onTap: (): void => this.ui.openSub(SyncFlow.TRANSFER),
          })
        }
      }
    }
    .width('100%')
  }
}

// ───────────────────────────── 子页 ─────────────────────────────

function notifyItem(): SettingItem {
  const it = new SettingItem('', '', '', SettingSource.ENGINE, 'select', NOTIFY, null, null);
  it.options = ClipNotify.entries.map((n: ClipNotify): SettingOption => new SettingOption(n.wire, n.label));
  return it;
}

/** 「更多选项」：收到时提示（下拉）、单张图片上限（点开输入），都即时生效 */
@Component
export struct ClipOptionsFlow {
  @State ui: ObservedSyncUi = SyncHolder.current();
  @State clipUi: ObservedClipUi = SyncHolder.currentClip();
  private item: SettingItem = notifyItem();

  private pickNotify(v: string): void {
    for (const n of ClipNotify.entries) {
      if (n.wire === v) {
        this.clipUi.setNotify(n);
      }
    }
  }

  build() {
    Column({ space: 12 }) {
      SCard() {
        SelectRow({
          item: this.item,
          summary: NOTIFY_DESC,
          value: this.ui.saved.clip.notify.wire,
          enabledRow: !this.ui.busy,
          onSelect: (v: string): void => this.pickNotify(v),
        })
        ListRow({
          title: IMAGE_MAX,
          detail: IMAGE_MAX_HINT,
          endText: this.ui.saved.clip.imageMaxMb + ' MB',
          tappable: true,
          enabledRow: !this.ui.busy,
          onTap: (): void => this.clipUi.openImageMax(),
        })
      }
      MessageLine()
    }
    .width('100%')
  }
}

/**
 * 「设备配对」：「添加设备」进发码页；「附近的设备」列出正开着配对窗口的设备，点一台输码加入。
 * 进页即查找、离开即停（ClipUiState.onFlow）
 */
@Component
export struct PairFlow {
  @State ui: ObservedSyncUi = SyncHolder.current();
  @State clipUi: ObservedClipUi = SyncHolder.currentClip();

  private nearby(): NearbyView {
    return nearbyView(this.ui.status.keyState, this.clipUi.noLan, this.clipUi.pairing.length);
  }

  build() {
    Column({ space: 12 }) {
      PageIntro({ intro: PAIR_LEAD, info: PAIR_LEAD_INFO, infoTitle: PAIR })
      SCard() {
        NavRow({
          title: SyncFlow.PAIR_HOST.title,
          summary: ADD_DEVICE_DESC,
          onTap: (): void => this.ui.openSub(SyncFlow.PAIR_HOST),
        })
      }
      Row({ space: 8 }) {
        Text(NEARBY).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.s_small_title'))
          .padding({ left: 16, top: 4 })
        if (this.clipUi.searching) {
          LoadingProgress().width(14).height(14).color($r('app.color.s_primary'))
        }
      }
      .width('100%')
      SCard() {
        if (this.nearby() === NearbyView.LOCKED) {
          ListRow({ title: JOIN_LOCKED_TITLE, summary: JOIN_LOCKED_SHORT,
            detail: pairInfo(this.ui.status.keyState) ?? '' })
        } else if (this.nearby() === NearbyView.NO_LAN) {
          Column() {
            Muted({ text: NO_LAN_PAIR })
          }
          .padding(12)
        } else if (this.nearby() === NearbyView.EMPTY) {
          Column() {
            Muted({ text: NEARBY_EMPTY })
          }
          .padding(12)
        } else {
          ForEach(this.clipUi.pairing, (dev: string) => {
            ListRow({
              title: this.clipUi.title(dev),
              summary: nearbySummary(this.ui, dev),
              tappable: true,
              enabledRow: !this.ui.busy,
              onTap: (): void => this.clipUi.pick(dev),
            })
          }, (dev: string): string => dev)
        }
      }
      MessageLine()
    }
    .width('100%')
  }
}

/** 「添加设备」：进页即开配对窗口、离开即关，不另设「取消」；窗口没开着时底部有「重新生成配对码」 */
@Component
export struct PairHostFlow {
  @State clipUi: ObservedClipUi = SyncHolder.currentClip();

  build() {
    Column() {
      SCard() {
        Column({ space: 8 }) {
          Muted({ text: HOST_HINT })
          if (this.clipUi.hostOpen) {
            Column({ space: 6 }) {
              Text(hostCodeText(this.clipUi))
                .fontSize(40)
                .fontFamily('monospace')
                .fontWeight(FontWeight.Medium)
                .letterSpacing(4)
                .maxLines(1)
                .minFontSize(24)
                .maxFontSize(40)
                .fontColor($r('app.color.s_title'))
                .id('sync-host-code')
              Text(hostLeftText(this.clipUi)).fontSize(SUMMARY_FP).fontColor($r('app.color.s_summary'))
            }
            .width('100%')
            .padding({ top: 20, bottom: 20 })
            .borderRadius(16)
            .backgroundColor($r('app.color.s_field_bg'))

            ErrLine({ text: this.clipUi.hostNote })
          } else {
            ErrLine({ text: this.clipUi.hostErr.length > 0 ? this.clipUi.hostErr : HOST_CLOSED })
          }
          Muted({ text: HOST_NO_CREDENTIALS })
        }
        .padding(12)
      }
    }
    .width('100%')
  }
}
