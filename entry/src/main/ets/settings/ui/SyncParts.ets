// 同步与互联页的小部件（安卓 settings/SyncSection.kt 末尾的 Muted / ErrorLine / MiniButton / InfoRow / ValueRow /
// Choice / Field / KeyInput…，SettingsChrome.kt 的 FlowPage / PageIntro / PageButtons，SyncKeyCard.kt 的 KeyRow）。
// 要跟随界面状态的部件自己在 @State 里取 SyncHolder 的那一份，不靠父组件传。
import {
  KEY_ACK, KEY_PLACEHOLDER, LocalSizes, SyncContent, SyncFlow, accountCenterUrl,
} from '../sync/SyncModel';
import { COPY_ROW, grouped, LOADING, mask, SAVE_NOTE, TITLE as KEY_TITLE } from '../sync/SyncKeyModel';
import {
  ContentRow, contentRows, flowPrimary, flowView, FlowView, KEY_HIDE, KEY_SHOW, PageAction, PageRow, RowAct, runRow,
  withContent,
} from '../sync/SyncPageModel';
import {
  DISABLED_ALPHA, InfoButton, NavRow, ROW_PAD, SCard, SmallTitle, SUMMARY_FP, TITLE_FP, TitleSummary, ToggleLine,
} from './SettingsChrome';
import { SettingsSymbols } from './SettingsSymbols';
import { ObservedClipUi, ObservedSyncUi, openHttps, SyncHolder } from './SyncHost';

/** 说明文字（淡色） */
@Component
export struct Muted {
  @Prop text: string = '';

  build() {
    Text(this.text).fontSize(SUMMARY_FP).fontColor($r('app.color.s_summary')).width('100%')
  }
}

/** 错误（警示色）；空串不占位 */
@Component
export struct ErrLine {
  @Prop text: string = '';
  @Prop pad: boolean = false;

  build() {
    if (this.text.length > 0) {
      Text(this.text)
        .fontSize(SUMMARY_FP)
        .fontColor($r('app.color.s_error'))
        .width('100%')
        .padding({ left: this.pad ? ROW_PAD : 0, right: this.pad ? ROW_PAD : 0, top: this.pad ? 8 : 0 })
    }
  }
}

/** 强调色的一句（测试连接成功等） */
@Component
export struct PrimaryLine {
  @Prop text: string = '';

  build() {
    Text(this.text).fontSize(SUMMARY_FP).fontColor($r('app.color.s_primary')).width('100%')
  }
}

/** 行尾、标题旁的小按钮：直接执行，不进子页 */
@Component
export struct MiniButton {
  @Prop text: string = '';
  @Prop enabledBtn: boolean = true;
  @Prop danger: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Text(this.text)
      .fontSize(14)
      .fontColor(this.danger ? $r('app.color.s_error') : $r('app.color.s_primary'))
      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
      .borderRadius(16)
      .backgroundColor($r('app.color.s_chip_bg'))
      .opacity(this.enabledBtn ? 1 : DISABLED_ALPHA)
      .id('sync-btn:' + this.text)
      .onClick((): void => {
        if (this.enabledBtn) {
          this.onTap();
        }
      })
  }
}

/** 行尾放直接执行的小按钮；tappable 时整行另可点（进明细），不带箭头 */
@Component
export struct InfoRow {
  @Prop title: string = '';
  @Prop summary: string = '';
  @Prop tappable: boolean = false;
  onTap: () => void = (): void => {};
  @BuilderParam actions: () => void;

  build() {
    Row() {
      TitleSummary({ title: this.title, summary: this.summary }).layoutWeight(1)
      Row({ space: 8 }) {
        this.actions()
      }
      .margin({ left: 8 })
    }
    .width('100%')
    .padding(ROW_PAD)
    .onClick((): void => {
      if (this.tappable) {
        this.onTap();
      }
    })
  }
}

/**
 * 通用的一行（miuix BasicComponent）：标题 + ⓘ、说明、右侧值、可选箭头。弹对话框、直接执行的行不带箭头，
 * 箭头只给进子页的行；tappable 为假是纯展示行
 */
@Component
export struct ListRow {
  @Prop title: string = '';
  @Prop summary: string = '';
  @Prop detail: string = '';
  /** 右侧写的值 */
  @Prop endText: string = '';
  @Prop tappable: boolean = false;
  @Prop arrow: boolean = false;
  @Prop enabledRow: boolean = true;
  onTap: () => void = (): void => {};
  @State private down: boolean = false;

  build() {
    Row() {
      TitleSummary({ title: this.title, summary: this.summary, detail: this.detail }).layoutWeight(1)
      if (this.endText.length > 0) {
        Text(this.endText).fontSize(SUMMARY_FP).fontColor($r('app.color.s_summary')).margin({ left: 12 })
          .constraintSize({ maxWidth: '55%' })
      }
      if (this.arrow) {
        SymbolGlyph(SettingsSymbols.arrow).fontSize(18).fontColor([$r('app.color.s_summary')]).margin({ left: 8 })
      }
    }
    .width('100%')
    .padding(ROW_PAD)
    .opacity(this.enabledRow ? 1 : DISABLED_ALPHA)
    .backgroundColor(this.down ? $r('app.color.s_divider') : Color.Transparent)
    .id('sync-row:' + this.title)
    .onTouch((e: TouchEvent): void => {
      if (this.tappable && this.enabledRow) {
        this.down = e.type === TouchType.Down || (this.down && e.type === TouchType.Move);
      }
    })
    .onClick((): void => {
      if (this.tappable && this.enabledRow) {
        this.onTap();
      }
    })
  }
}

/** 危险操作的一行：图标与标题用警示色。点了弹确认框，所以不带箭头 */
@Component
export struct DangerRow {
  @Prop title: string = '';
  @Prop summary: string = '';
  onTap: () => void = (): void => {};

  build() {
    Row() {
      SymbolGlyph(SettingsSymbols.clear).fontSize(24).fontColor([$r('app.color.s_error')]).margin({ right: 14 })
      Column() {
        Text(this.title).fontSize(TITLE_FP).fontWeight(FontWeight.Medium).fontColor($r('app.color.s_error'))
        if (this.summary.length > 0) {
          Text(this.summary).fontSize(SUMMARY_FP).fontColor($r('app.color.s_summary')).margin({ top: 2 })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding(ROW_PAD)
    .onClick((): void => this.onTap())
  }
}

/** 单选的一行：选中项右侧打勾（安卓 RadioButtonPreference，按钮在行尾） */
@Component
export struct Choice {
  @Prop title: string = '';
  @Prop summary: string = '';
  @Prop selected: boolean = false;
  @Prop indent: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Row() {
      TitleSummary({ title: this.title, summary: this.summary }).layoutWeight(1)
      Radio({ value: this.title, group: 'sync-choice-' + this.title })
        .checked(this.selected)
        .hitTestBehavior(HitTestMode.None)
        .margin({ left: 12 })
    }
    .width('100%')
    .padding({ left: this.indent ? ROW_PAD + 24 : ROW_PAD, right: ROW_PAD, top: 12, bottom: 12 })
    .id('sync-choice:' + this.title)
    .onClick((): void => this.onTap())
  }
}

/** 带标签的输入框；secret 用密码框（输入法按密码框处理，不学习、不进联想） */
@Component
export struct Field {
  @Prop label: string = '';
  @Prop value: string = '';
  @Prop secret: boolean = false;
  @Prop fieldId: string = '';
  @Prop numeric: boolean = false;
  onChange: (v: string) => void = (): void => {};

  /** 只转交用户的改动：程序改值（提交后清空等）也会触发 onChange，转交会把刚写下的出错原因清掉 */
  private changed(v: string): void {
    if (v !== this.value) {
      this.onChange(v);
    }
  }

  build() {
    Column({ space: 4 }) {
      Text(this.label).fontSize(13).fontColor($r('app.color.s_summary')).width('100%')
      if (this.secret) {
        TextInput({ text: this.value })
          .type(InputType.Password)
          .fontSize(16)
          .backgroundColor($r('app.color.s_field_bg'))
          .borderRadius(12)
          .width('100%')
          .id(this.fieldId)
          .onChange((v: string): void => this.changed(v))
      } else {
        TextInput({ text: this.value })
          .type(this.numeric ? InputType.Number : InputType.Normal)
          .fontSize(16)
          .backgroundColor($r('app.color.s_field_bg'))
          .borderRadius(12)
          .width('100%')
          .id(this.fieldId)
          .onChange((v: string): void => this.changed(v))
      }
    }
    .width('100%')
  }
}

/** 多行明文框（粘贴配置文本、同步密钥，便于核对） */
@Component
export struct AreaField {
  @Prop label: string = '';
  @Prop value: string = '';
  @Prop fieldId: string = '';
  onChange: (v: string) => void = (): void => {};

  build() {
    TextArea({ text: this.value, placeholder: this.label })
      .fontSize(15)
      .fontFamily('monospace')
      .backgroundColor($r('app.color.s_field_bg'))
      .borderRadius(12)
      .width('100%')
      .constraintSize({ minHeight: 96 })
      .enableAutoFill(false)
      .id(this.fieldId)
      .onChange((v: string): void => {
        if (v !== this.value) {
          this.onChange(v);
        }
      })
  }
}

/** 页底的按钮（等分一行） */
@Component
export struct Btn {
  @Prop text: string = '';
  @Prop enabledBtn: boolean = true;
  @Prop primary: boolean = false;
  @Prop danger: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Button(this.text, { type: ButtonType.Capsule })
      .fontColor(this.danger || this.primary ? $r('app.color.s_on_primary') : $r('app.color.s_primary'))
      .backgroundColor(this.danger ? $r('app.color.s_error') :
        this.primary ? $r('app.color.s_primary') : $r('app.color.s_chip_bg'))
      .width('100%')
      .enabled(this.enabledBtn)
      .opacity(this.enabledBtn ? 1 : DISABLED_ALPHA)
      .id('sync-btn:' + this.text)
      .onClick((): void => this.onTap())
  }
}

/** 页内的操作结果提示 */
@Component
export struct MessageLine {
  @State ui: ObservedSyncUi = SyncHolder.current();

  build() {
    if (this.ui.message !== null && this.ui.message.length > 0) {
      Text(this.ui.message)
        .fontSize(SUMMARY_FP)
        .fontColor(this.ui.messageError ? $r('app.color.s_error') : $r('app.color.s_summary'))
        .padding({ left: ROW_PAD, right: ROW_PAD })
        .width('100%')
        .id('sync-message')
    }
  }
}

/** 后台命令在途：转圈加一句在做什么 */
@Component
export struct BusyNote {
  @State ui: ObservedSyncUi = SyncHolder.current();

  build() {
    if (this.ui.busy && this.ui.busyNote.length > 0) {
      Row({ space: 8 }) {
        LoadingProgress().width(16).height(16).color($r('app.color.s_primary'))
        Text(this.ui.busyNote).fontSize(SUMMARY_FP).fontColor($r('app.color.s_summary')).layoutWeight(1)
      }
      .width('100%')
      .padding({ left: ROW_PAD, right: ROW_PAD, top: 4, bottom: 4 })
      .id('sync-busy')
    }
  }
}

/** 区块标题，右侧带一个小按钮（如「设备」旁的「刷新」） */
@Component
export struct TitleWithAction {
  @Prop title: string = '';
  @Prop action: string = '';
  onTap: () => void = (): void => {};

  build() {
    Row() {
      SmallTitle({ text: this.title }).layoutWeight(1)
      MiniButton({ text: this.action, onTap: (): void => this.onTap() })
    }
    .width('100%')
  }
}

/** 卡片下方的一句小字 */
@Component
export struct FootNote {
  @Prop text: string = '';
  @Prop isError: boolean = false;

  build() {
    Text(this.text).fontSize(SUMMARY_FP).fontColor(this.isError ? $r('app.color.s_error') : $r('app.color.s_summary'))
      .padding({ left: ROW_PAD, right: ROW_PAD }).width('100%')
  }
}

/** 页顶说明：加重的一行（向导的步骤）、一句短说明，长说明进 ⓘ */
@Component
export struct PageIntro {
  @Prop heading: string = '';
  @Prop intro: string = '';
  @Prop info: string = '';
  @Prop infoTitle: string = '';

  build() {
    Column({ space: 8 }) {
      if (this.heading.length > 0) {
        Text(this.heading).fontSize(TITLE_FP).fontWeight(FontWeight.Medium).fontColor($r('app.color.s_title'))
          .width('100%').id('sync-heading')
      }
      if (this.intro.length > 0) {
        Row() {
          Text(this.intro).fontSize(SUMMARY_FP).fontColor($r('app.color.s_summary')).flexShrink(1)
          if (this.info.length > 0) {
            InfoButton({ title: this.infoTitle, detail: this.info })
          }
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding({ left: ROW_PAD })
  }
}

/** 单选、开关之外的一行勾选（「我已保存同步密钥」），勾在行尾 */
@Component
export struct CheckRow {
  @Prop title: string = '';
  @Prop checked: boolean = false;
  onChange: (on: boolean) => void = (): void => {};

  build() {
    Row() {
      TitleSummary({ title: this.title }).layoutWeight(1)
      Checkbox({ name: this.title })
        .select(this.checked)
        .selectedColor($r('app.color.s_primary'))
        .hitTestBehavior(HitTestMode.None)
        .margin({ left: 12 })
    }
    .width('100%')
    .padding(ROW_PAD)
    .id('sync-check:' + this.title)
    .onClick((): void => this.onChange(!this.checked))
  }
}

/** 「同步密钥」一行：说明是打码的密钥，行尾眼睛切换；显示时为等宽、4 位一组的完整密钥 */
@Component
export struct KeyRow {
  @Prop @Watch('onKeyText') keyText: string = '';
  @State private shown: boolean = false;

  onKeyText(): void {
    this.shown = false;
  }

  build() {
    Row() {
      Column({ space: 2 }) {
        Text(KEY_TITLE).fontSize(TITLE_FP).fontWeight(FontWeight.Medium).fontColor($r('app.color.s_title'))
        if (this.keyText.length === 0) {
          Text(LOADING).fontSize(SUMMARY_FP).fontColor($r('app.color.s_summary'))
        } else if (this.shown) {
          Text(grouped(this.keyText)).fontSize(SUMMARY_FP).fontFamily('monospace').fontColor($r('app.color.s_summary'))
            .id('sync-key-text')
        } else {
          Text(mask(this.keyText)).fontSize(SUMMARY_FP).fontColor($r('app.color.s_summary')).id('sync-key-masked')
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.keyText.length > 0) {
        Row() {
          SymbolGlyph(this.shown ? $r('sys.symbol.eye_slash') : $r('sys.symbol.eye'))
            .fontSize(22).fontColor([$r('app.color.s_summary')])
        }
        .width(40).height(40).justifyContent(FlexAlign.Center)
        .margin({ left: 8 })
        .id('sync-key-eye')
        .accessibilityText(this.shown ? KEY_HIDE : KEY_SHOW)
        .onClick((): void => {
          this.shown = !this.shown;
        })
      }
    }
    .width('100%')
    .padding(ROW_PAD)
  }
}

/** 粘贴同步密钥的输入框（明文，便于核对） */
@Component
export struct KeyInput {
  @Prop value: string = '';
  @Prop fieldId: string = '';
  onChange: (v: string) => void = (): void => {};

  build() {
    AreaField({ label: KEY_PLACEHOLDER, value: this.value, fieldId: this.fieldId,
      onChange: (v: string): void => this.onChange(v) })
  }
}

/** 刚生成的同步密钥（向导建库、重置远端）：勾「我已保存」后才能往下走或关页 */
@Component
export struct NewKeyBlock {
  @State ui: ObservedSyncUi = SyncHolder.current();

  build() {
    Column({ space: 12 }) {
      SCard() {
        KeyRow({ keyText: this.ui.newKey })
        ListRow({ title: COPY_ROW, tappable: true, onTap: (): void => this.ui.copyKey(this.ui.newKey) })
        CheckRow({ title: KEY_ACK, checked: this.ui.keyAck, onChange: (on: boolean): void => {
          this.ui.keyAck = on;
        } })
      }
      FootNote({ text: SAVE_NOTE })
    }
    .width('100%')
  }
}

/** 同步内容五个开关：主页面内容卡（改了即存）与向导内容步（wizard，只改草稿）共用 */
@Component
export struct ContentSwitches {
  wizard: boolean = false;
  @State ui: ObservedSyncUi = SyncHolder.current();

  private contentNow(): SyncContent {
    return this.wizard ? this.ui.wizContent : this.ui.saved.content;
  }

  private rows(): ContentRow[] {
    return contentRows(this.contentNow(), this.ui.localSizes);
  }

  private row(rowKey: string): ContentRow {
    for (const r of this.rows()) {
      if (r.key === rowKey) {
        return r;
      }
    }
    return new ContentRow(rowKey, '', '', false);
  }

  private toggle(rowKey: string, on: boolean): void {
    const c = withContent(this.contentNow(), rowKey, on);
    if (this.wizard) {
      this.ui.wizContent = c;
    } else {
      this.ui.setContent(c);
    }
  }

  build() {
    Column() {
      ForEach(contentRows(new SyncContent(), new LocalSizes()), (r: ContentRow) => {
        ToggleLine({
          title: r.title,
          summary: this.row(r.key).summary,
          checked: this.row(r.key).checked,
          enabledRow: this.wizard || !this.ui.busy,
          onChange: (on: boolean): void => this.toggle(r.key, on),
        })
      }, (r: ContentRow): string => r.key)
    }
    .width('100%')
  }
}

// ── SyncPageModel 的行 ──

function rowIcon(act: RowAct): Resource | null {
  switch (act) {
    case RowAct.WIZARD:
      return SettingsSymbols.backup;
    case RowAct.LINK_IMPORT:
      return SettingsSymbols.importFile;
    case RowAct.LINK_EXPORT:
      return SettingsSymbols.exportFile;
    case RowAct.RESET:
    case RowAct.PURGE:
      return SettingsSymbols.clear;
    default:
      return null;
  }
}

function tapRow(act: RowAct): void {
  const ui = SyncHolder.current();
  if (act === RowAct.ACCOUNT_CENTER) {
    const url = accountCenterUrl(ui.saved, ui.status);
    if (url !== null) {
      openHttps(url);
    }
    return;
  }
  runRow(ui, act);
}

/** ForEach 的键：内容变了就重建那一行（行对象不可观察） */
export function rowKey(r: PageRow): string {
  return r.act + '|' + r.title + '|' + r.summary + '|' + r.highlight;
}

/** 画一行 PageRow；内容固定，变化靠 rowKey 重建 */
@Component
export struct PageRowView {
  row: PageRow = new PageRow('', '');
  /** 没有动作时也画的图标（云端只读时的「重置远端」） */
  iconAlways: Resource | null = null;

  build() {
    if (this.row.danger) {
      DangerRow({ title: this.row.title, summary: this.row.summary, onTap: (): void => tapRow(this.row.act) })
    } else {
      NavRow({
        title: this.row.title,
        summary: this.row.summary,
        highlight: this.row.highlight,
        icon: this.iconAlways ?? rowIcon(this.row.act),
        onTap: this.row.act === RowAct.NONE ? null : (): void => tapRow(this.row.act),
      })
    }
  }
}

// ── 底部按钮栏 ──

/**
 * 子页底部固定的按钮栏（安卓 PageButtons）：次按钮在左、主按钮在右，等宽；上方一行是出错原因与进度
 * （长表单滚动时也看得见）。没有按钮的子页不占位。登记在 SlotKey.pageBar，由 SettingsScreen 画在滚动区之下
 */
@Component
export struct SyncPageBar {
  flowTitle: string = '';
  @State ui: ObservedSyncUi = SyncHolder.current();
  @State clipUi: ObservedClipUi = SyncHolder.currentClip();

  private view(): FlowView {
    const f = SyncFlow.of(this.flowTitle);
    // 发码窗口的开合记在 clipUi，要从这里读才会跟着重绘
    const hostOpen: boolean = this.clipUi.hostOpen;
    return f === null || (f === SyncFlow.PAIR_HOST && hostOpen) ? new FlowView() : flowView(this.ui, f);
  }

  /** 重置、清除的进度写在页面里，其余写在按钮栏上方（同安卓） */
  private showBusy(): boolean {
    return this.flowTitle !== SyncFlow.RESET.title && this.flowTitle !== SyncFlow.PURGE.title;
  }

  private shown(a: PageAction | null): boolean {
    return a !== null;
  }

  private textOf(a: PageAction | null): string {
    return a !== null ? a.text : '';
  }

  private canTap(a: PageAction | null): boolean {
    return a !== null && a.enabled;
  }

  private isDanger(a: PageAction | null): boolean {
    return a !== null && a.danger;
  }

  build() {
    Column() {
      if (this.shown(this.view().primary) || this.shown(this.view().secondary)) {
        ErrLine({ text: this.view().error, pad: true })
        if (this.showBusy()) {
          BusyNote()
        }
        Row({ space: 12 }) {
          if (this.shown(this.view().secondary)) {
            Btn({ text: this.textOf(this.view().secondary), enabledBtn: this.canTap(this.view().secondary),
              onTap: (): void => this.ui.wizardBack() }).layoutWeight(1)
          }
          if (this.shown(this.view().primary)) {
            Btn({
              text: this.textOf(this.view().primary),
              primary: true,
              danger: this.isDanger(this.view().primary),
              enabledBtn: this.canTap(this.view().primary),
              onTap: (): void => {
                const f = SyncFlow.of(this.flowTitle);
                if (f !== null) {
                  flowPrimary(this.ui, f);
                }
              },
            }).layoutWeight(1)
          }
        }
        .width('100%')
        .padding({ left: 24, right: 24, top: 12, bottom: 12 })
      }
    }
    .width('100%')
    .backgroundColor($r('app.color.s_page_bg'))
  }
}
