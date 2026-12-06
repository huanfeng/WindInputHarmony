// 快捷候选来源（对应安卓 settings/QuickSourcesSection.kt）：输入 → 快捷输入 →「快捷候选来源」，
// 快捷输入模式下出哪些候选。
//
// 每行一个来源：开关决定有无，右侧手柄按住上下拖动排序（越过相邻行的一半即换位，抬手保存），列表顺序即候选
// 优先级。底下恢复默认（弹框确认）。写的是核心 `schema.mix_modes` 里 quick_mix 的 members（电脑版设置
// 「快捷候选来源」同一份），写完 ReloadConfig 即时生效。
//
// 与安卓的差异：核心在输入法进程，读写经 RPC；安卓的 Mutex 写锁换成一条 Promise 链（写入按序做完，离开本页后
// 排着的写入照样做完）。拖动用手柄上的 PanGesture：ArkUI 给的是从起手算起的累计偏移，换位后要扣掉已换过的行高
// （安卓是逐帧增量）。
import {
  DragTarget, QUICK_HISTORY, QuickRow, quickDragTarget, quickMembers, quickMove, quickRows, quickSummary,
  quickToggle,
} from '../QuickSources';
import { SettingItem, SettingSource } from '../SettingsManifest';
import { DETAIL_QUICK_SOURCES } from '../SettingsScreens';
import { whenImeReady } from './DictScreens';
import { ItemRow } from './ItemRows';
import { NavRow, SCard, SmallTitle, ToggleLine, showConfirmDialog } from './SettingsChrome';
import { Route, SettingsNav } from './SettingsNav';
import { SettingsSession, SettingsState, errText } from './SettingsSession';
import { SettingsSymbols } from './SettingsSymbols';

class MembersInfo {
  found: boolean = false;
  current: string[] = [];
  defaults: string[] = [];
}

/** 读 quick_mix 的成员：current 为 null = 没有快捷输入实例 */
class Members {
  current: string[] | null;
  defaults: string[];

  constructor(current: string[] | null, defaults: string[]) {
    this.current = current;
    this.defaults = defaults;
  }
}

async function loadMembers(): Promise<Members> {
  await whenImeReady();
  const info = await SettingsSession.get().callCore<MembersInfo>('quickMixMembers', []);
  return info.found ? new Members(info.current, info.defaults) : new Members(null, info.defaults);
}

/** 排着的写入：一条链，保证按序做完 */
let writeChain: Promise<void> = Promise.resolve();

function historyMaxItem(): SettingItem {
  const it = new SettingItem('input', '快捷输入', 'schema.quick_input.history_max', SettingSource.ENGINE, 'int',
    '历史条数上限', '快捷输入历史最多保留的条数，超出后按「用得少、用得旧」自动清理。0 = 不限', null);
  it.min = 0;
  it.max = 10000;
  it.step = 50;
  it.unit = '条';
  return it;
}

// 详情页写完通知入口重读摘要（入口在「快捷输入」页上，返回时不会重建）
const memberListeners: Set<() => void> = new Set<() => void>();

function notifyMembersChanged(): void {
  memberListeners.forEach((cb: () => void): void => cb());
}

/** 「快捷输入」二级页底下的入口：摘要按优先级列出开着的来源 */
@Component
export struct QuickSourcesEntry {
  route: Route = new Route(null, null, null, '');
  @State private current: string[] | null = null;
  private listener: () => void = (): void => {
    this.load();
  };

  aboutToAppear(): void {
    memberListeners.add(this.listener);
    this.load();
  }

  aboutToDisappear(): void {
    memberListeners.delete(this.listener);
  }

  private load(): void {
    loadMembers().then((m: Members): void => {
      this.current = m.current;
    }).catch((e: Error): void => {
      this.current = null;
    });
  }

  build() {
    if (this.current !== null) {
      SCard() {
        NavRow({
          title: DETAIL_QUICK_SOURCES,
          summary: quickSummary(this.current as string[]),
          onTap: (): void => SettingsNav.openDetail(this.route, DETAIL_QUICK_SOURCES),
        })
      }
    }
  }
}

@Component
export struct QuickSourcesSection {
  @Consume('settings') st: SettingsState;
  @State private current: string[] | null = null;
  @State private defaults: string[] = [];
  @State private rows: QuickRow[] = [];
  @State private loaded: boolean = false;
  @State private dragging: string = '';
  @State private dragOffset: number = 0;
  // 拖动中已换位消耗掉的偏移（ArkUI 的手势偏移是从起手累计的）
  private consumed: number = 0;
  private heights: Map<string, number> = new Map<string, number>();

  aboutToAppear(): void {
    loadMembers().then((m: Members): void => {
      this.current = m.current;
      this.defaults = m.defaults;
      this.rows = m.current !== null ? quickRows(m.current) : [];
      this.loaded = true;
    }).catch((e: Error): void => {
      SettingsSession.get().toast(errText(e));
      this.loaded = true;
    });
  }

  /** 整列写回（界面行已由调用方更新）；失败时提示并按核心回读校正 */
  private save(next: string[]): void {
    if (this.current === null) {
      return;
    }
    this.current = next;
    const s = SettingsSession.get();
    writeChain = writeChain.then(async (): Promise<void> => {
      try {
        await s.callCore<null>('setQuickMixMembers', [next]);
        await s.reloadConfig();
        s.bump();
        notifyMembersChanged();
      } catch (e) {
        s.toast(errText(e));
        try {
          const m = await loadMembers();
          this.current = m.current;
          this.rows = m.current !== null ? quickRows(m.current) : [];
        } catch (e2) {
          // 回读也失败：保持界面现状
        }
      }
    });
  }

  private saveRows(next: QuickRow[]): void {
    const base = this.current;
    if (base === null) {
      return;
    }
    this.rows = next;
    this.save(quickMembers(base, next));
  }

  private rowHeights(): number[] {
    return this.rows.map((r: QuickRow): number => this.heights.get(r.source.id) ?? 0);
  }

  private onDragUpdate(id: string, offsetY: number): void {
    this.dragOffset = offsetY - this.consumed;
    const from = this.rows.findIndex((r: QuickRow): boolean => r.source.id === id);
    if (from < 0) {
      return;
    }
    const t: DragTarget = quickDragTarget(from, this.dragOffset, this.rowHeights());
    if (t.index !== from) {
      this.rows = quickMove(this.rows, from, t.index);
      // 换位后行已经落在新位置：把手指到新位置的距离留作剩余偏移
      this.consumed += this.dragOffset - t.offset;
      this.dragOffset = t.offset;
    }
  }

  private endDrag(): void {
    this.dragging = '';
    this.dragOffset = 0;
    this.consumed = 0;
    this.saveRows(this.rows);
  }

  private historyOn(): boolean {
    for (const r of this.rows) {
      if (r.source.id === QUICK_HISTORY && r.enabled) {
        return true;
      }
    }
    return false;
  }

  @Builder
  sourceRow(row: QuickRow) {
    Row() {
      ToggleLine({
        title: row.source.title,
        summary: row.source.hint,
        checked: row.enabled,
        onChange: (on: boolean): void => {
          this.saveRows(quickToggle(this.rows, this.rows.findIndex((r: QuickRow): boolean =>
            r.source.id === row.source.id), on));
        },
      }).layoutWeight(1)
      // 拖动手柄：命中区比字大，免得手指够不着
      Text('≡')
        .fontSize(26)
        .fontColor($r('app.color.s_summary'))
        .width(56)
        .alignSelf(ItemAlign.Stretch)
        .textAlign(TextAlign.Center)
        .id('quickHandle:' + row.source.id)
        .accessibilityText('拖动排序 ' + row.source.title)
        .gesture(
          PanGesture({ direction: PanDirection.Vertical, distance: 2 })
            .onActionStart((): void => {
              this.dragging = row.source.id;
              this.dragOffset = 0;
              this.consumed = 0;
            })
            .onActionUpdate((e: GestureEvent): void => {
              this.onDragUpdate(row.source.id, e.offsetY);
            })
            .onActionEnd((): void => this.endDrag())
            .onActionCancel((): void => this.endDrag())
        )
    }
    .width('100%')
    .constraintSize({ minHeight: 56 })
    .zIndex(this.dragging === row.source.id ? 1 : 0)
    .translate({ y: this.dragging === row.source.id ? this.dragOffset : 0 })
    .backgroundColor(this.dragging === row.source.id ? $r('app.color.s_primary_tint') : Color.Transparent)
    .onAreaChange((o: Area, n: Area): void => {
      this.heights.set(row.source.id, n.height as number);
    })
  }

  build() {
    Column({ space: 12 }) {
      if (this.loaded) {
        if (this.current === null) {
          SCard() {
            NavRow({ title: '没有快捷输入', summary: '配置里找不到快捷输入（quick_mix）实例，或输入法核心未就绪' })
          }
        } else {
          SmallTitle({ text: '关掉的来源不再出候选 · 顺序即优先级' })
          SCard() {
            Column() {
              ForEach(this.rows, (row: QuickRow) => {
                this.sourceRow(row)
              }, (row: QuickRow): string => row.source.id)
            }
          }
          // 历史来源开着才有条数上限可调
          if (this.historyOn() && SettingsSession.get().values.available(historyMaxItem())) {
            SmallTitle({ text: '快捷输入历史' })
            SCard() {
              ItemRow({
                item: historyMaxItem(),
                values: SettingsSession.get().values,
                writer: SettingsSession.get(),
                ver: this.st.version,
              })
            }
          }
          SCard() {
            NavRow({
              title: '恢复默认',
              summary: quickSummary(this.defaults),
              icon: SettingsSymbols.reset,
              onTap: (): void => {
                showConfirmDialog(this.getUIContext(), '恢复默认',
                  '候选来源与顺序回到出厂设置：' + quickSummary(this.defaults), '恢复', (): void => {
                    this.rows = quickRows(this.defaults);
                    this.save(this.defaults);
                  });
              },
            })
          }
        }
      }
    }
    .width('100%')
  }
}
