// 统计页的概览区（对应安卓 settings/StatsSection.kt + StatsDevices.kt）：数字 + 近 30 天每日字数柱状图 + 清空。
// 数据形状照电脑版统计页，算法在核心（与电脑版同一份）。「启用输入统计」开关来自清单，画在本区之后。
//
// 与安卓的差异：
// - 柱状图用一排 Column 画（安卓用 Canvas），高度按区间最大值归一，没数据的日子画一条底线。
// - 设备名册：安卓经 SyncHub.command("list_devices")；这里经 RpcSyncClient 的同名命令，前提同样是
//   local/sync/settings.toml 存在（同步配置过）。取不到（同步句柄未建、命令失败）就只按设备号显示。
import { RpcSyncClient } from '../../ipc/RpcBackends';
import { ROOT_LOCAL } from '../../ipc/RpcMethods';
import {
  STATS_CHART_DAYS, chartBarHeights, chartCaption, chartMax, chartRange,
} from '../DictPagesLogic';
import {
  STATS_DEVICE_ALL, StatsDeviceOption, StatsRosterDevice, statsDeviceOptions, statsDeviceOrAll,
} from '../StatsDevices';
import { SyncDevice, parseDevices } from '../sync/SyncModel';
import { NavRow, ROW_PAD, SCard, SUMMARY_FP, SmallTitle, TITLE_FP, TitleSummary } from './SettingsChrome';
import { whenImeReady } from './DictScreens';
import { SettingsSession, errText, slog } from './SettingsSession';
import { SettingsSymbols } from './SettingsSymbols';

const BAR_AREA_HEIGHT = 120;

class SummaryRow {
  todayChars: number = 0;
  todayChinese: number = 0;
  todayEnglish: number = 0;
  totalChars: number = 0;
  activeDays: number = 0;
  dailyAvg: number = 0;
  streakCurrent: number = 0;
  streakMax: number = 0;
  weekChars: number = 0;
  monthChars: number = 0;
  todaySpeed: number = 0;
  overallSpeed: number = 0;
  maxSpeed: number = 0;
}

class DailyRow {
  date: string = '';
  total: number = 0;
  chinese: number = 0;
  english: number = 0;
}

/** 概览里的一行：左标题，右数值 + 小字补充 */
@Component
struct StatRow {
  @Prop title: string = '';
  @Prop value: string = '';
  @Prop detail: string = '';

  build() {
    Row() {
      Text(this.title).fontSize(TITLE_FP).fontColor($r('app.color.s_title')).layoutWeight(1)
      Column() {
        Text(this.value).fontSize(TITLE_FP).fontColor($r('app.color.s_title'))
        if (this.detail.length > 0) {
          Text(this.detail).fontSize(SUMMARY_FP).fontColor($r('app.color.s_summary'))
        }
      }
      .alignItems(HorizontalAlign.End)
    }
    .width('100%')
  }
}

@Component
export struct StatsSection {
  @State private loaded: boolean = false;
  @State private summary: SummaryRow | null = null;
  @State private days: DailyRow[] = [];
  @State private confirmClear: boolean = false;
  // 设备下拉：不持久化，每次进页面回到「全部设备」
  @State private device: string = STATS_DEVICE_ALL;
  @State private deviceIds: string[] = [];
  @State private roster: StatsRosterDevice[] | null = null;
  private seq: number = 0;

  aboutToAppear(): void {
    this.reload();
  }

  private async fetchRoster(): Promise<StatsRosterDevice[] | null> {
    try {
      const s = SettingsSession.get();
      const st = await s.rpc.stat(ROOT_LOCAL, 'sync/settings.toml');
      if (!st.exists) {
        return null;
      }
      const json = await new RpcSyncClient(s.rpc).command('list_devices', '');
      const list = parseDevices(json);
      if (list.length === 0) {
        return null;
      }
      return list.map((d: SyncDevice): StatsRosterDevice => new StatsRosterDevice(d.id, d.name, d.readable));
    } catch (e) {
      slog('取同步设备名册失败：' + errText(e));
      return null;
    }
  }

  private async reload(): Promise<void> {
    const my = ++this.seq;
    const s = SettingsSession.get();
    try {
      await whenImeReady();
      const ids = await s.callCore<string[]>('statsDevices', []);
      if (my !== this.seq) {
        return;
      }
      this.deviceIds = ids;
      // 选中的设备被清除了：回到全部设备
      const sel = statsDeviceOrAll(this.device, statsDeviceOptions(ids, null));
      if (sel !== this.device) {
        this.device = sel;
      }
      const range = chartRange(new Date());
      let got: SummaryRow | null = null;
      let daily: DailyRow[] = [];
      try {
        got = await s.callCore<SummaryRow | null>('statsSummaryFor', [this.device]);
        daily = await s.callCore<DailyRow[]>('statsDailyFor', [range.from, range.to, this.device]);
      } catch (e) {
        // 设备在取数间隙被清除：回到全部设备重取，不拿别的口径的数据配着当前下拉
        if (this.device !== STATS_DEVICE_ALL) {
          this.device = STATS_DEVICE_ALL;
          this.reload();
          return;
        }
        got = null;
        slog('读统计失败：' + errText(e));
      }
      if (my !== this.seq) {
        return;
      }
      this.summary = got;
      this.days = daily;
    } catch (e) {
      slog('读统计失败：' + errText(e));
      this.summary = null;
      this.days = [];
    }
    this.loaded = true;
    // 设备名册：后台取，取不到就只按设备号显示
    if (this.deviceIds.length > 0) {
      this.roster = await this.fetchRoster();
    }
  }

  private async clear(): Promise<void> {
    try {
      await SettingsSession.get().callCore<null>('statsClear', []);
    } catch (e) {
      SettingsSession.get().toast(errText(e));
    }
    this.reload();
  }

  private options(): StatsDeviceOption[] {
    return statsDeviceOptions(this.deviceIds, this.roster);
  }

  private deviceLabel(): string {
    for (const o of this.options()) {
      if (o.value === this.device) {
        return o.label;
      }
    }
    return '全部设备';
  }

  @Builder
  deviceMenu() {
    Menu() {
      ForEach(this.options(), (o: StatsDeviceOption) => {
        MenuItem({ content: o.label })
          .selected(o.value === this.device)
          .selectIcon(true)
          .onClick((): void => {
            if (o.value !== this.device) {
              this.device = o.value;
              this.reload();
            }
          })
      }, (o: StatsDeviceOption): string => o.value)
    }
  }

  private totals(): number[] {
    return this.days.map((d: DailyRow): number => d.total);
  }

  @Builder
  bars() {
    Row() {
      ForEach(chartBarHeights(this.totals(), BAR_AREA_HEIGHT), (h: number, i: number) => {
        Column() {
          Column()
            .width('60%')
            .height(h > 0 ? h : 2)
            .backgroundColor(h > 0 ? $r('app.color.s_primary') : $r('app.color.s_divider'))
        }
        .layoutWeight(1)
        .height(BAR_AREA_HEIGHT)
        .justifyContent(FlexAlign.End)
        .alignItems(HorizontalAlign.Center)
      }, (h: number, i: number): string => i + ':' + h)
    }
    .width('100%')
    .height(BAR_AREA_HEIGHT)
  }

  build() {
    Column({ space: 12 }) {
      if (!this.loaded) {
        SmallTitle({ text: '正在读取统计…' })
      } else if (this.summary === null) {
        SmallTitle({ text: '统计暂不可用（输入法核心未就绪）' })
      } else {
        if (this.options().length > 0) {
          SCard() {
            Row() {
              TitleSummary({ title: '设备' }).layoutWeight(1)
              Row() {
                Text(this.deviceLabel())
                  .fontSize(SUMMARY_FP)
                  .fontColor($r('app.color.s_summary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: 180 })
                SymbolGlyph(SettingsSymbols.dropdown).fontSize(14).fontColor([$r('app.color.s_summary')])
                  .margin({ left: 4 })
              }
            }
            .width('100%')
            .padding(ROW_PAD)
            .id('statsDevice')
            .bindMenu(this.deviceMenu())
          }
        }
        SmallTitle({ text: '概览' })
        SCard() {
          Column({ space: 12 }) {
            StatRow({
              title: '今日输入', value: this.summary.todayChars + ' 字',
              detail: '中 ' + this.summary.todayChinese + ' · 英 ' + this.summary.todayEnglish,
            })
            StatRow({
              title: '累计输入', value: this.summary.totalChars + ' 字', detail: this.summary.activeDays + ' 天',
            })
            StatRow({
              title: '日均输入', value: this.summary.dailyAvg + ' 字',
              detail: '连续 ' + this.summary.streakCurrent + ' 天，最长 ' + this.summary.streakMax + ' 天',
            })
            StatRow({ title: '本周 / 本月', value: this.summary.weekChars + ' / ' + this.summary.monthChars + ' 字' })
            StatRow({
              title: '打字速度', value: this.summary.todaySpeed + ' 字/分钟',
              detail: '平均 ' + this.summary.overallSpeed + ' · 历史最快 ' + this.summary.maxSpeed,
            })
          }
          .padding(ROW_PAD)
        }
        SmallTitle({ text: '近 ' + STATS_CHART_DAYS + ' 天' })
        SCard() {
          Column() {
            this.bars()
            Text(chartCaption(chartMax(this.totals())))
              .fontSize(SUMMARY_FP)
              .fontColor($r('app.color.s_summary'))
              .margin({ top: 8 })
          }
          .alignItems(HorizontalAlign.Start)
          .padding(ROW_PAD)
        }
        SmallTitle({ text: '数据' })
        SCard() {
          NavRow({
            title: this.confirmClear ? '再点一次确认清空' : '清空统计',
            summary: this.confirmClear ? '所有日期的输入统计都会删除，不能恢复' : '删除全部输入统计',
            onTap: (): void => {
              if (!this.confirmClear) {
                this.confirmClear = true;
              } else {
                this.confirmClear = false;
                this.clear();
              }
            },
          })
        }
      }
    }
    .width('100%')
  }
}
