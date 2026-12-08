// 设置首页（对应安卓 SettingsActivity.kt 的 HomeScreen）：「开始使用」三行 + 按段列出各一级页。
//
// 「启用输入法」：安卓跳系统的输入法设置页；鸿蒙跳系统设置的输入法页（Want 见 openImeSettings）。
// 「切换输入法」：安卓弹系统选择框；鸿蒙同样弹 showOptionalInputMethods。
// 鸿蒙 PC：启用与切换都去系统设置「键盘」页（imeSettingsUri / switchOpensSettings 有说明）。
import { Want } from '@kit.AbilityKit';
import { inputMethod } from '@kit.IMEKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { ImeSetup, imeSettingsUri, switchOpensSettings } from '../SettingsActivity';
import { SettingPage } from '../SettingsManifest';
import { SEGMENT_TITLES, SegmentTitle, pageSummary } from '../SettingsScreens';
import { ImeStatusNote } from './ManifestScreens';
import { NavRow, SCard, SmallTitle } from './SettingsChrome';
import { SettingsNav } from './SettingsNav';
import { ImeLink, SettingsSession, SettingsState, slog } from './SettingsSession';
import { SettingsSymbols, pageSymbol } from './SettingsSymbols';

/** 系统设置的「输入法」页（HarmonyOS 设置应用的 uri 路由） */
const SETTINGS_BUNDLE = 'com.huawei.hmos.settings';
const SETTINGS_ABILITY = 'com.huawei.hmos.settings.MainAbility';
export function openImeSettings(): void {
  const s = SettingsSession.get();
  const ctx = s.ctx;
  if (ctx === null) {
    return;
  }
  const want: Want = { bundleName: SETTINGS_BUNDLE, abilityName: SETTINGS_ABILITY, uri: imeSettingsUri(s.values.desktopForm) };
  ctx.startAbility(want).catch((e: BusinessError): void => {
    slog('打开系统输入法设置失败：' + e.code + ' ' + e.message);
    // 退回系统设置首页
    const home: Want = { bundleName: SETTINGS_BUNDLE, abilityName: SETTINGS_ABILITY };
    ctx.startAbility(home).catch((e2: BusinessError): void => {
      s.toast('无法打开系统设置：' + e2.message);
    });
  });
}

export function showImePicker(): void {
  if (switchOpensSettings(SettingsSession.get().values.desktopForm)) {
    openImeSettings();
    return;
  }
  // 国内系统把「切换输入法」藏得很深，系统选择框本身却人人可调，这里直接弹
  inputMethod.getSetting().showOptionalInputMethods().then((): void => {
    SettingsSession.get().refreshSetup();
  }).catch((e: BusinessError): void => {
    SettingsSession.get().toast('无法打开输入法列表：' + e.message);
  });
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
      this.st.slowSwitching, this.st.updateFound];
    return deps.length > 0 ? pageSummary(s.manifest, p, s.values, s.homeSummary()) : '';
  }

  private imeEnabled(): boolean {
    return this.st.setup !== ImeSetup.ENABLE;
  }

  private switchSummary(): string {
    switch (this.st.setup) {
      case ImeSetup.READY:
        return '当前正在使用清风输入法 ✓';
      case ImeSetup.SWITCH:
        return SettingsSession.get().values.desktopForm ?
          '下一步：在系统设置「键盘」页把默认输入法选为「清风输入法」' : '下一步：在弹出的选择框里选「清风输入法」';
      default:
        return '启用后再切换';
    }
  }

  private needNote(): boolean {
    return this.st.setup === ImeSetup.READY && (this.st.link === ImeLink.CONNECTING || this.st.link === ImeLink.FAILED);
  }

  build() {
    Column({ space: 12 }) {
      // 开始使用：三行常在——装好了也要能再跳（换了系统设置、想在别的框里试打）。
      // 没完成的那一步用强调色写「下一步」，新用户不用猜自己卡在哪
      SmallTitle({ text: '开始使用' })
      SCard() {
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
          onTap: (): void => showImePicker(),
        })
        NavRow({
          title: '试一试',
          summary: '普通 / 搜索 / 数字 / 密码 / 句子五种场景的输入框',
          icon: SettingsSymbols.tryIt,
          onTap: (): void => {
            this.getUIContext().getRouter().pushUrl({ url: 'pages/TestPad' });
          },
        })
      }
      if (this.needNote()) {
        ImeStatusNote()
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
