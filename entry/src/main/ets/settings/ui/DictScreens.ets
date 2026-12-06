// 词库页与它的子页（对应安卓 settings/DictSection.kt 的 DictOverview / DictWords / DictAdd / BackupCard、
// DictStatsSection.kt）。
//
// 与安卓的差异：
// - 核心在输入法进程，一切读写经 RPC（SettingsSession.callCore）；安卓同进程直调。
// - 导入导出：安卓走 SAF（CreateDocument / OpenDocument），这里用 DocumentViewPicker 的 save / select。
//   导出时先让用户选好位置再向核心要内容（同安卓），任何一步失败都删掉已建的文件。导入文件整份读进来
//   （上限 32MB，readLimited 不信文件长度）后经 RPC 把文本交给核心：dictImport 只收字符串、不收路径，
//   所以没走共享目录；该调用超时 120 秒，32MB 约 15 秒内能传完。
// - 一级页入口的「我的词条 N 条」要在子页改了词之后跟着刷新：子页写完经 notifyDictChanged 通知，
//   而不是安卓那样靠 Compose 重组。
import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import {
  ByteSource, DictBackupSection, MAX_IMPORT_BYTES, dictBackupFileName, describeDictImport, readLimited,
} from '../DictBackup';
import { wordsEntrySummary, wordsMoreSummary } from '../DictPagesLogic';
import {
  statsCodeLen, statsCharFull, statsCharsets, statsColumns, statsDup, statsExtra, statsFreq, statsLayers,
  statsMainDup, statsOverviewLines, statsShortCodes, statsStatus, statsTop, StatsLine,
} from '../DictStatsFormat';
import { DICT_ADD, DICT_PHRASES, DICT_STATS, DICT_WORDS } from '../SettingsActivity';
import { TomlTable } from '../../common/Toml';
import { NavRow, ROW_PAD, SCard, SmallTitle, showConfirmDialog } from './SettingsChrome';
import { Route, SettingsNav } from './SettingsNav';
import { ImeLink, SettingsSession, errText, slog } from './SettingsSession';
import { SettingsSymbols } from './SettingsSymbols';

/** 每次多取的条数 */
const PAGE_SIZE = 50;
/** 搜索防抖 */
const SEARCH_DEBOUNCE_MS = 250;
/** 重码 Top 取多少组（电脑版对话框默认也是 20 组） */
const TOP_N = 20;
/** 页面上先摊开的 Top 组数；其余点「查看更多」 */
const TOP_SHOWN = 5;
const STARTING = '正在启动输入法核心…';

export class SchemaRow {
  id: string = '';
  name: string = '';
  active: boolean = false;
}

class WordRow {
  code: string = '';
  text: string = '';
  weight: number = 0;
}

class WordPage {
  items: WordRow[] = [];
  total: number = 0;
}

class ImportSection {
  key: string = '';
  added: number = 0;
  updated: number = 0;
  unchanged: number = 0;
  imported: number = 0;
  skipped: number = 0;
  rejected: number = 0;
}

class ImportInfo {
  sections: ImportSection[] = [];
}

/**
 * 等输入法进程连上（页面刚打开 / 直达时连接还在进行）。安卓同进程直调核心，没有这一步；这里不等的话第一次读
 * 会撞上「输入法未运行」超时。最多等 30 秒，连不上就照常发请求让它报错。
 */
export async function whenImeReady(): Promise<void> {
  const st = SettingsSession.get().state;
  for (let i = 0; i < 100 && st.link === ImeLink.CONNECTING; i++) {
    await new Promise<void>((resolve: () => void): void => {
      setTimeout(resolve, 300);
    });
  }
}

/** 当前方案：词库只管它（手机上换方案在「方案」页，词库跟着当前方案走） */
export async function loadActiveSchema(): Promise<SchemaRow | null> {
  await whenImeReady();
  const list = await SettingsSession.get().callCore<SchemaRow[]>('schemas', []);
  for (const r of list) {
    if (r.active) {
      return r;
    }
  }
  return null;
}

/** 写操作：结果用 Toast 报（删列表顶部的词时，页面里的提示行早滚出屏幕了）；返回是否成功 */
export async function dictWrite(done: string | null, op: () => Promise<Object | null>): Promise<boolean> {
  const s = SettingsSession.get();
  try {
    await op();
    if (done !== null) {
      s.toast(done);
    }
    return true;
  } catch (e) {
    s.toast(errText(e));
    return false;
  }
}

// ── 词条变化的通知（一级页入口的条数跟着刷新） ─────────────────

const dictListeners: Set<() => void> = new Set<() => void>();

export function notifyDictChanged(): void {
  dictListeners.forEach((cb: () => void): void => cb());
}

function schemaTitle(s: SchemaRow): string {
  return s.name.length > 0 ? s.name : s.id;
}

// ── 一级页 ─────────────────────────────────────────────────────

/** 词库页：当前方案概况与入口，分层而不平铺（列表在「我的词条」、加词表单在「添加词条」） */
@Component
export struct DictOverview {
  route: Route = new Route(null, null, null, '');
  @State private schema: SchemaRow | null = null;
  @State private hint: string = STARTING;
  @State private total: number = 0;
  private listener: () => void = (): void => {
    this.loadTotal();
  };

  aboutToAppear(): void {
    dictListeners.add(this.listener);
    this.init();
  }

  aboutToDisappear(): void {
    dictListeners.delete(this.listener);
  }

  private async init(): Promise<void> {
    try {
      this.schema = await loadActiveSchema();
      if (this.schema === null) {
        this.hint = '没有正在使用的方案';
        return;
      }
      await this.loadTotal();
    } catch (e) {
      this.hint = errText(e);
    }
  }

  private async loadTotal(): Promise<void> {
    const sc = this.schema;
    if (sc === null) {
      return;
    }
    try {
      const page = await SettingsSession.get().callCore<WordPage>('userWords', [sc.id, '', 0, 1]);
      this.total = page.total;
    } catch (e) {
      slog('读个人词条数失败：' + errText(e));
    }
  }

  build() {
    Column({ space: 12 }) {
      if (this.schema === null) {
        SmallTitle({ text: this.hint })
      } else {
        SmallTitle({ text: '当前方案：' + schemaTitle(this.schema) })
        SCard() {
          NavRow({
            title: DICT_WORDS,
            summary: wordsEntrySummary(this.total),
            icon: SettingsSymbols.words,
            onTap: (): void => SettingsNav.openSub(this.route, DICT_WORDS),
          })
          NavRow({
            title: DICT_ADD,
            summary: '手动加一个词和它的编码',
            icon: SettingsSymbols.addWord,
            onTap: (): void => SettingsNav.openSub(this.route, DICT_ADD),
          })
          NavRow({
            title: DICT_STATS,
            summary: '系统词库的条目、码长、重码与字集覆盖',
            icon: SettingsSymbols.dictStats,
            onTap: (): void => SettingsNav.openSub(this.route, DICT_STATS),
          })
        }
        // 短语不分方案（全局一份），单独一张卡，不放在「当前方案」名下
        SCard() {
          NavRow({
            title: DICT_PHRASES,
            summary: '打编码出固定文字：地址、常用回复、日期时间…',
            icon: SettingsSymbols.phrases,
            onTap: (): void => SettingsNav.openSub(this.route, DICT_PHRASES),
          })
        }
        DictBackupCard({ schema: this.schema })
      }
    }
    .width('100%')
  }
}

// ── 备份 ───────────────────────────────────────────────────────

/** 用 DocumentViewPicker 把文本写到用户选的位置；失败时删掉已建的文件。返回 false = 用户取消 */
async function saveTextVia(ctx: common.UIAbilityContext, name: string, produce: () => Promise<string>): Promise<boolean> {
  const opts = new picker.DocumentSaveOptions();
  opts.newFileNames = [name];
  const uris = await new picker.DocumentViewPicker(ctx).save(opts);
  if (uris.length === 0) {
    return false;
  }
  const uri = uris[0];
  // 文件在用户选好位置那一刻就建了：之后任何一步失败都删掉它，不在网盘里留个空文件
  try {
    const content = await produce();
    const f = fs.openSync(uri, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(f.fd, content);
    } finally {
      fs.closeSync(f);
    }
    return true;
  } catch (e) {
    try {
      fs.unlinkSync(uri);
    } catch (e2) {
      slog('删除未写成的导出文件失败：' + errText(e2));
    }
    throw e as Error;
  }
}

/** 文件描述符的字节来源（readLimited 用） */
class FdSource implements ByteSource {
  private fd: number;

  constructor(fd: number) {
    this.fd = fd;
  }

  read(buf: Uint8Array): number {
    const n = fs.readSync(this.fd, buf.buffer);
    return n > 0 ? n : -1;
  }
}

/**
 * 备份：导出 / 导入当前方案的词库数据（个人词、临时词、词频、候选调整）。
 * 文件经系统文件选择器存取，存到网盘、发到电脑都由系统那边接手。导入只做合并：手机上没有电脑版那样的
 * 预览对话框，「覆盖」一点错就是丢数据，不给这个口。
 */
@Component
struct DictBackupCard {
  schema: SchemaRow = new SchemaRow();
  @State private busy: boolean = false;

  private async run(op: () => Promise<string>): Promise<void> {
    this.busy = true;
    let message = '';
    try {
      message = await op();
    } catch (e) {
      // 文件读写失败、核心拒绝都落这里，不让设置页崩
      message = e instanceof Error && (e as Error).message.length > 0 ? errText(e) : '操作失败';
    }
    this.busy = false;
    if (message.length > 0) {
      this.getUIContext().getPromptAction().showToast({ message: message, duration: 4000 });
    }
  }

  private async doExport(): Promise<void> {
    const ctx = SettingsSession.get().ctx;
    if (ctx === null || this.busy) {
      return;
    }
    const id = this.schema.id;
    await this.run(async (): Promise<string> => {
      const saved = await saveTextVia(ctx, dictBackupFileName(id), (): Promise<string> =>
      SettingsSession.get().callCore<string>('dictExport', [id]));
      return saved ? '已导出' : '';
    });
  }

  private async doImport(): Promise<void> {
    const ctx = SettingsSession.get().ctx;
    if (ctx === null || this.busy) {
      return;
    }
    const id = this.schema.id;
    await this.run(async (): Promise<string> => {
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 1;
      const uris = await new picker.DocumentViewPicker(ctx).select(opts);
      if (uris.length === 0) {
        return '';
      }
      const f = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
      let bytes: Uint8Array | null = null;
      try {
        bytes = readLimited(new FdSource(f.fd), MAX_IMPORT_BYTES);
      } finally {
        fs.closeSync(f);
      }
      if (bytes === null) {
        return '无法读取所选文件，或文件超过 32MB（不像是词库备份）';
      }
      const content = util.TextDecoder.create('utf-8').decodeToString(bytes);
      const info = await SettingsSession.get().callCore<ImportInfo>('dictImport', [id, content, false]);
      notifyDictChanged();
      const sections: DictBackupSection[] = [];
      for (const it of info.sections) {
        // 只有个人词段分「新增 / 更新 / 未变」，其余段（词频、候选调整…）只给导入条数
        const words = it.key === 'userWords';
        sections.push(new DictBackupSection(it.key, words ? it.added : it.imported, words ? it.updated : 0,
          words ? it.unchanged : 0, it.skipped));
      }
      return describeDictImport(sections);
    });
  }

  build() {
    Column({ space: 12 }) {
      SmallTitle({ text: '备份' })
      SCard() {
        NavRow({
          title: '导出词库',
          summary: this.busy ? '正在处理…' : '存成文件，电脑版「词库 → 导入」也认',
          icon: SettingsSymbols.backup,
          onTap: (): void => {
            this.doExport();
          },
        })
        NavRow({
          title: '导入词库',
          summary: this.busy ? '正在处理…' : '合并电脑版或本机导出的词库文件，也认 Rime / 文本词表',
          icon: SettingsSymbols.importFile,
          onTap: (): void => {
            this.doImport();
          },
        })
      }
    }
    .width('100%')
  }
}

// ── 我的词条 ───────────────────────────────────────────────────

/** 我的词条：搜索（防抖）、分页、点一条露出「删除」、清空个人词 */
@Component
export struct DictWords {
  @State private schema: SchemaRow | null = null;
  @State private hint: string = STARTING;
  @State private query: string = '';
  @State private words: WordRow[] = [];
  @State private total: number = 0;
  @State private limit: number = PAGE_SIZE;
  @State private selected: string = '';
  private timer: number = -1;
  private seq: number = 0;

  aboutToAppear(): void {
    this.init();
  }

  aboutToDisappear(): void {
    clearTimeout(this.timer);
  }

  private async init(): Promise<void> {
    try {
      this.schema = await loadActiveSchema();
      if (this.schema === null) {
        this.hint = '没有正在使用的方案';
        return;
      }
      await this.reload();
    } catch (e) {
      this.hint = errText(e);
    }
  }

  /** 防抖：每次查询都扫满整张个人词表，连敲几个字就叠出几次全表扫描；新输入到来时旧结果丢弃 */
  private schedule(): void {
    clearTimeout(this.timer);
    if (this.query.length > 0) {
      this.timer = setTimeout((): void => {
        this.reload();
      }, SEARCH_DEBOUNCE_MS);
    } else {
      this.reload();
    }
  }

  private async reload(): Promise<void> {
    const sc = this.schema;
    if (sc === null) {
      return;
    }
    const my = ++this.seq;
    try {
      const page = await SettingsSession.get().callCore<WordPage>('userWords',
        [sc.id, this.query.trim(), 0, this.limit]);
      if (my === this.seq) {
        this.words = page.items;
        this.total = page.total;
      }
    } catch (e) {
      slog('读个人词失败：' + errText(e));
    }
  }

  private keyOf(w: WordRow): string {
    return w.code + '\u0001' + w.text;
  }

  private async remove(w: WordRow): Promise<void> {
    const sc = this.schema;
    if (sc === null) {
      return;
    }
    await dictWrite('已删除「' + w.text + '」', (): Promise<Object | null> =>
    SettingsSession.get().callCore<null>('userWordRemove', [sc.id, w.code, w.text]));
    this.selected = '';
    notifyDictChanged();
    this.reload();
  }

  private clearAll(): void {
    const sc = this.schema;
    if (sc === null) {
      return;
    }
    showConfirmDialog(this.getUIContext(), '清空个人词', '「' + sc.name + '」的个人词全部删除，不能恢复。', '清空',
      (): void => {
        dictWrite('已清空', (): Promise<Object | null> =>
        SettingsSession.get().callCore<number>('userWordsClear', [sc.id])).then((): void => {
          this.selected = '';
          notifyDictChanged();
          this.reload();
        });
      });
  }

  @Builder
  wordRow(w: WordRow) {
    Row() {
      Text(w.text).fontSize(17).fontColor($r('app.color.s_title')).layoutWeight(1)
      Text(w.code).fontSize(15).fontColor($r('app.color.s_summary'))
      if (this.selected === this.keyOf(w)) {
        Text('删除')
          .fontSize(15)
          .fontColor($r('app.color.s_primary'))
          .padding({ left: 16, top: 6, bottom: 6 })
          .id('dictWordDelete')
          .onClick((): void => {
            this.remove(w);
          })
      }
    }
    .width('100%')
    .padding({ left: ROW_PAD, right: ROW_PAD, top: 12, bottom: 12 })
    .onClick((): void => {
      this.selected = this.selected === this.keyOf(w) ? '' : this.keyOf(w);
    })
  }

  build() {
    Column({ space: 12 }) {
      if (this.schema === null) {
        SmallTitle({ text: this.hint })
      } else {
        SmallTitle({ text: schemaTitle(this.schema) + ' · 共 ' + this.total + ' 条' })
        SCard() {
          Column() {
            TextInput({ text: this.query, placeholder: '按编码或词搜索' })
              .fontSize(16)
              .backgroundColor($r('app.color.s_field_bg'))
              .borderRadius(12)
              .width('100%')
              .id('dictWordSearch')
              .onChange((v: string): void => {
                this.query = v;
                this.limit = PAGE_SIZE;
                this.schedule();
              })
          }
          .padding(12)
          if (this.words.length === 0) {
            NavRow({ title: this.query.trim().length === 0 ? '还没有个人词' : '没有找到' })
          }
          ForEach(this.words, (w: WordRow) => {
            this.wordRow(w)
          }, (w: WordRow): string => this.keyOf(w))
          if (this.words.length < this.total) {
            NavRow({
              title: '显示更多',
              summary: wordsMoreSummary(this.words.length, this.total),
              onTap: (): void => {
                this.limit += PAGE_SIZE;
                this.reload();
              },
            })
          }
        }
        SmallTitle({ text: '数据' })
        SCard() {
          NavRow({
            title: '清空个人词',
            summary: '删除当前方案的全部个人词',
            icon: SettingsSymbols.clear,
            onTap: (): void => this.clearAll(),
          })
        }
      }
    }
    .width('100%')
  }
}

// ── 添加词条 ───────────────────────────────────────────────────

/** 添加词条：词 + 编码两个输入框，成功才清空（被核心拒了——编码不合法、只读模式——不用重填） */
@Component
export struct DictAdd {
  @State private schema: SchemaRow | null = null;
  @State private hint: string = STARTING;
  @State private newText: string = '';
  @State private newCode: string = '';

  aboutToAppear(): void {
    loadActiveSchema().then((sc: SchemaRow | null): void => {
      this.schema = sc;
      if (sc === null) {
        this.hint = '没有正在使用的方案';
      }
    }).catch((e: Error): void => {
      this.hint = errText(e);
    });
  }

  private async add(sc: SchemaRow): Promise<void> {
    const code = this.newCode.trim();
    const text = this.newText.trim();
    if (code.length === 0 || text.length === 0) {
      SettingsSession.get().toast('词和编码都要填');
      return;
    }
    const ok = await dictWrite('已添加「' + text + '」', (): Promise<Object | null> =>
    SettingsSession.get().callCore<null>('userWordAdd', [sc.id, code, text]));
    if (ok) {
      this.newCode = '';
      this.newText = '';
      notifyDictChanged();
    }
  }

  build() {
    Column({ space: 12 }) {
      if (this.schema === null) {
        SmallTitle({ text: this.hint })
      } else {
        SmallTitle({ text: '加到「' + schemaTitle(this.schema) + '」' })
        SCard() {
          Column({ space: 8 }) {
            TextInput({ text: this.newText, placeholder: '词' })
              .fontSize(16)
              .backgroundColor($r('app.color.s_field_bg'))
              .borderRadius(12)
              .width('100%')
              .id('dictAddText')
              .onChange((v: string): void => {
                this.newText = v;
              })
            TextInput({ text: this.newCode, placeholder: '编码（拼音可用空格分音节，如 ni hao）' })
              .fontSize(16)
              .backgroundColor($r('app.color.s_field_bg'))
              .borderRadius(12)
              .width('100%')
              .id('dictAddCode')
              .onChange((v: string): void => {
                this.newCode = v;
              })
            Button('添加', { type: ButtonType.Capsule })
              .fontColor($r('app.color.s_on_primary'))
              .backgroundColor($r('app.color.s_primary'))
              .width('100%')
              .id('dictAddButton')
              .onClick((): void => {
                const sc = this.schema;
                if (sc !== null) {
                  this.add(sc);
                }
              })
          }
          .padding(12)
        }
      }
    }
    .width('100%')
  }
}

// ── 词库统计 ───────────────────────────────────────────────────

function tstr(t: TomlTable, key: string): string {
  const v = t[key];
  return typeof v === 'string' ? v as string : '';
}

/**
 * 词库统计：当前方案的系统词库条目、码长、简码、重码、字集覆盖。数字与电脑版「词库统计」对话框同一份
 * （核心 dict_stats_api），文字见 DictStatsFormat。整表扫一遍，拼音大词库百毫秒到秒级；核心按词库指纹缓存
 * 结果，再次打开是秒出的。
 */
@Component
export struct DictStatsPage {
  @State private schema: SchemaRow | null = null;
  @State private hint: string = STARTING;
  @State private result: TomlTable | null = null;
  @State private error: string = '';
  @State private showAllTop: boolean = false;
  private seq: number = 0;

  aboutToAppear(): void {
    this.init();
  }

  private async init(): Promise<void> {
    try {
      this.schema = await loadActiveSchema();
      if (this.schema === null) {
        this.hint = '没有正在使用的方案';
        return;
      }
      await this.load(false);
    } catch (e) {
      this.hint = errText(e);
    }
  }

  private async load(refresh: boolean): Promise<void> {
    const sc = this.schema;
    if (sc === null) {
      return;
    }
    const my = ++this.seq;
    this.result = null;
    this.error = '';
    try {
      const text = await SettingsSession.get().callCore<string>('dictStats', [sc.id, TOP_N, refresh]);
      if (my === this.seq) {
        this.result = JSON.parse(text) as TomlTable;
      }
    } catch (e) {
      if (my === this.seq) {
        this.error = errText(e);
      }
    }
  }

  @Builder
  lines(list: StatsLine[]) {
    ForEach(list, (l: StatsLine) => {
      NavRow({ title: l.title, summary: l.detail ?? '' })
    }, (l: StatsLine, i: number): string => i + ':' + l.title)
  }

  @Builder
  column(col: TomlTable, multi: boolean) {
    SmallTitle({ text: multi ? '成员方案：' + this.colName(col) : this.colName(col) })
    SCard() {
      this.lines(statsOverviewLines(col))
    }
    SmallTitle({ text: '各词库' })
    SCard() {
      this.lines(statsLayers(col))
    }
    if (statsCodeLen(col).length > 0 || statsShortCodes(col) !== null) {
      SmallTitle({ text: '码长分布' })
      SCard() {
        this.lines(statsCodeLen(col))
        if (statsShortCodes(col) !== null) {
          NavRow({ title: '简码', summary: (statsShortCodes(col) ?? '').replace('简码：', '') })
        }
      }
    }
    SmallTitle({ text: tstr(col, 'engineType') === 'pinyin' ? '同码' : '重码' })
    SCard() {
      NavRow({ title: '合计', summary: statsDup(col) })
      if (statsMainDup(col) !== null) {
        NavRow({ title: '主库', summary: (statsMainDup(col) ?? '').replace('主库：', '') })
      }
      if (statsCharFull(col) !== null) {
        NavRow({ title: '单字全码', summary: (statsCharFull(col) ?? '').replace('单字全码：', '') })
      }
      if (statsExtra(col) !== null) {
        NavRow({ title: '多码 / 多音', summary: statsExtra(col) ?? '' })
      }
    }
    if (statsTop(col, TOP_N).length > 0) {
      SmallTitle({ text: '重码最多的编码（成员按序位）' })
      SCard() {
        this.lines(this.showAllTop ? statsTop(col, TOP_N) : statsTop(col, TOP_N).slice(0, TOP_SHOWN))
        if (!this.showAllTop && statsTop(col, TOP_N).length > TOP_SHOWN) {
          NavRow({
            title: '查看更多',
            summary: '共 ' + statsTop(col, TOP_N).length + ' 组',
            onTap: (): void => {
              this.showAllTop = true;
            },
          })
        }
      }
    }
    if (statsCharsets(col).length > 0) {
      SmallTitle({ text: '字集覆盖' })
      SCard() {
        this.lines(statsCharsets(col))
        if (statsFreq(col) !== null) {
          NavRow({
            title: '说明',
            summary: '静重：字集内按单字全码分组的非首选字数；选重率：按字频加权、最优码不在首选的比例。' +
              (statsFreq(col) ?? ''),
          })
        }
      }
    }
  }

  private colName(col: TomlTable): string {
    const n = tstr(col, 'schemaName');
    return n.length > 0 ? n : tstr(col, 'schemaId');
  }

  build() {
    Column({ space: 12 }) {
      if (this.schema === null) {
        SmallTitle({ text: this.hint })
      } else if (this.error.length > 0) {
        SmallTitle({ text: '统计失败：' + this.error })
        SCard() {
          NavRow({
            title: '重试',
            onTap: (): void => {
              this.load(false);
            },
          })
        }
      } else if (this.result === null) {
        SmallTitle({ text: '统计中…首次统计可能需要先编译词库，请稍候' })
      } else {
        ForEach(statsColumns(this.result as TomlTable), (col: TomlTable) => {
          this.column(col, statsColumns(this.result as TomlTable).length > 1)
        }, (col: TomlTable, i: number): string => i + ':' + this.colName(col))
        SmallTitle({ text: statsStatus(this.result as TomlTable) })
        SCard() {
          NavRow({
            title: '重新统计',
            summary: '不用缓存，重新扫一遍词库',
            onTap: (): void => {
              this.load(true);
            },
          })
        }
      }
    }
    .width('100%')
  }
}
