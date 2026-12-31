// 系统分享面板的「发送到（清风）」入口（安卓 settings/ShareToActivity.kt 的 Activity 部分）。
// 与设置页同进程；每次分享各起一个实例，互不影响。入口是静态声明，不能随「文件互传」开关隐藏。
import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { systemShare } from '@kit.ShareKit';
import { SharePageModel } from './SharePageModel';
import { ConsentGate } from '../settings/ui/ConsentGate';
import { ShareItem } from '../settings/sync/ShareInput';

const DOMAIN = 0x0057;
const TAG = 'WindShare';

function itemOf(r: systemShare.SharedRecord): ShareItem {
  const it: ShareItem = {
    text: r.content ?? '',
    uri: r.uri ?? '',
    mime: '',
    utd: r.utd,
    name: r.title ?? '',
    size: -1,
  };
  return it;
}

export default class ShareAbility extends UIAbility {
  private model: SharePageModel | null = null;
  private want: Want | null = null;
  private gate: ConsentGate | null = null;
  private foreground: boolean = false;

  onCreate(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.model = new SharePageModel(this.context);
    this.want = want;
  }

  /** 过了隐私提示才读分享内容、连输入法进程 */
  private start(): void {
    const model = this.model;
    const want = this.want;
    if (model === null || want === null) {
      return;
    }
    this.want = null;
    // 停在提示页时已经到过前台，补上那一次
    if (this.foreground) {
      model.onShown();
    }
    systemShare.getSharedData(want).then((d: systemShare.SharedData): void =>
      model.init(d.getRecords().map((r: systemShare.SharedRecord): ShareItem => itemOf(r))))
      .catch((e: BusinessError): void => {
        hilog.warn(DOMAIN, TAG, '取分享内容失败：%{public}d', e.code);
        model.init([]);
      });
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    const params: Record<string, Object> = {};
    if (this.model !== null) {
      params['model'] = this.model;
    }
    windowStage.on('windowStageEvent', (e: window.WindowStageEventType): void => {
      // 拉起输入法进程要窗口有焦点
      if (e === window.WindowStageEventType.ACTIVE) {
        if (this.gate?.passed) {
          this.model?.onFocus();
        }
      }
    });
    this.gate = new ConsentGate(this.context, windowStage, 'pages/ShareTo', new LocalStorage(params),
      (): void => this.start());
    this.gate.open();
  }

  onForeground(): void {
    this.foreground = true;
    if (this.gate?.passed) {
      this.model?.onShown();
    }
  }

  onBackground(): void {
    this.foreground = false;
    if (this.gate?.passed) {
      this.model?.onHidden();
    }
  }

  onDestroy(): void {
    this.model?.dispose();
  }
}
