// 命令短语页（对应安卓 settings/PhrasesSection.kt）：打编码出一段固定文字（地址、常用回复）或模板（日期、时间）。
//
// 与电脑版短语管理同一份数据（系统短语 + 用户短语的叠加视图）。系统短语只能开关——出厂关着的（时间戳 tmts）
// 在这里打开；自己加的可删。核心在输入法进程，读写经 RPC。
import {
  PhraseLike, countTitle, phrasePreviewText, phraseShowsSource, samePhrase, splitPhrases, PhraseGroups,
} from '../DictPagesLogic';
import { NavRow, ROW_PAD, SCard, SmallTitle, showConfirmDialog } from './SettingsChrome';
import { whenImeReady } from './DictScreens';
import { SettingsSession, errText } from './SettingsSession';
import { SettingsSymbols } from './SettingsSymbols';

class PhraseRow implements PhraseLike {
  code: string = '';
  text: string = '';
  enabled: boolean = false;
  isSystem: boolean = false;
  preview: string = '';
}

@Component
export struct PhrasesPage {
  @State private phrases: PhraseRow[] | null = null;
  @State private loadError: string = '正在读取…';
  @State private query: string = '';
  @State private newText: string = '';
  @State private newCode: string = '';
  @State private selected: PhraseRow | null = null;

  aboutToAppear(): void {
    this.reload();
  }

  private async reload(): Promise<void> {
    try {
      await whenImeReady();
      this.phrases = await SettingsSession.get().callCore<PhraseRow[]>('phrases', []);
    } catch (e) {
      this.loadError = '读取失败：' + errText(e);
    }
  }

  /** 写操作：失败报核心给的原因（只读模式等），成功后重读列表。op 返回非空即作为失败原因 */
  private async write(done: string | null, op: () => Promise<string | null>): Promise<boolean> {
    const s = SettingsSession.get();
    let error: string | null = null;
    try {
      error = await op();
    } catch (e) {
      error = errText(e);
    }
    if (error !== null) {
      s.toast(error);
    } else if (done !== null) {
      s.toast(done);
    }
    this.selected = null;
    await this.reload();
    return error === null;
  }

  private groups(): PhraseGroups {
    return splitPhrases(this.phrases ?? [], this.query);
  }

  private async toggle(p: PhraseRow, on: boolean): Promise<void> {
    await this.write(null, async (): Promise<string | null> => {
      await SettingsSession.get().callCore<null>('phraseSetEnabled', [p.code, p.text, on]);
      return null;
    });
  }

  private async remove(p: PhraseRow): Promise<void> {
    await this.write('已删除「' + p.text + '」', async (): Promise<string | null> => {
      await SettingsSession.get().callCore<null>('phraseRemove', [p.code, p.text]);
      return null;
    });
  }

  private async add(): Promise<void> {
    const code = this.newCode.trim();
    const text = this.newText.trim();
    if (code.length === 0 || text.length === 0) {
      return;
    }
    const ok = await this.write('已添加「' + text + '」', async (): Promise<string | null> => {
      await SettingsSession.get().callCore<null>('phraseAdd', [code, text]);
      return null;
    });
    if (ok) {
      this.newCode = '';
      this.newText = '';
    }
  }

  private restoreDefaults(systemCount: number): void {
    showConfirmDialog(this.getUIContext(), '系统短语恢复默认',
      systemCount + ' 条系统短语的开关回到出厂设定，出厂关闭的仍关闭。自己加的短语不动。', '恢复', (): void => {
        // 核心同步系统短语失败时只记日志、返回 0（成功时是系统短语条数，不会是 0）
        this.write('已恢复默认', async (): Promise<string | null> => {
          const n = await SettingsSession.get().callCore<number>('phrasesRestoreDefaults', []);
          return n === 0 ? '恢复失败，系统短语没有改动' : null;
        });
      });
  }

  /** 一条短语：编码 + 内容 + 开关。用户短语点一下行尾出「删除」（同「我的词条」）；系统短语删不掉，只能关 */
  @Builder
  phraseRow(p: PhraseRow, selectable: boolean) {
    Row() {
      Column() {
        Text(p.code).fontSize(17).fontColor($r('app.color.s_title'))
        // 先给打出来的样子（「2026年10月21日」「好的 · 收到 · …」），模板原文只在两者不同时小字附在下面
        Text(phrasePreviewText(p))
          .fontSize(14)
          .fontColor($r('app.color.s_summary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (phraseShowsSource(p)) {
          Text(p.text)
            .fontSize(11)
            .fontColor($r('app.color.s_summary'))
            .opacity(0.6)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      if (selectable && samePhrase(this.selected, p)) {
        Text('删除')
          .fontSize(15)
          .fontColor($r('app.color.s_primary'))
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .id('phraseDelete')
          .onClick((): void => {
            this.remove(p);
          })
      }
      // 开关不收触摸，由外层包一层接点击（同 ToggleLine：免得值回写时 onChange 再触发一次）
      Row() {
        Toggle({ type: ToggleType.Switch, isOn: p.enabled })
          .selectedColor($r('app.color.s_primary'))
          .hitTestBehavior(HitTestMode.None)
      }
      .padding({ left: 8, top: 6, bottom: 6 })
      .id('phraseToggle:' + p.code)
      .onClick((): void => {
        this.toggle(p, !p.enabled);
      })
    }
    .width('100%')
    .padding({ left: ROW_PAD, right: ROW_PAD, top: 10, bottom: 10 })
    .onClick((): void => {
      if (selectable) {
        this.selected = samePhrase(this.selected, p) ? null : p;
      }
    })
  }

  build() {
    Column({ space: 12 }) {
      if (this.phrases === null) {
        SmallTitle({ text: this.loadError })
      } else {
        SmallTitle({ text: '添加短语' })
        SCard() {
          Column({ space: 8 }) {
            TextInput({ text: this.newText, placeholder: '内容（如地址、常用回复）' })
              .fontSize(16)
              .backgroundColor($r('app.color.s_field_bg'))
              .borderRadius(12)
              .width('100%')
              .id('phraseNewText')
              .onChange((v: string): void => {
                this.newText = v;
              })
            TextInput({ text: this.newCode, placeholder: '编码（打这个编码时出现在候选里）' })
              .fontSize(16)
              .backgroundColor($r('app.color.s_field_bg'))
              .borderRadius(12)
              .width('100%')
              .id('phraseNewCode')
              .onChange((v: string): void => {
                this.newCode = v;
              })
            Button('添加', { type: ButtonType.Capsule })
              .fontColor($r('app.color.s_on_primary'))
              .backgroundColor($r('app.color.s_primary'))
              .width('100%')
              .id('phraseAddButton')
              .enabled(this.newCode.trim().length > 0 && this.newText.trim().length > 0)
              .opacity(this.newCode.trim().length > 0 && this.newText.trim().length > 0 ? 1 : 0.4)
              .onClick((): void => {
                this.add();
              })
          }
          .padding(12)
        }
        SCard() {
          Column() {
            TextInput({ text: this.query, placeholder: '按编码或内容搜索' })
              .fontSize(16)
              .backgroundColor($r('app.color.s_field_bg'))
              .borderRadius(12)
              .width('100%')
              .id('phraseSearch')
              .onChange((v: string): void => {
                this.query = v;
              })
          }
          .padding(12)
        }
        SmallTitle({ text: countTitle('我的短语', this.groups().mine.length) })
        SCard() {
          if (this.groups().mine.length === 0) {
            NavRow({ title: this.query.trim().length === 0 ? '还没有自己加的短语' : '没有找到' })
          }
          ForEach(this.groups().mine, (p: PhraseRow) => {
            this.phraseRow(p, true)
          }, (p: PhraseRow): string => p.code + '\u0001' + p.text + '\u0001' + p.enabled)
        }
        SmallTitle({ text: countTitle('系统短语', this.groups().system.length) })
        // 恢复默认放在列表前：系统短语七十多条、每条两三行，放在末尾要翻到底才找得到
        SCard() {
          NavRow({
            title: '系统短语恢复默认',
            summary: '开关回到出厂设定（出厂关闭的仍关闭），自己加的不动',
            onTap: (): void => this.restoreDefaults(this.groups().system.length),
          })
        }
        SCard() {
          if (this.groups().system.length === 0) {
            NavRow({ title: '没有找到' })
          }
          ForEach(this.groups().system, (p: PhraseRow) => {
            this.phraseRow(p, false)
          }, (p: PhraseRow): string => p.code + '\u0001' + p.text + '\u0001' + p.enabled)
        }
      }
    }
    .width('100%')
  }
}
