// 「同步与互联」主页面与各子页的显示内容（移植自安卓 settings/SyncSection.kt、ClipSyncCard.kt、SyncKeyCard.kt 里写在
// 界面代码中的判断与文案）：哪些卡片与行、每行的标题与说明、子页顶部说明、底部按钮叫什么、何时可点。
// 全是从 SyncUiState 现算的纯函数，不存状态；界面只管画，点按调 SyncUiState / ClipUiState / KeyUiState 的方法。

import { HOST_RETRY, spaced } from './ClipSyncModel';
import {
  CheckBad, INFO, KeyCheck, PAGE_HINT, resetKeyCheck, RESET_KEY_HINT, TITLE as KEY_TITLE, visible,
} from './SyncKeyModel';
import {
  ACCOUNT_CENTER_DESC, accountCenterUrl, BackendKind, backendLocationChanged, canRefreshUsage, conflictDesc, devicesSummary, EditField,
  ErrorKind, groupDevices, groupLine, hasResidue, ID_INFO, ID_INTRO, ID_JOIN_DESC, ID_MINE_DESC, ID_NEW_GROUP_DESC,
  ID_RESTORE_DESC, idNewDeviceDesc, INTRO, joinableGroups, joinableSummary, lastOkText, LINK_COPY, LINK_EXPORT_INTRO,
  LINK_EXPORT_LEAD, LINK_IMPORT_DESC, LINK_IMPORT_INTRO, LINK_IMPORT_LEAD, LINK_WARN, LocalSizes, LOGIN_BROWSER_HINT,
  LOGIN_DEVICE_HINT, LoginPhase, MASS_DELETE_DESC, needsLogin,
  OFFICIAL_USAGE_NONE, officialUsageDesc, officialUsageLine, officialUsageRows, officialUsageWarns, officialWritable,
  PageMode, pair, pendingText, PURGE_INTRO, PURGE_WARN, purgeSummary, RECONFIGURE_DESC, RELOCATED_HINT, RELOCATED_PLACEHOLDER,
  relocatedWithoutSecret, RELOGIN_DESC, RESET_CONFIRM_WORD, RESET_DESC, RESET_DONE, RESET_INTRO, RESET_READ_ONLY, resetReady,
  RESET_WARN, residueText, resourceDesc, ROW_ACCOUNT_CENTER, ROW_RECONFIGURE, ROW_RELOGIN,
  SCHEMAS_DESC, secretPlaceholder, statusValue, SyncContent, SyncDevice,
  SyncFlow, SyncGroup, SyncPair, SyncStatus, THEMES_DESC, USAGE_INTRO, USAGE_NOTE, usageDesc, usageHasDetail, usageLine,
  usageRows, usageValueInline, UNKNOWN_BACKEND_HINT, wizHead, wizPrimaryEnabled, wizPrimaryText, wizShowBack,
} from './SyncModel';
import { ClipUiState } from './ClipUiState';
import { SyncUiState } from './SyncUiState';
import { LocalDate } from './SyncTime';

// ── 子页外壳（安卓 FlowPage） ──

/** 底部的一个按钮 */
export class PageAction {
  readonly text: string;
  readonly enabled: boolean;
  /** 用警示色 */
  readonly danger: boolean;

  constructor(text: string, enabled: boolean, danger: boolean = false) {
    this.text = text;
    this.enabled = enabled;
    this.danger = danger;
  }
}

export interface FlowViewInit {
  heading?: string;
  intro?: string;
  info?: string;
  infoTitle?: string;
  primary?: PageAction;
  secondary?: PageAction;
  error?: string;
}

/** 子页的外壳：顶部说明与 ⓘ、底部按钮。空串 / null = 不显示 */
export class FlowView {
  /** 加重的「第 N/5 步 · 步骤名」（只有向导有） */
  readonly heading: string;
  /** 顶部一句短说明 */
  readonly intro: string;
  /** ⓘ 里的长说明与弹框标题 */
  readonly info: string;
  readonly infoTitle: string;
  /** 主按钮（点按调 flowPrimary）与次按钮（向导「上一步」，点按调 wizardBack） */
  readonly primary: PageAction | null;
  readonly secondary: PageAction | null;
  /** 紧贴按钮栏的出错原因；其上再按 busyNote 显示进度 */
  readonly error: string;

  constructor(init: FlowViewInit = {}) {
    this.heading = init.heading ?? '';
    this.intro = init.intro ?? '';
    this.info = init.info ?? '';
    this.infoTitle = init.infoTitle ?? '';
    this.primary = init.primary ?? null;
    this.secondary = init.secondary ?? null;
    this.error = init.error ?? '';
  }
}

export function flowView(ui: SyncUiState, f: SyncFlow): FlowView {
  switch (f) {
    case SyncFlow.WIZARD:
      return wizardView(ui);
    case SyncFlow.LINK_IMPORT:
      return new FlowView({
        intro: LINK_IMPORT_INTRO,
        info: LINK_IMPORT_LEAD,
        infoTitle: f.title,
        primary: new PageAction('下一步', !ui.busy && ui.linkText.trim().length > 0),
        error: ui.linkErr,
      });
    case SyncFlow.LINK_EXPORT:
      return new FlowView({
        intro: LINK_EXPORT_INTRO,
        info: LINK_EXPORT_LEAD + LINK_WARN,
        infoTitle: f.title,
        primary: new PageAction(LINK_COPY, !ui.busy),
        error: ui.exportErr,
      });
    case SyncFlow.IDENTITY:
      return new FlowView({
        intro: ID_INTRO,
        info: ID_INFO,
        infoTitle: f.title,
        primary: new PageAction('确定', !ui.busy && ui.idLoaded),
      });
    case SyncFlow.GROUP_JOIN:
      return new FlowView({ intro: '只列出与本机同类设备所在的组' });
    case SyncFlow.KEY_VIEW:
      return new FlowView({ intro: PAGE_HINT, info: INFO, infoTitle: KEY_TITLE });
    case SyncFlow.RESET:
      return ui.newKey.length > 0 ?
        new FlowView({ intro: RESET_DONE, infoTitle: f.title, primary: new PageAction('完成', ui.keyAck) }) :
        new FlowView({
          intro: RESET_INTRO,
          info: RESET_WARN,
          infoTitle: f.title,
          primary: new PageAction(f.title, resetReady(ui.resetTyped, ui.resetKey, ui.busy), true),
        });
    case SyncFlow.PURGE:
      return new FlowView({
        intro: PURGE_INTRO,
        info: PURGE_WARN,
        infoTitle: f.title,
        primary: new PageAction('清除', !ui.busy && ui.status.removedWithData.length > 0, true),
      });
    case SyncFlow.USAGE: {
      const desc = usageDesc(ui.status, ui.devicesToday());
      return new FlowView({ intro: desc.length > 0 ? desc : USAGE_INTRO, info: USAGE_NOTE, infoTitle: f.title });
    }
    case SyncFlow.PAIR_HOST:
      return ui.clip.hostOpen ? new FlowView() : new FlowView({ primary: new PageAction(HOST_RETRY, !ui.busy) });
    default:
      return new FlowView();
  }
}

function wizardView(ui: SyncUiState): FlowView {
  const step = ui.wizStep;
  const hasNewKey = ui.newKey.length > 0;
  const head = wizHead(step, ui.wizContentFirst, ui.wizFromLink, ui.wizRemoteInit, ui.mode === PageMode.CONFIGURED);
  const text = wizPrimaryText(step, ui.wizRemoteInit, hasNewKey, ui.wizOwnKey, ui.wizFromLink);
  return new FlowView({
    heading: head.heading,
    intro: head.lead ?? '',
    info: head.info ?? '',
    infoTitle: head.heading,
    primary: text !== null ? new PageAction(text,
      wizPrimaryEnabled(step, ui.busy, ui.wizTestOk, ui.wizRemoteInit, hasNewKey, ui.keyAck, ui.idLoaded)) : undefined,
    secondary: wizShowBack(step, hasNewKey) ? new PageAction('上一步', !ui.busy) : undefined,
    error: ui.wizErr,
  });
}

/** 点了子页的主按钮 */
export function flowPrimary(ui: SyncUiState, f: SyncFlow): void {
  switch (f) {
    case SyncFlow.WIZARD:
      ui.wizardNext();
      break;
    case SyncFlow.LINK_IMPORT:
      ui.inspectLink();
      break;
    case SyncFlow.LINK_EXPORT:
      ui.copyLink();
      break;
    case SyncFlow.IDENTITY:
      ui.confirmIdentity();
      break;
    case SyncFlow.RESET:
      if (ui.newKey.length > 0) {
        ui.closeFlow();
      } else {
        ui.askReset();
      }
      break;
    case SyncFlow.PURGE:
      ui.askPurge();
      break;
    case SyncFlow.PAIR_HOST:
      ui.clip.openHost();
      break;
    default:
      break;
  }
}

// ── 通用的行 ──

/** 点一行之后做什么；NONE = 不可点（不带箭头） */
export enum RowAct {
  NONE, WIZARD, LINK_IMPORT, LINK_EXPORT, CLEAR, RELOGIN, ACCOUNT_CENTER, USAGE, KEY_VIEW, IDENTITY, DEVICE_ID,
  MASS_DELETE, GROUP, DEVICES, RESET, PURGE,
}

export class PageRow {
  readonly title: string;
  readonly summary: string;
  readonly act: RowAct;
  /** 需要注意的行，用强调色 */
  readonly highlight: boolean;
  /** 危险操作：图标与标题用警示色，不带箭头 */
  readonly danger: boolean;

  constructor(title: string, summary: string, act: RowAct = RowAct.NONE, highlight: boolean = false,
    danger: boolean = false) {
    this.title = title;
    this.summary = summary;
    this.act = act;
    this.highlight = highlight;
    this.danger = danger;
  }
}

/**
 * 点了一行。除设备列表与空间明细外，有命令在途时不响应。
 * 账号中心要开浏览器，由界面拿 accountCenterUrl 去开，这里不管
 */
export function runRow(ui: SyncUiState, act: RowAct): void {
  if (act === RowAct.DEVICES) {
    ui.openSub(SyncFlow.DEVICES);
    return;
  }
  if (act === RowAct.USAGE) {
    ui.openUsage();
    return;
  }
  if (ui.busy) {
    return;
  }
  switch (act) {
    case RowAct.WIZARD:
      ui.openWizard();
      break;
    case RowAct.LINK_IMPORT:
      ui.openLinkImport();
      break;
    case RowAct.LINK_EXPORT:
      ui.openLinkExport();
      break;
    case RowAct.CLEAR:
      ui.askClear();
      break;
    case RowAct.RELOGIN:
      ui.openRelogin();
      break;
    case RowAct.KEY_VIEW:
      ui.openKeyView();
      break;
    case RowAct.IDENTITY:
      ui.openIdentity();
      break;
    case RowAct.DEVICE_ID:
      ui.openField(EditField.DEVICE_ID);
      break;
    case RowAct.MASS_DELETE:
      ui.askMassDelete();
      break;
    case RowAct.GROUP:
      ui.openSub(SyncFlow.GROUP);
      break;
    case RowAct.RESET:
      ui.openReset();
      break;
    case RowAct.PURGE:
      ui.openPurge();
      break;
    default:
      break;
  }
}

const CLEAR_ROW: PageRow =
  new PageRow('清除同步配置…', '本机回到未配置；不动词库与远端数据', RowAct.CLEAR, false, true);

// ── 主页面 ──

/** 未配置、或存储类型不认识时「服务器」卡的行 */
export function setupRows(ui: SyncUiState): PageRow[] {
  const residue = hasResidue(ui.status.hasSecret, ui.saved);
  // 没加入但留有配置（向导中途放弃、清除没清完、远端被重置）：也给清除
  const rows: PageRow[] = [
    new PageRow('开始配置', residue ? residueText(ui.saved) : INTRO, RowAct.WIZARD),
    new PageRow('从配置文本导入', LINK_IMPORT_DESC, RowAct.LINK_IMPORT),
  ];
  if (residue) {
    rows.push(CLEAR_ROW);
  }
  return rows;
}

/** 已保存的是更新版本才有的存储类型（只读）：只能重新配置或清除 */
export function unknownBackendRows(): PageRow[] {
  return [
    new PageRow('需要更新版本', UNKNOWN_BACKEND_HINT, RowAct.NONE, true),
    new PageRow('重新配置', '更换同步存储', RowAct.WIZARD),
    CLEAR_ROW,
  ];
}

/** 已配置的服务器卡：存储行与已用空间行之间的行（重新登录、账号中心） */
export function serverAccountRows(ui: SyncUiState): PageRow[] {
  const rows: PageRow[] = [];
  if (needsLogin(ui.saved, ui.status)) {
    rows.push(new PageRow(ROW_RELOGIN, RELOGIN_DESC, RowAct.RELOGIN, true));
  }
  if (accountCenterUrl(ui.saved, ui.status) !== null) {
    rows.push(new PageRow(ROW_ACCOUNT_CENTER, ACCOUNT_CENTER_DESC, RowAct.ACCOUNT_CENTER));
  }
  return rows;
}

/** 已配置的服务器卡：同步密钥之后的行 */
export function serverActionRows(): PageRow[] {
  return [
    new PageRow(ROW_RECONFIGURE, RECONFIGURE_DESC, RowAct.WIZARD),
    new PageRow(SyncFlow.LINK_EXPORT.title, '其他设备导入后即可加入同步', RowAct.LINK_EXPORT),
    new PageRow(SyncFlow.LINK_IMPORT.title, '换成另一台设备的存储与同步密钥', RowAct.LINK_IMPORT),
    CLEAR_ROW,
  ];
}

/** 「已用空间」行 */
export class UsageRow {
  readonly title: string = '已用空间';
  readonly summary: string;
  /** 满额、只读等要警示的说明，另起一行用警示色；空 = 没有 */
  readonly warn: string;
  /** 整行可点进明细 */
  readonly detail: boolean;
  /** 行尾「刷新」可点 */
  readonly canRefresh: boolean;

  constructor(summary: string, warn: string, detail: boolean, canRefresh: boolean) {
    this.summary = summary;
    this.warn = warn;
    this.detail = detail;
    this.canRefresh = canRefresh;
  }
}

export function usageRow(ui: SyncUiState): UsageRow {
  const st = ui.status;
  const o = st.official;
  const today = ui.devicesToday();
  let line: string;
  let desc: string;
  let warns = false;
  if (ui.saved.kind !== BackendKind.OFFICIAL) {
    line = usageLine(st);
    desc = usageDesc(st, today);
  } else if (o === null) {
    // 重启后首轮之前还没取到账号状态
    line = OFFICIAL_USAGE_NONE;
    desc = '';
  } else {
    line = officialUsageLine(o);
    desc = officialUsageDesc(o, today);
    warns = officialUsageWarns(o);
  }
  const parts = [line, warns ? '' : desc].filter((s: string): boolean => s.length > 0);
  return new UsageRow(parts.join('\n'), warns ? desc : '', usageHasDetail(st), canRefreshUsage(st, ui.busy));
}

/** 状态卡「同步状态」行的说明 */
export function statusSummary(st: SyncStatus): string {
  return statusValue(st) + ' · ' + pendingText(st) + '\n上次成功：' + lastOkText(st.lastOk);
}

/** 状态卡里待处理的行：确认身份、出错、暂停、更新提示。冲突行带 ⓘ，单独见 conflictRow */
export function attentionRows(st: SyncStatus): PageRow[] {
  const rows: PageRow[] = [];
  if (st.needsIdentity) {
    rows.push(new PageRow('需要确认本机身份', '确认之前本机不会同步', RowAct.IDENTITY, true));
  }
  switch (st.errorKind) {
    case ErrorKind.DANGER:
      rows.push(new PageRow('出错', st.lastError, RowAct.NONE, true));
      if (st.duplicateDevice) {
        rows.push(new PageRow('给本机改号', '另一台设备在用本机的设备号', RowAct.DEVICE_ID));
      }
      break;
    case ErrorKind.NOTICE:
      rows.push(new PageRow('提示', st.lastError + '。会自动重试，无需处理'));
      break;
    case ErrorKind.UPDATE:
      rows.push(new PageRow('提示', st.updateNotice));
      break;
    case ErrorKind.MASS_DELETE:
      rows.push(new PageRow('同步已暂停', st.lastError, RowAct.NONE, true));
      rows.push(new PageRow('确认删除…', MASS_DELETE_DESC, RowAct.MASS_DELETE, false, true));
      break;
    default:
      break;
  }
  return rows;
}

/** 冲突行的说明；空 = 没有冲突，不显示（标题与 ⓘ 用 CONFLICT_TITLE / CONFLICT_INFO） */
export function conflictRow(st: SyncStatus): string {
  return st.conflicts > 0 ? conflictDesc(st.conflicts) : '';
}

/** 设备卡里进子页的两行：同步组、设备列表（显示名称与设备号是改值行，用 displayName 与 status.device） */
export function deviceCardRows(ui: SyncUiState): PageRow[] {
  const st = ui.status;
  const line = groupLine(st.group, st.groupName, ui.devices);
  return [
    // 身份未确认时核心拒绝换组
    st.needsIdentity ? new PageRow(SyncFlow.GROUP.title, line + '（确认本机身份后可修改）') :
      new PageRow(SyncFlow.GROUP.title, line, RowAct.GROUP),
    new PageRow(SyncFlow.DEVICES.title, devicesSummary(ui.devices, ui.devicesErr, st.removedWithData.length),
      RowAct.DEVICES, ui.devicesErr.length > 0),
  ];
}

/** 安全卡「重置远端」：官方同步云端只读、已删除或未开通时不能重置 */
export function resetRow(ui: SyncUiState): PageRow {
  const o = ui.status.official;
  const writable = ui.saved.kind !== BackendKind.OFFICIAL || o === null || officialWritable(o);
  return writable ? new PageRow(SyncFlow.RESET.title, RESET_DESC, RowAct.RESET) :
    new PageRow(SyncFlow.RESET.title, RESET_READ_ONLY);
}

/** 没配存储时（只用设备互联）单独一张卡放同步密钥条目 */
export function keyStandaloneVisible(ui: SyncUiState): boolean {
  return visible(ui.status.enabled, ui.saved.clip.enabled, ui.status.keyState);
}

// ── 同步内容（主页面内容卡与向导内容步共用） ──

/** 同步内容的一个开关 */
export class ContentRow {
  readonly key: string;
  readonly title: string;
  readonly summary: string;
  readonly checked: boolean;

  constructor(key: string, title: string, summary: string, checked: boolean) {
    this.key = key;
    this.title = title;
    this.summary = summary;
    this.checked = checked;
  }
}

export function contentRows(c: SyncContent, sizes: LocalSizes): ContentRow[] {
  return [
    new ContentRow('learned', '学习数据', '临时词、选词计数、联想历史', c.learned),
    new ContentRow('completion', '补全历史', '邮箱后缀、网址、快捷输入历史', c.completion),
    new ContentRow('stats', '打字统计', '本机统计上传、其他设备统计下载', c.stats),
    new ContentRow('schemas', '方案', resourceDesc(SCHEMAS_DESC, sizes.schemas), c.schemas),
    new ContentRow('themes', '皮肤', resourceDesc(THEMES_DESC, sizes.themes), c.themes),
  ];
}

/** 拨动某一项后的内容 */
export function withContent(c: SyncContent, key: string, on: boolean): SyncContent {
  switch (key) {
    case 'learned':
      return c.copy({ learned: on });
    case 'completion':
      return c.copy({ completion: on });
    case 'stats':
      return c.copy({ stats: on });
    case 'schemas':
      return c.copy({ schemas: on });
    case 'themes':
      return c.copy({ themes: on });
    default:
      return c;
  }
}

/** 主页面内容卡底部要不要写 RESOURCE_OFF_HINT */
export function resourceOff(c: SyncContent): boolean {
  return !c.schemas || !c.themes;
}

// ── 向导 ──

/** 存储表单的一个输入框 */
export class StorageField {
  readonly key: string;
  readonly label: string;
  readonly value: string;
  readonly secret: boolean;
  /** 紧跟在这一框下面的警示；空 = 没有 */
  readonly warn: string;

  constructor(key: string, label: string, value: string, secret: boolean = false, warn: string = '') {
    this.key = key;
    this.label = label;
    this.value = value;
    this.secret = secret;
    this.warn = warn;
  }
}

/** 第 1 步的输入框（WebDAV 或 S3；官方同步没有）。改了已保存的存储位置又没填密码时，密码框下就地提示 */
export function storageFields(ui: SyncUiState): StorageField[] {
  const f = ui.edit;
  if (f.kind === BackendKind.OFFICIAL) {
    return [];
  }
  const hint = backendLocationChanged(ui.saved, f) ? RELOCATED_PLACEHOLDER :
    secretPlaceholder(ui.status.hasSecret, !ui.saved.backendBlank);
  const warn = relocatedWithoutSecret(ui.saved, f, ui.secret) ? RELOCATED_HINT : '';
  if (f.kind === BackendKind.S3) {
    return [
      new StorageField('s3Endpoint', 'Endpoint（如 https://s3.example.com）', f.s3Endpoint),
      new StorageField('s3Bucket', 'Bucket', f.s3Bucket),
      new StorageField('s3Region', 'Region（如 auto，可留空）', f.s3Region),
      new StorageField('s3AccessKeyId', 'Access Key ID', f.s3AccessKeyId),
      new StorageField('secret', 'Secret（' + hint + '）', ui.secret, true, warn),
      new StorageField('s3Prefix', '路径前缀（可留空）', f.s3Prefix),
    ];
  }
  return [
    new StorageField('wdUrl', 'WebDAV 地址（如 https://dav.example.com/dav/）', f.wdUrl),
    new StorageField('wdUser', '用户名', f.wdUser),
    new StorageField('secret', '密码（' + hint + '）', ui.secret, true, warn),
  ];
}

export function editStorageField(ui: SyncUiState, key: string, v: string): void {
  switch (key) {
    case 'secret':
      ui.editSecret(v);
      break;
    case 's3Endpoint':
      ui.editStorage(ui.edit.copy({ s3Endpoint: v }));
      break;
    case 's3Bucket':
      ui.editStorage(ui.edit.copy({ s3Bucket: v }));
      break;
    case 's3Region':
      ui.editStorage(ui.edit.copy({ s3Region: v }));
      break;
    case 's3AccessKeyId':
      ui.editStorage(ui.edit.copy({ s3AccessKeyId: v }));
      break;
    case 's3Prefix':
      ui.editStorage(ui.edit.copy({ s3Prefix: v }));
      break;
    case 'wdUrl':
      ui.editStorage(ui.edit.copy({ wdUrl: v }));
      break;
    case 'wdUser':
      ui.editStorage(ui.edit.copy({ wdUser: v }));
      break;
    default:
      break;
  }
}

/** 测试连接步的正文 */
export enum TestBody {
  /** 测试中：正文留空，进度在按钮栏上方 */
  BUSY,
  /** 通过：显示 wizTestText */
  OK,
  /** 失败：显示 WIZ_TEST_FAILED；wizCanRetry 时给「重新测试」 */
  FAILED,
}

export function testBody(ui: SyncUiState): TestBody {
  if (ui.busy) {
    return TestBody.BUSY;
  }
  return ui.wizTestOk ? TestBody.OK : TestBody.FAILED;
}

/** 同步密钥步的正文 */
export enum KeyBody {
  /** 远端已有同步库：粘贴密钥的明文框 */
  JOIN,
  /** 同上，密钥由配置文本预填：默认遮住的框 */
  JOIN_PREFILLED,
  /** 刚生成的密钥：遮罩显示、复制、勾「我已保存」 */
  NEW_KEY,
  /** 建库，密钥由配置文本预填：WIZ_LINK_KEY_NOTE 加默认遮住的框 */
  CREATE_PREFILLED,
  /** 建库：「使用已有密钥」开关，开着时给明文框 */
  CREATE,
}

export function keyBody(ui: SyncUiState): KeyBody {
  if (ui.wizRemoteInit) {
    return ui.wizFromLink ? KeyBody.JOIN_PREFILLED : KeyBody.JOIN;
  }
  if (ui.newKey.length > 0) {
    return KeyBody.NEW_KEY;
  }
  return ui.wizFromLink ? KeyBody.CREATE_PREFILLED : KeyBody.CREATE;
}

/** 登录步 */
export class LoginView {
  /** 一句说明；空 = 不显示 */
  readonly hint: string;
  /** 「重新打开授权页」「改用验证码登录」两行是否出现 */
  readonly browserRows: boolean;
  readonly canReopen: boolean;
  readonly canUseCode: boolean;
  /** 验证码与输入页网址（带复制按钮）；空 = 不显示 */
  readonly code: string;
  readonly uri: string;
  /** 「重试」是否出现 */
  readonly retry: boolean;
  readonly canRetry: boolean;

  constructor(hint: string, browserRows: boolean, code: string, uri: string, ui: SyncUiState) {
    this.hint = hint;
    this.browserRows = browserRows;
    this.canReopen = ui.loginUrl.length > 0;
    this.canUseCode = !ui.busy;
    this.code = code;
    this.uri = uri;
    this.retry = ui.loginPhase === LoginPhase.FAILED;
    this.canRetry = !ui.busy;
  }
}

/** 登录步的正文；错误与补充说明另看 loginErr / loginHint */
export function loginView(ui: SyncUiState): LoginView {
  const device = ui.loginMethod === 'device';
  switch (ui.loginPhase) {
    case LoginPhase.STARTING:
      return new LoginView(device ? '正在获取验证码…' : '正在打开授权页…', false, '', '', ui);
    case LoginPhase.WAITING:
      if (!device) {
        return new LoginView(LOGIN_BROWSER_HINT, true, '', '', ui);
      }
      return ui.loginCode.length === 0 ? new LoginView('正在获取验证码…', false, '', '', ui) :
        new LoginView(LOGIN_DEVICE_HINT, false, ui.loginCode, ui.loginUri, ui);
    case LoginPhase.BINDING:
      return new LoginView('登录成功，正在连接…', false, '', '', ui);
    default:
      return new LoginView('', false, '', '', ui);
  }
}

// ── 本机身份（向导第 4 步与确认身份共用） ──

/** 身份的一个选项；subs 是选中后展开的子列表（空 = 没有） */
export class IdentityRow {
  readonly mode: number;
  readonly title: string;
  readonly summary: string;
  readonly selected: boolean;
  readonly subs: string[];
  readonly subPick: number;

  constructor(mode: number, title: string, summary: string, selected: boolean, subs: string[] = [],
    subPick: number = 0) {
    this.mode = mode;
    this.title = title;
    this.summary = summary;
    this.selected = selected;
    this.subs = subs;
    this.subPick = subPick;
  }
}

function labels(items: SyncPair<string, string>[]): string[] {
  return items.map((p: SyncPair<string, string>): string => p.second);
}

/** 选项（idLoaded 后才有）；没读到名册时显示 idErr 与「重新读取」 */
export function identityRows(ui: SyncUiState): IdentityRow[] {
  const v = ui.idView;
  const m = ui.idMode;
  if (!ui.idLoaded) {
    return [];
  }
  if (v.mine.length > 0) {
    return [
      new IdentityRow(0, v.mine, ID_MINE_DESC, m === 0),
      new IdentityRow(1, '作为新设备', idNewDeviceDesc(v.myId), m === 1),
    ];
  }
  const rows: IdentityRow[] = [];
  if (v.devices.length > 0) {
    rows.push(new IdentityRow(0, '恢复为已有设备', ID_RESTORE_DESC, m === 0, m === 0 ? labels(v.devices) : [],
      ui.idDevPick));
  }
  if (v.groups.length > 0) {
    rows.push(new IdentityRow(1, '加入已有组', ID_JOIN_DESC, m === 1, m === 1 ? labels(v.groups) : [], ui.idGroupPick));
  }
  rows.push(new IdentityRow(2, '新建独立组', ID_NEW_GROUP_DESC, m === 2));
  return rows;
}

/** 选了某个选项下的第 i 个子项 */
export function pickIdentitySub(ui: SyncUiState, mode: number, i: number): void {
  if (mode === 0) {
    ui.idDevPick = i;
  } else {
    ui.idGroupPick = i;
  }
}

// ── 设备列表与同步组 ──

export class DeviceRow {
  readonly id: string;
  readonly title: string;
  readonly summary: string;
  /** 行尾给「移除」（点按调 askRemoveDevice） */
  readonly removable: boolean;

  constructor(id: string, title: string, summary: string, removable: boolean) {
    this.id = id;
    this.title = title;
    this.summary = summary;
    this.removable = removable;
  }
}

/** 设备列表页的一组；首组标题旁放「刷新」 */
export class DeviceGroupRows {
  readonly title: string;
  readonly rows: DeviceRow[];

  constructor(title: string, rows: DeviceRow[]) {
    this.title = title;
    this.rows = rows;
  }
}

/** 按组列出；名册没到时为空（没有 devicesErr 时显示「读取中…」） */
export function deviceGroups(ui: SyncUiState): DeviceGroupRows[] {
  const today: LocalDate = ui.devicesToday();
  return groupDevices(ui.devices, ui.status.group).map((g: SyncGroup): DeviceGroupRows =>
    new DeviceGroupRows(g.name + ' · ' + g.devices.length + ' 台', g.devices.map((d: SyncDevice): DeviceRow =>
      // 本机看 is_self；与本机同号的他机（未确认身份时）也不可移除
      new DeviceRow(d.id, !d.removable && d.isSelf ? d.title + '（本机）' : d.title, d.detail(today), d.removable))));
}

/** 设备列表页末尾清除已移除设备数据的行；没有要清的为 null */
export function purgeRow(ui: SyncUiState): PageRow | null {
  const t = purgeSummary(ui.status.removedWithData);
  return t.length > 0 ? new PageRow(t, '清除它们留在存储里的数据', RowAct.PURGE) : null;
}

/** 同步组页「加入其他组」的说明；canJoinGroup 为假时那一行不可点 */
export function canJoinGroup(ui: SyncUiState): boolean {
  return joinableGroups(ui.status.group, ui.devices).length > 0;
}

export function joinGroupSummary(ui: SyncUiState): string {
  return joinableSummary(joinableGroups(ui.status.group, ui.devices).length);
}

/** 加入其他组页的一行（点按调 openJoin） */
export class JoinGroupRow {
  readonly id: string;
  readonly name: string;
  readonly summary: string;

  constructor(id: string, name: string, summary: string) {
    this.id = id;
    this.name = name;
    this.summary = summary;
  }
}

export function joinGroupRows(ui: SyncUiState): JoinGroupRow[] {
  return joinableGroups(ui.status.group, ui.devices).map((g: SyncGroup): JoinGroupRow =>
    new JoinGroupRow(g.id, g.name, g.devices.length + ' 台 · ' +
      g.devices.map((d: SyncDevice): string => d.title).join('、')));
}

// ── 重置远端、空间占用 ──

/** 重置页确认词输入框的标签 */
export const RESET_TYPED_LABEL: string = '请输入「' + RESET_CONFIRM_WORD + '」以确认';

/** 重置页指定密钥框下的一行：不合法给原因（error 为真），填了合法的给用法，留空没有 */
export function resetKeyNote(ui: SyncUiState): SyncPair<string, boolean> {
  const c: KeyCheck = resetKeyCheck(ui.resetKey);
  if (c instanceof CheckBad) {
    return pair<string, boolean>((c as CheckBad).reason, true);
  }
  return pair<string, boolean>(ui.resetKey.trim().length > 0 ? RESET_KEY_HINT : '', false);
}

/** 空间占用页的一行；inline 为真时值放在行右侧，否则放副标题 */
export class UsageDetailRow {
  readonly label: string;
  readonly value: string;
  readonly inline: boolean;

  constructor(label: string, value: string) {
    this.label = label;
    this.value = value;
    this.inline = usageValueInline(value);
  }
}

/** 空间占用页的各行；没统计过为空（显示「未统计」） */
export function usageDetailRows(ui: SyncUiState): UsageDetailRow[] {
  const u = ui.status.usage;
  if (u === null) {
    return [];
  }
  const o = ui.saved.kind === BackendKind.OFFICIAL ? ui.status.official : null;
  const rows: SyncPair<string, string>[] = o !== null ? officialUsageRows(o) : usageRows(u, ui.devices);
  return rows.map((r: SyncPair<string, string>): UsageDetailRow => new UsageDetailRow(r.first, r.second));
}

// ── 设备配对 ──

/** 附近的设备一行：名册里有名字时副标题写设备号 */
export function nearbySummary(ui: SyncUiState, dev: string): string {
  return ui.clip.title(dev) === dev ? '' : '设备号 ' + dev;
}

/** 添加设备页码框里的两行：分组显示的配对码、剩余时间（生成中时是「正在生成配对码…」） */
export function hostCodeText(c: ClipUiState): string {
  return spaced(c.hostCode);
}

export function hostLeftText(c: ClipUiState): string {
  const left = c.hostLeft;
  return left.includes(':') ? '剩余 ' + left : left;
}

// ── 界面上的固定标签 ──

/** 状态卡总开关「数据同步」的说明 */
export const MASTER_DESC = '关闭后暂停同步，配置都保留';
/** S3 的寻址方式开关（写 edit.s3PathStyle） */
export const PATH_STYLE_TITLE = 'Path-style 寻址';
export const PATH_STYLE_DESC = 'MinIO 等自建服务通常要开';
/** 名册读不到时设备列表页的一行，说明为 devicesErr */
export const DEVICES_FAILED = '读取设备列表失败';
/** 身份步读名册时 */
export const IDENTITY_LOADING = '正在读取设备列表…';
/** 密钥遮罩旁的眼睛按钮（无障碍文本） */
export const KEY_SHOW = '显示同步密钥';
export const KEY_HIDE = '隐藏同步密钥';
/** 输码框的说明；标题为「加入「设备名」」 */
export const JOIN_CODE_HINT = '输入对方显示的 6 位数字';
/** 加入其他组对话框：标题为「加入「组名」」，下面选以哪边为准 */
export const JOIN_SIDE_LABEL = '以哪边的设置为准';

export function joinTitle(name: string): string {
  return '加入「' + name + '」';
}

export function intervalText(ui: SyncUiState): string {
  return ui.saved.intervalMin + ' 分钟';
}
