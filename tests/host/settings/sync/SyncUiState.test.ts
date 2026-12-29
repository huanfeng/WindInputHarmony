// SyncUiState：同步页的界面状态（安卓 settings/SyncSection.kt 的 SyncUiState 没有单元测试，它和 Compose 写在一起）。
// 鸿蒙把它拆成纯逻辑，这里用假的同步句柄 / 路由 / 平台口测几条主流程：读取、WebDAV 向导、生成密钥后关不掉、
// 官方登录与授权回跳门禁、配置文本导入、离开子页清机密。
import { afterEach, describe, expect, it } from 'vitest';
import {
  executeSteps, SyncCaller, SyncNavPort, SyncPlatform, SyncUiState,
} from '../../../../entry/src/main/ets/settings/sync/SyncUiState';
import {
  BackendKind, CommandStep, EditField, groupChangeCommands, GroupJoin, LocalSizes, LoginPhase, PageMode, ReadStatusStep, SetSettingsStep, SyncFlow, WizStep,
} from '../../../../entry/src/main/ets/settings/sync/SyncModel';
import { Delivery, OAuthCallback } from '../../../../entry/src/main/ets/settings/sync/OAuthCallbackGate';

type Handler = (args: string) => string | Promise<string>;

class FakeApi implements SyncCaller {
  log: string[] = [];
  settings = '{"settings":{"enabled":false},"installed":true,"has_secret":false}';
  statusJson = '{"installed":true,"joined":false}';
  handlers = new Map<string, Handler>();

  getSettings(): Promise<string> {
    this.log.push('getSettings');
    return Promise.resolve(this.settings);
  }
  setSettings(json: string): Promise<string> {
    this.log.push('setSettings');
    this.settings = JSON.stringify({ settings: JSON.parse(json), installed: true, has_secret: true });
    return Promise.resolve('{}');
  }
  status(): Promise<string> {
    this.log.push('status');
    return Promise.resolve(this.statusJson);
  }
  async command(op: string, args: string): Promise<string> {
    this.log.push(op);
    const h = this.handlers.get(op);
    if (h === undefined) return '{}';
    return h(args);
  }
}

class FakeNav implements SyncNavPort {
  stack: string[] = [];
  push(f: SyncFlow): void {
    this.stack.push(f.title);
  }
  replace(f: SyncFlow): void {
    this.stack[this.stack.length - 1] = f.title;
  }
  pop(): void {
    this.stack.pop();
  }
}

class FakePlatform implements SyncPlatform {
  toasts: string[] = [];
  copies: Array<[string, string, boolean]> = [];
  opened: string[] = [];
  openResult: string | null = null;
  toast(text: string): void {
    this.toasts.push(text);
  }
  copy(label: string, text: string, sensitive: boolean): void {
    this.copies.push([label, text, sensitive]);
  }
  openAuthPage(url: string): Promise<string | null> {
    this.opened.push(url);
    return Promise.resolve(this.openResult);
  }
  localSizes(): Promise<LocalSizes> {
    return Promise.resolve(new LocalSizes(1, 2, 3));
  }
  nowMs(): number {
    return 1_700_000_000_000;
  }
  confirms: Array<{ title: string; text: string; ok: string; danger: boolean; yes: () => void; no: () => void }> = [];
  confirm(title: string, text: string, ok: string, danger: boolean, yes: () => void, no: () => void): void {
    this.confirms.push({ title, text, ok, danger, yes, no });
  }
  lan = true;
  multicast = false;
  canRead = true;
  lanAvailable(): boolean {
    return this.lan;
  }
  holdMulticast(on: boolean): void {
    this.multicast = on;
  }
  canReadClipboard(): boolean {
    return this.canRead;
  }
}

/** 让排着的 Promise 回调都跑完 */
async function settle(): Promise<void> {
  for (let i = 0; i < 20; i++) await Promise.resolve();
  await new Promise((r) => setTimeout(r, 0));
}

const states: SyncUiState[] = [];

function setup() {
  const api = new FakeApi();
  const nav = new FakeNav();
  const pf = new FakePlatform();
  const ui = new SyncUiState(api, nav, pf);
  ui.attach();
  states.push(ui);
  return { api, nav, pf, ui };
}

afterEach(() => {
  while (states.length > 0) states.pop()!.dispose();
});

describe('executeSteps', () => {
  it('依次执行、遇错即停并报第几步', async () => {
    const api = new FakeApi();
    api.handlers.set('test_connection', () => {
      throw new Error('连不上');
    });
    const r = await executeSteps(api, [new SetSettingsStep('{}'), new CommandStep('test_connection'), new ReadStatusStep()]);
    expect(r.ok).toBe(false);
    expect(r.at).toBe(1);
    expect(r.error).toBe('连不上');
    expect(api.log).toEqual(['setSettings', 'test_connection']);
  });
});

describe('读取', () => {
  it('reload：设置与状态落到界面；已加入时拉设备名册', async () => {
    const { api, ui } = setup();
    api.settings = '{"settings":{"enabled":true,"interval_min":30,"backend":{"type":"webdav","url":"https://dav.example.com/","user":"me"}}}';
    api.statusJson = '{"installed":true,"joined":true,"device":"phone-1"}';
    api.handlers.set('list_devices', () => '{"devices":[{"id":"phone-1","name":"我的手机","is_self":true}]}');
    await ui.reload();
    await settle();
    expect(ui.loaded).toBe(true);
    expect(ui.mode).toBe(PageMode.CONFIGURED);
    expect(ui.saved.intervalMin).toBe(30);
    expect(ui.edit.wdUser).toBe('me');
    expect(ui.devices.map((d) => d.id)).toEqual(['phone-1']);
  });

  it('读失败：提示未就绪，不算读到过', async () => {
    const { api, ui } = setup();
    api.getSettings = () => Promise.reject(new Error('清风输入法未运行'));
    await ui.reload();
    expect(ui.loaded).toBe(false);
    expect(ui.messageError).toBe(true);
  });
});

describe('WebDAV 向导', () => {
  it('第 1 步校验 → 测试连接（存设置、存密码、测连接、读状态），密码随即清空', async () => {
    const { api, nav, ui } = setup();
    await ui.reload();
    ui.openWizard();
    expect(nav.stack).toEqual(['配置向导']);
    ui.editStorage(ui.edit.copy({ kind: BackendKind.WEBDAV }));
    ui.wizardNext();
    expect(ui.wizErr).toBe('请填写存储地址');

    ui.editStorage(ui.edit.copy({ wdUrl: 'https://dav.example.com/dav/', wdUser: 'me' }));
    ui.wizardNext();
    expect(ui.wizErr).toBe('请填写密码');

    api.handlers.set('test_connection', () => '{"remote_initialized":false,"joined":false}');
    ui.editSecret('pw');
    ui.wizardNext();
    expect(ui.secret).toBe('');
    expect(ui.wizStep).toBe(WizStep.TEST);
    await settle();
    expect(api.log.slice(api.log.indexOf('setSettings'))).toEqual(
      expect.arrayContaining(['setSettings', 'set_secret', 'test_connection', 'status']));
    expect(ui.wizTestOk).toBe(true);
    expect(ui.wizTestText).toContain('还没有同步库');
  });

  it('测试失败：密码已存上时给「重试」，重试不再带密码', async () => {
    const { api, ui } = setup();
    await ui.reload();
    ui.openWizard();
    ui.editStorage(ui.edit.copy({ kind: BackendKind.WEBDAV, wdUrl: 'https://dav.example.com/', wdUser: 'me' }));
    ui.editSecret('pw');
    let fail = true;
    api.handlers.set('test_connection', () => {
      if (fail) throw new Error('401 未授权');
      return '{"remote_initialized":true,"joined":false}';
    });
    ui.wizardNext();
    await settle();
    expect(ui.wizTestOk).toBe(false);
    expect(ui.wizCanRetry).toBe(true);
    expect(ui.wizErr).toContain('401');
    fail = false;
    api.log = [];
    ui.retryTest();
    await settle();
    expect(api.log).not.toContain('set_secret');
    expect(ui.wizTestOk).toBe(true);
  });

  it('远端为空：先选内容，再生成密钥；没勾「已保存」关不掉，离开即清密钥', async () => {
    const { api, nav, ui } = setup();
    await ui.reload();
    ui.openWizard();
    ui.editStorage(ui.edit.copy({ kind: BackendKind.WEBDAV, wdUrl: 'https://dav.example.com/', wdUser: 'me' }));
    ui.editSecret('pw');
    api.handlers.set('test_connection', () => '{"remote_initialized":false,"joined":false}');
    ui.wizardNext();
    await settle();
    ui.wizardNext(); // TEST → CONTENT
    expect(ui.wizStep).toBe(WizStep.CONTENT);
    expect(ui.wizContentHint).toBe('云端还没有数据。');
    ui.wizardNext(); // 存内容 → KEY
    await settle();
    expect(ui.wizStep).toBe(WizStep.KEY);
    api.handlers.set('create_key', () => '{"key":"AAAA-BBBB-CCCC"}');
    ui.wizardNext();
    expect(ui.keyPending).toBe(true);
    expect(ui.closeBlocked).toBe(true);
    await settle();
    expect(ui.newKey).toBe('AAAA-BBBB-CCCC');
    ui.closeFlow();
    expect(nav.stack).toEqual(['配置向导']);
    expect(ui.messageError).toBe(true);
    ui.keyAck = true;
    ui.wizardNext();
    expect(ui.wizStep).toBe(WizStep.DONE);
    ui.wizardNext(); // 完成
    expect(nav.stack).toEqual([]);
    expect(ui.newKey).toBe('');
  });
});

describe('子页进出', () => {
  it('系统返回（子页组件消失）补做离开收尾：机密清空', async () => {
    const { ui } = setup();
    ui.openLinkImport();
    ui.editLinkText('wind-sync:xxx');
    ui.linkPass = '12345678';
    ui.flowLeftBy(SyncFlow.LINK_IMPORT);
    expect(ui.linkText).toBe('');
    expect(ui.linkPass).toBe('');
    expect(ui.activeFlow).toBeNull();
  });

  it('配置文本导入：解析后弹确认框，确认后进向导并预填，离开即清', async () => {
    const { api, nav, pf, ui } = setup();
    await ui.reload();
    ui.openLinkImport();
    ui.inspectLink();
    expect(ui.linkErr).toBe('请粘贴配置文本');
    api.handlers.set('inspect_link', () => JSON.stringify({
      encrypted: false, backend: { type: 'webdav', url: 'https://dav.example.com/', user: 'me' }, secret: 'pw', key: 'KEY1',
    }));
    ui.editLinkText('windinput-sync#AAAA');
    ui.inspectLink();
    expect(ui.busyNote.length).toBeGreaterThan(0);
    await settle();
    expect(pf.confirms.length).toBe(1);
    expect(pf.confirms[0].ok).toBe('下一步');
    pf.confirms[0].yes();
    expect(nav.stack).toEqual(['配置向导']);
    expect(ui.wizFromLink).toBe(true);
    expect(ui.edit.wdUrl).toBe('https://dav.example.com/');
    expect(ui.linkText).toBe('');
    expect([ui.secret, ui.importKey]).toEqual(['pw', 'KEY1']);
    expect(api.log).not.toContain('import_link');
    // 被换掉的导入页组件晚一步才消失，不能清掉刚预填的
    ui.flowLeftBy(SyncFlow.LINK_IMPORT);
    expect([ui.secret, ui.importKey, ui.wizFromLink]).toEqual(['pw', 'KEY1', true]);
    ui.flowLeftBy(SyncFlow.WIZARD);
    expect([ui.secret, ui.importKey, ui.wizFromLink]).toEqual(['', '', false]);
  });

  it('二级子页：打开连同上级压栈，返回只回上级', () => {
    const { nav, ui } = setup();
    ui.openSub(SyncFlow.GROUP);
    ui.openSub(SyncFlow.GROUP_JOIN);
    expect(nav.stack).toEqual([SyncFlow.GROUP.title, SyncFlow.GROUP_JOIN.title]);
    ui.closeFlow();
    expect(nav.stack).toEqual([SyncFlow.GROUP.title]);
    expect(ui.flow).toBe(SyncFlow.GROUP);
    ui.openSub(SyncFlow.GROUP_JOIN);
    // 系统返回：路由自己出栈，只补状态
    ui.flowLeftBy(SyncFlow.GROUP_JOIN);
    expect(ui.flow).toBe(SyncFlow.GROUP);
  });

  it('从通知直达：只接上互传记录，其余子页不接', () => {
    const { ui } = setup();
    expect(ui.adoptFlow(SyncFlow.WIZARD)).toBe(false);
    expect(ui.activeFlow).toBeNull();
    expect(ui.adoptFlow(SyncFlow.TRANSFER)).toBe(true);
    ui.flowLeftBy(SyncFlow.TRANSFER);
    expect(ui.activeFlow).toBeNull();
  });

  it('从密钥页带着密钥去重置远端：换页且预填不丢', async () => {
    const { api, nav, ui } = setup();
    api.handlers.set('export_key', () => '{"key":"OLDKEY"}');
    ui.openKeyView();
    await settle();
    ui.openReset('NEWKEY');
    expect(nav.stack.length).toBe(1);
    expect(ui.flow).toBe(SyncFlow.RESET);
    expect(ui.resetKey).toBe('NEWKEY');
    expect(ui.exportedKey).toBe('');
    // 被换掉的密钥页组件晚一步才消失
    ui.flowLeftBy(SyncFlow.KEY_VIEW);
    expect(ui.resetKey).toBe('NEWKEY');
    ui.flowLeftBy(SyncFlow.RESET);
    expect(ui.resetKey).toBe('');
  });

  it('密钥已锁定时在密钥页提交新密钥：转到重置页，密钥已填好', async () => {
    const { api, ui } = setup();
    api.statusJson = '{"installed":true,"joined":true,"key_state":"locked"}';
    await ui.reload();
    api.handlers.set('export_key', () => '{"key":"OLDKEY"}');
    ui.openKeyView();
    await settle();
    expect(ui.flow).toBe(SyncFlow.KEY_VIEW);
    ui.key.open();
    ui.key.edit('ABCDEFGHIJKLMNOPQRSTUVWXYZ234567ABCDEFGHIJKLMNOPQRST');
    ui.key.submit();
    expect(ui.key.err).toBe('');
    expect(ui.flow).toBe(SyncFlow.RESET);
    expect(ui.resetKey).toBe('ABCDEFGHIJKLMNOPQRSTUVWXYZ234567ABCDEFGHIJKLMNOPQRST');
    expect(ui.key.editing).toBe(false);
  });

  it('配置文本导入官方账号：第一次离开向导就取消登录并清机密', async () => {
    const { api, pf, ui } = setup();
    await ui.reload();
    ui.openLinkImport();
    api.handlers.set('inspect_link', () => JSON.stringify({ encrypted: false, backend: { type: 'official' }, key: 'KEY1' }));
    api.handlers.set('login_start', () => '{"id":1,"url":"https://a.example.com/"}');
    ui.editLinkText('windinput-sync#AAAA');
    ui.inspectLink();
    await settle();
    pf.confirms[0].yes();
    expect(ui.importKey).toBe('KEY1');
    ui.wizardNext();
    await settle();
    expect(ui.loginWaiting).toBe(true);
    ui.flowLeftBy(SyncFlow.WIZARD);
    await settle();
    expect(api.log).toContain('login_cancel');
    expect([ui.importKey, ui.wizFromLink]).toEqual(['', false]);
  });
});

describe('对话框与确认', () => {
  it('显示名称：没变只关框，改了存设置并关框', async () => {
    const { api, pf, ui } = setup();
    await ui.reload();
    ui.openField(EditField.NAME);
    ui.submitField();
    expect(ui.fieldEdit).toBeNull();
    ui.openField(EditField.NAME);
    ui.editFieldText('新名字');
    ui.submitField();
    await settle();
    expect(ui.fieldEdit).toBeNull();
    expect(api.settings).toContain('新名字');
    expect(pf.toasts).toEqual(['已保存']);
  });

  it('加入其他组：失败原因留在框内，成功回主页面', async () => {
    const { api, nav, pf, ui } = setup();
    await ui.reload();
    ui.openSub(SyncFlow.GROUP);
    ui.openSub(SyncFlow.GROUP_JOIN);
    ui.openJoin('g2', '手机');
    const cmd = (groupChangeCommands(new GroupJoin('g2', true))[0] as CommandStep).op;
    api.handlers.set(cmd, () => { throw new Error('网络不通'); });
    ui.join();
    await settle();
    expect(ui.joinPick).not.toBeNull();
    expect(ui.joinErr).toContain('网络不通');
    api.handlers.delete(cmd);
    ui.join();
    await settle();
    expect(ui.joinPick).toBeNull();
    expect(nav.stack).toEqual([]);
    expect(pf.toasts).toEqual(['已加入']);
  });

  it('清除同步配置：先弹警示确认，确认后才发', async () => {
    const { api, pf, ui } = setup();
    await ui.reload();
    ui.askClear();
    expect(pf.confirms[0].danger).toBe(true);
    const n = api.log.length;
    pf.confirms[0].no();
    expect(api.log.length).toBe(n);
    ui.askClear();
    pf.confirms[1].yes();
    await settle();
    expect(api.log.length).toBeGreaterThan(n);
    expect(ui.message).toBe('已清除同步配置');
  });
});

describe('官方同步登录与授权回跳', () => {
  it('回跳方式：打开授权页、门禁放行一次，地址交给核心', async () => {
    const { api, pf, ui } = setup();
    await ui.reload();
    ui.openWizard();
    ui.editStorage(ui.edit.copy({ kind: BackendKind.OFFICIAL }));
    api.handlers.set('login_start', () => '{"id":7,"url":"https://account.example.com/authorize?x=1"}');
    ui.wizardNext();
    expect(ui.wizStep).toBe(WizStep.LOGIN);
    await settle();
    expect(ui.loginPhase).toBe(LoginPhase.WAITING);
    expect(pf.opened).toEqual(['https://account.example.com/authorize?x=1']);

    const url = 'com.windinput.ime:/oauth/callback?code=c&state=s';
    expect(SyncUiState.deliverCallback('com.windinput.ime://other', api)).toBeNull();
    expect(SyncUiState.deliverCallback(url, api)).toBe(Delivery.DELIVER);
    await settle();
    expect(api.log).toContain('login_callback');
    // 一次性
    expect(SyncUiState.deliverCallback(url, api)).toBe(Delivery.IGNORE);
  });

  it('打不开浏览器：提示改用验证码', async () => {
    const { api, pf, ui } = setup();
    await ui.reload();
    pf.openResult = '没有可用的浏览器';
    ui.openWizard();
    ui.editStorage(ui.edit.copy({ kind: BackendKind.OFFICIAL }));
    api.handlers.set('login_start', () => '{"id":1,"url":"https://a.example.com/"}');
    ui.wizardNext();
    await settle();
    expect(ui.loginErr).toContain('没有可用的浏览器');
  });

  it('状态里登录成功：存设置并测试连接，之后进内容步', async () => {
    const { api, ui } = setup();
    await ui.reload();
    ui.openWizard();
    ui.editStorage(ui.edit.copy({ kind: BackendKind.OFFICIAL }));
    api.handlers.set('login_start', () => '{"id":3,"url":"https://a.example.com/"}');
    ui.wizardNext();
    await settle();
    api.handlers.set('test_connection', () => '{"remote_initialized":false,"joined":false}');
    api.statusJson = '{"installed":true,"login":{"id":3,"state":"ok","method":"app","account_id":"u1","account":"a***@x.com"}}';
    await ui.refreshStatus();
    await settle();
    expect(api.log).toContain('test_connection');
    expect(ui.wizStep).toBe(WizStep.CONTENT);
  });

  it('离开向导：取消等回跳的登录，之后的回跳不再转交', async () => {
    const { api, ui } = setup();
    await ui.reload();
    ui.openWizard();
    ui.editStorage(ui.edit.copy({ kind: BackendKind.OFFICIAL }));
    api.handlers.set('login_start', () => '{"id":1,"url":"https://a.example.com/"}');
    ui.wizardNext();
    await settle();
    ui.flowLeftBy(SyncFlow.WIZARD);
    await settle();
    expect(api.log).toContain('login_cancel');
    expect(SyncUiState.deliverCallback('com.windinput.ime:/oauth/callback?code=c', api)).toBe(Delivery.IGNORE);
  });

  it('界面状态重建：上一个留下的等回跳登录被取消并提示，回跳不再转交给旧的', async () => {
    const a = setup();
    await a.ui.reload();
    a.ui.openWizard();
    a.ui.editStorage(a.ui.edit.copy({ kind: BackendKind.OFFICIAL }));
    a.api.handlers.set('login_start', () => '{"id":1,"url":"https://a.example.com/"}');
    a.ui.wizardNext();
    await settle();
    // 旧状态没走 dispose 就被新的取代（进程内设置页重建）
    const b = setup();
    await settle();
    expect(b.api.log).toContain('login_cancel');
    expect(b.ui.message).toBe('登录已中断，请重新登录');
    expect(OAuthCallback.gate.take()).toBe(Delivery.IGNORE);
  });
});

describe('主页面操作', () => {
  it('页面作废：放开组播、停轮询', () => {
    const { pf, ui } = setup();
    pf.multicast = true;
    ui.dispose();
    expect(pf.multicast).toBe(false);
  });

  it('同步间隔：钳到范围内后保存', async () => {
    const { api, ui } = setup();
    await ui.reload();
    ui.saveInterval('99999');
    expect(ui.saved.intervalMin).toBe(1440);
    await settle();
    expect(api.log).toContain('setSettings');
  });

  it('复制同步密钥标记为敏感', () => {
    const { pf, ui } = setup();
    ui.copyKey('KEY');
    expect(pf.copies).toEqual([['sync-key', 'KEY', true]]);
  });

  it('忙时不再发第二串命令', async () => {
    const { api, ui } = setup();
    let release: (v: string) => void = () => {};
    api.handlers.set('sync_now', () => new Promise<string>((r) => (release = r)));
    ui.syncNow();
    ui.syncNow();
    expect(api.log.filter((x) => x === 'sync_now').length).toBe(1);
    release('{}');
    await settle();
    expect(ui.busy).toBe(false);
    expect(ui.message).toBe('已开始同步');
  });
});
