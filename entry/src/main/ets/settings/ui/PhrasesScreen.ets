// 命令短语页（对应安卓 settings/PhrasesSection.kt）：打编码出一段固定文字（地址、常用回复）或模板（日期、时间）。
//
// 与电脑版短语管理同一份数据。系统短语按组列（「日期时间」「符号」…），点进去整组开关或逐条开关；自己加的直接列在
// 本页，可删。电脑上建的分库同步过来后另列一张卡，点进去看（手机上不建、不改名）。核心在输入法进程，读写经 RPC。
import {
  PHRASE_GROUP_PREFIX, PHRASE_LIB_PREFIX, PhraseGroups, PhraseLike, PhraseSetLike, countTitle, phraseGroupDetail,
  phraseLibDetail, phraseLibLabel, phrasePreviewText, phraseSetSummary, phraseShowsSource, samePhrase, showPhraseLibs,
  splitPhrases,
} from '../DictPagesLogic';
import {
  DISABLED_ALPHA, NavRow, ROW_PAD, SCard, SmallTitle, ToggleLine, showConfirmDialog,
} from './SettingsChrome';
import { whenImeReady } from './DictScreens';
import { Route, SettingsNav } from './SettingsNav';
import { SettingsSession, errText } from './SettingsSession';

class PhraseRow implements PhraseLike {
  code: string = '';
  text: string = '';
  enabled: boolean = false;
  isSystem: boolean = false;
  preview: string = '';
  group: string = '';
}

class PhraseGroupRow implements PhraseSetLike {
  id: string = '';
  label: string = '';
  builtin: boolean = false;
  enabled: boolean = true;
  entries: number = 0;
  offSchemas: string[] = [];
  broken: boolean = false;
}

class PhraseLibRow implements PhraseSetLike {
  name: string = '';
  enabled: boolean = true;
  entries: number = 0;
  offSchemas: string[] = [];
  broken: boolean = false;
}

class SchemaNameRow {
  id: string = '';
  name: string = '';
}

/** 短语数据的版本号：写过一次就加一，总页与组页都据此重读（总页压在导航栈下面，返回时不会重建） */
const PHRASES_REV: string = 'phrasesRev';

/** 写操作：失败报核心给的原因（只读模式等），做完重读列表。op 返回非空即作为失败原因 */
async function writePhrases(done: string | null, op: () => Promise<string | null>): Promise<boolean> {
  let error: string | null = null;
  try {
    error = await op();
  } catch (e) {
    error = errText(e);
  }
  if (error !== null) {
    SettingsSession.get().toast(error);
  } else if (done !== null) {
    SettingsSession.get().toast(done);
  }
  AppStorage.setOrCreate<number>(PHRASES_REV, (AppStorage.get<number>(PHRASES_REV) ?? 0) + 1);
  return error === null;
}

/** 核心的一个无返回值写操作 */
function writeCall(done: string | null, method: string, args: Object[]): Promise<boolean> {
  return writePhrases(done, async (): Promise<string | null> => {
    await SettingsSession.get().callCore<null>(method, args);
    return null;
  });
}

/** 一卡短语；setEnabled 为假（整组关着）时各条的开关灰显。用户短语点一下行尾出「删除」；系统短语只能关 */
@Component
struct PhraseList {
  @Prop phrases: PhraseRow[] = [];
  @Prop emptyText: string = '';
  @Prop setEnabled: boolean = true;
  @Prop deletable: boolean = false;
  onToggle: (p: PhraseRow, on: boolean) => void = (): void => {};
  onDelete: (p: PhraseRow) => void = (): void => {};
  @State private selected: PhraseRow | null = null;

  @Builder
  phraseRow(p: PhraseRow) {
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
      if (this.deletable && samePhrase(this.selected, p)) {
        Text('删除')
          .fontSize(15)
          .fontColor($r('app.color.s_primary'))
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .id('phraseDelete')
          .onClick((): void => {
            this.selected = null;
            this.onDelete(p);
          })
      }
      // 开关不收触摸，由外层包一层接点击（同 ToggleLine：免得值回写时 onChange 再触发一次）
      Row() {
        Toggle({ type: ToggleType.Switch, isOn: p.enabled })
          .selectedColor($r('app.color.s_primary'))
          .hitTestBehavior(HitTestMode.None)
      }
      .padding({ left: 8, top: 6, bottom: 6 })
      .opacity(this.setEnabled ? 1 : DISABLED_ALPHA)
      .id('phraseToggle:' + p.code)
      .onClick((): void => {
        if (this.setEnabled) {
          this.selected = null;
          this.onToggle(p, !p.enabled);
        }
      })
    }
    .width('100%')
    .padding({ left: ROW_PAD, right: ROW_PAD, top: 10, bottom: 10 })
    .onClick((): void => {
      if (this.deletable) {
        this.selected = samePhrase(this.selected, p) ? null : p;
      }
    })
  }

  build() {
    SCard() {
      if (this.phrases.length === 0) {
        NavRow({ title: this.emptyText })
      }
      ForEach(this.phrases, (p: PhraseRow) => {
        this.phraseRow(p)
      }, (p: PhraseRow): string => p.code + '\u0001' + p.text + '\u0001' + p.enabled)
    }
  }
}

/** 添加短语：onAdd 收（编码, 内容），返回成功与否；成功后清空输入框 */
@Component
struct AddPhraseCard {
  onAdd: (code: string, text: string) => Promise<boolean> = async (): Promise<boolean> => false;
  @State private newText: string = '';
  @State private newCode: string = '';

  private ready(): boolean {
    return this.newCode.trim().length > 0 && this.newText.trim().length > 0;
  }

  private async add(): Promise<void> {
    if (!this.ready()) {
      return;
    }
    if (await this.onAdd(this.newCode.trim(), this.newText.trim())) {
      this.newCode = '';
      this.newText = '';
    }
  }

  build() {
    Column({ space: 12 }) {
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
            .enabled(this.ready())
            .opacity(this.ready() ? 1 : 0.4)
            .onClick((): void => {
              this.add();
            })
        }
        .padding(12)
      }
    }
    .width('100%')
  }
}

/** 「命令短语」总页 */
@Component
export struct PhrasesPage {
  route: Route = new Route(null, null, null, '');
  @State private phrases: PhraseRow[] | null = null;
  @State private groups: PhraseGroupRow[] = [];
  @State private libs: PhraseLibRow[] = [];
  @State private loadError: string = '正在读取…';
  @State private query: string = '';
  @StorageProp(PHRASES_REV) @Watch('onRev') private rev: number = 0;

  aboutToAppear(): void {
    this.reload();
  }

  private onRev(): void {
    this.reload();
  }

  private async reload(): Promise<void> {
    try {
      await whenImeReady();
      const s = SettingsSession.get();
      const phrases = await s.callCore<PhraseRow[]>('phrases', []);
      this.groups = await s.callCore<PhraseGroupRow[]>('phraseGroups', []);
      this.libs = await s.callCore<PhraseLibRow[]>('phraseLibs', []);
      this.phrases = phrases;
    } catch (e) {
      this.loadError = '读取失败：' + errText(e);
    }
  }

  private shown(): PhraseGroups {
    return splitPhrases(this.phrases ?? [], this.query);
  }

  private searching(): boolean {
    return this.query.trim().length > 0;
  }

  private restoreDefaults(): void {
    showConfirmDialog(this.getUIContext(), '系统短语恢复默认',
      '自带各组与其中每条短语的开关回到默认设定，默认关闭的仍关闭。自己加的短语不动。', '恢复', (): void => {
        // 核心同步系统短语失败时只记日志、返回 0（成功时是系统短语条数，不会是 0）
        writePhrases('已恢复默认', async (): Promise<string | null> => {
          const n = await SettingsSession.get().callCore<number>('phrasesRestoreDefaults', []);
          return n === 0 ? '恢复失败，系统短语没有改动' : null;
        });
      });
  }

  build() {
    Column({ space: 12 }) {
      if (this.phrases === null) {
        SmallTitle({ text: this.loadError })
      } else {
        AddPhraseCard({
          onAdd: (code: string, text: string): Promise<boolean> =>
          writeCall('已添加「' + text + '」', 'phraseAdd', [code, text]),
        })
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
        SmallTitle({ text: countTitle('我的短语', this.shown().mine.length) })
        PhraseList({
          phrases: this.shown().mine as PhraseRow[],
          emptyText: this.searching() ? '没有找到' : '还没有自己加的短语',
          deletable: true,
          onToggle: (p: PhraseRow, on: boolean): void => {
            writeCall(null, 'phraseSetEnabled', [p.code, p.text, on]);
          },
          onDelete: (p: PhraseRow): void => {
            writeCall('已删除「' + p.text + '」', 'phraseRemove', [p.code, p.text]);
          },
        })
        if (this.searching()) {
          // 搜索时不分组，命中的直接列出来
          SmallTitle({ text: countTitle('系统短语', this.shown().system.length) })
          PhraseList({
            phrases: this.shown().system as PhraseRow[],
            emptyText: '没有找到',
            onToggle: (p: PhraseRow, on: boolean): void => {
              writeCall(null, 'phraseSetEnabled', [p.code, p.text, on]);
            },
          })
        } else {
          if (showPhraseLibs(this.libs)) {
            SmallTitle({ text: '短语分库' })
            SCard() {
              ForEach(this.libs, (l: PhraseLibRow) => {
                NavRow({
                  title: phraseLibLabel(l.name),
                  summary: phraseSetSummary(l.entries, l.enabled, l.broken),
                  onTap: (): void => SettingsNav.openDetail(this.route, phraseLibDetail(l.name), phraseLibLabel(l.name)),
                })
              }, (l: PhraseLibRow): string => l.name + '\u0001' + l.enabled + '\u0001' + l.entries + '\u0001' + l.broken)
            }
          }
          SmallTitle({ text: countTitle('系统短语', this.shown().system.length) })
          SCard() {
            ForEach(this.groups, (g: PhraseGroupRow) => {
              NavRow({
                title: g.label,
                summary: phraseSetSummary(g.entries, g.enabled, g.broken),
                onTap: (): void => SettingsNav.openDetail(this.route, phraseGroupDetail(g.id), g.label),
              })
            }, (g: PhraseGroupRow): string => g.id + '\u0001' + g.enabled + '\u0001' + g.entries + '\u0001' + g.broken)
            NavRow({
              title: '系统短语恢复默认',
              summary: '开关回到默认设定，自己加的不动',
              onTap: (): void => this.restoreDefaults(),
            })
          }
        }
      }
    }
    .width('100%')
  }
}

/** 一个系统短语组或分库的页面：整组开关在顶上，下面逐条列出；分库还能加、能删 */
@Component
export struct PhraseSetPage {
  detail: string = '';
  @State private label: string = '';
  @State private loaded: boolean = false;
  @State private on: boolean = true;
  @State private broken: boolean = false;
  /** 不生效的方案（显示名） */
  @State private offSchemas: string[] = [];
  @State private phrases: PhraseRow[] = [];
  @State private loadError: string = '正在读取…';
  @StorageProp(PHRASES_REV) @Watch('onRev') private rev: number = 0;

  aboutToAppear(): void {
    this.reload();
  }

  private onRev(): void {
    this.reload();
  }

  private isGroup(): boolean {
    return this.detail.startsWith(PHRASE_GROUP_PREFIX);
  }

  /** 组 id 或分库名（空串 = 默认库） */
  private setId(): string {
    return this.detail.substring((this.isGroup() ? PHRASE_GROUP_PREFIX : PHRASE_LIB_PREFIX).length);
  }

  private async schemaNames(ids: string[]): Promise<string[]> {
    if (ids.length === 0) {
      return [];
    }
    const all = await SettingsSession.get().callCore<SchemaNameRow[]>('schemas', []);
    return ids.map((id: string): string => {
      const hit = all.find((s: SchemaNameRow): boolean => s.id === id);
      return hit !== undefined && hit.name.length > 0 ? hit.name : id;
    });
  }

  private async reload(): Promise<void> {
    try {
      await whenImeReady();
      const s = SettingsSession.get();
      const id = this.setId();
      if (this.isGroup()) {
        const g = (await s.callCore<PhraseGroupRow[]>('phraseGroups', []))
          .find((x: PhraseGroupRow): boolean => x.id === id);
        if (g === undefined) {
          throw new Error('这组短语已不存在');
        }
        this.phrases = (await s.callCore<PhraseRow[]>('phrases', []))
          .filter((p: PhraseRow): boolean => p.isSystem && p.group === id);
        this.offSchemas = await this.schemaNames(g.offSchemas);
        this.label = g.label;
        this.on = g.enabled;
        this.broken = g.broken;
      } else {
        const l = (await s.callCore<PhraseLibRow[]>('phraseLibs', []))
          .find((x: PhraseLibRow): boolean => x.name === id);
        if (l === undefined) {
          throw new Error('这个分库已不存在');
        }
        this.phrases = id.length === 0 ?
          (await s.callCore<PhraseRow[]>('phrases', [])).filter((p: PhraseRow): boolean => !p.isSystem) :
          (l.broken ? [] : await s.callCore<PhraseRow[]>('phraseLibEntries', [id]));
        this.offSchemas = await this.schemaNames(l.offSchemas);
        this.label = phraseLibLabel(l.name);
        this.on = l.enabled;
        this.broken = l.broken;
      }
      this.loaded = true;
    } catch (e) {
      this.loaded = false;
      this.loadError = '读取失败：' + errText(e);
    }
  }

  build() {
    Column({ space: 12 }) {
      if (!this.loaded) {
        SmallTitle({ text: this.loadError })
      } else {
        SCard() {
          ToggleLine({
            title: '启用「' + this.label + '」',
            summary: this.offSchemas.length === 0 ? '关闭后本组短语都不出现' :
              '这些方案不生效：' + this.offSchemas.join('、'),
            checked: this.on,
            onChange: (on: boolean): void => {
              writeCall(null, this.isGroup() ? 'phraseGroupSetEnabled' : 'phraseLibSetEnabled', [this.setId(), on]);
            },
          })
        }
        if (this.broken) {
          SmallTitle({ text: '文件有误，读不出内容' })
        } else if (this.isGroup()) {
          SmallTitle({ text: this.phrases.length + ' 条' })
          PhraseList({
            phrases: this.phrases,
            emptyText: '没有找到',
            setEnabled: this.on,
            onToggle: (p: PhraseRow, on: boolean): void => {
              writeCall(null, 'phraseSetEnabled', [p.code, p.text, on]);
            },
          })
        } else {
          // 默认库的条目走 phrase*，分库走 phraseLib*
          AddPhraseCard({
            onAdd: (code: string, text: string): Promise<boolean> => this.setId().length === 0 ?
              writeCall('已添加「' + text + '」', 'phraseAdd', [code, text]) :
              writeCall('已添加「' + text + '」', 'phraseLibAdd', [this.setId(), code, text]),
          })
          SmallTitle({ text: this.phrases.length + ' 条' })
          PhraseList({
            phrases: this.phrases,
            emptyText: '还没有短语',
            setEnabled: this.on,
            deletable: true,
            onToggle: (p: PhraseRow, on: boolean): void => {
              if (this.setId().length === 0) {
                writeCall(null, 'phraseSetEnabled', [p.code, p.text, on]);
              } else {
                writeCall(null, 'phraseLibEntrySetEnabled', [this.setId(), p.code, p.text, on]);
              }
            },
            onDelete: (p: PhraseRow): void => {
              if (this.setId().length === 0) {
                writeCall('已删除「' + p.text + '」', 'phraseRemove', [p.code, p.text]);
              } else {
                writeCall('已删除「' + p.text + '」', 'phraseLibRemove', [this.setId(), p.code, p.text]);
              }
            },
          })
        }
      }
    }
    .width('100%')
  }
}
