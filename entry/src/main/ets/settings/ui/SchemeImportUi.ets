// 导入方案包 / 删除方案的界面（对应安卓 settings/SchemeImport.kt 的 SchemeImportController + SchemeImportDialogs +
// SchemeRemovalCard + deleteScheme，SettingsActivity.kt 的 SchemeAdvancedSection）。
//
// 流程与安卓一致：选文件 → 复制进暂存 → 预览 → 确认（覆盖时二次确认）→ 导入 → 结果（可「立即启用」）。
// 状态机用纯逻辑的 SchemeImportState 系列；整个流程持有 SchemeBusy，期间不能再开始别的导入 / 删除。
//
// 大文件的去向（docs/ipc.md「大文件」）：签名带数据共享组时，设置 App 直接把包写进共享目录，核心方法传
// `group:<相对路径>`，输入法进程不经分片通道；没有共享组时读进内存、按 1 MB 一段上传到输入法沙箱的 tmp 根。
// 安卓的文件关联入口（SchemeImportActivity：在文件管理器里点 .wpkg）鸿蒙暂无对应，只保留设置页入口。
import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { ByteSource } from '../DictBackup';
import { InstalledSchemaInfo } from '../SchemaDetailSection';
import { SUB_SCHEME_ADVANCED, schemeSub } from '../SettingsActivity';
import {
  ByteSink, CacheFileInfo, MAX_PACKAGE_BYTES, SchemeBusy, SchemeImportDone, SchemeImportFailed, SchemeImportIdle,
  SchemeImportInfo, SchemeImportKind, SchemeImportPreview, SchemeImportState, SchemeImportWorking, SchemePreviewInfo,
  copyLimited, markInUse, releaseInUse, staleCacheNames,
} from '../SchemeImport';
import {
  brief, deleteResultText, importDoneText, removalConfirmText, removalSummary,
} from '../SchemeUiText';
import { ROOT_GROUP, ROOT_TMP } from '../../ipc/RpcMethods';
import { HiddenSchemaState, SchemaListRow, loadActiveSchemaId, loadInstalledSchemas, setSchemaEnabled } from './SchemeListUi';
import { NavRow, SCard, SmallTitle, ToggleLine, showConfirmDialog } from './SettingsChrome';
import { Route, SettingsNav } from './SettingsNav';
import { SettingsSession, SettingsState, errText, slog } from './SettingsSession';
import { SettingsSymbols } from './SettingsSymbols';
import { schemaRowSummary } from '../SettingsActivity';

/** 共享目录里放方案包的子目录（输入法进程按 `group:<这个>/<文件名>` 找） */
const PKG_DIR = 'rpc-schemes';

// ── 文件读写（ByteSource / ByteSink 的 fileIo 实现）─────────────────

class FileSource implements ByteSource {
  private file: fs.File;

  constructor(file: fs.File) {
    this.file = file;
  }

  read(buf: Uint8Array): number {
    const n = fs.readSync(this.file.fd, buf.buffer, { length: buf.length });
    return n <= 0 ? -1 : n;
  }
}

class FileSink implements ByteSink {
  private file: fs.File;
  private path: string;

  constructor(path: string) {
    this.path = path;
    this.file = fs.openSync(path, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  }

  write(buf: Uint8Array, off: number, len: number): void {
    fs.writeSync(this.file.fd, buf.slice(off, off + len).buffer);
  }

  close(): void {
    fs.closeSync(this.file);
  }

  delete(): void {
    try {
      fs.unlinkSync(this.path);
    } catch (e) {
      // 已经没了
    }
  }
}

/** 没有共享目录时的兜底：先收进内存，再整份上传 */
class MemorySink implements ByteSink {
  chunks: Uint8Array[] = [];
  total: number = 0;

  write(buf: Uint8Array, off: number, len: number): void {
    this.chunks.push(buf.slice(off, off + len));
    this.total += len;
  }

  close(): void {
  }

  delete(): void {
    this.chunks = [];
    this.total = 0;
  }

  bytes(): Uint8Array {
    const out = new Uint8Array(this.total);
    let at = 0;
    for (const c of this.chunks) {
      out.set(c, at);
      at += c.length;
    }
    return out;
  }
}

/** 暂存到哪里：核心方法要的路径，加上用完怎么删 */
class StagedPackage {
  /** 传给 schemePreview / schemeImport 的路径 */
  corePath: string;
  /** 共享目录里的绝对路径；走上传兜底时为空 */
  localFile: string;
  /** 上传兜底时输入法沙箱 tmp 根下的文件名 */
  tmpName: string;

  constructor(corePath: string, localFile: string, tmpName: string) {
    this.corePath = corePath;
    this.localFile = localFile;
    this.tmpName = tmpName;
  }
}

/** 暂存失败的原因（直接给用户看） */
class StageError extends Error {
}

/** 把选中的文件复制进暂存；超限 / 读不了抛 StageError */
async function stagePackage(ctx: common.Context, uri: string, onText: (t: string) => void): Promise<StagedPackage> {
  const rpc = SettingsSession.get().rpc;
  const name = 'pkg-' + Date.now() + '-' + Math.floor(Math.random() * 1000000) + '.wpkg';
  let src: fs.File;
  try {
    src = fs.openSync(uri, fs.OpenMode.READ_ONLY);
  } catch (e) {
    throw new StageError('无法读取所选文件');
  }
  try {
    const gdir = await rpc.groupDir(ctx);
    if (gdir !== null) {
      const dir = gdir + '/' + PKG_DIR;
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir);
      }
      sweepStale(dir);
      const file = dir + '/' + name;
      markInUse(name);
      const ok = copyLimited(new FileSource(src), new FileSink(file));
      if (!ok) {
        releaseInUse(name);
        throw new StageError('文件超过 ' + (MAX_PACKAGE_BYTES >> 20) + 'MB，不像是方案包');
      }
      return new StagedPackage(ROOT_GROUP + ':' + PKG_DIR + '/' + name, file, '');
    }
    // 没有共享目录：读进内存再按段上传
    const mem = new MemorySink();
    if (!copyLimited(new FileSource(src), mem)) {
      throw new StageError('文件超过 ' + (MAX_PACKAGE_BYTES >> 20) + 'MB，不像是方案包');
    }
    const bytes = mem.bytes();
    await rpc.upload(bytes, ROOT_TMP, name, (sent: number, total: number): void => {
      onText('正在传给输入法… ' + Math.floor(sent * 100 / Math.max(1, total)) + '%');
    });
    markInUse(name);
    return new StagedPackage(name, '', name);
  } finally {
    fs.closeSync(src);
  }
}

/** 清掉共享目录里早先异常退出留下的包（十分钟前的；正在用的不碰） */
function sweepStale(dir: string): void {
  try {
    const files: CacheFileInfo[] = [];
    for (const n of fs.listFileSync(dir)) {
      files.push(new CacheFileInfo(n, fs.statSync(dir + '/' + n).mtime * 1000));
    }
    for (const n of staleCacheNames(files, Date.now())) {
      fs.unlinkSync(dir + '/' + n);
    }
  } catch (e) {
    // 清不掉不影响导入
  }
}

/** 用完即删：共享目录里的直接删，上传兜底的让输入法进程删 */
function discardPackage(p: StagedPackage): void {
  if (p.localFile.length > 0) {
    try {
      fs.unlinkSync(p.localFile);
    } catch (e) {
      // 已经没了
    }
    releaseInUse(p.localFile.substring(p.localFile.lastIndexOf('/') + 1));
  } else if (p.tmpName.length > 0) {
    releaseInUse(p.tmpName);
    SettingsSession.get().rpc.remove(ROOT_TMP, p.tmpName).catch((e: Error): void => slog('清理暂存失败：' + errText(e)));
  }
}

/** 暂存包 + 预览（Preview 状态里 file 字段放核心路径，另记 staged 以便清理） */
class PreviewKeeper {
  staged: StagedPackage | null = null;
}

// ── 对话框 ────────────────────────────────────────────────────

/** 对话框外壳：标题 + 调用方给的内容（可滚动区与按钮行自己排，内容过高时只滚内容区，按钮始终可见） */
@Component
struct DialogPanel {
  @Prop title: string = '';
  @BuilderParam content: () => void;

  build() {
    Column() {
      Text(this.title).fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.s_title'))
        .width('100%')
      this.content()
    }
    .padding(20)
    .backgroundColor($r('app.color.s_card_bg'))
    .borderRadius(20)
    .width('100%')
  }
}

@Component
struct PanelButton {
  @Prop text: string = '';
  @Prop primary: boolean = true;
  onTap: () => void = (): void => {};

  build() {
    Text(this.text)
      .fontSize(16)
      .fontColor(this.primary ? $r('app.color.s_primary') : $r('app.color.s_title'))
      .padding({ left: 14, right: 14, top: 8, bottom: 8 })
      .borderRadius(10)
      .id('panelButton:' + this.text)
      .onClick((): void => this.onTap())
  }
}

@Component
struct WarnText {
  @Prop text: string = '';

  build() {
    Text(this.text).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.s_error'))
      .margin({ top: 6 }).width('100%')
  }
}

/**
 * 导入流程的对话框：自己持有状态机（SchemeImportState），打开时就开始处理 uri。
 * 流程结束（取消 / 关闭）时关掉自己；列表有变（导入完、立即启用）时回调 onChanged。
 */
@CustomDialog
export struct SchemeImportDialog {
  controller?: CustomDialogController;
  uri: string = '';
  onChanged: () => void = (): void => {};
  @State private state: SchemeImportState = new SchemeImportIdle();
  private held: boolean = false;
  private keeper: PreviewKeeper = new PreviewKeeper();

  aboutToAppear(): void {
    this.begin();
  }

  aboutToDisappear(): void {
    // 对话框被系统收掉（返回键等）时也要放锁、清暂存
    this.cleanup();
  }

  private cleanup(): void {
    if (this.keeper.staged !== null) {
      discardPackage(this.keeper.staged);
      this.keeper.staged = null;
    }
    this.releaseIfHeld();
  }

  private releaseIfHeld(): void {
    if (this.held) {
      this.held = false;
      SchemeBusy.release();
    }
  }

  private begin(): void {
    if (!SchemeBusy.tryAcquire()) {
      this.state = new SchemeImportFailed(SchemeBusy.MESSAGE);
      return;
    }
    this.held = true;
    this.state = new SchemeImportWorking('正在读取方案包…');
    this.copyAndPreview();
  }

  private async copyAndPreview(): Promise<void> {
    const s = SettingsSession.get();
    const ctx = s.ctx;
    if (ctx === null) {
      this.fail('无法读取所选文件');
      return;
    }
    try {
      const staged = await stagePackage(ctx, this.uri, (t: string): void => {
        this.state = new SchemeImportWorking(t);
      });
      this.keeper.staged = staged;
      this.state = new SchemeImportWorking('正在检查方案包…');
      const info = await s.callCore<SchemePreviewInfo>('schemePreview', [staged.corePath]);
      this.state = new SchemeImportPreview(staged.corePath, info);
    } catch (e) {
      this.dropStaged();
      this.fail(e instanceof StageError ? (e as Error).message : errText(e as Error));
    }
  }

  private dropStaged(): void {
    if (this.keeper.staged !== null) {
      discardPackage(this.keeper.staged);
      this.keeper.staged = null;
    }
  }

  private fail(reason: string): void {
    this.state = new SchemeImportFailed(reason);
    this.releaseIfHeld();
  }

  private requestImport(): void {
    const p = this.state as SchemeImportPreview;
    if (p.needsConfirm && !p.confirming) {
      this.state = p.withConfirming(true);
    } else {
      this.doImport(p);
    }
  }

  private async doImport(p: SchemeImportPreview): Promise<void> {
    this.state = new SchemeImportWorking('正在导入…');
    const s = SettingsSession.get();
    try {
      const result = await s.callCore<SchemeImportInfo>('schemeImport', [p.file, p.replace]);
      const all = await loadInstalledSchemas();
      const rows = all.filter((r: InstalledSchemaInfo): boolean => result.schemaIds.includes(r.id));
      this.state = new SchemeImportDone(result, rows);
    } catch (e) {
      this.state = new SchemeImportFailed(errText(e as Error));
    } finally {
      this.dropStaged();
    }
    // 进入结果页就放锁：之后的「立即启用」不写方案文件，不必再挡住别的导入 / 删除
    this.releaseIfHeld();
    // 成功与失败都刷新：核心在中途失败时磁盘也可能已变，列表要与实际一致
    this.onChanged();
  }

  private async enable(id: string): Promise<void> {
    const d = this.state as SchemeImportDone;
    const err = await setSchemaEnabled(id, true);
    if (err !== null) {
      SettingsSession.get().toast(err);
      return;
    }
    const all = await loadInstalledSchemas();
    const rows = all.filter((r: InstalledSchemaInfo): boolean => d.rows.some((x: InstalledSchemaInfo): boolean => x.id === r.id));
    this.state = new SchemeImportDone(d.result, rows);
    this.onChanged();
  }

  /** 取消 / 关闭：丢掉暂存，放锁，关对话框 */
  private dismiss(): void {
    this.cleanup();
    this.state = new SchemeImportIdle();
    this.controller?.close();
  }

  build() {
    if (this.state.kind === SchemeImportKind.WORKING) {
      DialogPanel({ title: '导入方案' }) {
        Scroll() {
          Column() {
              Text((this.state as SchemeImportWorking).text).fontSize(16).fontColor($r('app.color.s_title'))
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .constraintSize({ maxHeight: 380 })
        .margin({ top: 12 })
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        Row({ space: 8 }) {
        }
        .width('100%')
        .justifyContent(FlexAlign.End)
        .margin({ top: 12 })
      }
    } else if (this.state.kind === SchemeImportKind.FAILED) {
      DialogPanel({ title: '导入失败' }) {
        Scroll() {
          Column() {
              Text((this.state as SchemeImportFailed).reason).fontSize(16).fontColor($r('app.color.s_title'))
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .constraintSize({ maxHeight: 380 })
        .margin({ top: 12 })
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        Row({ space: 8 }) {
              PanelButton({ text: '知道了', onTap: (): void => this.dismiss() })
        }
        .width('100%')
        .justifyContent(FlexAlign.End)
        .margin({ top: 12 })
      }
    } else if (this.state.kind === SchemeImportKind.DONE) {
      this.donePanel(this.state as SchemeImportDone)
    } else if (this.state.kind === SchemeImportKind.PREVIEW) {
      if ((this.state as SchemeImportPreview).confirming) {
        this.confirmPanel(this.state as SchemeImportPreview)
      } else {
        this.previewPanel(this.state as SchemeImportPreview)
      }
    }
  }

  @Builder
  previewPanel(s: SchemeImportPreview) {
    DialogPanel({ title: '导入方案' }) {
      Scroll() {
        Column() {
          if (s.info.title.length > 0) {
            Text(s.info.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.s_title'))
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          if (s.info.description.length > 0) {
            // 说明是分发者提供的任意文本：只当纯文本渲染，限高可滚动，不解析链接
            Scroll() {
              Text(s.info.description).fontSize(14).fontColor($r('app.color.s_summary')).width('100%')
            }
            .constraintSize({ maxHeight: 120 })
            .margin({ top: 6 })
            .scrollBar(BarState.Off)
          }
          Text('包含方案：' + s.info.schemaIds.join('、')).fontSize(16).fontColor($r('app.color.s_title'))
            .margin({ top: 10 })
          Text('新增 ' + s.info.willAdd.length + ' 个文件').fontSize(16).fontColor($r('app.color.s_title'))
          if (s.info.conflicts.length > 0) {
            Text('已存在 ' + s.info.conflicts.length + ' 个同名文件（默认跳过）').fontSize(16)
              .fontColor($r('app.color.s_title'))
            ToggleLine({
              title: '覆盖已存在的文件',
              checked: s.replace,
              onChange: (on: boolean): void => {
                this.state = s.withReplace(on);
              },
            })
          }
          if (s.effectiveOverrideSchemas.length > 0) {
            WarnText({
              text: '将覆盖自带方案：' + s.effectiveOverrideSchemas.join('、') + '。之后可在方案设置里「恢复自带版本」',
            })
          }
          if (s.effectiveOverrideFiles.length > 0) {
            WarnText({
              text: '将遮住自带资源文件 ' + s.effectiveOverrideFiles.length + ' 个：' + brief(s.effectiveOverrideFiles) +
                '。删除或恢复自带版本时会一并清掉',
            })
          }
          if (s.info.missing.length > 0) {
            WarnText({ text: '缺少引用的资源：' + s.info.missing.join('、') + '。装上后可能用不了' })
          }
          if (s.info.ignoredConfigPatch) {
            Text('此包带配置片段，本版本不会应用').fontSize(14).fontColor($r('app.color.s_summary')).margin({ top: 6 })
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .constraintSize({ maxHeight: 380 })
      .margin({ top: 12 })
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      Row({ space: 8 }) {
          PanelButton({ text: '取消', primary: false, onTap: (): void => this.dismiss() })
          PanelButton({ text: '导入', onTap: (): void => this.requestImport() })
      }
      .width('100%')
      .justifyContent(FlexAlign.End)
      .margin({ top: 12 })
    }
  }

  @Builder
  confirmPanel(s: SchemeImportPreview) {
    DialogPanel({ title: '确认覆盖' }) {
      Scroll() {
        Column() {
          if (s.effectiveOverrideSchemas.length > 0) {
            WarnText({ text: '将覆盖应用自带的方案：' + s.effectiveOverrideSchemas.join('、') })
            Text('覆盖后会改用这个包里的版本，可随时在方案设置里「恢复自带版本」。').fontSize(16)
              .fontColor($r('app.color.s_title'))
          }
          if (s.effectiveOverrideFiles.length > 0) {
            WarnText({ text: '将遮住应用自带的资源文件 ' + s.effectiveOverrideFiles.length + ' 个：' + brief(s.effectiveOverrideFiles) })
            Text('遮住后这些文件改用包里的版本；删除或恢复自带版本时会一并清掉。').fontSize(16)
              .fontColor($r('app.color.s_title'))
          }
          if (s.replace && s.info.conflicts.length > 0) {
            Text('将覆盖你已有的 ' + s.info.conflicts.length + ' 个同名文件，原内容无法找回。').fontSize(16)
              .fontColor($r('app.color.s_title')).margin({ top: 6 })
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .constraintSize({ maxHeight: 380 })
      .margin({ top: 12 })
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      Row({ space: 8 }) {
          PanelButton({ text: '返回', primary: false, onTap: (): void => {
            this.state = s.withConfirming(false);
          } })
          PanelButton({ text: '覆盖', onTap: (): void => {
            this.doImport(s);
          } })
      }
      .width('100%')
      .justifyContent(FlexAlign.End)
      .margin({ top: 12 })
    }
  }

  @Builder
  donePanel(s: SchemeImportDone) {
    DialogPanel({ title: '导入完成' }) {
      Scroll() {
        Column() {
          Text(importDoneText(s.result.imported.length, s.result.conflicts.length)).fontSize(16)
            .fontColor($r('app.color.s_title'))
          ForEach(s.rows, (r: InstalledSchemaInfo) => {
            Row() {
              Text(r.name.length > 0 ? r.name : r.id).fontSize(16).fontColor($r('app.color.s_title')).layoutWeight(1)
              if (r.enabled) {
                Text('已启用').fontSize(14).fontColor($r('app.color.s_summary'))
              } else {
                PanelButton({ text: '立即启用', onTap: (): void => {
                  this.enable(r.id);
                } })
              }
            }
            .width('100%')
            .margin({ top: 8 })
          }, (r: InstalledSchemaInfo): string => r.id + ':' + r.enabled)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .constraintSize({ maxHeight: 380 })
      .margin({ top: 12 })
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      Row({ space: 8 }) {
          PanelButton({ text: '完成', onTap: (): void => this.dismiss() })
      }
      .width('100%')
      .justifyContent(FlexAlign.End)
      .margin({ top: 12 })
    }
  }
}

// ── 删除 / 恢复自带版本 ───────────────────────────────────────────

/** 删除用户层方案；返回给用户看的结果文案 */
async function deleteScheme(id: string, restore: boolean): Promise<string> {
  try {
    const r = await SettingsSession.get().callCore<SchemeDeleteResult>('schemeDelete', [id]);
    return deleteResultText(id, restore, r.schemaIds, r.restoredBuiltin.length, r.keptShared.length);
  } catch (e) {
    return errText(e as Error);
  }
}

class SchemeDeleteResult {
  schemaIds: string[] = [];
  restoredBuiltin: string[] = [];
  keptShared: string[] = [];
}

/**
 * 方案设置页最下方的「删除方案」：用户导入的方案可删（二次确认）；覆盖了自带方案的可「恢复自带版本」；
 * 纯自带方案不出现，也就没有任何删除入口。成功后调 onDone（页面退回方案列表）。
 */
@Component
export struct SchemeRemovalCard {
  info: InstalledSchemaInfo = new InstalledSchemaInfo('', '', false, false, false, false);
  onDone: () => void = (): void => {};
  @State private busy: boolean = false;

  build() {
    if (this.info.user) {
      SCard() {
        NavRow({
          title: this.info.builtin ? '恢复自带版本' : '删除方案',
          summary: removalSummary(this.busy || SchemeBusy.busy, this.info.builtin,
            this.info.name.length > 0 ? this.info.name : this.info.id),
          onTap: (): void => {
            if (!SchemeBusy.busy && !this.busy) {
              this.ask();
            }
          },
        })
      }
    }
  }

  private ask(): void {
    const restore = this.info.builtin;
    const label = this.info.name.length > 0 ? this.info.name : this.info.id;
    showConfirmDialog(this.getUIContext(), restore ? '恢复自带版本' : '删除方案',
      removalConfirmText(restore, label), restore ? '恢复' : '删除', (): void => {
        this.run(restore);
      });
  }

  private async run(restore: boolean): Promise<void> {
    if (!SchemeBusy.tryAcquire()) {
      SettingsSession.get().toast(SchemeBusy.MESSAGE);
      return;
    }
    this.busy = true;
    let message: string;
    try {
      message = await deleteScheme(this.info.id, restore);
    } finally {
      SchemeBusy.release();
      this.busy = false;
    }
    const s = SettingsSession.get();
    s.toast(message);
    s.refreshSchemas();
    this.onDone();
  }
}

// ── 方案页「高级」二级页 ──────────────────────────────────────────

/** 方案页「高级」：导入方案；已隐藏的方案（与方案页同样的行，进设置页把「在手机上隐藏」关掉就回到列表） */
@Component
export struct SchemeAdvancedSection {
  route: Route = new Route(null, null, null, '');
  @Consume('settings') @Watch('onVer') st: SettingsState;
  @State private installed: InstalledSchemaInfo[] = [];
  @State private activeId: string = '';
  private dialog: CustomDialogController | null = null;

  aboutToAppear(): void {
    this.reload();
  }

  onVer(): void {
    this.reload();
  }

  private async reload(): Promise<void> {
    this.installed = await loadInstalledSchemas();
    this.activeId = await loadActiveSchemaId();
  }

  private hiddenRows(): InstalledSchemaInfo[] {
    const hidden = this.st.version >= 0 ? HiddenSchemaState.current() : new Set<string>();
    return this.installed.filter((s: InstalledSchemaInfo): boolean => hidden.has(s.id));
  }

  /** .wpkg 没有标准类型，和 .zip 一起放行；再给一个「所有文件」兜底 */
  private async pick(): Promise<void> {
    const ctx = SettingsSession.get().ctx;
    if (ctx === null) {
      return;
    }
    try {
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 1;
      opts.fileSuffixFilters = ['方案包 (.wpkg, .zip)|.wpkg,.zip', '所有文件 (*.*)|.*'];
      const uris = await new picker.DocumentViewPicker(ctx).select(opts);
      if (uris.length === 0) {
        return;
      }
      this.openImport(uris[0]);
    } catch (e) {
      SettingsSession.get().toast('无法打开文件选择器：' + errText(e as Error));
    }
  }

  private openImport(uri: string): void {
    this.dialog = new CustomDialogController({
      builder: SchemeImportDialog({
        uri: uri,
        onChanged: (): void => {
          this.reload();
          SettingsSession.get().refreshSchemas();
          SettingsSession.get().bump();
        },
      }),
      alignment: DialogAlignment.Center,
      customStyle: true,
      autoCancel: false,
      width: '90%',
    });
    this.dialog.open();
  }

  private open(s: InstalledSchemaInfo): void {
    SettingsNav.openSub(this.route, schemeSub(s.id), s.name.length > 0 ? s.name : s.id);
  }

  build() {
    Column({ space: 12 }) {
      SCard() {
        NavRow({
          title: '导入方案',
          summary: '安装电脑版或文档站分发的方案包（.wpkg / .zip）',
          icon: SettingsSymbols.importFile,
          onTap: (): void => {
            this.pick();
          },
        })
      }
      SmallTitle({ text: '已隐藏的方案' })
      SCard() {
        if (this.hiddenRows().length === 0) {
          NavRow({ title: '没有隐藏的方案', summary: '在方案的设置页最下方打开「在手机上隐藏」' })
        }
        ForEach(this.hiddenRows(), (s: InstalledSchemaInfo) => {
          SchemaListRow({
            title: s.name.length > 0 ? s.name : s.id,
            summary: schemaRowSummary(s, this.activeId) ?? '',
            isOn: s.enabled,
            sortable: false,
            onToggle: (on: boolean): void => {
              setSchemaEnabled(s.id, on).then((err: string | null): void => {
                if (err !== null) {
                  SettingsSession.get().toast(err);
                }
                this.reload();
                SettingsSession.get().refreshSchemas();
              });
            },
            onOpen: (): void => this.open(s),
          })
        }, (s: InstalledSchemaInfo): string => s.id + ':' + s.enabled)
      }
    }
    .width('100%')
  }
}

export { SUB_SCHEME_ADVANCED };
