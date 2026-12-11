// 方案设置页（对应安卓 settings/SchemeSettingsScreen.kt 的页面与 SchemeData 装载、SchemaDetailSection.kt 的
// BoolSettingRow / ChoiceSettingRow、SchemaDictsSection.kt、SchemeCopyDialog.kt）。
//
// 方案页每行的齿轮进来：第一屏是方案信息与分组入口，每组一个子页（route.detail = 组名），组内项直接列出。
// 两条数据口：
// - 表单项（清单 scheme_form 页，键 `schema.<类型>.*`）经 SchemeFormValues + RpcSchemeFormIo，与电脑版方案对话框同口径；
// - 方案属性（双拼布局、辅助码来源、标点、命令短语、整句输入）经 core.schemaSettings / setSchemaSetting（SchemaWrite）。
// 纯逻辑（分组、恢复默认范围、预设行、复制、文案）都在 settings/ 下，这里只接线。
import { RpcSchemeFormIo } from '../../ipc/RpcBackends';
import { T9Availability, T9Toggle } from '../../keyboard/T9Availability';
import {
  AUX_SOURCE_LABELS, BEHAVIOR_ROWS, BehaviorRow, ChoiceEntries, InstalledSchemaInfo, KEY_AUX_FILES, KEY_SENTENCE, KEY_SPLIT,
  KEY_SHUANGPIN_LAYOUT, PUNCT_LABELS, SchemaSettingItem, SchemaSettingKind, SchemaSettingsInfo, SchemaWrite,
  SchemaWriteKind, choiceEntries, infoSummary, writeFor,
} from '../SchemaDetailSection';
import { CopyFailure, CopyResult, CopyTarget, copyBlocks, copyToTargets, schemeFamily } from '../SchemeCopy';
import { SchemeFormValues } from '../SchemeFormValues';
import {
  AUX_FORM_ENABLED, ResetScope, SchemeGroup, SchemeGroupKind, groupResettable, presetsLine, resetScope, schemeGroups,
} from '../SchemeSettingsScreen';
import { copyResultText, groupSummary } from '../SchemeUiText';
import { SUB_NUMPAD_SYMBOLS, schemeIdOf, schemeSub } from '../SettingsActivity';
import { SectionItems, SettingItem, SettingOption, SettingSource } from '../SettingsManifest';
import { ItemRow, SelectRow } from './ItemRows';
import { ImeStatusNote, ScreenChrome } from './ManifestScreens';
import { SchemeRemovalCard } from './SchemeImportUi';
import { HideOnPhoneCard } from './SchemeListUi';
import { NavRow, SCard, SmallTitle, ToggleLine, showConfirmDialog } from './SettingsChrome';
import { DEST_NAME, Route, SettingsNav } from './SettingsNav';
import { ItemWriter, SettingsSession, SettingsState, errText, parseToml, slog } from './SettingsSession';

// ── 行：方案属性 ──────────────────────────────────────────────

/** 开关项：拨回默认值 = 恢复（删掉这一项的覆盖，回到跟随） */
@Component
struct BoolSettingRow {
  @Prop title: string = '';
  @Prop summary: string = '';
  item: SchemaSettingItem = new SchemaSettingItem('', 0, SchemaSettingKind.BOOL, 'false', 'false', false, []);
  onWrite: (w: SchemaWrite) => void = (w: SchemaWrite): void => {};

  build() {
    ToggleLine({
      title: this.title,
      summary: this.summary,
      checked: this.item.value === 'true',
      onChange: (on: boolean): void => this.onWrite(writeFor(this.item, on.toString())),
    })
  }
}

/** 下拉项：值域来自核心，文字取 labels（没有的显示原值）；选回默认值 = 恢复 */
@Component
struct ChoiceSettingRow {
  @Prop title: string = '';
  @Prop summary: string = '';
  item: SchemaSettingItem = new SchemaSettingItem('', 0, SchemaSettingKind.CHOICE, '', '', false, []);
  labels: Map<string, string> = new Map<string, string>();
  onWrite: (w: SchemaWrite) => void = (w: SchemaWrite): void => {};

  /** SelectRow 吃清单项：按核心给的值域现拼一个 */
  private asItem(): SettingItem {
    const e: ChoiceEntries = choiceEntries(this.item, this.labels);
    const it = new SettingItem('', '', this.item.key, SettingSource.ENGINE, 'select', this.title, this.summary, null);
    it.options = e.values.map((v: string, i: number): SettingOption => new SettingOption(v, e.names[i]));
    return it;
  }

  build() {
    SelectRow({
      item: this.asItem(),
      summary: this.summary,
      value: this.item.value,
      // 点回当前项不写：否则 PC 钉住、恰等于默认值的覆盖会被当成「选回默认」删掉
      onSelect: (v: string): void => {
        if (v !== this.item.value) {
          this.onWrite(writeFor(this.item, v));
        }
      },
    })
  }
}

// ── 页面数据 ──────────────────────────────────────────────────

class MemberName {
  id: string;
  name: string;

  constructor(id: string, name: string) {
    this.id = id;
    this.name = name;
  }
}

class LayoutRow {
  id: string = '';
  name: string = '';
}

/** 方案设置页读到的全部东西 */
class SchemeData {
  form: SchemeFormValues;
  props: SchemaSettingsInfo;
  installed: InstalledSchemaInfo | null = null;
  layoutNames: Map<string, string> = new Map<string, string>();
  memberNames: MemberName[] = [];
  hasDicts: boolean = false;
  t9Capable: boolean = false;
  /** 「启用九宫格键盘布局」此刻开着 */
  t9Enabled: boolean = false;
  /** 能复制设置过去的同类方案（不含自己） */
  copyTargets: CopyTarget[] = [];

  constructor(form: SchemeFormValues, props: SchemaSettingsInfo) {
    this.form = form;
    this.props = props;
  }

  get name(): string {
    return this.props.name.length > 0 ? this.props.name : this.props.id;
  }
}

/** 方案表单行的写入口：引擎项写方案覆盖层，键盘自己的项（source = android）委托给全局设置 */
class SchemeWriter implements ItemWriter {
  private form: SchemeFormValues;
  private io: RpcSchemeFormIo;
  private changed: () => void;

  constructor(form: SchemeFormValues, io: RpcSchemeFormIo, changed: () => void) {
    this.form = form;
    this.io = io;
    this.changed = changed;
  }

  write(item: SettingItem, value: Object): void {
    if (item.source === SettingSource.ANDROID) {
      SettingsSession.get().write(item, value);
    } else {
      const err = this.form.set(item, value);
      if (err !== null) {
        SettingsSession.get().toast(err);
      }
    }
    this.changed();
  }

  async commit(item: SettingItem, value: Object): Promise<string | null> {
    if (item.source === SettingSource.ANDROID) {
      const e = await SettingsSession.get().commit(item, value);
      this.changed();
      return e;
    }
    const err = this.form.set(item, value);
    this.changed();
    if (err !== null) {
      return err;
    }
    return await this.io.flush();
  }
}

async function loadScheme(id: string, io: RpcSchemeFormIo): Promise<SchemeData> {
  const s = SettingsSession.get();
  await io.prefetch(id);
  const form = new SchemeFormValues(id, io, (k: string): string | null => s.values.typeOf(k), s.values,
    (m: string): void => slog(m));
  const loadErr = form.load();
  if (loadErr !== null) {
    throw new Error(loadErr);
  }
  const installed = await s.callCore<InstalledSchemaInfo[]>('installedSchemas', []);
  const props = await s.callCore<SchemaSettingsInfo>('schemaSettings', [id]);
  const d = new SchemeData(form, props);
  for (const x of installed) {
    if (x.id === id) {
      d.installed = x;
    }
  }
  const nameOf = (mid: string): string => {
    for (const x of installed) {
      if (x.id === mid) {
        return x.name.length > 0 ? x.name : mid;
      }
    }
    return mid;
  };
  d.memberNames = form.members.map((m: string): MemberName => new MemberName(m, nameOf(m)));
  const layouts = await s.callCore<LayoutRow[]>('shuangpinLayouts', []);
  for (const l of layouts) {
    d.layoutNames.set(l.id, l.name.length > 0 ? l.name : l.id);
  }
  try {
    d.hasDicts = (await s.callCore<Object[]>('schemaDicts', [id])).length > 0;
  } catch (e) {
    d.hasDicts = false;
  }
  try {
    d.t9Capable = await s.callCore<boolean>('keypadSupported', [id]);
  } catch (e) {
    d.t9Capable = false;
  }
  const kb = s.values.keyboardValues();
  const onRaw = kb.get(T9Availability.KEY_ON);
  const offRaw = kb.get(T9Availability.KEY_OFF);
  d.t9Enabled = T9Availability.enabled(typeof onRaw === 'string' ? onRaw as string : null,
    typeof offRaw === 'string' ? offRaw as string : null, id, props.engineType);
  // 同类方案才能互相复制
  const family = schemeFamily(props.engineType);
  const others = installed.filter((x: InstalledSchemaInfo): boolean => x.id !== id);
  const types = await Promise.all(others.map((x: InstalledSchemaInfo): Promise<string> =>
    s.callCore<SchemaSettingsInfo>('schemaSettings', [x.id]).then((p: SchemaSettingsInfo): string => p.engineType,
      (): string => '')));
  others.forEach((x: InstalledSchemaInfo, i: number): void => {
    if (types[i].length > 0 && schemeFamily(types[i]) === family) {
      d.copyTargets.push(new CopyTarget(x.id, x.name.length > 0 ? x.name : x.id, types[i]));
    }
  });
  return d;
}

// ── 页面 ──────────────────────────────────────────────────────

/** 方案设置：route.detail 为空画第一屏，否则画那一组（路由 `scheme:<id>`，见 docs/settings-ui.md） */
@Component
export struct SchemeSettingsPage {
  route: Route = new Route(null, null, null, '');
  @Consume('settings') @Watch('onSt') st: SettingsState;
  @Consume('screenChrome') chrome: ScreenChrome;
  @State private data: SchemeData | null = null;
  @State private error: string = '';
  /** 值变了递增（表单写入、重载后），各行据此重算 */
  @State private ver: number = 0;
  private io: RpcSchemeFormIo = new RpcSchemeFormIo(SettingsSession.get().rpc, parseToml);
  private writer: SchemeWriter | null = null;
  private loading: boolean = false;
  /** 方案属性的写入串行：核心每次整份读改写，并行会互相覆盖 */
  private writeChain: Promise<void> = Promise.resolve();
  private quiet: boolean = false;

  private schemeId(): string {
    return schemeIdOf(this.route.sub) ?? '';
  }

  aboutToAppear(): void {
    this.io.onError = (msg: string): void => {
      slog('方案表单提交失败：' + msg);
      if (!this.quiet) {
        SettingsSession.get().toast(msg);
      }
    };
    this.io.onResync = (): void => {
      if (this.data !== null) {
        this.data.form.load();
      }
      this.ver++;
    };
    // 标题栏「恢复默认」：第一屏管整个方案，分组页管这一组。读数据之前就挂上，图标不随加载晚出现
    const group = this.route.detail;
    if (group === null || groupResettable(group)) {
      this.chrome.reset = (): void => this.askReset();
    }
    this.load();
  }

  onSt(): void {
    if (this.data === null && this.error.length === 0 && this.st.loaded) {
      this.load();
    }
  }

  private async load(): Promise<void> {
    if (this.loading || !this.st.loaded) {
      return;
    }
    this.loading = true;
    try {
      const d = await loadScheme(this.schemeId(), this.io);
      this.writer = new SchemeWriter(d.form, this.io, (): void => {
        this.ver++;
      });
      this.data = d;
      this.error = '';
      this.ver++;
    } catch (e) {
      this.error = errText(e as Error);
    } finally {
      this.loading = false;
    }
  }

  /** 方案属性的写入：串行写盘（核心随即重载），完后重读 */
  private writeProp(action: SchemaWrite): Promise<void> {
    const run = async (): Promise<void> => {
      const s = SettingsSession.get();
      const id = this.schemeId();
      try {
        if (action.kind === SchemaWriteKind.SET) {
          await s.callCore<null>('setSchemaSetting', [id, action.key, action.value]);
        } else if (action.kind === SchemaWriteKind.RESET) {
          await s.callCore<null>('resetSchemaSetting', [id, action.key]);
        } else {
          await s.callCore<null>('resetSchemaSettings', [id]);
        }
      } catch (e) {
        s.toast(errText(e as Error));
      }
      await this.load();
    };
    this.writeChain = this.writeChain.then(run);
    return this.writeChain;
  }

  private groups(d: SchemeData): SchemeGroup[] {
    return schemeGroups(d.props.engineType, SettingsSession.get().manifest, d.props.items, d.t9Capable, d.hasDicts,
      d.memberNames.length > 0);
  }

  private currentGroup(d: SchemeData): SchemeGroup | null {
    const name = this.route.detail;
    if (name === null) {
      return null;
    }
    for (const g of this.groups(d)) {
      if (g.name === name) {
        return g;
      }
    }
    // 组不在（直达链接指向的组，此方案没有）：显示方案首页，不留空白页
    return null;
  }

  private askReset(): void {
    const d = this.data;
    if (d === null) {
      return;
    }
    const sc: ResetScope = resetScope(d.props.engineType, SettingsSession.get().manifest, d.props.items, d.t9Capable,
      d.hasDicts, d.memberNames.length > 0, d.form, this.route.detail);
    if (sc.count === 0) {
      SettingsSession.get().toast('本页都是默认设置');
      return;
    }
    showConfirmDialog(this.getUIContext(), '恢复默认', sc.message, '恢复', (): void => {
      this.doReset(d, sc);
    });
  }

  private async doReset(d: SchemeData, sc: ResetScope): Promise<void> {
    const s = SettingsSession.get();
    const err = d.form.reset(sc.items);
    const flushErr = await this.io.flush();
    const bad = err ?? flushErr;
    if (bad !== null) {
      s.toast('恢复失败：' + bad);
    }
    if (sc.wholeScheme && sc.propKeys.length > 0) {
      await this.writeProp(SchemaWrite.resetAll());
    } else if (sc.propKeys.length > 0) {
      for (const k of sc.propKeys) {
        await this.writeProp(SchemaWrite.reset(k));
      }
    } else {
      await this.load();
    }
  }

  private propItem(d: SchemeData, key: string): SchemaSettingItem | null {
    for (const it of d.props.items) {
      if (it.key === key) {
        return it;
      }
    }
    return null;
  }

  build() {
    Column({ space: 12 }) {
      if (!this.st.loaded) {
        ImeStatusNote()
      } else if (this.error.length > 0) {
        SCard() {
          NavRow({ title: '读不到方案设置', summary: this.error })
        }
      } else if (this.data !== null) {
        if (this.currentGroup(this.data) === null) {
          this.firstScreen(this.data)
        } else {
          this.groupScreen(this.data, this.currentGroup(this.data) as SchemeGroup)
        }
      }
    }
    .width('100%')
  }

  // ── 第一屏 ──

  @Builder
  firstScreen(d: SchemeData) {
    SCard() {
      NavRow({ title: d.name, summary: infoSummary(d.props, d.installed) })
      if (this.presets(d).length > 0) {
        NavRow({ title: '本方案预设', summary: this.presets(d) })
      }
    }
    SmallTitle({ text: '设置' })
    SCard() {
      ForEach(this.groups(d), (g: SchemeGroup) => {
        NavRow({
          title: g.name,
          summary: this.ver >= 0 ? this.summaryOf(d, g) : '',
          onTap: (): void => SettingsNav.openDetail(this.route, g.name, g.name),
        })
      }, (g: SchemeGroup): string => g.name + '|' + this.summaryOf(d, g))
    }
    if (d.copyTargets.length > 0 && copyBlocks(d.props.engineType, SettingsSession.get().manifest).length > 0) {
      SCard() {
        NavRow({
          title: '复制到其它方案',
          summary: '把本方案的设置一次性写给同类方案（' + d.copyTargets.map((t: CopyTarget): string => t.name).join('、') + '）',
          onTap: (): void => this.openCopy(d),
        })
      }
    }
    // 删除放最底下：只对用户导入的方案出现，自带方案没有
    if (d.installed !== null) {
      SchemeRemovalCard({
        info: d.installed,
        onDone: (): void => SettingsNav.back(),
      })
    }
    HideOnPhoneCard({ schemeId: d.props.id })
  }

  private presets(d: SchemeData): string {
    if (this.ver < 0) {
      return '';
    }
    const items: SettingItem[] = [];
    for (const sec of SettingsSession.get().manifest.schemeGroups(d.props.engineType)) {
      for (const it of sec.items) {
        items.push(it);
      }
    }
    return presetsLine(d.form.presets(), items, d.form) ?? '';
  }

  private summaryOf(d: SchemeData, g: SchemeGroup): string {
    return groupSummary(g, d.form, d.t9Enabled, d.name, d.props.items, d.memberNames.map((m: MemberName): string => m.name));
  }

  private copyDialog: CustomDialogController | null = null;

  private openCopy(d: SchemeData): void {
    const manifest = SettingsSession.get().manifest;
    const blocks = copyBlocks(d.props.engineType, manifest);
    this.copyDialog = new CustomDialogController({
      builder: SchemeCopyDialog({
        sourceName: d.name,
        blocks: blocks,
        targets: d.copyTargets,
        copy: (items: SettingItem[], targets: CopyTarget[]): Promise<CopyResult> => this.copyTo(d, items, targets),
      }),
      alignment: DialogAlignment.Center,
      customStyle: true,
      width: '90%',
    });
    this.copyDialog.open();
  }

  /** 逐个目标写入；提交失败（核心拒绝）晚一拍到，所以做完要等一下提交链并算进结果 */
  private async copyTo(d: SchemeData, items: SettingItem[], targets: CopyTarget[]): Promise<CopyResult> {
    const s = SettingsSession.get();
    this.quiet = true;
    try {
      const r = copyToTargets(d.props.id, items, targets, this.io,
        (k: string): string | null => s.values.typeOf(k));
      const late = await this.io.flush();
      if (late !== null) {
        r.failed.push(new CopyFailure(r.copied.join('、'), late));
        return new CopyResult([], r.failed);
      }
      return r;
    } finally {
      this.quiet = false;
    }
  }

  // ── 分组页 ──

  @Builder
  groupScreen(d: SchemeData, g: SchemeGroup) {
    if (g.kind === SchemeGroupKind.FORM) {
      if (this.propItem(d, KEY_SHUANGPIN_LAYOUT) !== null && g.name === '基本') {
        SCard() {
          ChoiceSettingRow({
            title: '双拼布局',
            summary: '决定声母韵母怎么落到键位上',
            item: this.propItem(d, KEY_SHUANGPIN_LAYOUT) as SchemaSettingItem,
            labels: d.layoutNames,
            onWrite: (w: SchemaWrite): void => {
              this.writeProp(w);
            },
          })
        }
      }
      FormCard({ items: g.items, all: g.items, values: d.form, writer: this.writer, ver: this.ver, allOn: true })
    } else if (g.kind === SchemeGroupKind.AUX) {
      FormCard({
        items: g.items.filter((it: SettingItem): boolean => it.key === AUX_FORM_ENABLED),
        all: g.items, values: d.form, writer: this.writer, ver: this.ver, allOn: true,
      })
      if (this.auxOn(d, g)) {
        if (this.propItem(d, KEY_AUX_FILES) !== null) {
          SCard() {
            ChoiceSettingRow({
              title: '辅助码来源',
              summary: '用哪张字形码表筛选；双拼多为小鹤 / 自然码 / 首右，全拼多为笔画',
              item: this.propItem(d, KEY_AUX_FILES) as SchemaSettingItem,
              labels: AUX_SOURCE_LABELS,
              onWrite: (w: SchemaWrite): void => {
                this.writeProp(w);
              },
            })
          }
        }
        FormCard({
          items: g.items.filter((it: SettingItem): boolean => it.key !== AUX_FORM_ENABLED),
          all: g.items, values: d.form, writer: this.writer, ver: this.ver, allOn: true,
        })
      }
    } else if (g.kind === SchemeGroupKind.T9) {
      T9Group({ data: d, group: g, writer: this.writer, ver: this.ver, route: this.route })
    } else if (g.kind === SchemeGroupKind.DICTS) {
      SchemaDictsSection({ title: '扩展词库', schemaIds: [d.props.id] })
    } else if (g.kind === SchemeGroupKind.BEHAVIOR) {
      SCard() {
        ForEach(d.props.items.filter((it: SchemaSettingItem): boolean => BEHAVIOR_ROWS.has(it.key)),
          (it: SchemaSettingItem) => {
            if (it.kind === SchemaSettingKind.BOOL) {
              BoolSettingRow({
                title: (BEHAVIOR_ROWS.get(it.key) as BehaviorRow).title,
                summary: (BEHAVIOR_ROWS.get(it.key) as BehaviorRow).hint,
                item: it,
                onWrite: (w: SchemaWrite): void => {
                  this.writeProp(w);
                },
              })
            } else {
              ChoiceSettingRow({
                title: (BEHAVIOR_ROWS.get(it.key) as BehaviorRow).title,
                summary: (BEHAVIOR_ROWS.get(it.key) as BehaviorRow).hint,
                item: it,
                labels: PUNCT_LABELS,
                onWrite: (w: SchemaWrite): void => {
                  this.writeProp(w);
                },
              })
            }
          }, (it: SchemaSettingItem): string => it.key + ':' + it.value)
      }
    } else if (g.kind === SchemeGroupKind.SENTENCE) {
      if (this.propItem(d, KEY_SENTENCE) !== null) {
        SCard() {
          BoolSettingRow({
            title: '启用整句输入',
            summary: '实验性功能：超过码长的编码自动切分并组句。简码歧义下切分可能出错，需用分隔符（如 q\'j）划定边界；' +
              '开启后顶码上屏、全码唯一自动上屏、满码空码清空不再生效',
            item: this.propItem(d, KEY_SENTENCE) as SchemaSettingItem,
            onWrite: (w: SchemaWrite): void => {
              this.writeProp(w);
            },
          })
        }
        FormCard({
          items: g.items, all: g.items, values: d.form, writer: this.writer, ver: this.ver,
          allOn: (this.propItem(d, KEY_SENTENCE) as SchemaSettingItem).value === 'true',
        })
      }
    } else if (g.kind === SchemeGroupKind.SPLIT) {
      if (this.propItem(d, KEY_SPLIT) !== null) {
        SCard() {
          ToggleLine({
            title: '启用切分输入',
            detail: '满码打出后没有任何候选时，把编码切成两段，各取一个简码拼成候选（hfkn → 很可能）。' +
              '混输方案下不生效。与整句输入同开时，顶码上屏会失效。',
            checked: (this.propItem(d, KEY_SPLIT) as SchemaSettingItem).value === 'true',
            onChange: (on: boolean): void => {
              this.writeProp(writeFor(this.propItem(d, KEY_SPLIT) as SchemaSettingItem, on.toString()));
            },
          })
        }
      }
    } else if (g.kind === SchemeGroupKind.MEMBERS) {
      SCard() {
        ForEach(d.memberNames, (m: MemberName, i: number) => {
          NavRow({
            title: (i === 0 ? '码表部分：' : '拼音部分：') + m.name,
            summary: i === 0 ? '上屏、调频、造词等码表行为取自这个方案' : '简拼、调频、自动学习等拼音行为取自这个方案',
            onTap: (): void => SettingsNav.openSub(this.route, schemeSub(m.id), m.name),
          })
        }, (m: MemberName): string => m.id)
      }
    }
  }

  private auxOn(d: SchemeData, g: SchemeGroup): boolean {
    if (this.ver < 0) {
      return false;
    }
    for (const it of g.items) {
      if (it.key === AUX_FORM_ENABLED) {
        return d.form.bool(it);
      }
    }
    return false;
  }
}

/**
 * 表单项一张卡。依赖的开关（enabled_when，依赖项在 all 里找）关着的项照电脑版灰着显示，不藏：
 * 藏起来的话总开关关着时一组只剩一行，看着像比电脑版少了项。enabled = false 时整卡灰着。
 */
@Component
struct FormCard {
  items: SettingItem[] = [];
  all: SettingItem[] = [];
  values: SchemeFormValues | null = null;
  writer: ItemWriter | null = null;
  @Prop ver: number = 0;
  @Prop allOn: boolean = true;

  private shown(): SettingItem[] {
    const v = this.values as SchemeFormValues;
    return this.ver >= 0 ? this.items.filter((it: SettingItem): boolean => v.available(it)) : [];
  }

  build() {
    if (this.shown().length > 0) {
      SCard() {
        ForEach(this.shown(), (it: SettingItem) => {
          ItemRow({
            item: it,
            values: this.values,
            writer: this.writer,
            ver: this.ver,
            enabledRow: this.allOn && (this.values as SchemeFormValues).visible(it, this.all),
          })
        }, (it: SettingItem): string => it.key)
      }
    }
  }
}

/**
 * 「九宫格键盘」组：启用开关（键盘配置，按方案记）；开着时列出随开关的清单项（全拼的读法栏）与
 * 九宫格标点入口。关掉后键盘列表不再有这个方案的九宫格项，正在用九宫格的话下次弹出键盘退回全键盘。
 */
@Component
struct T9Group {
  data: SchemeData | null = null;
  group: SchemeGroup = new SchemeGroup('', SchemeGroupKind.T9);
  writer: ItemWriter | null = null;
  @Prop ver: number = 0;
  route: Route = new Route(null, null, null, '');
  @State private on: boolean = false;

  private d(): SchemeData {
    return this.data as SchemeData;
  }

  aboutToAppear(): void {
    this.on = this.d().t9Enabled;
  }

  private set(v: boolean): void {
    this.on = v;
    this.d().t9Enabled = v;
    const id = this.d().props.id;
    // 读改写整段在配置锁里做：连点「开 → 关」不会两次都基于同一份旧值
    SettingsSession.get().values.editKeyboard((m: Map<string, Object>): void => {
      const onRaw = m.get(T9Availability.KEY_ON);
      const offRaw = m.get(T9Availability.KEY_OFF);
      const t: T9Toggle = T9Availability.toggled(typeof onRaw === 'string' ? onRaw as string : null,
        typeof offRaw === 'string' ? offRaw as string : null, id, v);
      m.set(T9Availability.KEY_ON, t.on);
      m.set(T9Availability.KEY_OFF, t.off);
    });
    SettingsSession.get().bump();
  }

  build() {
    Column({ space: 12 }) {
      SCard() {
        ToggleLine({
          title: '启用九宫格键盘布局',
          summary: '开启后键盘选择、长按中英键菜单里多出「' + this.d().name + ' · 九宫格」',
          checked: this.on,
          onChange: (v: boolean): void => this.set(v),
        })
      }
      if (this.on) {
        FormCard({
          items: this.group.items, all: this.group.items, values: this.d().form, writer: this.writer,
          ver: this.ver, allOn: true,
        })
        SmallTitle({ text: '九宫格标点（所有方案共用）' })
        SCard() {
          // 安卓把九宫格标点编辑直接嵌在这一页；这里进「键盘布局 → 数字键盘符号」同一份数据的编辑页
          NavRow({
            title: SUB_NUMPAD_SYMBOLS,
            summary: '九宫格左列的标点与符号',
            onTap: (): void => {
              SettingsSession.get().nav.pushPath({
                name: DEST_NAME,
                param: new Route('keyboard', SUB_NUMPAD_SYMBOLS, null, SUB_NUMPAD_SYMBOLS),
              });
            },
          })
        }
      }
    }
    .width('100%')
  }
}

// ── 扩展词库 ──────────────────────────────────────────────────

/** 方案的一个附加词库（同 index.d.ts 的 SchemaDictItem） */
class DictRow {
  id: string = '';
  label: string = '';
  description: string = '';
  enabled: boolean = false;
}

/**
 * 方案的附加词库开关（拼音的 16 个细胞词库、五笔的 Emoji / 行政区域…），列表由核心给。
 *
 * schemaIds 的第一个是显示来源，开关同时写到每一个：拼音与双拼各有一份同样的细胞词库清单，
 * 用户在「拼音」页里开一个「成语」，指的是两种拼音都要有，不该让他再去双拼那边找一遍。
 * 不在列表里的方案（某方案没有这个库）跳过，不报错。
 */
@Component
export struct SchemaDictsSection {
  @Prop title: string = '';
  schemaIds: string[] = [];
  @State private dicts: DictRow[] = [];
  /** 写入串行：核心每次是「读整份 dictionaries → 改一项 → 整份写回覆盖」，并行时后写的会盖掉先写的 */
  private writeChain: Promise<void> = Promise.resolve();
  @State private epoch: number = 0;

  aboutToAppear(): void {
    this.reload();
  }

  private async reload(): Promise<void> {
    try {
      // 读列表出错就当没有：设置页不该因此崩
      this.dicts = await SettingsSession.get().callCore<DictRow[]>('schemaDicts', [this.schemaIds[0]]);
    } catch (e) {
      this.dicts = [];
    }
  }

  private set(d: DictRow, on: boolean): void {
    const run = async (): Promise<void> => {
      const s = SettingsSession.get();
      try {
        for (const id of this.schemaIds) {
          const list = await s.callCore<DictRow[]>('schemaDicts', [id]);
          if (list.some((x: DictRow): boolean => x.id === d.id)) {
            await s.callCore<null>('setSchemaDictEnabled', [id, d.id, on]);
          }
        }
      } catch (e) {
        s.toast(errText(e as Error));
        this.epoch++;
      }
      await this.reload();
    };
    this.writeChain = this.writeChain.then(run);
  }

  build() {
    if (this.dicts.length > 0) {
      Column({ space: 12 }) {
        SmallTitle({ text: this.title })
        SCard() {
          ForEach(this.dicts, (d: DictRow) => {
            ToggleLine({
              title: d.label.length > 0 ? d.label : d.id,
              summary: d.description,
              checked: d.enabled,
              onChange: (on: boolean): void => this.set(d, on),
            })
          }, (d: DictRow): string => d.id + ':' + d.enabled + ':' + this.epoch)
        }
      }
      .width('100%')
    }
  }
}

// ── 复制到其它方案 ────────────────────────────────────────────

/** 一行勾选：左边复选框，整行可点 */
@Component
struct CheckRow {
  @Prop title: string = '';
  @Prop checked: boolean = false;
  onChange: (on: boolean) => void = (on: boolean): void => {};

  build() {
    Row() {
      Checkbox()
        .select(this.checked)
        .selectedColor($r('app.color.s_primary'))
        .hitTestBehavior(HitTestMode.None)
        .margin({ right: 12 })
      Text(this.title).fontSize(17).fontColor($r('app.color.s_title')).layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 12, bottom: 12 })
    .id('check:' + this.title)
    .onClick((): void => this.onChange(!this.checked))
  }
}

/**
 * 「复制到其它方案」对话框：先勾目标方案（默认都不勾，必选，放在上面免得被组列表挤出屏），
 * 再勾要复制的组（默认全选），一次写完。copy 返回结果；完成后弹一行结果提示。
 */
@CustomDialog
struct SchemeCopyDialog {
  controller?: CustomDialogController;
  sourceName: string = '';
  blocks: SectionItems[] = [];
  targets: CopyTarget[] = [];
  copy: (items: SettingItem[], targets: CopyTarget[]) => Promise<CopyResult> =
    (items: SettingItem[], targets: CopyTarget[]): Promise<CopyResult> => Promise.resolve(new CopyResult([], []));
  @State private pickedBlocks: string[] = [];
  @State private pickedTargets: string[] = [];
  @State private busy: boolean = false;

  aboutToAppear(): void {
    this.pickedBlocks = this.blocks.map((b: SectionItems): string => b.name);
  }

  private toggle(list: string[], id: string, on: boolean): string[] {
    return on ? list.concat([id]) : list.filter((x: string): boolean => x !== id);
  }

  private canCopy(): boolean {
    return !this.busy && this.pickedBlocks.length > 0 && this.pickedTargets.length > 0;
  }

  private async run(): Promise<void> {
    this.busy = true;
    const items: SettingItem[] = [];
    for (const b of this.blocks) {
      if (this.pickedBlocks.includes(b.name)) {
        for (const it of b.items) {
          items.push(it);
        }
      }
    }
    const to = this.targets.filter((t: CopyTarget): boolean => this.pickedTargets.includes(t.id));
    try {
      const r = await this.copy(items, to);
      SettingsSession.get().toast(copyResultText(r));
    } catch (e) {
      SettingsSession.get().toast('复制失败：' + errText(e as Error));
    }
    this.controller?.close();
  }

  build() {
    Column() {
      Text('复制「' + this.sourceName + '」的设置').fontSize(18).fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.s_title')).padding({ left: 20, right: 20 }).width('100%')
      Text('一次性写给所选方案，之后各改各的。辅助码、整句开关、标点与命令短语不复制。').fontSize(14)
        .fontColor($r('app.color.s_summary')).padding({ left: 20, right: 20, top: 8 }).width('100%')
      Scroll() {
        Column() {
          SmallTitle({ text: '复制到' })
          ForEach(this.targets, (t: CopyTarget) => {
            CheckRow({
              title: t.name,
              checked: this.pickedTargets.includes(t.id),
              onChange: (on: boolean): void => {
                this.pickedTargets = this.toggle(this.pickedTargets, t.id, on);
              },
            })
          }, (t: CopyTarget): string => t.id)
          SmallTitle({ text: '复制哪些设置' }).margin({ top: 8 })
          ForEach(this.blocks, (b: SectionItems) => {
            CheckRow({
              title: b.name,
              checked: this.pickedBlocks.includes(b.name),
              onChange: (on: boolean): void => {
                this.pickedBlocks = this.toggle(this.pickedBlocks, b.name, on);
              },
            })
          }, (b: SectionItems): string => b.name)
        }
        .width('100%')
      }
      .constraintSize({ maxHeight: 360 })
      .margin({ top: 4 })
      .scrollBar(BarState.Off)
      Row({ space: 8 }) {
        Text('取消').fontSize(16).fontColor($r('app.color.s_title')).padding({ left: 14, right: 14, top: 8, bottom: 8 })
          .id('copyCancel')
          .onClick((): void => {
            if (!this.busy) {
              this.controller?.close();
            }
          })
        Text('复制').fontSize(16).fontColor($r('app.color.s_primary')).padding({ left: 14, right: 14, top: 8, bottom: 8 })
          .opacity(this.canCopy() ? 1 : 0.4)
          .id('copyConfirm')
          .onClick((): void => {
            if (this.canCopy()) {
              this.run();
            }
          })
      }
      .width('100%')
      .justifyContent(FlexAlign.End)
      .padding({ left: 20, right: 20, top: 12 })
    }
    .padding({ top: 20, bottom: 16 })
    .backgroundColor($r('app.color.s_card_bg'))
    .borderRadius(20)
    .width('100%')
  }
}
