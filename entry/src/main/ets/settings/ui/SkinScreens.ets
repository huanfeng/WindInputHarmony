// 外观页的「键盘皮肤」与「键盘几何」（对应安卓 settings/SkinSection.kt、GeometrySection.kt）。
//
// 皮肤：列出内置与用户皮肤（mobile/skins/<id>/skin.toml），单选，选中即写 skin_prefs.toml；输入法下次弹出
// 键盘时按文件戳发现变化并重建，不用重启。「重新载入」重读一次并把解析 / 对比度警告列在下面。
// 几何：键间距、行间距、圆角、字号四个滑块 + 按真实尺寸画的预览；松手才写盘。每项带「恢复默认」。
//
// 与安卓的差异：设置 App 与输入法进程分沙箱，皮肤文件经 file.* RPC 取。进页面时把皮肤目录与 skin_prefs.toml
// 拉成快照（SkinSnapshotFs），SkinStore 的纯逻辑在快照上照常工作，写 skin_prefs.toml 乐观改快照、后台提交。
// 安卓页内没有导入 / 删除 / 缩略图预览（docs/parity 记明），这里同样不做。
import { SkinSnapshotFs, SKIN_BUILTIN_DIR, SKIN_PREFS_FILE, SKIN_USER_DIR, splitRootPath } from '../SkinSnapshotFs';
import { defaultRowGap, previewKeyRect, snapFloat, PreviewKeyRect } from '../GeometrySectionMath';
import { FloatRange, GeometryAdjust } from '../../skin/SkinPrefs';
import { SkinGeometry } from '../../skin/SkinRuntime';
import { SkinActivation, SkinEntry, SkinStore } from '../../skin/SkinStore';
import { FileEntry } from '../../ipc/RpcMethods';
import { FileText, ROOT_DATA, ROOT_MOBILE } from '../../ipc/RpcMethods';
import { ImeStatusNote } from './ManifestScreens';
import { waitLoaded } from './SectionLoad';
import {
  NavRow, ROW_PAD, SCard, SUMMARY_FP, SmallTitle, TITLE_FP, TitleSummary, showConfirmDialog,
} from './SettingsChrome';
import { SettingsSession, SettingsState, errText, parseToml, slog } from './SettingsSession';
import { SettingsSymbols } from './SettingsSymbols';

// ── 皮肤快照与提交 ─────────────────────────────────────────────

/** skin_prefs.toml 的写入按序提交（SkinStore 同步写快照，这里排队异步写进输入法沙箱） */
let writeChain: Promise<void> = Promise.resolve();

function submitWrite(path: string, text: string): void {
  const rp = splitRootPath(path);
  writeChain = writeChain.then((): Promise<void> => {
    return SettingsSession.get().rpc.writeText(rp[0], rp[1], text).then((): void => {});
  }).catch((e: Error): void => {
    slog('写 ' + path + ' 失败：' + errText(e));
    SettingsSession.get().toast('保存失败：' + errText(e));
  });
}

async function readInto(fs: SkinSnapshotFs, root: string, rel: string, key: string): Promise<boolean> {
  const f: FileText = await SettingsSession.get().rpc.readText(root, rel);
  if (!f.stat.exists || f.stat.dir) {
    return false;
  }
  fs.putFile(key, f.text, f.stat.mtime);
  return true;
}

/** 拉一份新快照并建 SkinStore：内置皮肤、用户皮肤、skin_prefs.toml；单个文件读不出就当没有 */
async function loadSkinStore(): Promise<SkinStore> {
  await writeChain;
  const rpc = SettingsSession.get().rpc;
  const fs = new SkinSnapshotFs(submitWrite);
  const builtin: FileEntry[] = await rpc.list(ROOT_DATA, 'skins');
  fs.putDir(SKIN_BUILTIN_DIR, builtin.map((e: FileEntry): string => e.name));
  for (const e of builtin) {
    if (!e.dir && e.name.endsWith('.toml')) {
      await readInto(fs, ROOT_DATA, 'skins/' + e.name, SKIN_BUILTIN_DIR + '/' + e.name).catch((): boolean => false);
    }
  }
  const user: FileEntry[] = await rpc.list(ROOT_MOBILE, 'skins');
  fs.putDir(SKIN_USER_DIR, user.map((e: FileEntry): string => e.name));
  for (const e of user) {
    if (e.dir) {
      fs.putDir(SKIN_USER_DIR + '/' + e.name, ['skin.toml']);
      await readInto(fs, ROOT_MOBILE, 'skins/' + e.name + '/skin.toml', SKIN_USER_DIR + '/' + e.name + '/skin.toml')
        .catch((): boolean => false);
    }
  }
  await readInto(fs, ROOT_MOBILE, 'skin_prefs.toml', SKIN_PREFS_FILE).catch((): boolean => false);
  return new SkinStore(fs, parseToml, SKIN_BUILTIN_DIR, SKIN_USER_DIR, SKIN_PREFS_FILE);
}

// ── 键盘皮肤 ───────────────────────────────────────────────────

/** 一行单选：标题、副标题、右侧打勾 */
@Component
struct SkinRow {
  @State private down: boolean = false;
  @Prop title: string = '';
  @Prop summary: string = '';
  @Prop selected: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Row() {
      TitleSummary({ title: this.title, summary: this.summary }).layoutWeight(1)
      if (this.selected) {
        SymbolGlyph(SettingsSymbols.enabled).fontSize(22).fontColor([$r('app.color.s_primary')]).margin({ left: 8 })
      }
    }
    .width('100%')
    .padding(ROW_PAD)
    .id('skin:' + this.title)
    .backgroundColor(this.down ? $r('app.color.s_divider') : Color.Transparent)
    .onTouch((e: TouchEvent): void => {
      this.down = e.type === TouchType.Down || (this.down && e.type === TouchType.Move);
    })
    .onClick((): void => this.onTap())
  }
}

/** 外观页的「键盘皮肤」+「键盘几何」 */
@Component
export struct SkinSection {
  @Consume('settings') st: SettingsState;
  @State private entries: SkinEntry[] = [];
  @State private active: string = '';
  @State private lines: string[] = [];
  @State private ready: boolean = false;
  private store: SkinStore | null = null;

  aboutToAppear(): void {
    this.init();
  }

  private async init(): Promise<void> {
    if (!await waitLoaded()) {
      return;
    }
    try {
      this.store = await loadSkinStore();
      this.refresh();
      this.ready = true;
    } catch (e) {
      slog('读皮肤失败：' + errText(e));
      SettingsSession.get().toast('读皮肤失败：' + errText(e));
    }
  }

  private refresh(): void {
    const s = this.store as SkinStore;
    this.entries = s.list();
    this.active = s.activeId();
  }

  private report(r: SkinActivation): void {
    const out: string[] = [];
    if (r.fellBack) {
      out.push('所选皮肤没能载入，键盘仍是默认外观。');
    }
    for (const w of r.warnings) {
      out.push(w);
    }
    this.lines = out;
  }

  private choose(e: SkinEntry): void {
    const s = this.store as SkinStore;
    s.setActive(e.id);
    this.active = e.id;
    this.report(s.activate(true));
  }

  /** 手改过皮肤文件后：重新拉快照再重读 */
  private async reload(): Promise<void> {
    try {
      this.store = await loadSkinStore();
      this.refresh();
      this.report((this.store as SkinStore).activate(true));
    } catch (e) {
      SettingsSession.get().toast('重新载入失败：' + errText(e));
    }
  }

  build() {
    Column({ space: 12 }) {
      if (!this.ready) {
        if (!this.st.loaded) {
          ImeStatusNote()
        }
      } else {
        SmallTitle({ text: '键盘皮肤' })
        SCard() {
          ForEach(this.entries, (e: SkinEntry) => {
            SkinRow({
              title: e.name,
              summary: e.builtin ? '' : '自定义 · ' + e.id,
              selected: e.id === this.active,
              onTap: (): void => this.choose(e),
            })
          }, (e: SkinEntry): string => e.id + ':' + (e.id === this.active))
          NavRow({
            title: '重新载入',
            summary: '手改过皮肤文件后点这里；也会列出皮肤的问题',
            onTap: (): void => {
              this.reload();
            },
          })
        }
        if (this.lines.length > 0) {
          SCard() {
            Column({ space: 4 }) {
              ForEach(this.lines, (l: string) => {
                Text(l).fontSize(SUMMARY_FP).fontColor($r('app.color.s_summary')).width('100%')
              }, (l: string, i: number): string => i + l)
            }
            .padding(ROW_PAD)
          }
        }
        GeometrySection({ store: this.store })
      }
    }
    .width('100%')
  }
}

// ── 键盘几何 ───────────────────────────────────────────────────

const FIELD_KEY_GAP: number = 0;
const FIELD_ROW_GAP: number = 1;
const FIELD_RADIUS: number = 2;
const FIELD_LABEL: number = 3;

/** 把 adjust 的第 field 项换成 v（null = 恢复默认） */
function withField(a: GeometryAdjust, field: number, v: number | null): GeometryAdjust {
  return new GeometryAdjust(
    field === FIELD_KEY_GAP ? v : a.keyGapHDp,
    field === FIELD_ROW_GAP ? v : a.rowGapDp,
    field === FIELD_RADIUS ? v : a.keyRadiusDp,
    field === FIELD_LABEL ? v : a.labelScale);
}

function dpText(v: number, digits: number): string {
  return v.toFixed(digits) + ' dp';
}

/** 预览的三行键（与安卓 GeometryPreview 同） */
const PREVIEW_ROWS: string[] = ['QWERTYUIOP', 'ASDFGHJKL', 'ZXCVBNM'];

function chars(s: string): string[] {
  const out: string[] = [];
  for (let i = 0; i < s.length; i++) {
    out.push(s.charAt(i));
  }
  return out;
}

/** 按真实尺寸画三行键：键帽高 / 间隙 / 圆角 / 字号都随滑块实时变 */
@Component
struct GeometryPreview {
  @Prop gapH: number = 5.4;
  @Prop keyH: number = 51;
  @Prop rowH: number = 60;
  @Prop radius: number = 8;
  @Prop labelScale: number = 1;
  @Prop edgePad: number = 3.4;

  build() {
    Column() {
      ForEach(PREVIEW_ROWS, (row: string) => {
        Row() {
          Column().layoutWeight((10 - row.length) / 2)
          ForEach(chars(row), (c: string) => {
            Column() {
              Column() {
                Text(c).fontSize(18 * this.labelScale).fontColor($r('app.color.s_title'))
              }
              .width('100%')
              .height(this.keyH)
              .justifyContent(FlexAlign.Center)
              .borderRadius(Math.min(this.radius, this.keyH / 2))
              .backgroundColor($r('app.color.s_key_preview'))
            }
            .layoutWeight(1)
            .padding({ left: this.gapH / 2, right: this.gapH / 2 })
          }, (c: string, i: number): string => row + i)
          Column().layoutWeight((10 - row.length) / 2)
        }
        .width('100%')
        .height(this.rowH)
        .alignItems(VerticalAlign.Center)
      }, (row: string): string => row)
    }
    .width('100%')
    .padding({ left: this.edgePad, right: this.edgePad, top: 8, bottom: 8 })
    .id('geometryPreview')
  }
}

/** 一个滑块行：标题 + 说明 + 当前值，被调过时多一个「恢复默认」，下面一条滑块；拖动时只改草稿，松手才提交 */
@Component
struct GeometrySlider {
  @Prop title: string = '';
  @Prop summary: string = '';
  @Prop @Watch('onValue') value: number = 0;
  @Prop changed: boolean = false;
  @Prop shown: string = '';
  range: FloatRange = new FloatRange(0, 1);
  step: number = 1;
  onDrag: (v: number) => void = (v: number): void => {};
  onFinish: (v: number) => void = (v: number): void => {};
  onReset: () => void = (): void => {};
  /** 值 → 显示文字（拖动时跟手） */
  format: (v: number) => string = (v: number): string => v.toString();
  @State private draft: number = 0;

  aboutToAppear(): void {
    this.draft = this.value;
  }

  onValue(): void {
    this.draft = this.value;
  }

  build() {
    Column() {
      Row() {
        TitleSummary({ title: this.title, summary: this.summary }).layoutWeight(1)
        if (this.changed) {
          Text('恢复默认')
            .fontSize(SUMMARY_FP)
            .fontColor($r('app.color.s_primary'))
            .padding({ left: 8, right: 8, top: 6, bottom: 6 })
            .id('geoReset:' + this.title)
            .onClick((): void => this.onReset())
        }
        Text(this.format(this.draft))
          .fontSize(TITLE_FP)
          .fontColor($r('app.color.s_title'))
          .margin({ left: 8 })
      }
      .width('100%')
      Slider({
        value: this.draft,
        min: this.range.start,
        max: this.range.endInclusive,
        step: this.step,
        style: SliderStyle.InSet,
      })
        .selectedColor($r('app.color.s_primary'))
        .trackColor($r('app.color.s_chip_bg'))
        .width('100%')
        .margin({ top: 12 })
        .id('geoSlider:' + this.title)
        .onChange((v: number, mode: SliderChangeMode): void => {
          const snapped = snapFloat(v, this.range, this.step);
          this.draft = snapped;
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
            this.onFinish(snapped);
          } else {
            this.onDrag(snapped);
          }
        })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(ROW_PAD)
  }
}

/**
 * 外观 →「键盘几何」。值落在 skin_prefs.toml 的 [geometry]（dp / 倍率）；松手才写盘，输入法下次弹键盘时
 * 发现几何变了就重建输入视图。行高不在这里（设备 / 手型相关，在「键盘布局 → 键盘高度」）：调行间距不改
 * 整体高度，键帽高随之变。
 */
@Component
struct GeometrySection {
  store: SkinStore | null = null;
  @State private adjust: GeometryAdjust = new GeometryAdjust();
  @State private rowHeightDp: number = 60;
  private base: SkinGeometry = new SkinGeometry();

  aboutToAppear(): void {
    const s = this.store as SkinStore;
    this.adjust = s.geometryAdjust();
    this.rowHeightDp = SettingsSession.get().userConfig.getInt('ui.android.row_height_portrait', 60);
  }

  private save(a: GeometryAdjust): void {
    this.adjust = a;
    (this.store as SkinStore).setGeometryAdjust(a);
  }

  private rect(): PreviewKeyRect {
    return previewKeyRect(this.rowHeightDp, this.adjust.clamped(), this.base);
  }

  private gapHNow(): number {
    return this.adjust.clamped().keyGapHDp ?? this.base.keyGapHDp;
  }

  private radiusNow(): number {
    return this.adjust.clamped().keyRadiusDp ?? this.base.keyRadiusDp;
  }

  private scaleNow(): number {
    return this.adjust.clamped().labelScale ?? 1;
  }

  build() {
    Column({ space: 12 }) {
      SmallTitle({ text: '键盘几何' })
      SCard() {
        GeometryPreview({
          gapH: this.gapHNow(),
          keyH: this.rect().keyHeight,
          rowH: this.rowHeightDp,
          radius: this.radiusNow(),
          labelScale: this.scaleNow(),
          edgePad: this.base.edgePadDp,
        })
        GeometrySlider({
          title: '键间距',
          summary: '左右两键之间的空隙',
          value: this.adjust.keyGapHDp ?? this.base.keyGapHDp,
          changed: this.adjust.keyGapHDp !== null,
          range: GeometryAdjust.KEY_GAP_H,
          step: 0.2,
          format: (v: number): string => dpText(v, 1),
          onDrag: (v: number): void => {
            this.adjust = withField(this.adjust, FIELD_KEY_GAP, v);
          },
          onFinish: (v: number): void => this.save(withField(this.adjust, FIELD_KEY_GAP, v)),
          onReset: (): void => this.save(withField(this.adjust, FIELD_KEY_GAP, null)),
        })
        GeometrySlider({
          title: '行间距',
          summary: '上下两行之间的空隙；键盘总高度不变，键帽随之变矮或变高',
          value: this.adjust.rowGapDp ?? defaultRowGap(this.rowHeightDp, this.base),
          changed: this.adjust.rowGapDp !== null,
          range: GeometryAdjust.ROW_GAP,
          step: 1,
          format: (v: number): string => dpText(v, 0),
          onDrag: (v: number): void => {
            this.adjust = withField(this.adjust, FIELD_ROW_GAP, v);
          },
          onFinish: (v: number): void => this.save(withField(this.adjust, FIELD_ROW_GAP, v)),
          onReset: (): void => this.save(withField(this.adjust, FIELD_ROW_GAP, null)),
        })
        GeometrySlider({
          title: '键帽圆角',
          summary: '0 是直角，越大越圆',
          value: this.adjust.keyRadiusDp ?? this.base.keyRadiusDp,
          changed: this.adjust.keyRadiusDp !== null,
          range: GeometryAdjust.KEY_RADIUS,
          step: 1,
          format: (v: number): string => dpText(v, 0),
          onDrag: (v: number): void => {
            this.adjust = withField(this.adjust, FIELD_RADIUS, v);
          },
          onFinish: (v: number): void => this.save(withField(this.adjust, FIELD_RADIUS, v)),
          onReset: (): void => this.save(withField(this.adjust, FIELD_RADIUS, null)),
        })
        GeometrySlider({
          title: '键面字号',
          summary: '按键上的字与角标一起放大缩小',
          value: this.adjust.labelScale ?? 1,
          changed: this.adjust.labelScale !== null,
          range: GeometryAdjust.LABEL_SCALE,
          step: 0.05,
          format: (v: number): string => Math.round(v * 100) + '%',
          onDrag: (v: number): void => {
            this.adjust = withField(this.adjust, FIELD_LABEL, v);
          },
          onFinish: (v: number): void => this.save(withField(this.adjust, FIELD_LABEL, v)),
          onReset: (): void => this.save(withField(this.adjust, FIELD_LABEL, null)),
        })
        NavRow({
          title: '全部恢复默认',
          summary: '四项都回到出厂值',
          onTap: (): void => {
            showConfirmDialog(this.getUIContext(), '全部恢复默认',
              '键间距、行间距、键帽圆角、键面字号四项都回到出厂值。', '恢复', (): void => {
                this.save(new GeometryAdjust());
              });
          },
        })
      }
    }
    .width('100%')
  }
}
