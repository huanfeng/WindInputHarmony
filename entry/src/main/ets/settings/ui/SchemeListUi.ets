// 方案列表（对应安卓 settings/SchemeListUi.kt：HiddenSchemaState / HideOnPhoneCard / DragReorderColumn /
// DragHandle，与 SettingsActivity.kt 里的 SchemaSection / InstalledSchemaRow / SchemaListRow /
// setSchemaEnabled / setSchemaOrder）。
//
// 数据全部来自核心（经 RPC）：装了什么方案由文件系统说了算，设置页不留一份自己的清单。
// 长按拖动排序：安卓是 detectDragGesturesAfterLongPress；这里是「长按 → 竖向平移」的手势序列，
// 换位判据在纯逻辑 SchemeUiText.dragStep（照安卓 onDrag）。
import { HiddenSchemas } from '../../core/HiddenSchemas';
import { KeyVibrator } from '../../keyboard/KeyVibrator';
import { InstalledSchemaInfo } from '../SchemaDetailSection';
import { schemaRowSummary, schemeSub } from '../SettingsActivity';
import { dragStep, DragStep } from '../SchemeUiText';
import { ROW_PAD, SCard, SmallTitle, ToggleLine } from './SettingsChrome';
import { Route, SettingsNav } from './SettingsNav';
import { SettingsSession, SettingsState, errText } from './SettingsSession';
import { SettingsSymbols } from './SettingsSymbols';

/** 核心的 `schemas()` 一行（只要 id / active） */
class ActiveRow {
  id: string = '';
  active: boolean = false;
}

/** 已装方案（含停用的）；读不到（核心没就绪、进程没连上）当没有 */
export async function loadInstalledSchemas(): Promise<InstalledSchemaInfo[]> {
  try {
    return await SettingsSession.get().callCore<InstalledSchemaInfo[]>('installedSchemas', []);
  } catch (e) {
    return [];
  }
}

/** 正在使用的方案 id（没有为空串） */
export async function loadActiveSchemaId(): Promise<string> {
  try {
    const list = await SettingsSession.get().callCore<ActiveRow[]>('schemas', []);
    for (const s of list) {
      if (s.active) {
        return s.id;
      }
    }
  } catch (e) {
    return '';
  }
  return '';
}

/** 启用 / 停用一个方案并重载。英文与最后一个中文方案关不掉，原因由核心给。返回错误说明（成功为 null） */
export async function setSchemaEnabled(id: string, on: boolean): Promise<string | null> {
  const s = SettingsSession.get();
  try {
    await s.callCore<null>('setSchemaEnabled', [id, on]);
    await s.reloadConfig();
    return null;
  } catch (e) {
    return errText(e);
  }
}

/** 调整启用方案的顺序并重载。生效后键盘里的切换顺序随之改变 */
export async function setSchemaOrder(order: string[]): Promise<string | null> {
  const s = SettingsSession.get();
  try {
    await s.callCore<null>('setSchemaOrder', [order]);
    await s.reloadConfig();
    return null;
  } catch (e) {
    return errText(e);
  }
}

// ── 「在手机上隐藏」 ───────────────────────────────────────────

/**
 * 「在手机上隐藏」的方案集合（HiddenSchemas，存键盘配置 ui.android.hidden_schemas）。
 * 在方案设置页里改了，bump 一次，方案页 / 高级页的列表随 st.version 重读。
 */
export class HiddenSchemaState {
  static current(): Set<string> {
    return HiddenSchemas.parse(SettingsSession.get().userConfig.getString(HiddenSchemas.KEY, ''));
  }

  static set(id: string, hide: boolean): void {
    const s = SettingsSession.get();
    const cur = HiddenSchemaState.current();
    if (hide) {
      cur.add(id);
    } else {
      cur.delete(id);
    }
    s.userConfig.put(HiddenSchemas.KEY, HiddenSchemas.format(cur));
    s.bump();
  }
}

/** 方案设置页最下方的「在手机上隐藏」开关 */
@Component
export struct HideOnPhoneCard {
  schemeId: string = '';
  @Consume('settings') st: SettingsState;

  private on(): boolean {
    return this.st.version >= 0 && HiddenSchemaState.current().has(this.schemeId);
  }

  build() {
    SCard() {
      ToggleLine({
        title: '在手机上隐藏',
        summary: '不在方案列表和键盘切换里显示，可在方案页「高级」里找回；电脑端不受影响',
        checked: this.on(),
        onChange: (v: boolean): void => HiddenSchemaState.set(this.schemeId, v),
      })
    }
  }
}

// ── 列表 ──────────────────────────────────────────────────────

/** 拖动条：三道横线，放在可拖动行的最前面，提示这一行能长按拖动；锁定的行留空对齐 */
@Component
struct DragHandle {
  @Prop active: boolean = true;

  build() {
    Column() {
      if (this.active) {
        Divider().strokeWidth(1.5).color($r('app.color.s_summary')).lineCap(LineCapStyle.Round)
        Divider().strokeWidth(1.5).color($r('app.color.s_summary')).lineCap(LineCapStyle.Round)
          .margin({ top: 2.5 })
        Divider().strokeWidth(1.5).color($r('app.color.s_summary')).lineCap(LineCapStyle.Round)
          .margin({ top: 2.5 })
      }
    }
    .width(12)
    .height(9)
    .margin({ right: 10 })
  }
}

/**
 * 方案列表的一行：方案名（副标题写「正在使用」等）　开关 | 齿轮。
 * 点行或齿轮进该方案的设置页；开关只管启用 / 停用（停用的方案也能设置）。
 * sortable：有拖动条（已启用的可长按拖动，停用的留空对齐）；false = 不排序、没有拖动条。
 */
@Component
export struct SchemaListRow {
  @Prop title: string = '';
  @Prop summary: string = '';
  @Prop isOn: boolean = false;
  @Prop sortable: boolean = false;
  @Prop dragging: boolean = false;
  @Prop dy: number = 0;
  onToggle: (on: boolean) => void = (): void => {};
  onOpen: () => void = (): void => {};
  onHeight: (h: number) => void = (): void => {};
  onHold: () => void = (): void => {};
  onPull: (dy: number) => void = (): void => {};
  onRelease: () => void = (): void => {};

  build() {
    Row() {
      if (this.sortable) {
        DragHandle({ active: this.isOn })
      }
      Column() {
        Text(this.title).fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.s_title'))
        if (this.summary.length > 0) {
          Text(this.summary).fontSize(14).fontColor($r('app.color.s_summary')).margin({ top: 2 })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.isOn })
        .selectedColor($r('app.color.s_primary'))
        .onChange((on: boolean): void => {
          // 值回写（核心拒绝后列表重读）也会触发 onChange：与当前不同才算用户的操作
          if (on !== this.isOn) {
            this.onToggle(on);
          }
        })
      Divider().vertical(true).height(24).strokeWidth(1).color($r('app.color.s_divider')).margin({ left: 10, right: 6 })
      Row() {
        SymbolGlyph(SettingsSymbols.schemaSettings).fontSize(24).fontColor([$r('app.color.s_title')])
      }
      .width(40).height(40).justifyContent(FlexAlign.Center)
      .id('schemeGear:' + this.title)
      .accessibilityText('「' + this.title + '」的设置')
      .onClick((): void => this.onOpen())
    }
    .width('100%')
    .padding({ left: ROW_PAD, right: 8, top: 10, bottom: 10 })
    .backgroundColor(this.dragging ? $r('app.color.s_card_bg') : Color.Transparent)
    .shadow(this.dragging ? { radius: 12, color: '#33000000', offsetY: 2 } : { radius: 0 })
    .zIndex(this.dragging ? 1 : 0)
    .translate({ y: this.dragging ? this.dy : 0 })
    .onAreaChange((o: Area, n: Area): void => this.onHeight(Number(n.height)))
    .onClick((): void => this.onOpen())
    .gesture(GestureGroup(GestureMode.Sequence,
      LongPressGesture({ repeat: false, duration: 450 })
        .onAction((): void => this.onHold()),
      PanGesture({ direction: PanDirection.Vertical, distance: 1 })
        .onActionUpdate((e: GestureEvent): void => this.onPull(e.offsetY))
        .onActionEnd((): void => this.onRelease())
        .onActionCancel((): void => this.onRelease())))
  }
}

/** 方案页顶部：输入方案列表（启用、排序、进方案设置） */
@Component
export struct SchemaListSection {
  route: Route = new Route(null, null, null, '');
  @Consume('settings') @Watch('onVer') st: SettingsState;
  @State private installed: InstalledSchemaInfo[] = [];
  /** 可见方案的显示顺序；拖动期间由本组件自管，不依赖外部刷新 */
  @State private order: string[] = [];
  @State private activeId: string = '';
  @State private dragId: string = '';
  @State private dragDy: number = 0;
  private heights: Map<string, number> = new Map<string, number>();
  /** 换位时折算掉的偏移（手指累计位移 + 它 = 被拖行相对当前槽位的偏移） */
  private adj: number = 0;
  private loading: boolean = false;
  /** 核心拒绝启停时递增：开关控件的显示与实际值对不上，换 key 让行重建 */
  @State private epoch: number = 0;

  aboutToAppear(): void {
    this.reload();
  }

  onVer(): void {
    this.reload();
  }

  private async reload(): Promise<void> {
    if (this.loading) {
      return;
    }
    this.loading = true;
    try {
      const list = await loadInstalledSchemas();
      const active = await loadActiveSchemaId();
      if (this.dragId.length === 0) {
        this.installed = list;
        this.activeId = active;
        const hidden = HiddenSchemaState.current();
        this.order = list.filter((s: InstalledSchemaInfo): boolean => !hidden.has(s.id))
          .map((s: InstalledSchemaInfo): string => s.id);
      }
    } finally {
      this.loading = false;
    }
  }

  private rowOf(id: string): InstalledSchemaInfo | null {
    for (const s of this.installed) {
      if (s.id === id) {
        return s;
      }
    }
    return null;
  }

  private canDrag(id: string): boolean {
    const s = this.rowOf(id);
    return s !== null && s.enabled;
  }

  private labelOf(s: InstalledSchemaInfo): string {
    return s.name.length > 0 ? s.name : s.id;
  }

  private open(s: InstalledSchemaInfo): void {
    SettingsNav.openSub(this.route, schemeSub(s.id), this.labelOf(s));
  }

  private async toggle(s: InstalledSchemaInfo, on: boolean): Promise<void> {
    const err = await setSchemaEnabled(s.id, on);
    if (err !== null) {
      SettingsSession.get().toast(err);
      this.epoch++;
    }
    await this.reload();
    SettingsSession.get().refreshSchemas();
  }

  private startDrag(id: string): void {
    if (!this.canDrag(id) || this.dragId.length > 0) {
      return;
    }
    this.dragId = id;
    this.dragDy = 0;
    this.adj = 0;
    KeyVibrator.tap();
  }

  private moveDrag(id: string, raw: number): void {
    if (this.dragId !== id) {
      return;
    }
    const total = raw + this.adj;
    const step: DragStep = dragStep(this.order, id, total, this.heights, (x: string): boolean => this.canDrag(x));
    if (step.order !== this.order) {
      this.adj += step.offset - total;
      this.getUIContext().animateTo({ duration: 180 }, (): void => {
        this.order = step.order;
      });
    }
    this.dragDy = step.offset;
  }

  private async endDrag(id: string): Promise<void> {
    if (this.dragId !== id) {
      return;
    }
    this.dragDy = 0;
    this.dragId = '';
    const hidden = HiddenSchemaState.current();
    const enabledOrder = this.installed.filter((s: InstalledSchemaInfo): boolean => s.enabled)
      .map((s: InstalledSchemaInfo): string => s.id);
    const visible = this.order.filter((x: string): boolean => this.canDrag(x));
    const next = HiddenSchemas.mergeVisibleOrder(enabledOrder, hidden, visible);
    if (next.join(',') !== enabledOrder.join(',')) {
      const err = await setSchemaOrder(next);
      if (err !== null) {
        SettingsSession.get().toast(err);
      }
      await this.reload();
      SettingsSession.get().refreshSchemas();
    }
  }

  build() {
    if (this.installed.length > 0) {
      Column({ space: 12 }) {
        SmallTitle({ text: '输入方案 · 长按拖动排序' })
        SCard() {
          ForEach(this.order, (id: string) => {
            if (this.rowOf(id) !== null) {
              SchemaListRow({
                title: this.labelOf(this.rowOf(id) as InstalledSchemaInfo),
                summary: schemaRowSummary(this.rowOf(id) as InstalledSchemaInfo, this.activeId) ?? '',
                isOn: (this.rowOf(id) as InstalledSchemaInfo).enabled,
                sortable: true,
                dragging: this.dragId === id,
                dy: this.dragDy,
                onToggle: (on: boolean): void => {
                  this.toggle(this.rowOf(id) as InstalledSchemaInfo, on);
                },
                onOpen: (): void => this.open(this.rowOf(id) as InstalledSchemaInfo),
                onHeight: (h: number): void => {
                  this.heights.set(id, h);
                },
                onHold: (): void => this.startDrag(id),
                onPull: (dy: number): void => this.moveDrag(id, dy),
                onRelease: (): void => {
                  this.endDrag(id);
                },
              })
            }
          }, (id: string): string => id + ':' + this.epoch)
        }
      }
      .width('100%')
    }
  }
}
