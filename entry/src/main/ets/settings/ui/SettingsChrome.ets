// 设置页的外框零件与通用行（对应安卓 settings/SettingsChrome.kt：标题栏「恢复默认」、对话框按钮、ⓘ 说明；
// SettingsActivity.kt 的 NavRow / ToggleLine / TitleWithInfo / SectionTitle；miuix 的 Card / SmallTitle /
// BasicComponent / ArrowPreference / SwitchPreference 的外观）。
//
// 尺寸照 miuix：行内边距 16vp、标题 17fp Medium、说明 14fp、卡片圆角 16vp、分组标题 14fp；颜色取 miuix 默认
// 配色（resources 的 s_* 颜色，深色在 dark/ 下，跟随系统，同安卓「不用莫奈取色」）。
//
// ⓘ：安卓的 miuix 开关行 / 下拉行标题只能是字符串，ⓘ 要按标题实测宽度叠上去（WithTitleInfo）；ArkUI 的行
// 是自己排的，标题后直接放 ⓘ，位置同样「紧跟在标题后面」。

import { SettingsSymbols } from './SettingsSymbols';

export const ROW_PAD: number = 16;
export const TITLE_FP: number = 17;
export const SUMMARY_FP: number = 14;
export const CARD_RADIUS: number = 16;
/** 不可用行的透明度（同安卓 DISABLED_ALPHA） */
export const DISABLED_ALPHA: number = 0.4;

@Styles
function pressedRow() {
  .backgroundColor($r('app.color.s_divider'))
}

@Styles
function normalRow() {
  .backgroundColor(Color.Transparent)
}

// ── 对话框与提示 ────────────────────────────────────────────────

/** 只读说明框：一个「知道了」（安卓 InfoDialog） */
export function showInfoDialog(ui: UIContext, title: string, text: string): void {
  ui.showAlertDialog({
    title: title,
    message: text,
    autoCancel: true,
    alignment: DialogAlignment.Center,
    confirm: { value: '知道了', action: (): void => {} },
  });
}

/** 确认框：标题、一段说明、取消 / confirmText（安卓 ConfirmDialog） */
export function showConfirmDialog(ui: UIContext, title: string, text: string, confirmText: string,
  onConfirm: () => void): void {
  ui.showAlertDialog({
    title: title,
    message: text,
    autoCancel: true,
    alignment: DialogAlignment.Center,
    primaryButton: { value: '取消', action: (): void => {} },
    secondaryButton: { value: confirmText, fontColor: $r('app.color.s_primary'), action: onConfirm },
  });
}

export function showToast(ui: UIContext, msg: string): void {
  ui.getPromptAction().showToast({ message: msg, duration: 2000 });
}

// ── 外框 ───────────────────────────────────────────────────────

/** 分组标题（miuix SmallTitle） */
@Component
export struct SmallTitle {
  @Prop text: string = '';

  build() {
    Text(this.text)
      .fontSize(14)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.s_small_title'))
      .padding({ left: ROW_PAD, top: 4 })
      .width('100%')
  }
}

/** 卡片（miuix Card）：圆角白底，里面一行行排 */
@Component
export struct SCard {
  @BuilderParam content: () => void;

  build() {
    Column() {
      this.content()
    }
    .width('100%')
    .backgroundColor($r('app.color.s_card_bg'))
    .borderRadius(CARD_RADIUS)
    .clip(true)
  }
}

/** 一屏的标题栏：返回箭头、标题、右侧「恢复默认」（安卓 TopAppBar + TitleTextAction） */
@Component
export struct TitleBar {
  @Prop title: string = '';
  @Prop showBack: boolean = true;
  @Prop hasReset: boolean = false;
  onBack: () => void = (): void => {};
  onReset: () => void = (): void => {};

  build() {
    Row() {
      if (this.showBack) {
        Row() {
          SymbolGlyph(SettingsSymbols.back).fontSize(24).fontColor([$r('app.color.s_title')])
        }
        .width(40).height(40).justifyContent(FlexAlign.Center).borderRadius(20)
        .margin({ left: 12 })
        .stateStyles({ pressed: pressedRow, normal: normalRow })
        .accessibilityText('返回')
        .onClick((): void => this.onBack())
      }
      Text(this.title)
        .fontSize(20)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.s_title'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
        .margin({ left: this.showBack ? 8 : 24 })
      if (this.hasReset) {
        // 图标（回转箭头）容易被看成「返回」，直接写字
        Text('恢复默认')
          .fontSize(16)
          .fontColor($r('app.color.s_primary'))
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .borderRadius(8)
          .margin({ right: 12 })
          .stateStyles({ pressed: pressedRow, normal: normalRow })
          .onClick((): void => this.onReset())
      }
    }
    .width('100%')
    .height(56)
  }
}

// ── 行 ─────────────────────────────────────────────────────────

/**
 * 设置项的 ⓘ：短说明常驻一行，原理、例子、例外放进来，点开才看。图标小、颜色跟说明文字一样淡，
 * 点按区仍有 36vp。
 */
@Component
export struct InfoButton {
  @Prop title: string = '';
  @Prop detail: string = '';

  build() {
    // 行高不因 ⓘ 变：图标占 28×22，点按区用 responseRegion 扩到 36×36
    Row() {
      SymbolGlyph(SettingsSymbols.info).fontSize(20).fontColor([$r('app.color.s_summary')])
    }
    .width(28).height(22).justifyContent(FlexAlign.Center)
    .responseRegion({ x: -4, y: -7, width: 36, height: 36 })
    .id('info:' + this.title)
    .accessibilityText(this.title + ' 的说明')
    .onClick((): void => showInfoDialog(this.getUIContext(), this.title, this.detail))
  }
}

/** 标题（+ ⓘ）与说明：开关、下拉、数值、文本几类行共用，ⓘ 都紧跟在标题后面 */
@Component
export struct TitleSummary {
  @Prop title: string = '';
  @Prop summary: string = '';
  @Prop detail: string = '';
  @Prop highlight: boolean = false;

  build() {
    Column() {
      Row() {
        Text(this.title)
          .fontSize(TITLE_FP)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.s_title'))
          .flexShrink(1)
        if (this.detail.length > 0) {
          InfoButton({ title: this.title, detail: this.detail })
        }
      }
      .alignItems(VerticalAlign.Center)
      if (this.summary.length > 0) {
        Text(this.summary)
          .fontSize(SUMMARY_FP)
          .fontColor(this.highlight ? $r('app.color.s_primary') : $r('app.color.s_summary'))
          .margin({ top: 2 })
      }
    }
    .alignItems(HorizontalAlign.Start)
  }
}

/**
 * 标题 + 摘要的行（安卓 NavRow）。onTap 为 null 时是纯展示行（无箭头、不可点）；
 * highlight 把摘要染成强调色（「开始使用」里没完成的那一步）。
 */
@Component
export struct NavRow {
  @State private down: boolean = false;
  @Prop title: string = '';
  @Prop summary: string = '';
  @Prop highlight: boolean = false;
  @Prop icon: Resource | null = null;
  /** 分栏左栏的当前页：常显按下态 */
  @Prop selected: boolean = false;
  onTap: (() => void) | null = null;

  build() {
    Row() {
      if (this.icon !== null) {
        SymbolGlyph(this.icon).fontSize(24).fontColor([$r('app.color.s_title')]).margin({ right: 14 })
      }
      TitleSummary({ title: this.title, summary: this.summary, highlight: this.highlight }).layoutWeight(1)
      if (this.onTap !== null) {
        SymbolGlyph(SettingsSymbols.arrow).fontSize(18).fontColor([$r('app.color.s_summary')]).margin({ left: 8 })
      }
    }
    .width('100%')
    .padding(ROW_PAD)
    .backgroundColor(this.down || this.selected ? $r('app.color.s_divider') : Color.Transparent)
    .onTouch((e: TouchEvent): void => {
      if (this.onTap !== null) {
        this.down = e.type === TouchType.Down || (this.down && e.type === TouchType.Move);
      }
    })
    .onClick((): void => {
      if (this.onTap !== null) {
        this.onTap();
      }
    })
  }
}

/**
 * 标题 + 说明 + 开关的一行，整行可点（安卓 ToggleLine / SwitchPreference）。开关本身不收触摸
 * （点它与点行同效），免得 Toggle 的 onChange 在值回写时再触发一次。
 */
@Component
export struct ToggleLine {
  @State private down: boolean = false;
  @Prop title: string = '';
  @Prop summary: string = '';
  @Prop checked: boolean = false;
  @Prop enabledRow: boolean = true;
  @Prop detail: string = '';
  onChange: (on: boolean) => void = (): void => {};

  build() {
    Row() {
      TitleSummary({ title: this.title, summary: this.summary, detail: this.detail }).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.checked })
        .selectedColor($r('app.color.s_primary'))
        .hitTestBehavior(HitTestMode.None)
        .margin({ left: 12 })
    }
    .width('100%')
    .padding(ROW_PAD)
    .opacity(this.enabledRow ? 1 : DISABLED_ALPHA)
    .backgroundColor(this.down ? $r('app.color.s_divider') : Color.Transparent)
    .onTouch((e: TouchEvent): void => {
      if (this.enabledRow) {
        this.down = e.type === TouchType.Down || (this.down && e.type === TouchType.Move);
      }
    })
    .onClick((): void => {
      if (this.enabledRow) {
        this.onChange(!this.checked);
      }
    })
  }
}

/** 一段说明文字的卡（键位文件状态、输入法连接状态） */
@Component
export struct NoteCard {
  @Prop text: string = '';

  build() {
    SCard() {
      Text(this.text)
        .fontSize(14)
        .lineHeight(22)
        .fontColor($r('app.color.s_summary'))
        .padding(ROW_PAD)
        .width('100%')
    }
  }
}

/** 两列勾选格里的一格（安卓 GridChip）：高 48、圆角 12，选中时强调色描边与淡底 */
@Component
export struct GridChip {
  @Prop text: string = '';
  @Prop checked: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Text(this.text)
      .fontSize(15)
      .fontColor(this.checked ? $r('app.color.s_primary') : $r('app.color.s_title'))
      .textAlign(TextAlign.Center)
      .height(48)
      .width('100%')
      .borderRadius(12)
      .backgroundColor(this.checked ? $r('app.color.s_primary_tint') : $r('app.color.s_chip_bg'))
      .border({ width: 1, color: this.checked ? $r('app.color.s_primary') : Color.Transparent, radius: 12 })
      .onClick((): void => this.onTap())
  }
}
