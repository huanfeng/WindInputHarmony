// 「关于」页与它的二级页（对应安卓 SettingsActivity.kt 的 AboutSection、UpdateSection.kt、DiagnosticsDialog.kt、
// LicensesSection.kt、PrivacySection.kt、WindInputLogo.kt）。
//
// 与安卓的差异：
// - 诊断包：鸿蒙应用读不到 hilog（安卓读 logcat），也没有崩溃栈记录；内容 = 版本 / 系统 / 机型 / 键盘设置 /
//   核心日志级别 + 输入法进程的 diag.info（进程、核心状态、丢键统计等），存成一个 .txt，由系统文件选择器
//   选位置保存（安卓打 zip 经分享面板发出）。「完整日志」（含输入内容的调试日志）没有日志来源，暂不提供。
// - 打开链接：交给系统浏览器（openLink），同安卓 ACTION_VIEW。
import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { flattenConfig } from '../ConfigSnapshot';
import { DiagPair, ISSUE_URL, collectExtraSections, composeDiagnostics, keyboardSettingsLine } from '../Diagnostics';
import { LogLevel } from '../../core/LogLevel';
import { M_DIAG_INFO } from '../../ipc/RpcMethods';
import {
  FULL_TEXTS, NOTICES_DIR, Notice, NoticeGroup, groupNotices, parseNotices, rustCratesDisplayText,
} from '../LicensesSection';
import { PRIVACY_POLICY, PolicySection, WEBSITE_URL } from '../PrivacySection';
import { SUB_PRIVACY, SUB_UPDATE } from '../SettingsActivity';
import {
  UPDATE_AUTO_DETAIL, UPDATE_CHANNEL_DETAIL, updateStatusText,
} from '../SettingsScreens';
import {
  CHANNEL_BETA, CHANNEL_LABELS, CHANNEL_STABLE, UPDATE_AUTO_KEY, UPDATE_CHANNEL_KEY, updateChannel,
} from '../UpdateAuto';
import { UpdateResult, UpdateResultKind } from '../UpdateCheck';
import {
  NavRow, ROW_PAD, SCard, SUMMARY_FP, SmallTitle, TitleSummary, ToggleLine,
} from './SettingsChrome';
import { Route, SettingsNav } from './SettingsNav';
import { SettingsSession, SettingsState, errText, parseToml, slog } from './SettingsSession';
import { SettingsSymbols } from './SettingsSymbols';

function rawText(path: string): string {
  const ctx = SettingsSession.get().ctx;
  if (ctx === null) {
    return '';
  }
  try {
    return util.TextDecoder.create('utf-8').decodeToString(ctx.resourceManager.getRawFileContentSync(path));
  } catch (e) {
    return '（缺少 ' + path + '）';
  }
}

// ── 关于（一级页顶部） ─────────────────────────────────────────

@Component
export struct AboutSection {
  route: Route = new Route(null, null, null, '');
  @Consume('settings') st: SettingsState;
  @State private showLicenses: boolean = false;
  private diagDialog: CustomDialogController = new CustomDialogController({
    builder: DiagnosticsDialog(),
    alignment: DialogAlignment.Center,
    autoCancel: true,
  });

  private found(): UpdateResult | null {
    return this.st.updateFound;
  }

  build() {
    Column({ space: 12 }) {
      SCard() {
        Row() {
          // 应用内品牌图用原彩色图，不随行图标的色调染色
          Image($r('app.media.windinput_logo')).width(40).height(40).margin({ right: 14 })
          TitleSummary({ title: '清风输入法', summary: '版本 ' + SettingsSession.get().versionName }).layoutWeight(1)
        }
        .width('100%')
        .padding(ROW_PAD)
        NavRow({
          title: SUB_PRIVACY,
          summary: '数据只存本机，联网只有更新与同步',
          icon: SettingsSymbols.privacy,
          onTap: (): void => SettingsNav.openSub(this.route, SUB_PRIVACY),
        })
        NavRow({
          title: SUB_UPDATE,
          summary: this.found() !== null && (this.found() as UpdateResult).latest !== null ?
            '发现新版本 ' + ((this.found() as UpdateResult).latest?.version ?? '') : '自动检查、更新通道',
          icon: SettingsSymbols.website,
          highlight: this.found() !== null,
          onTap: (): void => SettingsNav.openSub(this.route, SUB_UPDATE),
        })
        NavRow({
          title: '反馈问题',
          summary: '在 GitHub 提交问题或建议',
          icon: SettingsSymbols.feedback,
          onTap: (): void => SettingsSession.get().openUrl(ISSUE_URL),
        })
        NavRow({
          title: '诊断信息',
          summary: '导出日志，附在反馈里',
          icon: SettingsSymbols.diagnostics,
          onTap: (): void => this.diagDialog.open(),
        })
        NavRow({
          title: this.showLicenses ? '开源许可 ▴' : '开源许可 ▾',
          summary: '词库与程序库的来源和许可证',
          icon: SettingsSymbols.licenses,
          onTap: (): void => {
            this.showLicenses = !this.showLicenses;
          },
        })
      }
      if (this.showLicenses) {
        LicensesSection()
      }
    }
    .width('100%')
  }
}

// ── 检查更新（二级页） ─────────────────────────────────────────

/** 关于 → 检查更新：手动检查、打开设置时自动检查、更新通道（同电脑版） */
@Component
export struct UpdateSection {
  @Consume('settings') st: SettingsState;
  @State private result: UpdateResult | null = null;
  @State private checking: boolean = false;
  @State private autoCheck: boolean = false;
  @State private channel: string = CHANNEL_STABLE;

  aboutToAppear(): void {
    const s = SettingsSession.get();
    this.result = this.st.updateFound;
    this.autoCheck = s.userConfig.getBoolean(UPDATE_AUTO_KEY, false);
    this.channel = updateChannel(s.userConfig, s.versionName);
  }

  private async onCheck(): Promise<void> {
    const s = SettingsSession.get();
    const done = this.result;
    if (done !== null && done.kind === UpdateResultKind.AVAILABLE && done.latest !== null) {
      // 不自己下载安装：把安装包直链交给浏览器
      s.openUrl(done.latest.apkUrl);
      return;
    }
    if (this.checking) {
      return;
    }
    this.checking = true;
    const r = await s.checkUpdate(this.channel === CHANNEL_BETA);
    slog('检查更新：kind=' + r.kind + ' ' + r.latestVersion + r.reason);
    this.result = r;
    this.checking = false;
  }

  @Builder
  channelMenu() {
    Menu() {
      ForEach(CHANNEL_LABELS, (label: string, i: number) => {
        MenuItem({ content: label })
          .selected((i === 1) === (this.channel === CHANNEL_BETA))
          .selectIcon(true)
          .onClick((): void => {
            const s = SettingsSession.get();
            this.channel = i === 1 ? CHANNEL_BETA : CHANNEL_STABLE;
            s.userConfig.put(UPDATE_CHANNEL_KEY, this.channel);
            this.result = null;
            s.state.updateFound = null;
          })
      }, (label: string): string => label)
    }
  }

  build() {
    SCard() {
      NavRow({
        title: '检查更新',
        summary: updateStatusText(this.result, this.checking),
        icon: SettingsSymbols.website,
        onTap: (): void => {
          this.onCheck();
        },
      })
      ToggleLine({
        title: '自动检查更新',
        checked: this.autoCheck,
        detail: UPDATE_AUTO_DETAIL,
        onChange: (on: boolean): void => {
          this.autoCheck = on;
          SettingsSession.get().userConfig.put(UPDATE_AUTO_KEY, on);
        },
      })
      Row() {
        TitleSummary({ title: '更新通道', detail: UPDATE_CHANNEL_DETAIL }).layoutWeight(1)
        Row() {
          Text(this.channel === CHANNEL_BETA ? CHANNEL_LABELS[1] : CHANNEL_LABELS[0])
            .fontSize(SUMMARY_FP)
            .fontColor($r('app.color.s_summary'))
          SymbolGlyph(SettingsSymbols.dropdown).fontSize(14).fontColor([$r('app.color.s_summary')]).margin({ left: 4 })
        }
      }
      .width('100%')
      .padding(ROW_PAD)
      .bindMenu(this.channelMenu())
    }
  }
}

// ── 诊断信息 ───────────────────────────────────────────────────

/** 拼诊断文本（版本、系统、机型、键盘设置、核心日志级别 + 输入法进程的诊断段）。不含输入内容 */
async function collectDiagnostics(): Promise<string> {
  const s = SettingsSession.get();
  const header: DiagPair[] = [
    new DiagPair('版本', s.versionName),
    new DiagPair('系统', deviceInfo.osFullName + '（API ' + deviceInfo.sdkApiVersion + '）'),
    new DiagPair('机型', deviceInfo.manufacture + ' ' + deviceInfo.marketName + '（' + deviceInfo.productModel + '）'),
    new DiagPair('架构', deviceInfo.abiList),
    new DiagPair('键盘设置', keyboardSettingsLine((key: string, def: number): number | null => {
      try {
        return s.userConfig.getInt(key, def);
      } catch (e) {
        return null;
      }
    }, '—')),
  ];
  const level = flattenConfig(s.backend.configSnapshot()).get(LogLevel.KEY);
  header.push(new DiagPair('核心日志级别', LogLevel.resolve(typeof level === 'string' ? level as string : null, null)));
  const extra = collectExtraSections();
  try {
    const t = await s.rpc.call(M_DIAG_INFO, '{}');
    extra.push(new DiagPair('输入法进程', JSON.parse(t) as string));
  } catch (e) {
    extra.push(new DiagPair('输入法进程', '（取不到：' + errText(e) + '）'));
  }
  return composeDiagnostics(header, [], null, [], extra);
}

function stamp(): string {
  const d = new Date();
  const p = (n: number): string => (n < 10 ? '0' : '') + n;
  return '' + d.getFullYear() + p(d.getMonth() + 1) + p(d.getDate()) + '-' + p(d.getHours()) + p(d.getMinutes()) +
    p(d.getSeconds());
}

/** 用系统文件选择器选位置保存；返回保存到的 uri（取消为 null） */
async function saveText(ctx: common.UIAbilityContext, name: string, text: string): Promise<string | null> {
  const opts = new picker.DocumentSaveOptions();
  opts.newFileNames = [name];
  const uris = await new picker.DocumentViewPicker(ctx).save(opts);
  if (uris.length === 0) {
    return null;
  }
  const f = fs.openSync(uris[0], fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(f.fd, text);
  } finally {
    fs.closeSync(f);
  }
  return uris[0];
}

/**
 * 「诊断信息」的唯一入口：弹出对话框。安卓分「诊断包」（不含输入内容）与「完整日志」（含输入内容）两项；
 * 鸿蒙读不到系统日志，只有诊断包。
 */
@CustomDialog
struct DiagnosticsDialog {
  controller?: CustomDialogController;
  @State private busy: boolean = false;

  private async export(): Promise<void> {
    if (this.busy) {
      return;
    }
    const s = SettingsSession.get();
    const ctx = s.ctx;
    if (ctx === null) {
      return;
    }
    this.busy = true;
    try {
      const text = await collectDiagnostics();
      const uri = await saveText(ctx, 'WindInput-diagnostics-' + s.versionName + '-' + stamp() + '.txt', text);
      slog('诊断包 bytes=' + text.length + ' uri=' + String(uri));
      if (uri !== null) {
        s.toast('已保存诊断包');
      }
    } catch (e) {
      s.toast('导出失败：' + errText(e));
    } finally {
      this.busy = false;
      this.controller?.close();
    }
  }

  build() {
    Column() {
      Text('诊断信息')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.s_title'))
        .padding({ left: 20, right: 20 })
        .width('100%')
      NavRow({
        title: '诊断包',
        summary: this.busy ? '正在收集…' : '版本、机型与输入法状态，不含输入内容',
        onTap: (): void => {
          this.export();
        },
      })
        .margin({ top: 8 })
    }
    .padding({ top: 20, bottom: 12 })
    .backgroundColor($r('app.color.s_card_bg'))
    .borderRadius(16)
  }
}

// ── 开源许可（在关于页本页展开） ─────────────────────────────────

/** Rust 依赖卡在 openText 里的组名 */
const RUST = 'rust';

@Component
struct LicenseText {
  @Prop text: string = '';

  build() {
    SCard() {
      Text(this.text)
        .fontSize(12)
        .fontColor($r('app.color.s_summary'))
        .padding(ROW_PAD)
        .width('100%')
    }
  }
}

/**
 * 开源许可：随包分发的词库数据与程序库逐条列出（名称、用途、许可证、来源），点开许可证看全文。拼音词库是
 * GPL-3.0，原文分发并附带许可证全文是分发条件。Rust 依赖条目多，单独一张卡按行列出。
 */
@Component
struct LicensesSection {
  private groups: NoticeGroup[] = [];
  /** 「哪一组展开了哪份全文」：同一许可证出现在几组里，只按许可证记的话点一下会在每组下面各铺一遍全文 */
  @State private openGroup: string = '';
  @State private openLicense: string = '';
  @State private showCrates: boolean = false;

  aboutToAppear(): void {
    try {
      this.groups = groupNotices(parseNotices(parseToml(rawText(NOTICES_DIR + '/notices.toml'))));
    } catch (e) {
      slog('读许可清单失败：' + errText(e));
    }
  }

  private toggle(group: string, license: string): void {
    if (this.openGroup === group && this.openLicense === license) {
      this.openGroup = '';
      this.openLicense = '';
    } else {
      this.openGroup = group;
      this.openLicense = license;
    }
  }

  private summaryOf(n: Notice): string {
    const hasText = FULL_TEXTS.has(n.license);
    return n.usage + '\n' + n.license + (hasText ? '（点开看全文）' : '') + ' · ' + n.url;
  }

  build() {
    Column({ space: 12 }) {
      ForEach(this.groups, (g: NoticeGroup) => {
        SmallTitle({ text: g.group })
        SCard() {
          ForEach(g.items, (n: Notice) => {
            NavRow({
              title: n.name,
              summary: this.summaryOf(n),
              onTap: FULL_TEXTS.has(n.license) ? (): void => this.toggle(g.group, n.license) : null,
            })
          }, (n: Notice): string => n.name)
        }
        if (this.openGroup === g.group) {
          LicenseText({ text: rawText(NOTICES_DIR + '/' + this.openLicense + '.txt') })
        }
      }, (g: NoticeGroup): string => g.group)
      SmallTitle({ text: 'Rust 依赖库' })
      SCard() {
        NavRow({
          title: this.showCrates ? '收起' : '展开全部 Rust 依赖',
          summary: '输入法核心链接的第三方 crate 及各自的许可证（MIT / Apache-2.0 / MPL-2.0 等）',
          onTap: (): void => {
            this.showCrates = !this.showCrates;
          },
        })
        if (this.showCrates) {
          ForEach(['MIT', 'MPL-2.0', 'Unicode-3.0'], (id: string) => {
            NavRow({ title: id + ' 全文', onTap: (): void => this.toggle(RUST, id) })
          }, (id: string): string => id)
        }
      }
      if (this.showCrates && this.openGroup === RUST) {
        LicenseText({ text: rawText(NOTICES_DIR + '/' + this.openLicense + '.txt') })
      }
      if (this.showCrates) {
        LicenseText({ text: rustCratesDisplayText(rawText(NOTICES_DIR + '/rust-crates.txt')) })
      }
    }
    .width('100%')
  }
}

// ── 隐私政策（二级页） ─────────────────────────────────────────

@Component
export struct PrivacySection {
  build() {
    Column({ space: 12 }) {
      ForEach(PRIVACY_POLICY, (p: PolicySection) => {
        SmallTitle({ text: p.title })
        SCard() {
          Text(p.body)
            .fontSize(14)
            .lineHeight(22)
            .fontColor($r('app.color.s_summary'))
            .padding(ROW_PAD)
            .width('100%')
        }
      }, (p: PolicySection): string => p.title)
      SmallTitle({ text: '更多' })
      SCard() {
        NavRow({
          title: '官网隐私政策',
          summary: WEBSITE_URL,
          icon: SettingsSymbols.website,
          onTap: (): void => SettingsSession.get().openUrl(WEBSITE_URL),
        })
      }
    }
    .width('100%')
  }
}
