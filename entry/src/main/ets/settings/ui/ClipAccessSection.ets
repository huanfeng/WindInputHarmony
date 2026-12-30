// 「读取剪贴板」授权：工具栏与剪贴板页底部的一行，设备互联的「同步剪贴板」也用这里的查询与申请。
// 输入法进程弹不了授权框，一律在设置页申请；两进程同一个应用，授权后输入法立即可读。
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  CLIP_ACCESS_DETAIL, CLIP_ACCESS_SECTION, CLIP_ACCESS_TITLE, clipAccessSummary, shouldOpenSetting,
} from '../ClipAccess';
import { SCard, SmallTitle, ToggleLine } from './SettingsChrome';
import { SettingsSession, slog } from './SettingsSession';

const READ_PASTEBOARD: Permissions = 'ohos.permission.READ_PASTEBOARD';

export function clipAccessGranted(): boolean {
  const ctx = SettingsSession.get().ctx;
  if (ctx === null) {
    return false;
  }
  try {
    return abilityAccessCtrl.createAtManager()
      .checkAccessTokenSync(ctx.applicationInfo.accessTokenId, READ_PASTEBOARD) ===
      abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
  } catch (e) {
    return false;
  }
}

/** 打开系统的权限设置半屏页，给拒绝过的用户重新允许；已授权时系统不会打开它 */
async function openAccessSetting(ctx: common.UIAbilityContext): Promise<void> {
  await abilityAccessCtrl.createAtManager().requestPermissionOnSetting(ctx, [READ_PASTEBOARD]);
}

/** 申请读剪贴板；完成后返回现在有没有授权。已授权时不打扰 */
export async function askClipAccess(): Promise<boolean> {
  const ctx = SettingsSession.get().ctx;
  if (ctx === null || clipAccessGranted()) {
    return clipAccessGranted();
  }
  try {
    const r = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(ctx, [READ_PASTEBOARD]);
    const shown = r.dialogShownResults === undefined || r.dialogShownResults[0] !== false;
    if (shouldOpenSetting(clipAccessGranted(), shown)) {
      await openAccessSetting(ctx);
    }
  } catch (e) {
    slog('申请读剪贴板授权未成 ' + (e as BusinessError).code);
  }
  return clipAccessGranted();
}

@Component
export struct ClipAccessSection {
  @State private granted: boolean = true;
  /** 窗口重新获得焦点（用户可能刚在系统设置里改过）时重读 */
  @StorageProp('settingsFocus') @Watch('reload') focusCount: number = 0;

  aboutToAppear(): void {
    this.reload();
  }

  reload(): void {
    this.granted = clipAccessGranted();
  }

  /** 应用自己收不回授权，关只能请用户去系统设置；开关显示的始终是实际授权 */
  private change(on: boolean): void {
    if (on) {
      askClipAccess().then((ok: boolean): void => {
        this.granted = ok;
      });
    } else {
      SettingsSession.get().toast('请在系统设置里收回剪贴板权限');
    }
  }

  build() {
    Column({ space: 12 }) {
      SmallTitle({ text: CLIP_ACCESS_SECTION })
      SCard() {
        ToggleLine({
          title: CLIP_ACCESS_TITLE,
          summary: clipAccessSummary(this.granted),
          detail: CLIP_ACCESS_DETAIL,
          checked: this.granted,
          onChange: (on: boolean): void => this.change(on),
        })
      }
    }
    .width('100%')
  }
}
