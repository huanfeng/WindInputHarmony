// 设置首页（对应安卓 SettingsActivity.kt 的 HomeScreen）：「开始使用」三行 + 按段列出各一级页。
//
// 「启用输入法」「切换输入法」都去系统的输入法设置页（见 openImeSettings）：启用列表与默认输入法都在那里。
// 安卓的「切换输入法」弹系统选择框；鸿蒙的选择框接口已废弃，且只有当前输入法才能直接切换，设置页切不了。
import { Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { ImeSetup, SYSTEM_SETTINGS_ABILITY, SYSTEM_SETTINGS_BUNDLE, imeSettingsUri } from '../SettingsActivity';
import { SettingPage } from '../SettingsManifest';
import { SEGMENT_TITLES, SegmentTitle, pageSummary } from '../SettingsScreens';
import { ImeStatusNote } from './ManifestScreens';
import { START_PAGE, START_TITLE, startHighlight, startSummary } from '../SettingsLayout';
import { TestPadView } from './TestPadView';
import { NavRow, SCard, SmallTitle } from './SettingsChrome';
import { SettingsNav } from './SettingsNav';
import { ImeLink, SettingsSession, SettingsState, slog } from './SettingsSession';
import { SettingsSymbols, pageSymbol } from './SettingsSymbols';

/** 系统的输入法设置页（uri 见 imeSettingsUri） */
export function openImeSettings(): void {
  const s = SettingsSession.get();
  const ctx = s.ctx;
  if (ctx === null) {
    return;
  }
  const want: Want = { bundleName: SYSTEM_SETTINGS_BUNDLE, abilityName: SYSTEM_SETTINGS_ABILITY, uri: imeSettingsUri(s.values.desktopForm) };
  ctx.startAbility(want).catch((e: BusinessError): void => {
    slog('打开系统输入法设置失败：' + e.code + ' ' + e.message);
    // 退回系统设置首页
    const home: Want = { bundleName: SYSTEM_SETTINGS_BUNDLE, abilityName: SYSTEM_SETTINGS_ABILITY };
    ctx.startAbility(home).catch((e2: BusinessError): void => {
      s.toast('无法打开系统设置：' + e2.message);
    });
  });
}

/** 输入法连不上时在「开始使用」下面说明原因 */
function needImeNote(st: SettingsState): boolean {
  return st.setup === ImeSetup.READY && (st.link === ImeLink.CONNECTING || st.link === ImeLink.FAILED);
}

/** 「启用输入法」「切换输入法」两行：单栏首页与分栏的开始使用页共用 */
@Component
struct ImeSetupRows {
  @Consume('settings') st: SettingsState;

  private imeEnabled(): boolean {
    return this.st.setup !== ImeSetup.ENABLE;
  }

  private switchSummary(): string {
    switch (this.st.setup) {
      case ImeSetup.READY:
        return '当前正在使用清风输入法 ✓';
      case ImeSetup.SWITCH:
        return SettingsSession.get().values.desktopForm ?
          '下一步：在系统设置「键盘」页把默认输入法选为「清风输入法」' : '下一步：在系统的输入法设置里把默认输入法选为「清风输入法」';
      default:
        return '启用后再切换';
    }
  }

  build() {
    Column() {
      NavRow({
        title: '启用输入法',
        summary: this.imeEnabled() ? '已启用 ✓' : '下一步：在系统的输入法列表里打开「清风输入法」',
        icon: this.imeEnabled() ? SettingsSymbols.enabled : SettingsSymbols.enable,
        highlight: !this.imeEnabled(),
        onTap: (): void => openImeSettings(),
      })
      NavRow({
        title: '切换输入法',
        summary: this.switchSummary(),
        icon: SettingsSymbols.switchIme,
        highlight: this.st.setup === ImeSetup.SWITCH,
        onTap: (): void => openImeSettings(),
      })
    }
    .width('100%')
  }
}

/** 开始使用页里测试台的高度：放得下场景分段、说明、几条对话与输入栏 */
const START_PAD_HEIGHT: number = 400;

/**
 * 分栏右栏的「开始使用」页：启用 / 切换两行 + 直接嵌一个测试台，不必再开盖满窗口的试一试页。
 * 测试台定高（页面整体可滚动，里面的对话列表要有界），不抢焦点，点输入框才弹键盘。
 */
@Component
export struct StartScreen {
  @Consume('settings') st: SettingsState;

  build() {
    Column({ space: 12 }) {
      SCard() {
        ImeSetupRows()
      }
      if (needImeNote(this.st)) {
        ImeStatusNote()
      }
      SmallTitle({ text: '试一试' })
      SCard() {
        TestPadView({ embedded: true })
          .height(START_PAD_HEIGHT)
          .padding({ top: 12 })
      }
    }
    .width('100%')
  }
}

@Component
export struct HomeScreen {
  @Consume('settings') st: SettingsState;
  @StorageLink('settingsSplit') split: boolean = false;
  @StorageLink('settingsSelectedPage') selectedPage: string = '';

  private pagesOf(seg: SegmentTitle): SettingPage[] {
    return SettingsSession.get().manifest.pages.filter((p: SettingPage) => p.segment === seg.id);
  }

  private summary(p: SettingPage): string {
    const s = SettingsSession.get();
    // 读这几个状态字段：值变了摘要跟着重算
    const deps: (Object | null)[] = [this.st.version, this.st.enabledSchemas, this.st.todayChars,
      this.st.slowSwitching];
    return deps.length > 0 ? pageSummary(s.manifest, p, s.values, s.homeSummary()) : '';
  }

  build() {
    Column({ space: 12 }) {
      // 开始使用：三行常在——装好了也要能再跳（换了系统设置、想在别的框里试打）。
      // 没完成的那一步用强调色写「下一步」，新用户不用猜自己卡在哪。分栏时收成一行，三项放进右栏
      if (this.split) {
        SCard() {
          NavRow({
            title: START_TITLE,
            summary: startSummary(this.st.setup),
            icon: this.st.setup === ImeSetup.READY ? SettingsSymbols.enabled : SettingsSymbols.enable,
            highlight: startHighlight(this.st.setup),
            selected: this.selectedPage === START_PAGE,
            onTap: (): void => SettingsNav.openPage(START_PAGE, START_TITLE),
          })
        }
      } else {
        SmallTitle({ text: '开始使用' })
        SCard() {
          ImeSetupRows()
          NavRow({
            title: '试一试',
            summary: '普通 / 搜索 / 数字 / 密码 / 句子五种场景的输入框',
            icon: SettingsSymbols.tryIt,
            onTap: (): void => {
              this.getUIContext().getRouter().pushUrl({ url: 'pages/TestPad' });
            },
          })
        }
        if (needImeNote(this.st)) {
          ImeStatusNote()
        }
      }
      ForEach(SEGMENT_TITLES, (seg: SegmentTitle) => {
        if (this.pagesOf(seg).length > 0) {
          SmallTitle({ text: seg.title })
          SCard() {
            ForEach(this.pagesOf(seg), (p: SettingPage) => {
              NavRow({
                title: p.title,
                summary: this.summary(p),
                icon: pageSymbol(p.icon),
                selected: this.split && p.id === this.selectedPage,
                onTap: (): void => SettingsNav.openPage(p.id, p.title),
              })
            }, (p: SettingPage): string => p.id)
          }
        }
      }, (seg: SegmentTitle): string => seg.id)
    }
    .width('100%')
  }
}
