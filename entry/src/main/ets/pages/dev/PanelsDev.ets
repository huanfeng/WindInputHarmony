// 开发期调试页：承载键盘内功能面板（快捷面板、键盘选择、展开候选、符号、表情、剪贴板、文本编辑），
// 用假 Listener 打 hilog（tag WindDev），供模拟器上截屏 / 点击验证。顶部一排按钮切换显示哪个面板。
// 打开：aa start -a EntryAbility -b com.windinput.ime --ps page pages/dev/PanelsDev
//
// 面板容器贴在页面底部，上面留出一大块空白：退格上滑气泡画在面板自己的窗口范围内，
// 真机上这块空白对应面板顶部的透明余量。
import { hilog } from '@kit.PerformanceAnalysisKit';
import type { EngineCommand, LeadingReadingInfo } from 'libwind_harmony.so';
import {
  ClipboardWindowListener, EditAction, EmojiWindowListener, ExpandedCandidatesListener, KeyboardSelectListener,
  QuickPanelListener, QuickPanelTarget, SymbolWindowListener, TextEditingListener,
} from '../../inputmethod/ViewContracts';
import { BackspaceBubble, BackspaceGestureListener } from '../../keyboard/BackspaceGestureMachine';
import { TextSegment } from '../../keyboard/CandidateText';
import { ToolbarItem } from '../../keyboard/ToolbarItem';
import { SchemaEntry } from '../../core/SchemaEntry';
import { ClipboardFs, ClipboardStore } from '../../core/ClipboardStore';
import { RecentPrefs, RecentStore } from '../../core/RecentStore';
import { SymbolCategory } from '../../panels/SymbolPages';
import { KeyboardSelectModel, KeyboardSelectPanel } from '../../panels/KeyboardSelectPanel';
import { QuickPanel, QuickPanelModel } from '../../panels/QuickPanel';
import { ExpandedCandidatesModel, ExpandedCandidatesPanel } from '../../panels/ExpandedCandidatesPanel';
import { SymbolModel, SymbolPanel } from '../../panels/SymbolPanel';
import { EmojiModel, EmojiPanel } from '../../panels/EmojiPanel';
import { ClipboardModel, ClipboardPanel } from '../../panels/ClipboardPanel';
import { TextEditingModel, TextEditingPanel } from '../../panels/TextEditingPanel';
import { BackspaceBubbleView, PanelFeedback } from '../../panels/PanelUi';

const DOMAIN: number = 0x0057;
const TAG: string = 'WindDev';

@Observed
class DevLog {
  lines: string[] = [];
}

const devLog: DevLog = new DevLog();

function log(msg: string): void {
  hilog.info(DOMAIN, TAG, '%{public}s', msg);
  const next = devLog.lines.concat([msg]);
  devLog.lines = next.length > 5 ? next.slice(next.length - 5) : next;
}

/** 退格手势的假回调：每个回调都打一行，便于核对手势判定 */
class DevBackspace extends BackspaceGestureListener {
  private who: string;
  restorable: boolean = false;

  constructor(who: string) {
    super();
    this.who = who;
  }

  onDelete(): void {
    log(`${this.who}.backspace.onDelete`);
  }

  onSelect(count: number): void {
    log(`${this.who}.backspace.onSelect count=${count}`);
  }

  onSelectionDelete(): void {
    log(`${this.who}.backspace.onSelectionDelete`);
  }

  onDeleteBeforeCursor(): void {
    log(`${this.who}.backspace.onDeleteBeforeCursor`);
  }

  onClearAll(): void {
    log(`${this.who}.backspace.onClearAll`);
  }

  onRestoreDeleted(): void {
    log(`${this.who}.backspace.onRestoreDeleted`);
  }

  canRestoreDeleted(): boolean {
    return this.restorable;
  }
}

function cmdText(cmd: EngineCommand): string {
  return `kind=${cmd.kind} index=${cmd.index} id=${cmd.id}`;
}

// ── 快捷面板 ──

class DevQuickListener extends QuickPanelListener {
  pins: ToolbarItem[] = ToolbarItem.parse(ToolbarItem.DEFAULT_PINS);
  incognitoOn: boolean = false;
  forced: boolean = false;
  oneHandOn: boolean = false;
  tempPinyin: boolean = true;
  voice: boolean = true;

  onQuickCommand(cmd: EngineCommand): void {
    log(`Quick.onQuickCommand ${cmdText(cmd)}`);
  }

  onOpenPanel(target: QuickPanelTarget): void {
    log(`Quick.onOpenPanel ${QuickPanelTarget[target]}`);
  }

  onOpenSettings(): void {
    log('Quick.onOpenSettings');
  }

  onBackToKeyboard(): void {
    log('Quick.onBackToKeyboard');
  }

  onSwitchInputMethod(): void {
    log('Quick.onSwitchInputMethod');
  }

  voiceInputAvailable(): boolean {
    return this.voice;
  }

  onVoiceInput(): void {
    log('Quick.onVoiceInput');
  }

  incognito(): boolean {
    return this.incognitoOn;
  }

  incognitoForced(): boolean {
    return this.forced;
  }

  onToggleIncognito(): void {
    this.incognitoOn = !this.incognitoOn;
    log(`Quick.onToggleIncognito -> ${this.incognitoOn}`);
  }

  oneHand(): boolean {
    return this.oneHandOn;
  }

  onToggleOneHand(): void {
    this.oneHandOn = !this.oneHandOn;
    log(`Quick.onToggleOneHand -> ${this.oneHandOn}`);
  }

  toolbarPins(): ToolbarItem[] {
    return this.pins;
  }

  onToolbarPinsChanged(pins: ToolbarItem[]): void {
    this.pins = pins;
    log(`Quick.onToolbarPinsChanged ${ToolbarItem.format(pins)}`);
  }

  tempPinyinAvailable(): boolean {
    return this.tempPinyin;
  }

  onToolbarItemFromPanel(item: ToolbarItem): void {
    log(`Quick.onToolbarItemFromPanel ${item.id}`);
  }
}

// ── 键盘选择 ──

class DevKeyboardSelectListener extends KeyboardSelectListener {
  onQuickCommand(cmd: EngineCommand): void {
    log(`KeyboardSelect.onQuickCommand ${cmdText(cmd)}`);
  }

  quickSchemas(): SchemaEntry[] {
    return [
      new SchemaEntry(0, 'pinyin', '拼音', '拼', true),
      new SchemaEntry(1, 'shuangpin', '双拼', '双', false),
      new SchemaEntry(2, 'wubi86', '五笔86', '五', false),
      new SchemaEntry(3, 'english', '清风英文', '英', false),
    ];
  }

  onBackToKeyboard(): void {
    log('KeyboardSelect.onBackToKeyboard');
  }

  onKeyboardSelectSchema(index: number, t9: boolean): void {
    log(`KeyboardSelect.onKeyboardSelectSchema index=${index} t9=${t9}`);
  }

  t9CapableSchemas(_schemas: SchemaEntry[]): Set<string> {
    return new Set<string>(['pinyin', 'shuangpin']);
  }

  onKeyboardManage(): void {
    log('KeyboardSelect.onKeyboardManage');
  }
}

// ── 展开候选 ──

class DevExpandedListener extends ExpandedCandidatesListener {
  onNeedMore: () => void = (): void => {};

  onExpandedCandidateSelected(index: number): void {
    log(`Expanded.onExpandedCandidateSelected index=${index}`);
  }

  onExpandedCandidateLongPressed(index: number): void {
    log(`Expanded.onExpandedCandidateLongPressed index=${index}`);
  }

  onNeedMoreCandidates(): void {
    log('Expanded.onNeedMoreCandidates');
    this.onNeedMore();
  }

  onReadingTapped(reading: LeadingReadingInfo): void {
    log(`Expanded.onReadingTapped label=${reading.label} head=${reading.head} origLen=${reading.origLen}`);
  }
}

// ── 符号 / 表情 / 剪贴板 / 编辑 ──

class DevSymbolListener extends SymbolWindowListener {
  locked: boolean = false;
  bs: DevBackspace = new DevBackspace('Symbol');

  onSymbolSelected(symbol: string): void {
    log(`Symbol.onSymbolSelected ${symbol}`);
  }

  onSymbolBackspace(): void {
    log('Symbol.onSymbolBackspace');
  }

  symbolBackspaceGesture(): BackspaceGestureListener {
    return this.bs;
  }

  onSymbolBack(): void {
    log('Symbol.onSymbolBack');
  }

  isSymbolLocked(): boolean {
    return this.locked;
  }

  onSymbolLockChanged(locked: boolean): void {
    this.locked = locked;
    log(`Symbol.onSymbolLockChanged ${locked}`);
  }

  onSymbolPageShown(shown: boolean): void {
    log(`Symbol.onSymbolPageShown ${shown}`);
  }
}

class DevEmojiListener extends EmojiWindowListener {
  bs: DevBackspace = new DevBackspace('Emoji');

  onEmojiSelected(emoji: string): void {
    log(`Emoji.onEmojiSelected ${emoji}`);
  }

  onEmojiBackspace(): void {
    log('Emoji.onEmojiBackspace');
  }

  emojiBackspaceGesture(): BackspaceGestureListener {
    return this.bs;
  }

  onBackToKeyboard(): void {
    log('Emoji.onBackToKeyboard');
  }
}

class DevClipboardListener extends ClipboardWindowListener {
  onPasteText(text: string): void {
    log(`Clipboard.onPasteText ${text}`);
  }

  onPickImage(id: string): void {
    log(`Clipboard.onPickImage ${id}`);
  }

  onReadClip(): void {
    log('Clipboard.onReadClip');
  }

  onClipAccess(): void {
    log('Clipboard.onClipAccess');
  }

  onBackToKeyboard(): void {
    log('Clipboard.onBackToKeyboard');
  }
}

class DevEditListener extends TextEditingListener {
  selecting: boolean = false;
  bs: DevBackspace = new DevBackspace('Edit');

  onEditAction(action: EditAction): void {
    if (action === EditAction.TOGGLE_SELECT) {
      this.selecting = !this.selecting;
    }
    log(`TextEditing.onEditAction ${EditAction[action]}`);
  }

  isSelecting(): boolean {
    return this.selecting;
  }

  onBackToKeyboard(): void {
    log('TextEditing.onBackToKeyboard');
  }

  editBackspaceGesture(): BackspaceGestureListener {
    return this.bs;
  }
}

// ── 内存存储（调试页不落盘） ──

class MemClipFs implements ClipboardFs {
  files: Map<string, string> = new Map<string, string>();

  isFile(path: string): boolean {
    return this.files.has(path);
  }

  readText(path: string): string {
    return this.files.get(path) ?? '';
  }

  writeText(path: string, text: string): void {
    this.files.set(path, text);
  }

  rename(from: string, to: string): boolean {
    const v = this.files.get(from);
    if (v === undefined) {
      return false;
    }
    this.files.delete(from);
    this.files.set(to, v);
    return true;
  }
}

class MemPrefs implements RecentPrefs {
  map: Map<string, string> = new Map<string, string>();

  getString(key: string): string | null {
    return this.map.get(key) ?? null;
  }

  putString(key: string, value: string): void {
    this.map.set(key, value);
  }
}

function genCategory(name: string, prefix: string, count: number): SymbolCategory {
  const items: string[] = [];
  for (let i = 0; i < count; i++) {
    items.push(prefix + String.fromCharCode(0x4E00 + i));
  }
  return new SymbolCategory(name, items);
}

function genCands(from: number, count: number): string[] {
  const out: string[] = [];
  for (let i = 0; i < count; i++) {
    out.push('候选' + (from + i));
  }
  return out;
}

const PANEL_NAMES: string[] = ['快捷', '键盘选择', '展开候选', '符号', '表情', '剪贴板', '编辑'];

@Entry
@Component
struct PanelsDev {
  @State which: number = 0;
  @State logs: DevLog = devLog;
  @State quickModel: QuickPanelModel = new QuickPanelModel();
  @State selectModel: KeyboardSelectModel = new KeyboardSelectModel();
  @State expandedModel: ExpandedCandidatesModel = new ExpandedCandidatesModel();
  @State symbolModel: SymbolModel = new SymbolModel();
  @State emojiModel: EmojiModel = new EmojiModel();
  @State clipModel: ClipboardModel = new ClipboardModel();
  @State editModel: TextEditingModel = new TextEditingModel();
  private quickListener: DevQuickListener = new DevQuickListener();
  private selectListener: DevKeyboardSelectListener = new DevKeyboardSelectListener();
  private expandedListener: DevExpandedListener = new DevExpandedListener();
  private symbolListener: DevSymbolListener = new DevSymbolListener();
  private emojiListener: DevEmojiListener = new DevEmojiListener();
  private clipListener: DevClipboardListener = new DevClipboardListener();
  private editListener: DevEditListener = new DevEditListener();
  private clipStore: ClipboardStore = new ClipboardStore('/dev/clipboard.json', new MemClipFs());
  private emojiRecent: RecentStore = new RecentStore(new MemPrefs());
  private symbolRecent: RecentStore = new RecentStore(new MemPrefs());
  private candCount: number = 0;

  aboutToAppear(): void {
    PanelFeedback.tap = (): void => {
      log('feedback.tap');
    };
    this.clipStore.load();
    this.clipStore.add('第一条剪贴板内容');
    this.clipStore.add('第二条是一段比较长的剪贴板内容，用来检查最多两行、末尾省略的显示效果是否与安卓一致，再多写几个字凑数');
    this.clipStore.add('https://example.com/path');
    this.symbolModel.categories = [
      genCategory('中', '', 24), genCategory('英', 'a', 36), genCategory('括号', 'b', 12),
      genCategory('货币', 'c', 12), genCategory('数学', 'd', 40), genCategory('序号', 'e', 60),
      genCategory('箭头', 'f', 20),
    ];
    this.expandedListener.onNeedMore = (): void => {
      // 模拟核心 200ms 后给下一段（步长 60）
      setTimeout((): void => {
        this.expandedModel.appendCandidates(genCands(this.candCount, 60), [], []);
        this.candCount += 60;
        log(`dev: appended 60, total ${this.candCount}`);
      }, 200);
    };
    this.feedExpanded();
    // 读法栏先不开，用按钮切
  }

  private feedExpanded(): void {
    this.candCount = 80;
    const comments: string[] = [];
    const segs: TextSegment[][] = [];
    for (let i = 0; i < 80; i++) {
      comments.push(i % 5 === 0 ? 'abc' : '');
      segs.push(i === 2 ? [new TextSegment('苹', null), new TextSegment('ping', TextSegment.ROLE_PINYIN_HINT),
        new TextSegment('果', null)] : []);
    }
    this.expandedModel.setCandidates(genCands(0, 80), comments, segs);
  }

  private toggleReadings(): void {
    if (this.expandedModel.readings.length > 0) {
      this.expandedModel.setReadings([]);
      return;
    }
    const r1: LeadingReadingInfo = { label: 'ni', head: 'ni', origLen: 2, selected: true };
    const r2: LeadingReadingInfo = { label: 'li', head: 'li', origLen: 2, selected: false };
    const r3: LeadingReadingInfo = { label: 'nin', head: 'nin', origLen: 3, selected: false };
    this.expandedModel.setReadings([r1, r2, r3]);
  }

  @Builder
  devButton(label: string, onTap: () => void) {
    Text(label)
      .fontSize(13)
      .padding({ left: 8, right: 8, top: 5, bottom: 5 })
      .margin({ right: 4 })
      .backgroundColor('#DDDDDD')
      .borderRadius(6)
      .onClick(onTap)
  }

  @Builder
  extraButtons() {
    if (this.which === 0) {
      this.devButton('简繁显', () => {
        this.quickModel.s2tShown = !(this.quickModel.s2tShown ?? false);
        this.quickModel.refresh();
      })
      this.devButton('强制无痕', () => {
        this.quickListener.forced = !this.quickListener.forced;
        this.quickModel.refresh();
      })
      this.devButton('满5', () => {
        this.quickListener.pins = ToolbarItem.parse('keyboard,emoji,clipboard,text_edit,voice');
        this.quickModel.refresh();
      })
      this.devButton('空pins', () => {
        this.quickListener.pins = [];
        this.quickModel.refresh();
      })
    } else if (this.which === 2) {
      this.devButton('读法栏', () => this.toggleReadings())
      this.devButton('重建', () => {
        this.expandedModel.replaceCandidates(genCands(1000, 80), [], []);
        this.candCount = 80;
      })
      this.devButton('新一轮', () => this.feedExpanded())
    } else if (this.which === 5) {
      this.devButton('复制+1', () => {
        this.clipStore.offerClip('新复制 ' + Date.now() % 100000, false);
      })
    } else if (this.which === 3 || this.which === 4 || this.which === 6) {
      this.devButton('可恢复', () => {
        this.symbolListener.bs.restorable = !this.symbolListener.bs.restorable;
        this.emojiListener.bs.restorable = this.symbolListener.bs.restorable;
        this.editListener.bs.restorable = this.symbolListener.bs.restorable;
      })
    }
  }

  build() {
    Column() {
      Scroll() {
        Row() {
          ForEach(PANEL_NAMES, (name: string, i: number) => {
            Text(name)
              .fontSize(14)
              .padding({ left: 10, right: 10, top: 6, bottom: 6 })
              .margin({ right: 4 })
              .backgroundColor(i === this.which ? '#2F6FEB' : '#DDDDDD')
              .fontColor(i === this.which ? Color.White : Color.Black)
              .borderRadius(6)
              .onClick(() => {
                this.which = i;
              })
          }, (name: string) => name)
        }
        .padding({ left: 6, right: 6, top: 6 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')

      Row() {
        this.extraButtons()
      }
      .padding({ left: 6, top: 4 })
      .width('100%')

      Column() {
        ForEach(this.logs.lines, (line: string, i: number) => {
          Text(line).fontSize(11).fontColor('#333333').maxLines(1).width('100%')
        }, (line: string, i: number) => `${i}|${line}`)
      }
      .padding(6)
      .width('100%')
      .height(80)

      // 气泡的静态样张（真机手势里是跟手弹出的，这里便于截屏核对画法）
      if (this.which === 3) {
        Row() {
          BackspaceBubbleView({ choice: BackspaceBubble.IDLE })
          BackspaceBubbleView({ choice: BackspaceBubble.BEFORE })
          BackspaceBubbleView({ choice: BackspaceBubble.ALL })
          BackspaceBubbleView({ choice: BackspaceBubble.RESTORE_ARMED })
        }
        .margin({ top: 20 })
      }

      Blank()

      // 面板容器贴底：上面的大块空白即真机上面板顶部的透明余量（气泡画在其中）
      Column() {
        if (this.which === 0) {
          QuickPanel({ model: this.quickModel, listener: this.quickListener })
        } else if (this.which === 1) {
          KeyboardSelectPanel({ model: this.selectModel, listener: this.selectListener })
        } else if (this.which === 2) {
          ExpandedCandidatesPanel({ model: this.expandedModel, listener: this.expandedListener })
        } else if (this.which === 3) {
          SymbolPanel({ model: this.symbolModel, listener: this.symbolListener, recentStore: this.symbolRecent })
        } else if (this.which === 4) {
          EmojiPanel({ model: this.emojiModel, listener: this.emojiListener, recentStore: this.emojiRecent })
        } else if (this.which === 5) {
          ClipboardPanel({ model: this.clipModel, store: this.clipStore, listener: this.clipListener })
        } else {
          TextEditingPanel({ model: this.editModel, listener: this.editListener })
        }
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F5F5F5')
  }
}
