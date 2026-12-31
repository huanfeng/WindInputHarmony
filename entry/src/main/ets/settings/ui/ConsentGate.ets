// 隐私同意的存取，以及 UIAbility 加载页面前的把关：没同意过就先加载提示页，同意后再加载原来要去的页面。
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { window } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { CONSENT_VERSION, needsConsent, offlineForm } from '../PrivacyConsent';
import { parseForm } from '../sync/SyncModel';
import { RpcSyncClient } from '../../ipc/RpcBackends';
import { DEEP_LINK_KEY } from './SettingsNav';
import { SettingsSession } from './SettingsSession';

const STORE = 'privacy_consent';
const KEY = 'agreed_version';
const PAGE = 'pages/PrivacyConsentPage';
/** 提示页从 LocalStorage 取本对象的键名 */
export const GATE_KEY = 'consentGate';
const REVOKED = 'privacyConsentRevoked';

function agreedVersion(ctx: common.Context): number {
  try {
    return preferences.getPreferencesSync(ctx, { name: STORE } as preferences.Options).getSync(KEY, 0) as number;
  } catch (e) {
    // 读不出来按没同意处理：多问一次，不能漏问
    return 0;
  }
}

function store(ctx: common.Context, version: number): void {
  try {
    const p = preferences.getPreferencesSync(ctx, { name: STORE } as preferences.Options);
    p.putSync(KEY, version);
    p.flushSync();
  } catch (e) {
    hilog.error(0x0057, 'WindApp', '保存隐私同意失败：%{public}d', (e as BusinessError).code);
  }
}

/** 一个窗口的把关。每次分享各有一个窗口，各用一个 */
export class ConsentGate {
  private ctx: common.UIAbilityContext;
  private stage: window.WindowStage;
  private page: string;
  private storage: LocalStorage;
  private onPassed: () => void;
  passed: boolean = false;

  constructor(ctx: common.UIAbilityContext, stage: window.WindowStage, page: string, storage: LocalStorage,
    onPassed: () => void) {
    this.ctx = ctx;
    this.stage = stage;
    this.page = page;
    this.storage = storage;
    this.onPassed = onPassed;
  }

  open(): void {
    if (needsConsent(this.page, agreedVersion(this.ctx))) {
      this.ask();
    } else {
      this.pass();
    }
    this.ctx.eventHub.on(REVOKED, (): void => this.ask());
  }

  agree(): void {
    store(this.ctx, CONSENT_VERSION);
    this.pass();
  }

  decline(): void {
    this.ctx.terminateSelf();
  }

  private ask(): void {
    this.passed = false;
    const params: Record<string, Object> = {};
    params[GATE_KEY] = this;
    this.load(PAGE, new LocalStorage(params));
  }

  private pass(): void {
    this.passed = true;
    this.load(this.page, this.storage);
    this.onPassed();
  }

  private load(page: string, storage: LocalStorage): void {
    this.stage.loadContent(page, storage, (err: BusinessError): void => {
      if (err.code) {
        hilog.error(0x0057, 'WindApp', '加载页面 %{public}s 失败：%{public}s', page, err.message);
      }
    });
  }
}

/** 关掉数据同步与设备互联；返回是否确认已关 */
export async function goOffline(): Promise<boolean> {
  try {
    const api = new RpcSyncClient(SettingsSession.get().rpc);
    const off = offlineForm(parseForm(await api.getSettings()));
    if (off !== null) {
      await api.setSettings(off.toSettingsJson());
    }
    return true;
  } catch (e) {
    return false;
  }
}

/** 撤回同意：回到提示页 */
export function revokeConsent(): void {
  const s = SettingsSession.get();
  const ctx = s.ctx;
  if (ctx === null) {
    return;
  }
  store(ctx, 0);
  s.nav.clear(false);
  // 旧的直达参数不清掉，重新同意后会又落到那一页
  AppStorage.setOrCreate<string>(DEEP_LINK_KEY, '');
  ctx.eventHub.emit(REVOKED);
}
