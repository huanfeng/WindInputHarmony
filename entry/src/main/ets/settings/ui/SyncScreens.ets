// 同步与互联页的入口与主页面（移植自安卓 settings/SyncSection.kt 的 SyncSection / MainPage / ServerCard）。
// 状态与命令流程在纯逻辑 settings/sync/（SyncUiState、ClipUiState、KeyUiState），行与按钮的文案在 SyncPageModel，
// 这里只管画。同一页拆在几个文件：
// - SyncHost.ets：状态的持有、平台口、授权回跳；
// - SyncParts.ets：小部件与底部按钮栏；SyncDialogs.ets：带输入框的对话框；
// - SyncFlowScreens.ets：子页；SyncClipCards.ets：设备互联的三张卡与它的子页。
//
// 界面跟随状态：各组件把 SyncHolder 里同一个 @Observed 实例放进自己的 @State，字段一变就重绘；
// 嵌套的 clip / key 要单独放（外层收不到它们的变化）。
//
// 子页「关不得」时拦返回：经 ScreenChrome.backGuard（标题栏返回与 NavDestination.onBackPressed 都先问它）。
import { PAGE_SYNC } from '../SettingsScreens';
import {
  canSyncNow, CONFLICT_INFO, CONFLICT_TITLE, displayName, EditField, PageMode, RESOURCE_OFF_HINT, serverSubtitle,
  serverTitle,
} from '../sync/SyncModel';
import { entryDesc, TITLE as KEY_TITLE } from '../sync/SyncKeyModel';
import {
  attentionRows, conflictRow, deviceCardRows, intervalText, keyStandaloneVisible, MASTER_DESC, PageRow, resetRow,
  resourceOff, RowAct, runRow, serverAccountRows, serverActionRows, setupRows, statusSummary, unknownBackendRows,
  usageRow,
} from '../sync/SyncPageModel';
import { ImeStatusNote } from './ManifestScreens';
import { NavRow, NoteCard, ROW_PAD, SCard, SmallTitle, ToggleLine } from './SettingsChrome';
import { Route } from './SettingsNav';
import { ImeLink, SettingsState } from './SettingsSession';
import { SettingsSymbols } from './SettingsSymbols';
import { ClipCards } from './SyncClipCards';
import { SyncDialogs } from './SyncDialogs';
import { SyncFlowPage } from './SyncFlowScreens';
import { BASIC_MODE_NOTE, imeBasicMode, ObservedSyncUi, SyncHolder } from './SyncHost';
import {
  ContentSwitches, ErrLine, InfoRow, ListRow, MessageLine, MiniButton, Muted, PageRowView, rowKey, SyncPageBar,
} from './SyncParts';

export { deliverOAuthCallback } from './SyncHost';

/** 路由对应的子页标题：二级子页在 detail，一级在 sub；空串 = 主页面 */
function flowTitleOf(r: Route): string {
  return r.detail ?? r.sub ?? '';
}

/** 整页登记的入口：主页面或某个子页 */
@Component
export struct SyncPage {
  route: Route = new Route(PAGE_SYNC, null, null, '');

  build() {
    if (flowTitleOf(this.route).length === 0) {
      SyncMain()
    } else {
      SyncFlowPage({ flowTitle: flowTitleOf(this.route) })
    }
  }
}

/** 底部按钮栏的登记入口；主页面没有按钮栏 */
@Component
export struct SyncBar {
  route: Route = new Route(PAGE_SYNC, null, null, '');

  build() {
    if (flowTitleOf(this.route).length > 0) {
      SyncPageBar({ flowTitle: flowTitleOf(this.route) })
    }
  }
}

/**
 * 主页面，与电脑版同一套流程与文案：
 * - 未加入同步库：只有配置区（「开始配置」「从配置文本导入」）；
 * - 已加入：服务器卡（存储信息、已用空间、同步密钥、配置文本导入导出与清除），另有状态、设备、同步内容、安全；
 * - 设备互联不需要存储，两种情形都放在最下。
 * 行尾箭头只给进子页的行；弹对话框的行右侧写当前值，直接执行的用行尾小按钮。
 */
@Component
struct SyncMain {
  @Consume('settings') st: SettingsState;
  @State ui: ObservedSyncUi = SyncHolder.obtain();
  @State basicMode: boolean = false;
  /** 窗口重新获得焦点（用户可能刚在系统设置里开了完整访问）时重查 */
  @StorageProp('settingsFocus') @Watch('checkBasicMode') focusCount: number = 0;

  aboutToAppear(): void {
    SyncHolder.bindUi(this.getUIContext());
    this.checkBasicMode();
  }

  aboutToDisappear(): void {
    SyncHolder.release();
  }

  checkBasicMode(): void {
    imeBasicMode().then((on: boolean): void => {
      this.basicMode = on;
    });
  }

  @Builder
  keyEntry() {
    NavRow({ title: KEY_TITLE, summary: entryDesc(this.ui.status.keyState),
      onTap: (): void => runRow(this.ui, RowAct.KEY_VIEW) })
  }

  @Builder
  setupCards() {
    SmallTitle({ text: '服务器' })
    SCard() {
      ForEach(setupRows(this.ui), (r: PageRow) => {
        PageRowView({ row: r })
      }, (r: PageRow): string => rowKey(r))
    }
    // 没有存储时同步密钥条目单独一张卡，在设备互联之上
    if (keyStandaloneVisible(this.ui)) {
      SCard() {
        this.keyEntry()
      }
    }
    ClipCards()
  }

  @Builder
  serverCard() {
    SmallTitle({ text: '服务器' })
    SCard() {
      NavRow({ title: serverTitle(this.ui.saved), summary: serverSubtitle(this.ui.saved) })
      ForEach(serverAccountRows(this.ui), (r: PageRow) => {
        PageRowView({ row: r })
      }, (r: PageRow): string => rowKey(r))
      InfoRow({
        title: usageRow(this.ui).title,
        summary: usageRow(this.ui).summary,
        tappable: usageRow(this.ui).detail,
        onTap: (): void => runRow(this.ui, RowAct.USAGE),
      }) {
        MiniButton({ text: '刷新', enabledBtn: usageRow(this.ui).canRefresh,
          onTap: (): void => this.ui.refreshUsage() })
      }
      if (usageRow(this.ui).warn.length > 0) {
        Column() {
          ErrLine({ text: usageRow(this.ui).warn })
        }
        .padding(12)
      }
      this.keyEntry()
      ForEach(serverActionRows(), (r: PageRow) => {
        PageRowView({ row: r })
      }, (r: PageRow): string => rowKey(r))
    }
  }

  @Builder
  statusCard() {
    SmallTitle({ text: '状态' })
    SCard() {
      ToggleLine({
        title: '数据同步',
        summary: MASTER_DESC,
        checked: this.ui.status.enabled,
        onChange: (on: boolean): void => this.ui.setMaster(on),
      })
      InfoRow({ title: '同步状态', summary: statusSummary(this.ui.status) }) {
        MiniButton({ text: '立即同步', enabledBtn: canSyncNow(this.ui.status) && !this.ui.busy,
          onTap: (): void => this.ui.syncNow() })
      }
      ListRow({ title: '同步间隔', endText: intervalText(this.ui), tappable: true, enabledRow: !this.ui.busy,
        onTap: (): void => this.ui.openInterval() })
      ForEach(attentionRows(this.ui.status), (r: PageRow) => {
        PageRowView({ row: r })
      }, (r: PageRow): string => rowKey(r))
      if (conflictRow(this.ui.status).length > 0) {
        ListRow({ title: CONFLICT_TITLE, summary: conflictRow(this.ui.status), detail: CONFLICT_INFO })
      }
    }
  }

  private deviceId(): string {
    const d = this.ui.status.device;
    return d.length > 0 ? d : '读取中…';
  }

  /** 设备：本机名称、设备号、同步组、设备列表（列表在子页） */
  @Builder
  deviceCard() {
    SmallTitle({ text: '设备' })
    SCard() {
      ListRow({ title: EditField.NAME.title, endText: displayName(this.ui.status, this.ui.saved), tappable: true,
        enabledRow: !this.ui.busy, onTap: (): void => this.ui.openField(EditField.NAME) })
      ListRow({ title: EditField.DEVICE_ID.title, endText: this.deviceId(), tappable: true,
        enabledRow: !this.ui.busy, onTap: (): void => this.ui.openField(EditField.DEVICE_ID) })
      ForEach(deviceCardRows(this.ui), (r: PageRow) => {
        PageRowView({ row: r })
      }, (r: PageRow): string => rowKey(r))
    }
  }

  @Builder
  contentCard() {
    SmallTitle({ text: '同步内容' })
    SCard() {
      ContentSwitches()
      if (resourceOff(this.ui.saved.content)) {
        Column() {
          Muted({ text: RESOURCE_OFF_HINT })
        }
        .padding(12)
      }
    }
  }

  @Builder
  securityCard() {
    SmallTitle({ text: '安全' })
    SCard() {
      ForEach([resetRow(this.ui)], (r: PageRow) => {
        PageRowView({ row: r, iconAlways: SettingsSymbols.clear })
      }, (r: PageRow): string => rowKey(r))
    }
  }

  build() {
    Column({ space: 12 }) {
      if (this.basicMode) {
        NoteCard({ text: BASIC_MODE_NOTE })
      }
      if (!this.ui.loaded) {
        if (this.st.link !== ImeLink.READY) {
          ImeStatusNote()
        } else {
          Column() {
            Muted({ text: '读取中…' })
          }
          .padding({ left: ROW_PAD, right: ROW_PAD })
        }
        MessageLine()
      } else if (this.ui.mode === PageMode.UNKNOWN_BACKEND) {
        SmallTitle({ text: '服务器' })
        SCard() {
          ForEach(unknownBackendRows(), (r: PageRow) => {
            PageRowView({ row: r })
          }, (r: PageRow): string => rowKey(r))
        }
        MessageLine()
      } else if (this.ui.mode === PageMode.SETUP) {
        this.setupCards()
        MessageLine()
      } else {
        this.serverCard()
        this.statusCard()
        MessageLine()
        this.deviceCard()
        this.contentCard()
        this.securityCard()
        ClipCards()
      }
      SyncDialogs()
    }
    .width('100%')
  }
}
