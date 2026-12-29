// 开发期调试页：条区（BarView）+ 候选长按覆盖层（CandidatePopupLayer）+ 假 Listener 打 hilog（tag WindDev）。
// 打开：aa start -a EntryAbility -b com.windinput.ime --ps page pages/dev/BarDev
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BarModel } from '../../bar/BarModel';
import { BarView } from '../../bar/BarView';
import { CandidatePopupLayer } from '../../bar/CandidatePopupLayer';
import { PopupMenuItem } from '../../bar/CandidatePopupModel';
import { CandidateBarListener, BarViewListener, ToolbarAction } from '../../inputmethod/ViewContracts';
import type { CandidateTooltipInfo } from 'libwind_harmony.so';
import { TextSegment } from '../../keyboard/CandidateText';
import { ToolbarItem } from '../../keyboard/ToolbarItem';
import { SkinRuntime } from '../../skin/SkinRuntime';
import { BarHaptics } from '../../bar/BarHaptics';

const TAG: string = 'WindDev';
const DOMAIN: number = 0x0057;

function log(msg: string): void {
  hilog.info(DOMAIN, TAG, '%{public}s', msg);
}

const WORDS: string[] = ['你好', '你', '尼', '泥', '拟', '逆', '腻', '匿', '溺', '妮', '倪', '霓', '呢', '拧', '昵',
  '你们', '你的', '你好吗', '你说', '你看', '你来', '你去', '你要', '你想', '你会'];

function words(from: number, n: number): string[] {
  const out: string[] = [];
  for (let i = 0; i < n; i++) {
    out.push(`${WORDS[(from + i) % WORDS.length]}${from + i}`);
  }
  return out;
}

function comments(n: number): string[] {
  const out: string[] = [];
  for (let i = 0; i < n; i++) {
    out.push(i % 3 === 0 ? `ab${i}` : '');
  }
  return out;
}

class FakeBarListener extends BarViewListener {
  page: BarDevPage;

  constructor(page: BarDevPage) {
    super();
    this.page = page;
  }

  onToolbarAction(action: ToolbarAction): void {
    log(`BarViewListener.onToolbarAction(${ToolbarAction[action]})`);
  }

  onToggleExpanded(): void {
    log('BarViewListener.onToggleExpanded()');
    this.page.toggleExpanded();
  }

  onNeedMoreCandidates(): void {
    log('BarViewListener.onNeedMoreCandidates()');
    this.page.onNeedMore();
  }

  onPasteSuggestion(text: string): void {
    log(`BarViewListener.onPasteSuggestion(${text})`);
  }

  onToolbarItem(item: ToolbarItem): void {
    log(`BarViewListener.onToolbarItem(${item.id})`);
  }

  onBarTouch(down: boolean): void {
    log(`BarViewListener.onBarTouch(${down})`);
  }
}

class FakeCandidateListener extends CandidateBarListener {
  page: BarDevPage;

  constructor(page: BarDevPage) {
    super();
    this.page = page;
  }

  onCandidateSelected(index: number): void {
    log(`CandidateBarListener.onCandidateSelected(${index})`);
  }

  onCandidateLongPressed(index: number): void {
    log(`CandidateBarListener.onCandidateLongPressed(${index})`);
    this.page.showCandidateCard(index);
  }
}

@Entry
@Component
struct BarDevPage {
  @State bar: BarModel = new BarModel();
  @State dark: boolean = false;
  @State expanded: boolean = false;
  private barListener: FakeBarListener = new FakeBarListener(this);
  private candListener: FakeCandidateListener = new FakeCandidateListener(this);
  private loaded: number = 0;
  private total: number = 100;
  private autoAppend: boolean = true;

  aboutToAppear(): void {
    this.bar.setPinned(ToolbarItem.parse(ToolbarItem.DEFAULT_PINS));
    BarHaptics.tap = (): void => log('haptic.tap');
    BarHaptics.longPress = (): void => log('haptic.longPress');
    this.bar.popup.onDismissed = (): void => log('popup.onDismissed');
  }

  aboutToDisappear(): void {
    this.bar.dispose();
  }

  toggleExpanded(): void {
    this.expanded = !this.expanded;
    this.bar.setExpanded(this.expanded);
  }

  onNeedMore(): void {
    if (this.autoAppend && this.loaded < this.total) {
      const n = Math.min(24, this.total - this.loaded);
      this.bar.appendCandidates(words(this.loaded, n), comments(n));
      this.loaded += n;
      log(`dev.appended(${n}) loaded=${this.loaded}`);
    }
  }

  frame(n: number): void {
    this.loaded = n;
    this.bar.candidates.strip.total = this.total;
    this.bar.setCandidateFrame(words(0, n), 'ni hao', '拼', 1, 3, comments(n));
  }

  showCandidateCard(index: number): void {
    const title = index < this.bar.candidates.strip.items.length ? this.bar.candidates.strip.items[index] : '';
    const sections: CandidateTooltipInfo[] = [
      { title: '编码', inline: true, lines: ['nihao'] },
      { title: '拆字', inline: false, lines: [' 木 ', '第二行：很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长'] },
      { title: '释义', inline: false, lines: ['第一行释义', '第二行释义'] },
    ];
    this.bar.popup.showTooltip(title, sections, null,
      (): void => log(`popup.copy(${title})`),
      (): void => this.showCandidateMenu(index, title));
  }

  showCandidateMenu(index: number, title: string): void {
    const items: PopupMenuItem[] = [
      new PopupMenuItem('置顶', 'top', true),
      new PopupMenuItem('前移', 'up', true),
      new PopupMenuItem('固定到第 4', 'pin4', true),
      new PopupMenuItem('删除', 'del', true),
      new PopupMenuItem('恢复默认', 'reset', false),
      new PopupMenuItem('当前方案', 'cur', true, true),
      new PopupMenuItem('复制', 'copy', true),
    ];
    this.bar.popup.show(title, items, true, (item: PopupMenuItem): void => {
      log(`popup.pick(index=${index}, action=${item.action})`);
    });
  }

  @Builder
  btn(label: string, onTap: () => void) {
    Button(label)
      .fontSize(12)
      .height(30)
      .padding({ left: 8, right: 8 })
      .margin(2)
      .onClick(onTap)
  }

  build() {
    Column() {
      Flex({ wrap: FlexWrap.Wrap }) {
        this.btn('工具栏', () => this.frame(0))
        this.btn('30候选', () => this.frame(24))
        this.btn('零候选有码', () => {
          this.loaded = 0;
          this.bar.setCandidateFrame([], 'zzzzzzzzzzzzzzzzzzzzzzzzzzzzzz', '拼', 1, 1);
        })
        this.btn('分段', () => {
          this.bar.setCandidateFrame(['苹果', '平果', '评果'], 'pingguo', '拼', 1, 1, ['', 'xx', ''],
            [[new TextSegment('苹', null), new TextSegment('(ping)', TextSegment.ROLE_PINYIN_HINT),
              new TextSegment('果', null)], [], []]);
        })
        this.btn('rebuilt替换', () => {
          this.loaded = 48;
          this.bar.replaceCandidates(words(100, 48), comments(48));
        })
        this.btn('追加24', () => this.onNeedMore())
        this.btn('展开', () => this.toggleExpanded())
        this.btn('准备中', () => this.bar.setPreparing(true))
        this.btn('准备毕', () => this.bar.setPreparing(false))
        this.btn('无痕开', () => this.bar.setIncognito(true))
        this.btn('无痕关', () => this.bar.setIncognito(false))
        this.btn('页码', () => {
          this.bar.showPageNo = !this.bar.showPageNo;
          this.frame(24);
        })
        this.btn('圆底', () => {
          this.bar.iconChip = !this.bar.iconChip;
        })
        this.btn('5钉', () => this.bar.setPinned(ToolbarItem.parse('keyboard,emoji,clipboard,text_edit,temp_pinyin')))
        this.btn('剪贴板建议', () => {
          this.bar.suggestionTimeoutMs = 30000;
          this.bar.showClipSuggestion('复制的一段文字 https://example.com/very/long/url/that/should/ellipsize/at/end');
        })
        this.btn('建议3s', () => {
          this.bar.suggestionTimeoutMs = 3000;
          this.bar.showClipSuggestion('三秒后消失');
        })
        this.btn('字号15', () => this.bar.candidates.setTextSizeSp(15))
        this.btn('字号21', () => this.bar.candidates.setTextSizeSp(21))
        this.btn('字号24', () => this.bar.candidates.setTextSizeSp(24))
        this.btn('分隔线', () => this.bar.candidates.setShowDividers(!this.bar.candidates.showDividers))
        this.btn('深色', () => {
          this.dark = !this.dark;
          this.bar.setPalette(this.dark ? SkinRuntime.DEFAULT.dark : SkinRuntime.DEFAULT.light);
        })
        this.btn('菜单直给', () => this.showCandidateMenu(0, '你好'))
      }
      .width('100%')
      Blank().layoutWeight(1)
      // 假面板：顶部透明余量 24 + 条区 + 键区（几个假键，验证覆盖层确实拦住了下面的触摸）
      Stack({ alignContent: Alignment.TopStart }) {
        Column() {
          Row().height(24).width('100%')
          BarView({ model: this.bar, listener: this.barListener, candidateListener: this.candListener })
          Row() {
            ForEach(['q', 'w', 'e', 'r', 't'], (k: string) => {
              Text(k).layoutWeight(1).height(51).textAlign(TextAlign.Center)
                .backgroundColor(this.bar.palette.key).margin(2).borderRadius(8)
                .onClick(() => log(`fakeKey(${k})`))
            })
          }.width('100%')
          Row() {
            ForEach(['a', 's', 'd', 'f', 'g'], (k: string) => {
              Text(k).layoutWeight(1).height(51).textAlign(TextAlign.Center)
                .backgroundColor(this.bar.palette.key).margin(2).borderRadius(8)
                .onClick(() => log(`fakeKey(${k})`))
            })
          }.width('100%')
          Row() {
            ForEach(['z', 'x', 'c', 'v', 'b'], (k: string) => {
              Text(k).layoutWeight(1).height(51).textAlign(TextAlign.Center)
                .backgroundColor(this.bar.palette.key).margin(2).borderRadius(8)
                .onClick(() => log(`fakeKey(${k})`))
            })
          }.width('100%')
        }
        .width('100%')
        .backgroundColor(this.bar.palette.background)
        CandidatePopupLayer({ bar: this.bar, popup: this.bar.popup, topInset: 24 })
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
  }
}
