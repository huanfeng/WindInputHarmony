// 清单项的行：按类型画开关 / 滑块 / 下拉 / 文本框（对应安卓 SettingsActivity.kt 的 ItemRow、IntRow、
// SelectRow、ToggleGridCard、预览，TextRow.kt 的 TextRow）。
//
// 值从 ItemValues 读（全局设置页 SettingsValues，方案表单页 SchemeFormValues），写走 ItemWriter。
// 行不持值：父层把 ver（SettingsState.version）传下来，读值的表达式里带上它，值变了重算。
import { ItemValues } from '../ItemValues';
import { SettingItem, SettingOption, SettingSource } from '../SettingsManifest';
import { snapToStep } from '../SettingsActivity';
import { intValueText } from '../SettingsScreens';
import {
  DISABLED_ALPHA, GridChip, ROW_PAD, SCard, SUMMARY_FP, SmallTitle, TITLE_FP, TitleSummary, ToggleLine,
} from './SettingsChrome';
import { ItemWriter } from './SettingsSession';
import { SettingsSymbols } from './SettingsSymbols';

/**
 * 一个清单项的行。enabledRow = false：依赖的开关关着，照电脑版灰着显示、不能改（方案表单页用；
 * 全局设置页是直接不显示）。
 */
@Component
export struct ItemRow {
  item: SettingItem = new SettingItem('', '', '', SettingSource.ENGINE, 'toggle', '', null, null);
  values: ItemValues | null = null;
  writer: ItemWriter | null = null;
  @Prop ver: number = 0;
  @Prop enabledRow: boolean = true;

  private v(): ItemValues {
    return this.values as ItemValues;
  }

  private write(value: Object): void {
    (this.writer as ItemWriter).write(this.item, value);
  }

  private summaryNow(): string {
    return this.ver >= 0 ? (this.v().summary(this.item) ?? '') : '';
  }

  private boolNow(): boolean {
    return this.ver >= 0 && this.v().bool(this.item);
  }

  private intNow(): number {
    return this.ver >= 0 ? this.v().int(this.item) : 0;
  }

  private choiceNow(): string {
    return this.ver >= 0 ? this.v().choice(this.item) : '';
  }

  private textNow(): string {
    return this.ver >= 0 ? this.v().text(this.item) : '';
  }

  build() {
    if (this.item.type === 'toggle') {
      ToggleLine({
        title: this.item.title,
        summary: this.summaryNow(),
        checked: this.boolNow(),
        enabledRow: this.enabledRow,
        detail: this.item.detail ?? '',
        onChange: (on: boolean): void => this.write(on),
      })
    } else if (this.item.type === 'int') {
      IntRow({
        item: this.item,
        summary: this.summaryNow(),
        value: this.intNow(),
        enabledRow: this.enabledRow,
        onCommit: (n: number): void => this.write(n),
      })
    } else if (this.item.type === 'select') {
      SelectRow({
        item: this.item,
        summary: this.summaryNow(),
        value: this.choiceNow(),
        enabledRow: this.enabledRow,
        onSelect: (value: string): void => this.write(value),
      })
    } else if (this.item.type === 'text') {
      TextRow({
        item: this.item,
        summary: this.summaryNow(),
        value: this.textNow(),
        onCommit: (text: string): Promise<string | null> => (this.writer as ItemWriter).commit(this.item, text),
      })
    }
  }
}

/** 一张卡片：可带分组标题，逐行列出（进阶项不在这里画，见「更多设置」入口） */
@Component
export struct ItemsCard {
  @Prop cardTitle: string = '';
  items: SettingItem[] = [];
  values: ItemValues | null = null;
  writer: ItemWriter | null = null;
  @Prop ver: number = 0;

  build() {
    Column({ space: 12 }) {
      if (this.cardTitle.length > 0) {
        SmallTitle({ text: this.cardTitle })
      }
      SCard() {
        // 按键名定身份：依赖开关让中间某行出现 / 消失时，各行的草稿（滑块、文本框）不串到别的行
        ForEach(this.items, (it: SettingItem) => {
          ItemRow({ item: it, values: this.values, writer: this.writer, ver: this.ver })
        }, (it: SettingItem): string => it.key)
      }
    }
  }
}

/** 两列勾选网格：短标题的一组开关（模糊音的拼音对），一行一个开关太稀、一屏看不全 */
@Component
export struct ToggleGridCard {
  @Prop cardTitle: string = '';
  items: SettingItem[] = [];
  values: ItemValues | null = null;
  writer: ItemWriter | null = null;
  @Prop ver: number = 0;

  private rows(): number[] {
    const out: number[] = [];
    for (let i = 0; i < this.items.length; i += 2) {
      out.push(i);
    }
    return out;
  }

  private on(it: SettingItem): boolean {
    return this.ver >= 0 && (this.values as ItemValues).bool(it);
  }

  build() {
    Column({ space: 12 }) {
      if (this.cardTitle.length > 0) {
        SmallTitle({ text: this.cardTitle })
      }
      SCard() {
        Column({ space: 8 }) {
          ForEach(this.rows(), (i: number) => {
            Row({ space: 8 }) {
              GridChip({
                text: this.items[i].title,
                checked: this.on(this.items[i]),
                onTap: (): void => (this.writer as ItemWriter).write(this.items[i], !this.on(this.items[i])),
              }).layoutWeight(1)
              if (i + 1 < this.items.length) {
                GridChip({
                  text: this.items[i + 1].title,
                  checked: this.on(this.items[i + 1]),
                  onTap: (): void => (this.writer as ItemWriter).write(this.items[i + 1], !this.on(this.items[i + 1])),
                }).layoutWeight(1)
              } else {
                Blank().layoutWeight(1)
              }
            }
            .width('100%')
          }, (i: number): string => this.items[i].key)
        }
        .padding(12)
      }
    }
  }
}

/**
 * 数值项：标题与当前值一行，下面一条滑块。拖动时只改本地草稿（预览跟着变），松手才写入——拖一下就写
 * 几十次配置没有意义。带 preview 的项拖动后显示预览：行高画出四行键，字号写一行候选。
 */
@Component
export struct IntRow {
  item: SettingItem = new SettingItem('', '', '', SettingSource.ENGINE, 'int', '', null, null);
  @Prop summary: string = '';
  @Prop @Watch('onValue') value: number = 0;
  @Prop enabledRow: boolean = true;
  onCommit: (n: number) => void = (): void => {};
  @State private draft: number = 0;
  @State private touched: boolean = false;

  aboutToAppear(): void {
    this.draft = this.value;
  }

  onValue(): void {
    this.draft = this.value;
  }

  private minV(): number {
    return this.item.min ?? 0;
  }

  private maxV(): number {
    return this.item.max ?? 100;
  }

  build() {
    Column() {
      Row() {
        TitleSummary({ title: this.item.title, summary: this.summary, detail: this.item.detail ?? '' })
          .layoutWeight(1)
        Text(intValueText(this.draft, this.item.unit))
          .fontSize(TITLE_FP)
          .fontColor($r('app.color.s_title'))
          .margin({ left: 12 })
      }
      .width('100%')
      Slider({
        value: this.draft,
        min: this.minV(),
        max: this.maxV(),
        step: Math.max(this.item.step, 1),
        style: SliderStyle.InSet,
      })
        .enabled(this.enabledRow)
        .selectedColor($r('app.color.s_primary'))
        .trackColor($r('app.color.s_chip_bg'))
        .width('100%')
        .margin({ top: 12 })
        .onChange((v: number, mode: SliderChangeMode): void => {
          this.draft = snapToStep(v, this.minV(), this.maxV(), this.item.step);
          this.touched = true;
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
            if (this.draft !== this.value) {
              this.onCommit(this.draft);
            }
          }
        })
      if (this.item.preview === 'keyboard_rows' && this.touched) {
        KeyboardRowsPreview({ rowHeight: this.draft })
      } else if (this.item.preview === 'candidate_text') {
        Text('清风 输入法 候选 示例')
          .fontSize(this.draft)
          .fontColor($r('app.color.s_title'))
          .margin({ top: 12 })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(ROW_PAD)
    .opacity(this.enabledRow ? 1 : DISABLED_ALPHA)
  }
}

/** 预览的四行键：10 / 9 / 9 / 5 个，只为让人看出键盘有多高 */
const PREVIEW_ROWS: number[] = [10, 9, 9, 5];

function indices(n: number): number[] {
  const out: number[] = [];
  for (let i = 0; i < n; i++) {
    out.push(i);
  }
  return out;
}

/** 按所选行高（vp，真实尺寸）画四行键 */
@Component
struct KeyboardRowsPreview {
  @Prop rowHeight: number = 60;

  build() {
    Column() {
      ForEach(PREVIEW_ROWS, (keys: number, r: number) => {
        Row() {
          ForEach(indices(keys), (k: number) => {
            Column() {
              Column().width('100%').height('100%').backgroundColor($r('app.color.s_key_preview')).borderRadius(4)
            }
            .width('10%')
            .height('100%')
            .padding(3)
          }, (k: number): string => k.toString())
        }
        .justifyContent(FlexAlign.Center)
        .width('100%')
        .height(this.rowHeight)
      }, (keys: number, r: number): string => r.toString())
    }
    .width('100%')
    .margin({ top: 12 })
  }
}

/**
 * 单选设置项：一行，右侧显示当前值，点开是下拉菜单（安卓 WindowDropdownPreference）。把选项全摊开成多行
 * 打勾，一个三选一就占四行，二级页一屏装不下；下拉保持一项一行。
 */
@Component
export struct SelectRow {
  item: SettingItem = new SettingItem('', '', '', SettingSource.ENGINE, 'select', '', null, null);
  @Prop summary: string = '';
  @Prop value: string = '';
  @Prop enabledRow: boolean = true;
  onSelect: (value: string) => void = (): void => {};

  private label(): string {
    for (const o of this.item.options) {
      if (o.value === this.value) {
        return o.label;
      }
    }
    return this.item.options.length > 0 ? this.item.options[0].label : this.value;
  }

  @Builder
  menu() {
    Menu() {
      ForEach(this.item.options, (o: SettingOption) => {
        MenuItem({ content: o.label })
          .selected(o.value === this.value)
          .selectIcon(true)
          .onClick((): void => {
            if (o.value !== this.value) {
              this.onSelect(o.value);
            }
          })
      }, (o: SettingOption): string => o.value)
    }
  }

  build() {
    Row() {
      TitleSummary({ title: this.item.title, summary: this.summary, detail: this.item.detail ?? '' })
        .layoutWeight(1)
      Row() {
        Text(this.label())
          .fontSize(SUMMARY_FP)
          .fontColor($r('app.color.s_summary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: 140 })
        SymbolGlyph(SettingsSymbols.dropdown).fontSize(14).fontColor([$r('app.color.s_summary')]).margin({ left: 4 })
      }
      .margin({ left: 12 })
    }
    .width('100%')
    .padding(ROW_PAD)
    .opacity(this.enabledRow ? 1 : DISABLED_ALPHA)
    .enabled(this.enabledRow)
    .bindMenu(this.menu())
  }
}

/**
 * 文字项：标题 + 说明 + 一个输入框。编辑只改本地草稿，点「保存」才写（打字过程中每个字符都写配置没有意义，
 * 也会让核心反复重载）。草稿与当前值不同时才出现「保存 / 还原」；核心拒绝（如配对不是两个字符）时把原因贴在
 * 框下，草稿保留供修改。列表型配置（配对字符、键名）在框里是空格分隔的一行。
 */
@Component
export struct TextRow {
  item: SettingItem = new SettingItem('', '', '', SettingSource.ENGINE, 'text', '', null, null);
  @Prop summary: string = '';
  @Prop @Watch('onValue') value: string = '';
  onCommit: (text: string) => Promise<string | null> = (): Promise<string | null> => Promise.resolve(null);
  @State private draft: string = '';
  @State private error: string = '';

  aboutToAppear(): void {
    this.draft = this.value;
  }

  onValue(): void {
    this.draft = this.value;
    this.error = '';
  }

  build() {
    Column({ space: 8 }) {
      TitleSummary({ title: this.item.title, summary: this.summary, detail: this.item.detail ?? '' })
      TextInput({ text: this.draft })
        .fontSize(16)
        .backgroundColor($r('app.color.s_field_bg'))
        .borderRadius(12)
        .width('100%')
        .onChange((v: string): void => {
          this.draft = v;
          this.error = '';
        })
      if (this.error.length > 0) {
        Text(this.error).fontSize(SUMMARY_FP).fontColor($r('app.color.s_error'))
      }
      if (this.draft !== this.value) {
        Row({ space: 8 }) {
          Button('还原', { type: ButtonType.Capsule })
            .fontColor($r('app.color.s_title'))
            .backgroundColor($r('app.color.s_chip_bg'))
            .layoutWeight(1)
            .onClick((): void => {
              this.draft = this.value;
              this.error = '';
            })
          Button('保存', { type: ButtonType.Capsule })
            .fontColor($r('app.color.s_on_primary'))
            .backgroundColor($r('app.color.s_primary'))
            .layoutWeight(1)
            .onClick(async (): Promise<void> => {
              const err = await this.onCommit(this.draft);
              this.error = err ?? '';
            })
        }
        .width('100%')
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(ROW_PAD)
  }
}
