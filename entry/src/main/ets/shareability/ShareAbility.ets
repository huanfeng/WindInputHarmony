// 系统分享面板的「发送到（清风）」入口（安卓 settings/ShareToActivity.kt 的 Activity 部分）。
// 与设置页同进程；每次分享各起一个实例，互不影响。入口是静态声明，不能随「文件互传」开关隐藏。
import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { systemShare } from '@kit.ShareKit';
import { SharePageModel } from './SharePageModel';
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

  onCreate(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    const model = new SharePageModel(this.context);
    this.model = model;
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
        this.model?.onFocus();
      }
    });
    windowStage.loadContent('pages/ShareTo', new LocalStorage(params), (err: BusinessError): void => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, '加载分享页失败：%{public}s', err.message);
      }
    });
  }

  onForeground(): void {
    this.model?.onShown();
  }

  onBackground(): void {
    this.model?.onHidden();
  }

  onDestroy(): void {
    this.model?.dispose();
  }
}
