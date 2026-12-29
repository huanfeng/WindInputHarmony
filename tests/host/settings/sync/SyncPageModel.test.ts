// SyncPageModel：主页面与各子页的显示内容（对应安卓 settings/SyncSection.kt 里写在界面代码中的判断，安卓没有单元测试）。
import { describe, expect, it } from 'vitest';
import { SyncCaller, SyncNavPort, SyncPlatform, SyncUiState } from '../../../../entry/src/main/ets/settings/sync/SyncUiState';
import {
  BackendKind, LocalSizes, parseDevices, parseStatus, SyncContent, SyncFlow, SyncForm, WizStep,
} from '../../../../entry/src/main/ets/settings/sync/SyncModel';
import * as Page from '../../../../entry/src/main/ets/settings/sync/SyncPageModel';

const api: SyncCaller = {
  getSettings: () => Promise.resolve('{}'), setSettings: () => Promise.resolve('{}'),
  status: () => Promise.resolve('{}'), command: () => Promise.resolve('{}'),
};
const nav: SyncNavPort = { push: () => {}, replace: () => {}, pop: () => {} };

function setup() {
  const asked: string[] = [];
  const pf: SyncPlatform = {
    toast: () => {}, copy: () => {}, openAuthPage: () => Promise.resolve(null),
    localSizes: () => Promise.resolve(new LocalSizes()), nowMs: () => 1_700_000_000_000,
    confirm: (title: string) => { asked.push(title); },
    lanAvailable: () => true, holdMulticast: () => {}, canReadClipboard: () => true,
  };
  const ui = new SyncUiState(api, nav, pf);
  ui.clip.bind(ui, pf);
  ui.key.bind(ui);
  return { ui, asked };
}

const titles = (rows: Page.PageRow[]): string[] => rows.map((r) => r.title);

describe('子页外壳', () => {
  it('每个子页都给得出外壳', () => {
    const { ui } = setup();
    for (const f of SyncFlow.entries) expect(Page.flowView(ui, f)).toBeInstanceOf(Page.FlowView);
  });

  it('向导：第 1 步没有上一步；内容步可点；忙时按钮不可点', () => {
    const { ui } = setup();
    ui.openWizard();
    let v = Page.flowView(ui, SyncFlow.WIZARD);
    expect(v.heading).toContain('第 1/5 步');
    expect(v.secondary).toBeNull();
    expect(v.primary!.enabled).toBe(true);
    ui.wizStep = WizStep.TEST;
    v = Page.flowView(ui, SyncFlow.WIZARD);
    expect(v.primary!.enabled).toBe(false);
    expect(v.secondary!.text).toBe('上一步');
    ui.wizTestOk = true;
    expect(Page.flowView(ui, SyncFlow.WIZARD).primary!.enabled).toBe(true);
    ui.busy = true;
    expect(Page.flowView(ui, SyncFlow.WIZARD).primary!.enabled).toBe(false);
  });

  it('重置远端：照打确认词才可点，点了先确认；有新密钥后换成「完成」', () => {
    const { ui, asked } = setup();
    ui.openReset();
    expect(Page.flowView(ui, SyncFlow.RESET).primary!.enabled).toBe(false);
    ui.resetTyped = '重置远端';
    const v = Page.flowView(ui, SyncFlow.RESET);
    expect([v.primary!.enabled, v.primary!.danger]).toEqual([true, true]);
    Page.flowPrimary(ui, SyncFlow.RESET);
    expect(asked).toEqual(['重置远端']);
    ui.newKey = 'K';
    expect(Page.flowView(ui, SyncFlow.RESET).primary!.text).toBe('完成');
    expect(Page.flowView(ui, SyncFlow.RESET).primary!.enabled).toBe(false);
    ui.keyAck = true;
    expect(Page.flowView(ui, SyncFlow.RESET).primary!.enabled).toBe(true);
  });

  it('导入：粘贴了才能下一步', () => {
    const { ui } = setup();
    expect(Page.flowView(ui, SyncFlow.LINK_IMPORT).primary!.enabled).toBe(false);
    ui.editLinkText('x');
    expect(Page.flowView(ui, SyncFlow.LINK_IMPORT).primary!.enabled).toBe(true);
  });
});

describe('主页面', () => {
  it('未配置：留有配置才给清除；清除要确认，忙时不响应', () => {
    const { ui, asked } = setup();
    expect(titles(Page.setupRows(ui))).toEqual(['开始配置', '从配置文本导入']);
    ui.status = parseStatus('{"installed":true,"has_secret":true}');
    expect(titles(Page.setupRows(ui))).toEqual(['开始配置', '从配置文本导入', '清除同步配置…']);
    ui.busy = true;
    Page.runRow(ui, Page.RowAct.CLEAR);
    expect(asked).toEqual([]);
    ui.busy = false;
    Page.runRow(ui, Page.RowAct.CLEAR);
    expect(asked).toEqual(['清除同步配置']);
  });

  it('需要确认身份：有提醒行，同步组不可点', () => {
    const { ui } = setup();
    ui.status = parseStatus('{"installed":true,"joined":true,"needs_identity":true}');
    expect(titles(Page.attentionRows(ui.status))[0]).toBe('需要确认本机身份');
    const group = Page.deviceCardRows(ui)[0];
    expect(group.act).toBe(Page.RowAct.NONE);
    expect(group.summary).toContain('（确认本机身份后可修改）');
  });

  it('状态行两行', () => {
    expect(Page.statusSummary(parseStatus('{"installed":true}'))).toMatch(/ · .*\n上次成功：/);
  });

  it('同步内容五项，拨动只改那一项', () => {
    const c = new SyncContent();
    expect(Page.contentRows(c, new LocalSizes()).map((r) => r.title))
      .toEqual(['学习数据', '补全历史', '打字统计', '方案', '皮肤']);
    for (const r of Page.contentRows(c, new LocalSizes())) {
      const now = Page.contentRows(Page.withContent(c, r.key, !r.checked), new LocalSizes());
      expect(now.filter((x, i) => x.checked !== Page.contentRows(c, new LocalSizes())[i].checked).map((x) => x.key))
        .toEqual([r.key]);
    }
  });
});

describe('向导与身份', () => {
  it('存储字段：换了位置没填密码时提示；改动写回表单', () => {
    const { ui } = setup();
    ui.saved = new SyncForm({ kind: BackendKind.WEBDAV, wdUrl: 'https://a.example.com/', wdUser: 'me' });
    ui.edit = ui.saved;
    expect(Page.storageFields(ui).map((f) => f.key)).toEqual(['wdUrl', 'wdUser', 'secret']);
    expect(Page.storageFields(ui)[2].warn).toBe('');
    Page.editStorageField(ui, 'wdUrl', 'https://b.example.com/');
    expect(ui.edit.wdUrl).toBe('https://b.example.com/');
    expect(Page.storageFields(ui)[2].warn.length).toBeGreaterThan(0);
    Page.editStorageField(ui, 'secret', 'pw');
    expect(Page.storageFields(ui)[2].warn).toBe('');
    ui.edit = ui.edit.copy({ kind: BackendKind.S3 });
    expect(Page.storageFields(ui).length).toBe(6);
    for (const f of Page.storageFields(ui)) {
      Page.editStorageField(ui, f.key, 'v-' + f.key);
    }
    expect(Page.storageFields(ui).map((f) => f.value)).toEqual(Page.storageFields(ui).map((f) => 'v-' + f.key));
  });

  it('密钥步的五种形态', () => {
    const { ui } = setup();
    expect(Page.keyBody(ui)).toBe(Page.KeyBody.CREATE);
    ui.wizFromLink = true;
    expect(Page.keyBody(ui)).toBe(Page.KeyBody.CREATE_PREFILLED);
    ui.newKey = 'K';
    expect(Page.keyBody(ui)).toBe(Page.KeyBody.NEW_KEY);
    ui.wizRemoteInit = true;
    expect(Page.keyBody(ui)).toBe(Page.KeyBody.JOIN_PREFILLED);
    ui.wizFromLink = false;
    expect(Page.keyBody(ui)).toBe(Page.KeyBody.JOIN);
  });

  it('身份选项：没读到名册为空；读到后总有「新建独立组」', () => {
    const { ui } = setup();
    expect(Page.identityRows(ui)).toEqual([]);
    ui.idLoaded = true;
    ui.idMode = 2;
    const rows = Page.identityRows(ui);
    expect(rows.map((r) => [r.title, r.selected])).toEqual([['新建独立组', true]]);
  });
});

describe('设备', () => {
  it('按组列出：本机标出且不可移除', () => {
    const { ui } = setup();
    ui.devices = parseDevices('{"devices":[{"id":"p1","name":"我的手机","is_self":true},{"id":"pc","name":"电脑","removable":true}]}');
    const rows = Page.deviceGroups(ui).flatMap((g) => g.rows);
    const self = rows.find((r) => r.id === 'p1')!;
    expect([self.title, self.removable]).toEqual(['我的手机（本机）', false]);
    expect(rows.find((r) => r.id === 'pc')!.removable).toBe(true);
    expect(Page.purgeRow(ui)).toBeNull();
    expect(Page.nearbySummary(ui, 'pc')).toBe('设备号 pc');
    expect(Page.nearbySummary(ui, 'zz')).toBe('');
  });
});
