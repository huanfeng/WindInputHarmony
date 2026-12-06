// 键盘布局页的「数字键盘符号」入口与编辑页（对应安卓 settings/NumpadSymbolsSection.kt）。
//
// 数字框九宫格左列的符号（ui.android.number_side_symbols）；同一个编辑器也给方案设置 → 九宫格键盘用
// （T9SymbolsSection，ui.android.t9.side_symbols，由方案设置页挂载）。
// 每行一个符号：右侧手柄按住上下拖动排序（越过半行即换位，抬手保存）、垃圾桶删除；底下添加（去空白、
// 重复拒绝、最多 4 个字符）与恢复默认（弹框确认）。列表可以删空，键盘左列就只剩「自定义」格。
// 输入法每次弹出键盘时重读，改完回去就生效。
//
// 与安卓的差异：写 keyboard.toml 经 RpcTextFile 乐观提交（按序、带冲突检测），不需要安卓那把写锁；
// 页面里直接读 UserConfig 的本地缓存，所以要等会话把 keyboard.toml 拉下来（waitLoaded）。
import { NumberSideSymbols, AddResult } from '../../keyboard/NumberSideSymbols';
import { T9SideSymbols } from '../../keyboard/T9SideSymbols';
import {
  SIDE_SYMBOLS_EMPTY_SUMMARY, SIDE_SYMBOLS_EMPTY_TITLE, numpadEntrySummary, sideSymbolsRestoreText, sideSymbolsTitle,
} from '../NumpadSymbolsSection';
import { SUB_NUMPAD_SYMBOLS } from '../SettingsActivity';
import { ImeStatusNote } from './ManifestScreens';
import { waitLoaded } from './SectionLoad';
import { NavRow, ROW_PAD, SCard, SmallTitle, showConfirmDialog } from './SettingsChrome';
import { Route, SettingsNav } from './SettingsNav';
import { SettingsSession, SettingsState } from './SettingsSession';
import { SettingsSymbols } from './SettingsSymbols';

/** 列表每行的高度（vp）：拖动换位按它算越过了几行 */
const ROW_H: number = 56;

function storedSymbols(configKey: string, defaults: string[]): string[] {
  const raw = SettingsSession.get().userConfig.readAll().get(configKey);
  return NumberSideSymbols.parse(typeof raw === 'string' ? raw as string : null, defaults);
}

// ── 入口（键盘布局页底部） ─────────────────────────────────────

@Component
export struct NumpadSymbolsEntry {
  route: Route = new Route(null, null, null, '');
  @Consume('settings') st: SettingsState;

  private summary(): string {
    // 读 version：从二级页返回、列表改过时按最新的重算
    if (!this.st.loaded || this.st.version < 0) {
      return '';
    }
    return numpadEntrySummary(storedSymbols(NumberSideSymbols.CONFIG_KEY, NumberSideSymbols.DEFAULTS));
  }

  build() {
    Column({ space: 12 }) {
      SmallTitle({ text: '数字键盘' })
      SCard() {
        NavRow({
          title: SUB_NUMPAD_SYMBOLS,
          summary: this.summary(),
          onTap: (): void => SettingsNav.openSub(this.route, SUB_NUMPAD_SYMBOLS),
        })
      }
    }
    .width('100%')
  }
}

// ── 编辑器 ─────────────────────────────────────────────────────

/** 拖动手柄：三道横线；整块（不止线条）都可按 */
@Component
struct DragHandle {
  build() {
    Column() {
      Column({ space: 4 }) {
        Row().width(20).height(2).backgroundColor($r('app.color.s_summary'))
        Row().width(20).height(2).backgroundColor($r('app.color.s_summary'))
        Row().width(20).height(2).backgroundColor($r('app.color.s_summary'))
      }
    }
    .width(52)
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }
}

/** 左列符号表的编辑页（数字键盘与九宫格拼音共用，configKey / defaults 区分） */
@Component
struct SideSymbolsEditor {
  @Consume('settings') st: SettingsState;
  configKey: string = '';
  defaults: string[] = [];
  @State private symbols: string[] = [];
  @State private ready: boolean = false;
  @State private input: string = '';
  @State private message: string = '';
  @State private dragging: string = '';
  @State private dragOffset: number = 0;
  private lastY: number = 0;

  aboutToAppear(): void {
    this.init();
  }

  private async init(): Promise<void> {
    if (await waitLoaded()) {
      this.symbols = storedSymbols(this.configKey, this.defaults);
      this.ready = true;
    }
  }

  private save(list: string[]): void {
    this.symbols = list;
    const s = SettingsSession.get();
    s.userConfig.put(this.configKey, NumberSideSymbols.format(list));
    s.bump();
  }

  private endDrag(): void {
    this.dragging = '';
    this.dragOffset = 0;
    this.save(this.symbols);
  }

  @Builder
  symbolRow(sym: string) {
    Row() {
      Text(sym).fontSize(20).fontColor($r('app.color.s_title')).layoutWeight(1).margin({ left: 20 })
      Row() {
        SymbolGlyph(SettingsSymbols.clear).fontSize(22).fontColor([$r('app.color.s_summary')])
      }
      .width(44)
      .height(44)
      .justifyContent(FlexAlign.Center)
      .accessibilityText('删除 ' + sym)
      .id('del:' + sym)
      .onClick((): void => {
        this.message = '';
        this.save(NumberSideSymbols.remove(this.symbols, this.symbols.indexOf(sym)));
      })
      DragHandle()
        .id('drag:' + sym)
        .accessibilityText('拖动排序 ' + sym)
        .gesture(
          PanGesture({ direction: PanDirection.Vertical, distance: 2 })
            .onActionStart((): void => {
              this.dragging = sym;
              this.dragOffset = 0;
              this.lastY = 0;
            })
            .onActionUpdate((e: GestureEvent): void => {
              this.dragOffset += e.offsetY - this.lastY;
              this.lastY = e.offsetY;
              // 越过半行就和相邻行换位，偏移扣掉换过的行高：这一行接着跟手
              const from = this.symbols.indexOf(sym);
              const to = NumberSideSymbols.dragTarget(from, this.dragOffset, ROW_H, this.symbols.length);
              if (to !== from) {
                this.symbols = NumberSideSymbols.move(this.symbols, from, to);
                this.dragOffset -= (to - from) * ROW_H;
              }
            })
            .onActionEnd((): void => this.endDrag())
            .onActionCancel((): void => this.endDrag())
        )
    }
    .width('100%')
    .height(ROW_H)
    .padding({ right: 4 })
    .zIndex(this.dragging === sym ? 1 : 0)
    .translate({ x: 0, y: this.dragging === sym ? this.dragOffset : 0 })
    .backgroundColor(this.dragging === sym ? $r('app.color.s_primary_tint') : Color.Transparent)
    .id('sym:' + sym)
  }

  build() {
    Column({ space: 12 }) {
      if (!this.ready) {
        if (!this.st.loaded) {
          ImeStatusNote()
        }
      } else {
        SmallTitle({ text: sideSymbolsTitle(this.symbols.length) })
        SCard() {
          if (this.symbols.length === 0) {
            NavRow({ title: SIDE_SYMBOLS_EMPTY_TITLE, summary: SIDE_SYMBOLS_EMPTY_SUMMARY })
          }
          Column() {
            ForEach(this.symbols, (sym: string) => {
              this.symbolRow(sym)
            }, (sym: string): string => sym)
          }
          .width('100%')
        }

        SmallTitle({ text: '添加符号' })
        SCard() {
          Column({ space: 8 }) {
            TextInput({ text: this.input, placeholder: '符号（最多 ' + NumberSideSymbols.MAX_CHARS + ' 个字符）' })
              .height(44)
              .fontSize(16)
              .backgroundColor($r('app.color.s_field_bg'))
              .id('symbolInput')
              .onChange((v: string): void => {
                this.input = v;
                this.message = '';
              })
            if (this.message.length > 0) {
              Text(this.message).fontSize(14).fontColor($r('app.color.s_error')).width('100%')
            }
            Button('添加', { type: ButtonType.Normal })
              .width('100%')
              .height(44)
              .borderRadius(12)
              .enabled(this.input.trim().length > 0)
              .backgroundColor($r('app.color.s_primary'))
              .fontColor($r('app.color.s_on_primary'))
              .opacity(this.input.trim().length > 0 ? 1 : 0.4)
              .id('symbolAdd')
              .onClick((): void => {
                const r: AddResult = NumberSideSymbols.add(this.symbols, this.input);
                if (r.list !== null) {
                  this.save(r.list);
                  this.input = '';
                  this.message = '';
                } else {
                  this.message = r.reason ?? '';
                }
              })
          }
          .padding(12)
        }

        SCard() {
          NavRow({
            title: '恢复默认',
            summary: this.defaults.join(' '),
            icon: SettingsSymbols.reset,
            onTap: (): void => {
              showConfirmDialog(this.getUIContext(), '恢复默认', sideSymbolsRestoreText(this.defaults), '恢复',
                (): void => {
                  this.message = '';
                  this.save(this.defaults);
                });
            },
          })
        }
      }
    }
    .width('100%')
  }
}

/** 键盘布局 →「数字键盘符号」 */
@Component
export struct NumpadSymbolsSection {
  build() {
    SideSymbolsEditor({ configKey: NumberSideSymbols.CONFIG_KEY, defaults: NumberSideSymbols.DEFAULTS })
  }
}

/** 方案设置 → 九宫格键盘：九宫格拼音不打字时左栏的标点，内嵌在组页里（由方案设置页挂载） */
@Component
export struct T9SymbolsSection {
  build() {
    SideSymbolsEditor({ configKey: T9SideSymbols.CONFIG_KEY, defaults: T9SideSymbols.DEFAULTS })
  }
}
