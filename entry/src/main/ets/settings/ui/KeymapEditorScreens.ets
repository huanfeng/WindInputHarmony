// 键盘布局页的「自定义键位」入口与编辑页（对应安卓 settings/KeymapEditorSection.kt）。
//
// 键盘缩略图里点一个键，改它的上滑 / 下滑 / 长按气泡。改动只存内存，**离开本页才落盘**（避免半成品被键盘
// 读到），落到 mobile/keymap_editor.toml；与用户手写的 keymap.toml 分开：本页整份重写前者，不动后者，叠加
// 时手写的优先。默认键位一个字都不改：没编辑过的键、点了「恢复默认」的手势都不在文件里。
//
// 与安卓的差异：设置 App 在另一个进程，键位文件与布局（出厂 / 用户覆盖）都经 file.* RPC 读写；
// 键盘缩略图用 file.resolveData 取 layouts/qwerty.toml（mobile 覆盖优先、data 兜底），再走与键盘同一套
// LayoutRepository + LayoutTweaks。
import { TomlTable } from '../../common/Toml';
import { DataFile, LayoutRepository } from '../../keyboard/LayoutRepository';
import { KeyActionKind, KeyboardLayer, KeyDef, isLetterChar } from '../../keyboard/KeyboardLayout';
import { BOTTOM_SPLIT, LayoutTweaks, NUMBER_PAD9 } from '../../keyboard/LayoutTweaks';
import { Gesture, GestureOverride, KeyOutput } from '../../keyboard/keymap/Keymap';
import { KeymapMerge } from '../../keyboard/keymap/KeymapMerge';
import { KeymapParser } from '../../keyboard/keymap/KeymapParser';
import { FileText, M_FILE_RESOLVE, ROOT_MOBILE, ResolvedData } from '../../ipc/RpcMethods';
import {
  EditKind, FUNC_CHOICES, GestureEdits, KEYMAP_EDITOR_FILE, KEYMAP_HINT_NO_SELECTION, KEYMAP_NOTE_HAND_WRITTEN,
  QUICK_SYMBOLS, TEMPLATE_CHOICES, bubbleFromString, bubbleToString, editKindLabel, editorFileText, editsOfLayers,
  inputOf, keyEditable, keymapEntrySummary, keymapResetAllText, kindOf, outputOf, withGesture,
} from '../KeymapEditModel';
import { SUB_KEYMAP_EDITOR } from '../SettingsActivity';
import { ImeStatusNote } from './ManifestScreens';
import { waitLoaded } from './SectionLoad';
import { NavRow, ROW_PAD, SCard, SUMMARY_FP, SmallTitle, showConfirmDialog } from './SettingsChrome';
import { Route, SettingsNav } from './SettingsNav';
import { SettingsSession, SettingsState, errText, parseToml, slog } from './SettingsSession';
import { SettingsSymbols } from './SettingsSymbols';

const KEYMAP_HAND_FILE: string = 'keymap.toml';
const EDIT_KINDS: EditKind[] = [EditKind.NONE, EditKind.TEXT, EditKind.TEMPLATE, EditKind.PHRASE, EditKind.FUNC];

/** 已存盘的自定义键数（入口副标题用）；-1 = 还没读到 */
let savedCount: number = -1;

/** 落盘按序提交：离开本页后排着的写入照常做完，再次进入先等它 */
let persistChain: Promise<void> = Promise.resolve();

function persistEdits(edits: GestureEdits): void {
  const text = editorFileText(edits);
  const count = edits.size;
  persistChain = persistChain.then(async (): Promise<void> => {
    const s = SettingsSession.get();
    if (text === null) {
      await s.rpc.remove(ROOT_MOBILE, KEYMAP_EDITOR_FILE);
    } else {
      await s.rpc.writeText(ROOT_MOBILE, KEYMAP_EDITOR_FILE, text);
    }
    savedCount = count;
    s.bump();
  }).catch((e: Error): void => {
    slog('写 keymap_editor.toml 失败：' + errText(e));
    SettingsSession.get().toast('保存键位失败：' + errText(e));
  });
}

async function readEdits(file: string): Promise<GestureEdits> {
  const f: FileText = await SettingsSession.get().rpc.readText(ROOT_MOBILE, file);
  if (!f.stat.exists || f.stat.dir) {
    return new Map<string, Map<Gesture, GestureOverride>>();
  }
  return editsOfLayers(KeymapParser.parseText(f.text, parseToml).layers);
}

class MemDataFile implements DataFile {
  readonly path: string;
  private text: string;

  constructor(path: string, text: string) {
    this.path = path;
    this.text = text;
  }

  isFile(): boolean {
    return true;
  }

  lastModified(): number {
    return 1;
  }

  length(): number {
    return this.text.length;
  }

  readText(): string {
    return this.text;
  }
}

/** 字母层键位（与键盘同源：用户 / 出厂布局文件，再套底行 / 数字页设置） */
async function loadLetterRows(): Promise<KeyDef[][]> {
  const s = SettingsSession.get();
  let file: DataFile | null = null;
  try {
    const t = await s.rpc.call(M_FILE_RESOLVE, JSON.stringify({ path: 'layouts/qwerty.toml' }));
    const r = JSON.parse(t) as ResolvedData;
    if (r.root.length > 0) {
      file = new MemDataFile(r.root + '/layouts/qwerty.toml', r.text);
    }
  } catch (e) {
    slog('读 qwerty 布局失败，用内置：' + errText(e));
  }
  const repo = new LayoutRepository((rel: string): DataFile | null => file, (text: string): TomlTable => parseToml(text),
    (m: string): void => slog(m));
  return LayoutTweaks.apply(repo.rows(KeyboardLayer.LETTERS), KeyboardLayer.LETTERS,
    s.userConfig.getString('ui.android.bottom_row', BOTTOM_SPLIT),
    s.userConfig.getString('ui.android.number_page', NUMBER_PAD9));
}

// ── 入口（键盘布局页底部） ─────────────────────────────────────

@Component
export struct KeymapEditorEntry {
  route: Route = new Route(null, null, null, '');
  @Consume('settings') st: SettingsState;

  aboutToAppear(): void {
    this.reload();
  }

  private async reload(): Promise<void> {
    if (!await waitLoaded()) {
      return;
    }
    try {
      await persistChain;
      savedCount = (await readEdits(KEYMAP_EDITOR_FILE)).size;
      SettingsSession.get().bump();
    } catch (e) {
      slog('读自定义键位数失败：' + errText(e));
    }
  }

  private summary(): string {
    return this.st.version >= 0 ? keymapEntrySummary(Math.max(savedCount, 0)) : '';
  }

  build() {
    Column({ space: 12 }) {
      SmallTitle({ text: '自定义键位' })
      SCard() {
        NavRow({
          title: SUB_KEYMAP_EDITOR,
          summary: this.summary(),
          onTap: (): void => SettingsNav.openSub(this.route, SUB_KEYMAP_EDITOR),
        })
      }
    }
    .width('100%')
  }
}

// ── 小零件 ─────────────────────────────────────────────────────

/** 一个可点的小块（类型、功能名、模板、符号） */
@Component
struct Chip {
  @Prop text: string = '';
  @Prop selected: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Text(this.text)
      .fontSize(14)
      .fontColor($r('app.color.s_title'))
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .borderRadius(8)
      .backgroundColor(this.selected ? $r('app.color.s_primary_tint') : $r('app.color.s_chip_bg'))
      .id('chip:' + this.text)
      .onClick((): void => this.onTap())
  }
}

/** 键盘缩略图里的一个键：圆点 = 已自定义；退格 / 占位不可选 */
@Component
struct KeyCell {
  @Prop label: string = '';
  @Prop selected: boolean = false;
  @Prop edited: boolean = false;
  @Prop editable: boolean = true;
  keyId: string = '';
  onTap: () => void = (): void => {};

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Text(this.label)
        .fontSize(13)
        .fontColor($r('app.color.s_title'))
        .opacity(this.editable ? 1 : 0.4)
        .maxLines(1)
        .width('100%')
        .height('100%')
        .textAlign(TextAlign.Center)
      if (this.edited) {
        Column().width(6).height(6).borderRadius(3).backgroundColor($r('app.color.s_primary')).margin(3)
      }
    }
    .width('100%')
    .height(40)
    .borderRadius(6)
    .backgroundColor(this.selected ? $r('app.color.s_primary_tint') : $r('app.color.s_chip_bg'))
    .opacity(this.editable ? 1 : 0.6)
    .id('key:' + this.keyId)
    .onClick((): void => {
      if (this.editable) {
        this.onTap();
      }
    })
  }
}

@Component
struct HandWrittenNote {
  build() {
    Text(KEYMAP_NOTE_HAND_WRITTEN).fontSize(12).fontColor($r('app.color.s_summary')).width('100%')
  }
}

/** 横向可滑动的一排小块 */
@Component
struct ChipScroll {
  @BuilderParam content: () => void;

  build() {
    Scroll() {
      Row({ space: 4 }) {
        this.content()
      }
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
  }
}

/** 上滑 / 下滑的一行：类型 + 输入 + 恢复默认 */
@Component
struct GestureRow {
  @Prop title: string = '';
  current: KeyOutput | null = null;
  handWritten: boolean = false;
  onChange: (o: KeyOutput | null) => void = (o: KeyOutput | null): void => {};
  registerQuick: (cb: (s: string) => void) => void = (cb: (s: string) => void): void => {};
  @State private kind: EditKind = EditKind.NONE;
  @State private input: string = '';

  aboutToAppear(): void {
    this.kind = kindOf(this.current);
    this.input = inputOf(this.current);
  }

  private commit(k: EditKind, text: string): void {
    this.kind = k;
    this.input = text;
    this.onChange(outputOf(k, text));
  }

  /** 换类型时清掉不合法的旧输入（功能名只能从下面选） */
  private switchTo(k: EditKind): void {
    let text = this.input;
    if (k !== this.kind) {
      text = k === EditKind.FUNC || this.kind === EditKind.FUNC ? '' : this.input;
    }
    this.commit(k, text);
  }

  private label(): string {
    if (this.kind === EditKind.TEMPLATE) {
      return '模板（{date} {time} {weekday} …）';
    }
    return this.kind === EditKind.PHRASE ? '命令短语的编码' : '上屏的字符或文本';
  }

  build() {
    Column({ space: 6 }) {
      Row() {
        Text(this.title).fontSize(15).fontColor($r('app.color.s_title')).layoutWeight(1)
        if (this.kind !== EditKind.NONE) {
          Text('恢复默认')
            .fontSize(SUMMARY_FP)
            .fontColor($r('app.color.s_primary'))
            .padding(6)
            .id('reset:' + this.title)
            .onClick((): void => this.commit(EditKind.NONE, ''))
        }
      }
      .width('100%')
      ChipScroll() {
        ForEach(EDIT_KINDS, (k: EditKind) => {
          Chip({
            text: editKindLabel(k),
            selected: this.kind === k,
            onTap: (): void => this.switchTo(k),
          })
        }, (k: EditKind): string => this.title + k)
      }
      if (this.kind === EditKind.FUNC) {
        ChipScroll() {
          ForEach(FUNC_CHOICES, (f: string) => {
            Chip({
              text: KeymapMerge.funcLabel(f),
              selected: this.input === f,
              onTap: (): void => this.commit(EditKind.FUNC, f),
            })
          }, (f: string): string => this.title + f)
        }
      } else if (this.kind !== EditKind.NONE) {
        if (this.kind === EditKind.TEMPLATE) {
          ChipScroll() {
            ForEach(TEMPLATE_CHOICES, (t: string) => {
              Chip({
                text: t,
                selected: this.input === t,
                onTap: (): void => this.commit(EditKind.TEMPLATE, t),
              })
            }, (t: string): string => this.title + t)
          }
        }
        TextInput({ text: this.input, placeholder: this.label() })
          .height(44)
          .fontSize(15)
          .backgroundColor($r('app.color.s_field_bg'))
          .id('input:' + this.title)
          .onChange((v: string): void => {
            if (v !== this.input) {
              this.commit(this.kind, v);
            }
          })
          .onFocus((): void => this.registerQuick((s: string): void => this.commit(this.kind, this.input + s)))
      }
      if (this.handWritten) {
        HandWrittenNote()
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

/** 长按气泡：一个输入框，每个字符一项 */
@Component
struct BubbleRow {
  current: GestureOverride | null = null;
  handWritten: boolean = false;
  hasBubble: boolean = false;
  onChange: (o: GestureOverride | null) => void = (o: GestureOverride | null): void => {};
  registerQuick: (cb: (s: string) => void) => void = (cb: (s: string) => void): void => {};
  @State private input: string = '';
  @State private active: boolean = false;

  aboutToAppear(): void {
    this.input = this.current === null ? '' : bubbleToString(this.current.bubble);
    this.active = this.current !== null;
  }

  private commit(text: string, on: boolean): void {
    this.input = text;
    this.active = on;
    // 打开却一个字没写 = 不覆盖（不把「清空气泡」当成默认动作）
    this.onChange(on && text.length > 0 ? new GestureOverride(null, bubbleFromString(text)) : null);
  }

  build() {
    Column({ space: 6 }) {
      Row() {
        Text('长按气泡').fontSize(15).fontColor($r('app.color.s_title')).layoutWeight(1)
        if (this.active) {
          Text('恢复默认')
            .fontSize(SUMMARY_FP)
            .fontColor($r('app.color.s_primary'))
            .padding(6)
            .id('reset:长按气泡')
            .onClick((): void => this.commit('', false))
        }
      }
      .width('100%')
      if (!this.active) {
        Row({ space: 4 }) {
          Chip({
            text: this.hasBubble ? '自定义气泡内容' : '加一个气泡',
            selected: false,
            onTap: (): void => {
              this.active = true;
            },
          })
        }
      } else {
        TextInput({ text: this.input, placeholder: '气泡里的字符（每个字符一项，顺序即位置）' })
          .height(44)
          .fontSize(15)
          .backgroundColor($r('app.color.s_field_bg'))
          .id('input:长按气泡')
          .onChange((v: string): void => {
            if (v !== this.input) {
              this.commit(v, true);
            }
          })
          .onFocus((): void => this.registerQuick((s: string): void => this.commit(this.input + s, true)))
      }
      if (this.handWritten) {
        HandWrittenNote()
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

// ── 编辑页 ─────────────────────────────────────────────────────

class RowKeys {
  keys: KeyDef[] = [];
  index: number = 0;

  constructor(keys: KeyDef[], index: number) {
    this.keys = keys;
    this.index = index;
  }
}

/** 「自定义键位」二级页 */
@Component
export struct KeymapEditorSection {
  @Consume('settings') st: SettingsState;
  @State private rows: RowKeys[] = [];
  @State private edits: GestureEdits = new Map<string, Map<Gesture, GestureOverride>>();
  @State private hand: GestureEdits = new Map<string, Map<Gesture, GestureOverride>>();
  @State private selectedId: string = '';
  @State private ready: boolean = false;
  private loadedOk: boolean = false;
  /** 常用符号快捷条追加到哪个输入：子组件在输入框获得焦点时登记 */
  private quickTarget: ((s: string) => void) | null = null;

  aboutToAppear(): void {
    this.init();
  }

  /** 离开本页才落盘；没读成功就不写，免得把没读到的覆盖冲成空 */
  aboutToDisappear(): void {
    if (this.loadedOk) {
      persistEdits(this.edits);
    }
  }

  private async init(): Promise<void> {
    if (!await waitLoaded()) {
      return;
    }
    try {
      await persistChain;
      this.edits = await readEdits(KEYMAP_EDITOR_FILE);
      this.hand = await readEdits(KEYMAP_HAND_FILE);
      const rows = await loadLetterRows();
      this.rows = rows.map((r: KeyDef[], i: number): RowKeys => new RowKeys(r, i));
      this.loadedOk = true;
      this.ready = true;
    } catch (e) {
      slog('读键位失败：' + errText(e));
      SettingsSession.get().toast('读键位失败：' + errText(e));
    }
  }

  private selectedKey(): KeyDef | null {
    for (const r of this.rows) {
      for (const k of r.keys) {
        if (k.id === this.selectedId && this.selectedId.length > 0) {
          return k;
        }
      }
    }
    return null;
  }

  private keyLabel(k: KeyDef): string {
    return k.label.trim().length === 0 ? k.id : k.label;
  }

  private change(keyId: string, g: Gesture, ov: GestureOverride | null): void {
    this.edits = withGesture(this.edits, keyId, g, ov);
  }

  build() {
    Column({ space: 12 }) {
      if (!this.ready) {
        if (!this.st.loaded) {
          ImeStatusNote()
        }
      } else {
        SmallTitle({ text: '点选要改的键' })
        SCard() {
          Column({ space: 4 }) {
            ForEach(this.rows, (r: RowKeys) => {
              Row({ space: 3 }) {
                ForEach(r.keys, (k: KeyDef, i: number) => {
                  if (k.action.kind === KeyActionKind.SPACER) {
                    Column().layoutWeight(k.widthWeight)
                  } else {
                    KeyCell({
                      label: this.keyLabel(k),
                      selected: k.id === this.selectedId,
                      edited: this.edits.has(k.id),
                      editable: keyEditable(k),
                      keyId: k.id,
                      onTap: (): void => {
                        this.selectedId = k.id;
                      },
                    }).layoutWeight(k.widthWeight)
                  }
                }, (k: KeyDef, i: number): string => r.index + ':' + i + ':' + k.id + ':' + this.edits.has(k.id) +
                  ':' + (k.id === this.selectedId))
              }
              .width('100%')
            }, (r: RowKeys): string => 'row' + r.index)
          }
          .padding(8)
        }
        this.detail()
        if (this.edits.size > 0) {
          SCard() {
            NavRow({
              title: '全部恢复默认',
              summary: '清掉本页做过的所有自定义',
              icon: SettingsSymbols.reset,
              onTap: (): void => {
                showConfirmDialog(this.getUIContext(), '全部恢复默认', keymapResetAllText(this.edits.size), '恢复',
                  (): void => {
                    this.edits = new Map<string, Map<Gesture, GestureOverride>>();
                    // 编辑行的内部草稿要跟着清：换一次选中让它们重建
                    const id = this.selectedId;
                    this.selectedId = '';
                    setTimeout((): void => {
                      this.selectedId = id;
                    }, 0);
                  });
              },
            })
          }
        }
      }
    }
    .width('100%')
  }

  @Builder
  detail() {
    if (this.selectedKey() === null) {
      Text(KEYMAP_HINT_NO_SELECTION)
        .fontSize(13)
        .fontColor($r('app.color.s_summary'))
        .padding({ left: ROW_PAD, right: ROW_PAD, top: 8, bottom: 8 })
        .width('100%')
    } else {
      // 按键 id 定身份：换选中的键时下面的草稿状态重建
      ForEach([this.selectedId], (id: string) => {
        this.keyEditor(this.selectedKey() as KeyDef)
      }, (id: string): string => id)
    }
  }

  @Builder
  keyEditor(key: KeyDef) {
    Column({ space: 12 }) {
      SmallTitle({ text: '「' + this.keyLabel(key) + '」键' })
      SCard() {
        Column({ space: 14 }) {
          GestureRow({
            title: '上滑',
            current: this.edits.get(key.id)?.get(Gesture.SWIPE_UP)?.output ?? null,
            handWritten: this.hand.get(key.id)?.get(Gesture.SWIPE_UP) !== undefined,
            onChange: (o: KeyOutput | null): void => this.change(key.id, Gesture.SWIPE_UP,
              o === null ? null : new GestureOverride(o)),
            registerQuick: (cb: (s: string) => void): void => {
              this.quickTarget = cb;
            },
          })
          GestureRow({
            title: '下滑',
            current: this.edits.get(key.id)?.get(Gesture.SWIPE_DOWN)?.output ?? null,
            handWritten: this.hand.get(key.id)?.get(Gesture.SWIPE_DOWN) !== undefined,
            onChange: (o: KeyOutput | null): void => this.change(key.id, Gesture.SWIPE_DOWN,
              o === null ? null : new GestureOverride(o)),
            registerQuick: (cb: (s: string) => void): void => {
              this.quickTarget = cb;
            },
          })
          BubbleRow({
            current: this.edits.get(key.id)?.get(Gesture.LONG_PRESS) ?? null,
            handWritten: this.hand.get(key.id)?.get(Gesture.LONG_PRESS) !== undefined,
            hasBubble: key.longPress.length > 0 || (key.action.kind === KeyActionKind.TEXT && isLetterChar(key.action.value)),
            onChange: (o: GestureOverride | null): void => this.change(key.id, Gesture.LONG_PRESS, o),
            registerQuick: (cb: (s: string) => void): void => {
              this.quickTarget = cb;
            },
          })
        }
        .padding(12)
        .width('100%')
      }
      SmallTitle({ text: '常用符号（点一下加到当前输入框）' })
      SCard() {
        Column() {
          ChipScroll() {
            ForEach(chars(QUICK_SYMBOLS), (c: string) => {
              Chip({
                text: c,
                selected: false,
                onTap: (): void => {
                  if (this.quickTarget !== null) {
                    this.quickTarget(c);
                  }
                },
              })
            }, (c: string): string => c)
          }
        }
        .padding(8)
      }
    }
    .width('100%')
  }
}

function chars(s: string): string[] {
  const out: string[] = [];
  for (let i = 0; i < s.length; i++) {
    out.push(s.charAt(i));
  }
  return out;
}
