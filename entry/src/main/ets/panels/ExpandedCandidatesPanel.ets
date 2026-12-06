// 展开式候选面板（移植自安卓 panels/ExpandedCandidatesWindow.kt）：条区的展开钮进入，整个面板区网格铺开
// 全部候选（中文重码刚需）。
//
// 不套 PanelScaffold：它没有自己的标题栏与返回按钮——选中即原位返回，或点条区尾格返回。
// 所以本面板保留条区（安卓 keepsBar），视图高度只取键盘四行而非整体面板高，否则条区没让位、这里又按整体高
// 铺开，IME 窗口会被顶高一条。
//
// 网格 4 列（有读法栏时 3 列，栏宽为屏宽的 22%），格高 46、字号 18；滚到距底 3 行内且核心那边还有更多
// 时请求续取（onNeedMoreCandidates，loadingMore 防重复）；续取到货只通知新增区间，不整体刷新。
import type { LeadingReadingInfo } from 'libwind_harmony.so';
import { Palette } from '../keyboard/Palette';
import { currentPalette } from '../keyboard/PaletteResolve';
import { CandidateText, TextSegment } from '../keyboard/CandidateText';
import { ExpandedCandidatesListener } from '../inputmethod/ViewContracts';
import { ExpandedCandidatesData } from './ExpandedCandidatesData';
import { PanelMetrics } from './PanelMetrics';
import { PanelFeedback } from './PanelUi';

/** 一格候选的渲染数据（LazyForEach 的元素；key 含内容，内容变了才会重建） */
export class CandItem {
  index: number;
  text: string;
  comment: string;
  segments: TextSegment[] | null;
  key: string;

  constructor(index: number, text: string, comment: string, segments: TextSegment[] | null) {
    this.index = index;
    this.text = text;
    this.comment = comment;
    this.segments = segments;
    this.key = `${index}|${text}|${comment}|${segments === null ? '' : CandidateText.display(text, segments)}`;
  }
}

/** 一段带样式的文字（候选正文、提示段、注释） */
class SpanPart {
  text: string;
  color: number;
  size: number;

  constructor(text: string, color: number, size: number) {
    this.text = text;
    this.color = color;
    this.size = size;
  }
}

/** LazyForEach 数据源：按下标取，增量通知（安卓 notifyItemRangeInserted） */
export class CandidateDataSource implements IDataSource {
  private data: ExpandedCandidatesData;
  private listeners: DataChangeListener[] = [];

  constructor(data: ExpandedCandidatesData) {
    this.data = data;
  }

  totalCount(): number {
    return this.data.items.length;
  }

  getData(index: number): CandItem {
    return new CandItem(index, this.data.items[index], this.data.commentAt(index), this.data.segmentsAt(index));
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const i = this.listeners.indexOf(listener);
    if (i >= 0) {
      this.listeners.splice(i, 1);
    }
  }

  notifyReload(): void {
    this.listeners.forEach((l: DataChangeListener): void => l.onDataReloaded());
  }

  notifyAdded(from: number, count: number): void {
    for (let i = 0; i < count; i++) {
      const idx = from + i;
      this.listeners.forEach((l: DataChangeListener): void => l.onDataAdd(idx));
    }
  }
}

/** 展开候选面板的状态（安卓 ExpandedCandidatesWindow 被服务调用的 setCandidates / replaceCandidates / appendCandidates / setReadings） */
@Observed
export class ExpandedCandidatesModel {
  palette: Palette = currentPalette();
  readings: LeadingReadingInfo[] = [];
  data: ExpandedCandidatesData = new ExpandedCandidatesData();
  source: CandidateDataSource = new CandidateDataSource(this.data);
  /** 视图挂上后设：滚回顶部 */
  scrollToTop: () => void = (): void => {};

  /** 会话候选更新入口（附着与否都先存着）：新一轮候选，回到顶部 */
  setCandidates(items: string[], comments: string[] = [], segments: TextSegment[][] = []): void {
    this.data.submit(items, comments, segments);
    this.source.notifyReload();
    this.scrollToTop();
  }

  /** 核心扩容重建后整份替换，不回到顶部（用户正往下滑） */
  replaceCandidates(items: string[], comments: string[], segments: TextSegment[][] = []): void {
    this.data.submit(items, comments, segments);
    this.source.notifyReload();
  }

  /** 续取到货：只通知新增区间，不整体刷新（整体刷新会让正在滑动的列表一顿，滚动位置也保不住） */
  appendCandidates(more: string[], moreComments: string[] = [], moreSegments: TextSegment[][] = []): void {
    const from = this.data.append(more, moreComments, moreSegments);
    if (from >= 0) {
      this.source.notifyAdded(from, more.length);
    }
  }

  /** 读法栏数据到达（附着与否都先存着）。空 = 没得选（非全拼 / 只有一种读法），栏收起、网格恢复四列 */
  setReadings(list: LeadingReadingInfo[]): void {
    this.readings = list;
  }
}

@Component
export struct ExpandedCandidatesPanel {
  @ObjectLink model: ExpandedCandidatesModel;
  listener: ExpandedCandidatesListener | null = null;
  private scroller: Scroller = new Scroller();
  private lastVisible: number = -1;
  private lastDy: number = 0;

  aboutToAppear(): void {
    this.model.scrollToTop = (): void => {
      try {
        this.scroller.scrollToIndex(0);
      } catch (e) {
        // 网格还没挂上：本来就在顶部
      }
    };
  }

  aboutToDisappear(): void {
    this.model.scrollToTop = (): void => {};
  }

  private spanCount(): number {
    return this.model.readings.length > 0 ? PanelMetrics.EXPANDED_COLUMNS_WITH_READINGS : PanelMetrics.EXPANDED_COLUMNS;
  }

  private checkPrefetch(): void {
    if (this.model.data.takePrefetch(this.lastVisible, this.lastDy, this.spanCount()) && this.listener !== null) {
      this.listener.onNeedMoreCandidates();
    }
  }

  /** 正文（有分段时提示段只换颜色、字号与正文相同）+ 字后跟小一号灰字的注释 */
  private parts(it: CandItem): SpanPart[] {
    const p = this.model.palette;
    const out: SpanPart[] = [];
    if (it.segments === null || it.segments.length === 0) {
      out.push(new SpanPart(it.text, p.text, 18));
    } else {
      for (const s of it.segments) {
        out.push(new SpanPart(s.text, CandidateText.isHint(s) ? CandidateText.hintColor(p) : p.text, 18));
      }
    }
    if (it.comment.length > 0) {
      // 与候选栏同一种排法：字后跟小一号灰字（码表剩余编码 / 拼音反查码）
      out.push(new SpanPart(' ', p.text, 18));
      out.push(new SpanPart(it.comment, p.hint, 18 * 0.6));
    }
    return out;
  }

  @Builder
  cell(it: CandItem) {
    Text() {
      ForEach(this.parts(it), (s: SpanPart) => {
        Span(s.text).fontColor(s.color).fontSize(s.size)
      }, (s: SpanPart, i: number) => `${i}|${s.text}`)
    }
    .width('100%')
    .height(PanelMetrics.EXPANDED_CELL_HEIGHT)
    .textAlign(TextAlign.Center)
    .maxLines(2)
    .textOverflow({ overflow: TextOverflow.Clip })
    .onClick(() => {
      PanelFeedback.tap();
      if (this.listener !== null) {
        this.listener.onExpandedCandidateSelected(it.index);
      }
    })
    .gesture(LongPressGesture().onAction(() => {
      if (this.listener !== null) {
        this.listener.onExpandedCandidateLongPressed(it.index);
      }
    }))
  }

  /** 读法栏：最前面那个单元的几种读法，点一个候选就按它重算（编码不动） */
  @Builder
  readingColumn() {
    Scroll() {
      Column() {
        ForEach(this.model.readings, (r: LeadingReadingInfo) => {
          Text(r.label)
            .fontSize(17)
            .fontColor(r.selected ? this.model.palette.accentText : this.model.palette.text)
            .width('100%')
            .height(PanelMetrics.READING_ROW_HEIGHT)
            .padding({ left: 14, right: 6 })
            .textAlign(TextAlign.Start)
            .backgroundColor(r.selected ? this.model.palette.accentSoft : Color.Transparent)
            .borderRadius(8)
            .onClick(() => {
              PanelFeedback.tap();
              if (this.listener !== null) {
                this.listener.onReadingTapped(r);
              }
            })
        }, (r: LeadingReadingInfo, i: number) => `${i}|${r.head}|${r.label}|${r.selected}`)
      }
      .width('100%')
      .padding({ left: 4, right: 4 })
    }
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
    .width(`${PanelMetrics.READING_COLUMN_RATIO * 100}%`)
    .height('100%')
    .backgroundColor(this.model.palette.background)
  }

  build() {
    Row() {
      if (this.model.readings.length > 0) {
        this.readingColumn()
      }
      Grid(this.scroller) {
        LazyForEach(this.model.source, (it: CandItem) => {
          GridItem() {
            this.cell(it)
          }
        }, (it: CandItem) => it.key)
      }
      .columnsTemplate(this.model.readings.length > 0 ? '1fr 1fr 1fr' : '1fr 1fr 1fr 1fr')
      .scrollBar(BarState.Off)
      .layoutWeight(1)
      .height('100%')
      .backgroundColor(this.model.palette.panelBackground)
      .onScrollIndex((_first: number, last: number) => {
        this.lastVisible = last;
        this.checkPrefetch();
      })
      .onDidScroll((delta: number, _state: ScrollState) => {
        this.lastDy = delta;
        this.checkPrefetch();
      })
    }
    .width('100%')
    // 条区留着，故只占键盘四行的高度，前后总高不变、键盘不跳
    .height(PanelMetrics.keyboardHeight())
  }
}
