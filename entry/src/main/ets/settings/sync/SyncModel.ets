// 「同步与互联」页的纯逻辑（可测）：状态快照、存储表单、命令步骤序列、设备与分组、身份选项、文案。
// 移植自安卓 settings/SyncModel.kt；界面（同步页）只管画与调用。照桌面设置端
// `wind-setting/src/pages/sync/model.rs`、`wizard.rs` 翻译，JSON 形状同桌面
// `sync.getSettings` / `sync.status` / `sync.command`。
//
// 与桌面的差别只有两处：设备类别固定为手机（核心只把 `android` 平台算作手机），
// 「立即同步」走 `command('sync_now')` 而不是 core 的 `sync.now`。
//
// 与安卓版的组织差别：Kotlin 的 `object SyncModel` 在这里是模块级导出（常量与函数同名），
// data class 用「可写字段 + copy(init)」代替命名参数；sealed 类用带 kind 的类族。
// 留给界面层 / 平台层的部分：本机用户目录各类资源体量的遍历（只给 [localSizes] 的纯求和，
// 遍历由调用方实现 [DirSizeReader]）、调用同步句柄（见 [SyncBackend]）、浏览器 / 剪贴板。
//
// 本文件顶部的核心错误原文副本（LINK_ERR_* 等）由 rust/wind-harmony/tests/sync_link_consts.rs
// 对照核心常量整串比对：改动它们要写成 `export const NAME = '…'`，不要加类型标注或拼接。

import {
  asJsonObject, itemString, JsonObject, jsonArray, jsonBool, jsonCopy, jsonInt, jsonIntOrNull, jsonIsNull, jsonObject,
  jsonString, jsonWithout, parseJsonObject,
} from '../../common/Json';
import { CheckBad, CheckOk, createKeyArgs, precheck, resetKeyCheck } from './SyncKeyModel';
import { formatDate, formatDateTime, formatHm, LocalDate, SyncZone, zonedParts } from './SyncTime';

// ───────────────────────────── 通用小件 ─────────────────────────────

/** Kotlin 的 Pair：键值对 */
export class SyncPair<A, B> {
  first: A;
  second: B;

  constructor(first: A, second: B) {
    this.first = first;
    this.second = second;
  }
}

export function pair<A, B>(first: A, second: B): SyncPair<A, B> {
  return new SyncPair<A, B>(first, second);
}

function pickOr<T>(v: T | undefined, fallback: T): T {
  return v !== undefined ? v : fallback;
}

function emptyObj(): JsonObject {
  return {};
}

/** 调用同步句柄的抽象：对应绑定层 `WindSync`（均为 JSON 文本进出）。测试用假实现，界面层接真句柄 */
export interface SyncBackend {
  getSettings(): string;
  setSettings(json: string): string;
  status(): string;
  /** 阻塞至有回执，必须放到后台线程；回执可能含密钥，不要记日志 */
  command(op: string, argsJson: string): string;
  syncIfDue(minIntervalSecs: number): boolean;
  shutdown(): void;
}

// ───────────────────────────── 文案与核心常量 ─────────────────────────────

/** 大批量删除护栏的标记（runner.rs 的 MASS_MARK） */
const MASS_MARK = '为防误删已暂停';

/** 文件正在被编辑、本轮暂缓的标记 */
const EDITING_MARK = '正在被编辑，本轮暂不同步';

/** 撞号错误里的标记（wind-sync 的 error.rs） */
const DUPLICATE_MARK = '相同设备号';

/** 同步线程正忙时对命令的回绝（runner.rs 的 BUSY_MSG） */
const BUSY_MSG = '正在同步，请稍后再试';

/** 导入配置文本进行中，核心拒绝改配置的回绝（wind_sync_ipc::LINK_IMPORT_BUSY，整串比对；对照测试见 sync_link_consts.rs） */
export const LINK_IMPORT_BUSY = '正在导入配置文本，请稍后';

/** 清除同步配置进行中，核心拒绝其他命令的回绝（wind_sync_ipc::CLEAR_BUSY，整串比对） */
export const CLEAR_BUSY = '正在清除同步配置，请稍后';

/** 官方同步还没取到账号状态时「已用空间」的值 */
export const OFFICIAL_USAGE_NONE = '暂无';

/** 登录失效（wind_sync_ipc::RELOGIN，整串比对） */
export const RELOGIN = '登录已失效，请重新登录';

/** 导入官方账号的配置文本、本机却没登录（wind_sync_ipc::LINK_NEED_LOGIN） */
export const LINK_NEED_LOGIN = '请先登录配置文本里的清风账号';

/** 登录到的账号与配置文本、已保存的账号不是同一个（wind_sync_ipc::LINK_ERR_OTHER_ACCOUNT） */
export const LINK_ERR_OTHER_ACCOUNT = '配置文本属于另一个账号';

/** 存储卡：登录失效时的一行（整行进登录） */
export const ROW_RELOGIN = '重新登录';
export const RELOGIN_DESC = '登录已失效或尚未登录，登录后继续同步';

/** 存储卡里进向导、开账号中心的两行 */
export const ROW_RECONFIGURE = '重新配置';
export const RECONFIGURE_DESC = '更换同步存储或账号';
export const ROW_ACCOUNT_CENTER = '账号中心';
export const ACCOUNT_CENTER_DESC = '管理清风账号与套餐';

/** 云端只读时「重置远端」不可用的说明 */
export const RESET_READ_ONLY = '云端数据只读，暂不能重置远端';

/** 登录步：等授权时的提示 */
export const LOGIN_BROWSER_HINT = '已在浏览器打开授权页，完成后回到这里';

/** 登录步：验证码方式的提示 */
export const LOGIN_DEVICE_HINT = '在任意设备的浏览器打开下面的网址，输入这个验证码：';

/** 重新配置时登录到了另一个账号：同步只认已保存的账号 */
export const SWITCH_ACCOUNT_HINT = '要换用其他账号，请先在同步页清除同步配置';

/** 同上时导入页的错误（核心常量 + 句号 + 提示） */
export const LINK_SWITCH_ACCOUNT = LINK_ERR_OTHER_ACCOUNT + '。' + SWITCH_ACCOUNT_HINT;

/** 登录状态的截止时间已过却仍在等 */
export const LOGIN_TIMED_OUT = '登录已超时，请重试';

/** 授权回跳地址（wind_sync_ipc::APP_REDIRECT）。安卓特有：自定义 scheme 回跳，鸿蒙端的回跳方式待定 */
export const APP_REDIRECT = 'com.windinput.ime:/oauth/callback';

/** 等待回收量无法确定时的显示 */
export const UNREFERENCED_UNKNOWN = '暂时无法统计';

/** 明细页底部的说明 */
export const USAGE_NOTE = '按加密后的大小统计。旧版本保留 7 天后自动清理。';
export const USAGE_INTRO = '按加密后的大小统计';

export const PURGE_WARN = '清除后其他设备的次数会减去它们的部分，无法恢复';
export const PURGE_INTRO = '这些设备已移除，数据仍留在存储里';
export const PURGE_LINE = '清除后无法恢复';

export const SCHEMAS_DESC = '输入方案';
export const THEMES_DESC = '皮肤';
export const RESOURCE_OFF_HINT = '已关闭的类别不再同步；云端空间要等其他设备也关闭后才释放';

/** 本机体量达到它就在说明里标「较大」（50 MiB） */
export const LARGE_LOCAL_BYTES = 50 * 1048576;

/** 默认同步间隔（分钟），与核心 DEFAULT_INTERVAL_MIN 一致 */
export const DEFAULT_INTERVAL_MIN = 15;

/** 同步间隔上限（分钟），与核心 MAX_INTERVAL_MIN 一致 */
export const MAX_INTERVAL_MIN = 24 * 60;

export const INTERVAL_DESC = '1 到 1440 分钟（24 小时）；本机有改动时会很快同步；学习数据最多每 30 分钟同步一次';

/** 未知存储类型的摘要 */
export const UNKNOWN_BACKEND_TEXT = '未知存储类型（需要更新版本）';

/** 未知存储类型时主页面的说明 */
export const UNKNOWN_BACKEND_HINT = '此版本不认识已保存的存储类型，可升级，或重新配置、清除';

/** 未知存储类型时核心拒绝只改设置的回绝（wind_sync_ipc::BACKEND_UNKNOWN，整串比对、原文显示） */
export const BACKEND_UNKNOWN = '这种存储类型需要更新版本的清风输入法，请升级，或重新配置存储';

/** 向导里改了存储位置时，密码框下的提示 */
export const RELOCATED_HINT = '已更换存储位置，需重新填写密码';

/** 同上时密码框的占位 */
export const RELOCATED_PLACEHOLDER = '新位置的密码';

export const SKIP_CERT_LABEL = '跳过证书验证';
export const SKIP_CERT_ON = '已跳过：无法确认连到的是你的服务器';

/** 勾选「跳过证书验证」后的提示 */
export const SKIP_CERT_WARN = '跳过后无法确认连到的是不是你的服务器，存储密码可能被冒充者截获；同步内容仍在本机加密。只在自建服务用自签名证书时打开。';

/** 核心在建库时远端已有同步库的报错（片段与整句） */
export const REMOTE_TAKEN = '远端已有同步库';
export const REMOTE_TAKEN_MSG = '远端已有同步库，请粘贴同步密钥加入';

/** 核心在加入时远端还没有同步库的报错 */
export const REMOTE_EMPTY = '远端还没有同步库';

/** 核心对密钥不对的报错 */
export const WRONG_KEY = '同步密钥不对';

export const KEY_ACK = '我已保存同步密钥';
export const KEY_PLACEHOLDER = '粘贴同步密钥';
export const RESET_DESC = '清空远端数据并换新同步密钥';
export const RESET_WARN = '这会删除远端存储里全部同步数据（含其他设备上传的内容），以本机当前数据重新上传，并生成新的同步密钥。其他设备需要用新密钥重新加入。此操作不可撤销。';
export const MASS_DELETE_WARN = '这些文件在本机看似被删除。确认后，这些删除会同步到所有设备，其他设备上对应的文件也会被删掉。请确认不是误操作。';
export const REMOVE_DEVICE_WARN = '移除后该设备的同步记录会从存储中删除。若该设备仍在使用，下次同步时会重新出现；要彻底阻止，请重置远端（会生成新的同步密钥）。';
export const INTRO = '在多台设备间同步配置与词库';
export const LINK_IMPORT_DESC = '粘贴其他设备的配置文本';
export const MASS_DELETE_DESC = '确认后这些删除会同步到所有设备';
export const CONFLICT_TITLE = '冲突';
export const CONFLICT_INFO = '两台设备改了同一个文件，另一份已另存为文件名含 .conflict- 的副本。请比对后手动保留需要的一份并删除另一份。';

/** 「重置远端」要照打的文字 */
export const RESET_CONFIRM_WORD = '重置远端';

export const RESET_INTRO = '清空远端数据，以本机数据重建并换新密钥';
export const RESET_CONFIRM_TEXT = '远端的全部同步数据将被删除，不可撤销。';
export const RESET_DONE = '远端已重置，请保存新的同步密钥';

/** 清除超时：核心仍在清除，结果未知（wind_sync_ipc::CLEAR_UNKNOWN，整串比对） */
export const CLEAR_UNKNOWN = '清除仍在进行，结果未知，请稍后刷新同步状态';

export const CLEAR_WHAT = '将清除本机的同步设置、存储密码、同步密钥、设备号与同步状态，恢复到未配置。';
export const CLEAR_KEEP = '本机词库与学习数据、远端存储里的数据都不会动；之后可重新配置或从配置文本导入。';

/** 设备名称上限（字符数，与核心对齐） */
export const DEVICE_NAME_MAX = 64;

/** 设备号长度上限（与核心对齐） */
export const DEVICE_ID_MAX = 24;

/** 组名长度上限（与核心对齐） */
export const GROUP_NAME_MAX = 64;

/**
 * 移动端平台：与核心 runner.rs 的 class_of_platform 一致（本机即移动端）。鸿蒙电脑形态 harmonyos_pc 也在内：
 * 它跑的是手机端 App，设置与皮肤同在 mobile/ 下
 */
const MOBILE_PLATFORMS: string[] = ['android', 'harmonyos', 'harmonyos_pc'];

export const SAME_ID_RESTORE = 'restore';
export const SAME_ID_NEW_DEVICE = 'new_device';

/** 配置文本前缀（核心 `wind_sync::link`）；加口令的在前缀后紧跟 `e1.` */
const LINK_PREFIX = 'windinput-sync#';
const LINK_ENCRYPTED = 'e1.';

/** 口令最短长度（与核心一致；空 = 不加口令） */
export const PASSPHRASE_MIN = 8;

// 核心的错误原文副本（wind_sync_ipc::LINK_ERR_* / LINK_IMPORT_*），整串比对；
// 由 rust/wind-harmony/tests/sync_link_consts.rs 对照核心常量钉住
export const LINK_ERR_BROKEN = '配置文本不完整或已损坏，请重新复制完整内容';
export const LINK_ERR_NEED_PASSPHRASE = '这段配置文本设了口令，请输入口令';
export const LINK_ERR_BAD_PASSPHRASE = '口令不对';
export const LINK_ERR_TOO_NEW = '配置文本来自更新版本的清风输入法，请先升级本机';
export const IMPORT_UNKNOWN = '导入仍在进行，结果未知，请稍后刷新同步状态';

/** 导入已成功但读不回设置（wind_sync_ipc::LINK_IMPORT_ADOPT_FAILED），错误为「常量：原因」，按前缀比对 */
export const LINK_IMPORT_ADOPT_FAILED = '配置已导入，但读取同步设置失败';

export const LINK_WARN = '配置文本含同步密钥（WebDAV、S3 另含存储密码），只在自己的设备间使用；不设口令时不要发给他人或发到公开场合。';
export const LINK_PASS_HINT = '导入口令（至少 8 位，留空则不加密）';
export const LINK_EXPORT_LEAD = '配置文本含存储设置与同步密钥。在其他设备的同步页点「从配置文本导入」，粘贴即可加入。';
export const LINK_IMPORT_LEAD = '粘贴在另一台设备上复制的配置文本；存储与同步密钥会填好，之后照常一步步确认。';
export const LINK_IMPORT_INTRO = '粘贴另一台设备复制的配置文本';
export const LINK_EXPORT_INTRO = '其他设备粘贴后即可加入同步';
export const LINK_WARN_SHORT = '含同步密钥，只在自己的设备间使用';
export const LINK_COPY = '复制配置文本';
export const LINK_TRUST_WARN = '只导入你自己导出的配置文本。导入后本机词库与设置会上传到这个存储。';
export const LINK_REPLACE_WARN = '将替换当前存储与同步密钥；原存储里的冲突副本与其他设备的统计不会清理。';

// 向导页顶 ⓘ 里的长说明与各步的短句
export const WIZ_INFO_FIRST = '按 5 步完成配置：连接存储、测试连接、选择同步内容、设置同步密钥、确认本机身份。';
export const WIZ_INFO_RECONFIGURE =
  '重新走一遍配置，用来修改存储地址、账号密码或换到另一个存储。表单已填入当前存储，密码留空则沿用；点「下一步」即保存存储设置。';
export const WIZ_INFO_TEST = '检查能否连上、存储里有没有同步数据。连不上时点「上一步」检查地址与密码，或稍后重试。';
export const WIZ_INFO_CREATE =
  '同步数据在本机用同步密钥加密后才上传，存储服务看不到内容。生成后本机就是第一台设备，其他设备加入时粘贴这串密钥。';
export const WIZ_INFO_JOIN = '存储里已有同步库。在其他设备的「同步与互联」→「同步密钥」里复制密钥。';
export const WIZ_INFO_IDENTITY = '存储里已有设备。确认之前本机不会同步。';
export const WIZ_TEST_FAILED = '连不上：点「上一步」检查地址与密码';
export const WIZ_LINK_KEY_NOTE = '已按配置文本填好，可修改；清空则随机生成';
export const OFFICIAL_SHORT = '下一步会在浏览器登录清风账号';
export const OWN_KEY_DESC = '不随机生成，粘贴一把已有的';
export const KEY_NEW_TITLE = '新的同步密钥';

// 身份选项的副标题（向导第 4 步与确认身份共用）
export const ID_MINE_DESC = '沿用原设备号与组，以组内设置为准';
export const ID_RESTORE_DESC = '沿用它的设备号与组，以组内设置为准';
export const ID_JOIN_DESC = '以组内设置为准';
export const ID_NEW_GROUP_DESC = '单独成组，保留本机设置';
export const ID_INTRO = '确认之前本机不会同步';
export const ID_INFO = '本机已加入同步，但还没确认身份。选择本机以什么身份加入：沿用原来的设备、加入已有组，或单独成组。';

// 耗时步骤的提示（配合转圈）
export const BUSY_INSPECT = '正在解析配置文本…';
export const BUSY_CONNECT = '正在连接存储…';
export const BUSY_JOIN = '正在加入同步库…';
export const BUSY_CREATE = '正在创建同步库…';
export const BUSY_RESET = '正在清空远端，可能较慢…';
export const BUSY_CONTENT = '正在保存同步内容…';
export const BUSY_IDENTITY = '正在确认本机身份…';

/** 全部提示，供单测核对长度与非空 */
export const BUSY_NOTES: string[] =
  [BUSY_INSPECT, BUSY_CONNECT, BUSY_JOIN, BUSY_CREATE, BUSY_RESET, BUSY_CONTENT, BUSY_IDENTITY];

/**
 * 单张图片上限（MB）：出厂值同核心 `wind_sync_ipc`；手机上封顶 50（桌面可到 200）——整张图在 Rust 与绑定层
 * 各有一份，再大容易 OOM。核心在手机上同样按 50 夹（`CLIP_IMAGE_MOBILE_MAX_MB`）
 */
export const CLIP_IMAGE_DEFAULT_MB = 50;
export const CLIP_IMAGE_MAX_MB = 50;

/** 互传任意文件：自动接收上限与单文件上限（MB），默认值与范围同核心 `auto_accept_mb` / `file_max_mb` */
export const TRANSFER_AUTO_ACCEPT_DEFAULT_MB = 20;
export const TRANSFER_FILE_MAX_DEFAULT_MB = 2048;
export const TRANSFER_MB_MAX = 2048;

const KEY_MASK = '••••••••••••••••••••';

// ───────────────────────────── 字符串小工具 ─────────────────────────────

function substringBefore(s: string, delim: string): string {
  const i = s.indexOf(delim);
  return i < 0 ? s : s.substring(0, i);
}

function substringAfter(s: string, delim: string, missing: string): string {
  const i = s.indexOf(delim);
  return i < 0 ? missing : s.substring(i + delim.length);
}

function substringAfterLast(s: string, ch: string): string {
  const i = s.lastIndexOf(ch);
  return i < 0 ? s : s.substring(i + 1);
}

/** 去掉首尾的某个字符（Kotlin `trim(ch)`） */
function trimChar(s: string, ch: string): string {
  let a = 0;
  let b = s.length;
  while (a < b && s.charAt(a) === ch) {
    a++;
  }
  while (b > a && s.charAt(b - 1) === ch) {
    b--;
  }
  return s.substring(a, b);
}

function trimEndChar(s: string, ch: string): string {
  let b = s.length;
  while (b > 0 && s.charAt(b - 1) === ch) {
    b--;
  }
  return s.substring(0, b);
}

function isBlank(s: string): boolean {
  return s.trim().length === 0;
}

/** 按码点数（Java `codePointCount`）：成对代理项算一个，落单的各算一个 */
function codePointCount(s: string): number {
  let n = 0;
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length) {
      const d = s.charCodeAt(i + 1);
      if (d >= 0xDC00 && d <= 0xDFFF) {
        i++;
      }
    }
    n++;
  }
  return n;
}

// ───────────────────────────── 状态 ─────────────────────────────

/** 阶段的中文说明；不认识的原样带出 */
export function phaseText(phase: string): string {
  switch (phase) {
    case 'not_installed':
      return '未安装同步组件';
    case 'disabled':
      return '未启用';
    case 'not_configured':
      return '未配置存储后端';
    case 'starting':
      return '启动中…';
    case 'needs_setup':
      return '需要生成或粘贴同步密钥';
    case 'idle':
      return '空闲，已是最新';
    case 'syncing':
      return '同步中…';
    case 'resetting':
      return '正在清空远端…';
    case 'creating':
      return '正在创建同步库…';
    case 'checking':
      return '正在连接并核对…';
    case 'error':
      return '出错';
    case 'halted':
      return '已停止，需要处理';
    case '':
      return '状态未知';
    default:
      return '状态：' + phase;
  }
}

export enum ErrorKind { NONE, DANGER, NOTICE, MASS_DELETE, UPDATE }

export function classifyError(phase: string, err: string, updateNotice: string = ''): ErrorKind {
  if (updateNotice.length > 0) {
    return ErrorKind.UPDATE;
  }
  if (err.length === 0) {
    return ErrorKind.NONE;
  }
  if (phase === 'halted' && err.includes(MASS_MARK)) {
    return ErrorKind.MASS_DELETE;
  }
  if (phase === 'error' && err.includes(EDITING_MARK)) {
    return ErrorKind.NOTICE;
  }
  return ErrorKind.DANGER;
}

/** 命令失败的文案与是否只是提示（「正在同步，请稍后再试」不算故障） */
export function failureText(label: string, e: string): SyncPair<string, boolean> {
  const t = e.trim();
  if (e.includes(BUSY_MSG) || t === LINK_IMPORT_BUSY || t === CLEAR_BUSY) {
    return pair(t, true);
  }
  if (t === BACKEND_UNKNOWN) {
    return pair(t, false);
  }
  return pair(label + '失败：' + e, false);
}

// ───────────────────────────── 空间占用 ─────────────────────────────

/** 存储服务口径：WebDAV 只有此目录已用与剩余，总容量只有官方服务给 */
export class ProviderUsage {
  used: number;
  available: number | null;
  quota: number | null;

  constructor(used: number = 0, available: number | null = null, quota: number | null = null) {
    this.used = used;
    this.available = available;
    this.quota = quota;
  }
}

export class DeviceUsage {
  id: string;
  learned: number;
  stats: number;

  constructor(id: string, learned: number = 0, stats: number = 0) {
    this.id = id;
    this.learned = learned;
    this.stats = stats;
  }
}

/** 远端各资源类别（方案、主题、扩展）占的字节数 */
export class ResourceUsage {
  schemas: number;
  themes: number;
  extensions: number;

  constructor(schemas: number = 0, themes: number = 0, extensions: number = 0) {
    this.schemas = schemas;
    this.themes = themes;
    this.extensions = extensions;
  }
}

export interface UsageInit {
  computedAt?: number;
  total?: number;
  blobs?: number;
  blobsUnreferenced?: number | null;
  devices?: DeviceUsage[];
  other?: number;
  resources?: ResourceUsage | null;
  provider?: ProviderUsage | null;
}

/** 远端空间占用（核心 `status.usage`），单位字节 */
export class SyncUsage {
  computedAt: number = 0;
  total: number = 0;
  /** 文件数据：各设备共用、按内容去重 */
  blobs: number = 0;
  /** 其中等待回收的旧版本；有设备清单解不开时无法确定（null） */
  blobsUnreferenced: number | null = null;
  devices: DeviceUsage[] = [];
  /** 设备清单等小项 */
  other: number = 0;
  /** 文件数据里仅由某资源类别引用的部分；远端清单解不开时为 null */
  resources: ResourceUsage | null = null;
  provider: ProviderUsage | null = null;

  constructor(init: UsageInit = {}, base: SyncUsage | null = null) {
    this.computedAt = pickOr<number>(init.computedAt, base !== null ? base.computedAt : 0);
    this.total = pickOr<number>(init.total, base !== null ? base.total : 0);
    this.blobs = pickOr<number>(init.blobs, base !== null ? base.blobs : 0);
    this.blobsUnreferenced = pickOr<number | null>(init.blobsUnreferenced, base !== null ? base.blobsUnreferenced : null);
    this.devices = pickOr<DeviceUsage[]>(init.devices, base !== null ? base.devices : []);
    this.other = pickOr<number>(init.other, base !== null ? base.other : 0);
    this.resources = pickOr<ResourceUsage | null>(init.resources, base !== null ? base.resources : null);
    this.provider = pickOr<ProviderUsage | null>(init.provider, base !== null ? base.provider : null);
  }

  copy(init: UsageInit = {}): SyncUsage {
    return new SyncUsage(init, this);
  }

  /** 存储服务的剩余空间；没有总容量也没有剩余为 null */
  get providerFree(): number | null {
    const p = this.provider;
    if (p === null) {
      return null;
    }
    if (p.available !== null) {
      return p.available;
    }
    return p.quota !== null ? Math.max(p.quota - p.used, 0) : null;
  }
}

export interface OfficialInit {
  account?: string;
  used?: number;
  quota?: number;
  state?: string;
  expiresAt?: number | null;
  purgeAt?: number | null;
  manageUrl?: string;
}

/** 官方同步的账号状态，时间为 Unix 秒；state 为 `active` / `read_only` / `purged` / `none` */
export class SyncOfficial {
  account: string = '';
  used: number = 0;
  quota: number = 0;
  state: string = '';
  expiresAt: number | null = null;
  purgeAt: number | null = null;
  manageUrl: string = '';

  constructor(init: OfficialInit = {}, base: SyncOfficial | null = null) {
    this.account = pickOr<string>(init.account, base !== null ? base.account : '');
    this.used = pickOr<number>(init.used, base !== null ? base.used : 0);
    this.quota = pickOr<number>(init.quota, base !== null ? base.quota : 0);
    this.state = pickOr<string>(init.state, base !== null ? base.state : '');
    this.expiresAt = pickOr<number | null>(init.expiresAt, base !== null ? base.expiresAt : null);
    this.purgeAt = pickOr<number | null>(init.purgeAt, base !== null ? base.purgeAt : null);
    this.manageUrl = pickOr<string>(init.manageUrl, base !== null ? base.manageUrl : '');
  }

  copy(init: OfficialInit = {}): SyncOfficial {
    return new SyncOfficial(init, this);
  }
}

export interface LoginInit {
  id?: number;
  state?: string;
  method?: string;
  url?: string;
  userCode?: string;
  verificationUri?: string;
  expiresAt?: number;
  accountId?: string;
  account?: string;
  error?: string;
}

/**
 * 登录进度；id 与 `login_start` 回执的 `id` 相同，state 为 `waiting` / `ok` / `error`，
 * method 为 `browser` / `device` / `app`，expiresAt 为截止时间（Unix 秒，0 = 未知）
 */
export class SyncLogin {
  id: number = 0;
  state: string = '';
  method: string = '';
  url: string = '';
  userCode: string = '';
  verificationUri: string = '';
  expiresAt: number = 0;
  accountId: string = '';
  account: string = '';
  error: string = '';

  constructor(init: LoginInit = {}, base: SyncLogin | null = null) {
    this.id = pickOr<number>(init.id, base !== null ? base.id : 0);
    this.state = pickOr<string>(init.state, base !== null ? base.state : '');
    this.method = pickOr<string>(init.method, base !== null ? base.method : '');
    this.url = pickOr<string>(init.url, base !== null ? base.url : '');
    this.userCode = pickOr<string>(init.userCode, base !== null ? base.userCode : '');
    this.verificationUri = pickOr<string>(init.verificationUri, base !== null ? base.verificationUri : '');
    this.expiresAt = pickOr<number>(init.expiresAt, base !== null ? base.expiresAt : 0);
    this.accountId = pickOr<string>(init.accountId, base !== null ? base.accountId : '');
    this.account = pickOr<string>(init.account, base !== null ? base.account : '');
    this.error = pickOr<string>(init.error, base !== null ? base.error : '');
  }

  copy(init: LoginInit = {}): SyncLogin {
    return new SyncLogin(init, this);
  }
}

/** 本机所处的互通圈状态（核心 `key_state`） */
export enum KeyState {
  /** 还没有同步密钥 */
  NONE,
  /** A：本机生成、从没给过别的设备 */
  FREE,
  /** B：密钥已与别的设备共用，文件同步没开 */
  CIRCLE,
  /** C：文件同步开着，密钥属于同步库，不能被配对换掉 */
  LOCKED,
}

export const KEY_STATES: KeyState[] = [KeyState.NONE, KeyState.FREE, KeyState.CIRCLE, KeyState.LOCKED];

/**
 * raw 为空而 hasKey 为真：原生库是加入 key_state 之前的旧版，按「在圈里」处理——
 * 加入前宁可多确认一次，也不悄悄换掉可能已共用的密钥
 */
export function keyStateOf(raw: string, hasKey: boolean): KeyState {
  switch (raw) {
    case 'free':
      return KeyState.FREE;
    case 'circle':
      return KeyState.CIRCLE;
    case 'locked':
      return KeyState.LOCKED;
    case '':
      return hasKey ? KeyState.CIRCLE : KeyState.NONE;
    default:
      return KeyState.NONE;
  }
}

export interface StatusInit {
  installed?: boolean;
  enabled?: boolean;
  phase?: string;
  lastOk?: number | null;
  lastError?: string;
  updateNotice?: string;
  pending?: number;
  conflicts?: number;
  hasSecret?: boolean;
  joined?: boolean;
  hasKey?: boolean;
  keyState?: KeyState;
  circle?: string;
  device?: string;
  deviceName?: string;
  group?: string;
  groupName?: string;
  needsIdentity?: boolean;
  sameIdDefault?: string;
  removedWithData?: string[];
  usage?: SyncUsage | null;
  usageBusy?: boolean;
  usageError?: string | null;
  official?: SyncOfficial | null;
  login?: SyncLogin | null;
}

export class SyncStatus {
  installed: boolean = true;
  enabled: boolean = false;
  phase: string = '';
  lastOk: number | null = null;
  lastError: string = '';
  /** 非空 = 需要更新清风输入法才能继续（远端同步库格式级别高于本机），内容即提示原文 */
  updateNotice: string = '';
  pending: number = 0;
  conflicts: number = 0;
  hasSecret: boolean = false;
  /** 本机已加入同步库（持有同步密钥） */
  joined: boolean = false;
  /** 本机持有同步密钥（含只开剪贴板时本地生成、配对得来的）；joined 还要求在存储上核对过 */
  hasKey: boolean = false;
  /** 互通圈状态：决定「加入设备」可不可用、要不要先确认 */
  keyState: KeyState = KeyState.NONE;
  /** 互通圈号（6 位 hex，由密钥单向派生）；没有密钥为空 */
  circle: string = '';
  device: string = '';
  /** 本机在名册里的显示名（设置里的名称，没填时为核心取的默认名）；从没跑过同步时为空 */
  deviceName: string = '';
  group: string = '';
  groupName: string = '';
  /** 加入远端后还没确认本机身份：确认前核心不同步 */
  needsIdentity: boolean = false;
  /** 名册里有与本机同号的设备时身份页的默认项：`restore` 或 `new_device`（同型号手机撞号） */
  sameIdDefault: string = SAME_ID_NEW_DEVICE;
  /** 已移除（不在名册里）但远端仍有学习数据的设备号 */
  removedWithData: string[] = [];
  /** 远端空间占用的缓存；从未统计过为 null */
  usage: SyncUsage | null = null;
  usageBusy: boolean = false;
  /** 上次统计失败的原因 */
  usageError: string | null = null;
  /** 官方同步的账号状态；存储不是官方同步或还没取到时为 null */
  official: SyncOfficial | null = null;
  /** 进行中或刚结束的登录 */
  login: SyncLogin | null = null;

  constructor(init: StatusInit = {}, base: SyncStatus | null = null) {
    this.installed = pickOr<boolean>(init.installed, base !== null ? base.installed : true);
    this.enabled = pickOr<boolean>(init.enabled, base !== null ? base.enabled : false);
    this.phase = pickOr<string>(init.phase, base !== null ? base.phase : '');
    this.lastOk = pickOr<number | null>(init.lastOk, base !== null ? base.lastOk : null);
    this.lastError = pickOr<string>(init.lastError, base !== null ? base.lastError : '');
    this.updateNotice = pickOr<string>(init.updateNotice, base !== null ? base.updateNotice : '');
    this.pending = pickOr<number>(init.pending, base !== null ? base.pending : 0);
    this.conflicts = pickOr<number>(init.conflicts, base !== null ? base.conflicts : 0);
    this.hasSecret = pickOr<boolean>(init.hasSecret, base !== null ? base.hasSecret : false);
    this.joined = pickOr<boolean>(init.joined, base !== null ? base.joined : false);
    this.hasKey = pickOr<boolean>(init.hasKey, base !== null ? base.hasKey : false);
    this.keyState = pickOr<KeyState>(init.keyState, base !== null ? base.keyState : KeyState.NONE);
    this.circle = pickOr<string>(init.circle, base !== null ? base.circle : '');
    this.device = pickOr<string>(init.device, base !== null ? base.device : '');
    this.deviceName = pickOr<string>(init.deviceName, base !== null ? base.deviceName : '');
    this.group = pickOr<string>(init.group, base !== null ? base.group : '');
    this.groupName = pickOr<string>(init.groupName, base !== null ? base.groupName : '');
    this.needsIdentity = pickOr<boolean>(init.needsIdentity, base !== null ? base.needsIdentity : false);
    this.sameIdDefault = pickOr<string>(init.sameIdDefault, base !== null ? base.sameIdDefault : SAME_ID_NEW_DEVICE);
    this.removedWithData = pickOr<string[]>(init.removedWithData, base !== null ? base.removedWithData : []);
    this.usage = pickOr<SyncUsage | null>(init.usage, base !== null ? base.usage : null);
    this.usageBusy = pickOr<boolean>(init.usageBusy, base !== null ? base.usageBusy : false);
    this.usageError = pickOr<string | null>(init.usageError, base !== null ? base.usageError : null);
    this.official = pickOr<SyncOfficial | null>(init.official, base !== null ? base.official : null);
    this.login = pickOr<SyncLogin | null>(init.login, base !== null ? base.login : null);
  }

  copy(init: StatusInit = {}): SyncStatus {
    return new SyncStatus(init, this);
  }

  get errorKind(): ErrorKind {
    return classifyError(this.phase, this.lastError, this.updateNotice);
  }

  /** 已加入同步库：显示全部区块，否则只有介绍与「开始配置…」。总开关关了仍算已配置 */
  get configured(): boolean {
    return this.installed && this.joined;
  }

  /** 撞号：另一台设备在用本机的设备号 */
  get duplicateDevice(): boolean {
    return this.lastError.includes(DUPLICATE_MARK);
  }
}

function parseUsage(o: JsonObject): SyncUsage {
  const devs: DeviceUsage[] = [];
  const arr = jsonArray(o, 'devices');
  if (arr !== null) {
    for (let i = 0; i < arr.length; i++) {
      const d = asJsonObject(arr[i]);
      if (d === null) {
        continue;
      }
      const id = jsonString(d, 'id');
      if (id.length > 0) {
        devs.push(new DeviceUsage(id, jsonInt(d, 'learned'), jsonInt(d, 'stats')));
      }
    }
  }
  const res = jsonObject(o, 'resources');
  const prov = jsonObject(o, 'provider');
  return new SyncUsage({
    computedAt: jsonInt(o, 'computed_at'),
    total: jsonInt(o, 'total'),
    blobs: jsonInt(o, 'blobs'),
    blobsUnreferenced: jsonIntOrNull(o, 'blobs_unreferenced'),
    devices: devs,
    other: jsonInt(o, 'other'),
    resources: res === null ? null : new ResourceUsage(jsonInt(res, 'schemas'), jsonInt(res, 'themes'), jsonInt(res, 'extensions')),
    provider: prov === null ? null :
      new ProviderUsage(jsonInt(prov, 'used'), jsonIntOrNull(prov, 'available'), jsonIntOrNull(prov, 'quota')),
  });
}

function parseOfficial(o: JsonObject): SyncOfficial {
  return new SyncOfficial({
    account: jsonString(o, 'account'),
    used: jsonInt(o, 'used'),
    quota: jsonInt(o, 'quota'),
    state: jsonString(o, 'state'),
    expiresAt: jsonIntOrNull(o, 'expires_at'),
    purgeAt: jsonIntOrNull(o, 'purge_at'),
    manageUrl: jsonString(o, 'manage_url'),
  });
}

function parseLogin(o: JsonObject): SyncLogin {
  return new SyncLogin({
    id: jsonInt(o, 'id'),
    state: jsonString(o, 'state'),
    method: jsonString(o, 'method'),
    url: jsonString(o, 'url'),
    userCode: jsonString(o, 'user_code'),
    verificationUri: jsonString(o, 'verification_uri'),
    expiresAt: jsonInt(o, 'expires_at'),
    accountId: jsonString(o, 'account_id'),
    account: jsonString(o, 'account'),
    error: jsonString(o, 'error'),
  });
}

/** 解析 `status()` 回执；不是 JSON 时给缺省状态 */
export function parseStatus(json: string): SyncStatus {
  const o = parseJsonObject(json);
  if (o === null) {
    return new SyncStatus();
  }
  const removed: string[] = [];
  const ra = jsonArray(o, 'removed_with_data');
  if (ra !== null) {
    for (let i = 0; i < ra.length; i++) {
      const s = itemString(ra[i]);
      if (s.length > 0) {
        removed.push(s);
      }
    }
  }
  const usage = jsonObject(o, 'usage');
  const official = jsonObject(o, 'official');
  const login = jsonObject(o, 'login');
  const sameId = jsonString(o, 'same_id_default');
  let usageError: string | null = null;
  if (!jsonIsNull(o, 'usage_error')) {
    const ue = jsonString(o, 'usage_error');
    usageError = ue.length > 0 ? ue : null;
  }
  return new SyncStatus({
    installed: jsonBool(o, 'installed', true),
    enabled: jsonBool(o, 'enabled'),
    phase: jsonString(o, 'phase'),
    lastOk: jsonIsNull(o, 'last_ok') ? null : jsonInt(o, 'last_ok'),
    lastError: jsonIsNull(o, 'last_error') ? '' : jsonString(o, 'last_error'),
    updateNotice: jsonIsNull(o, 'update_notice') ? '' : jsonString(o, 'update_notice'),
    pending: jsonInt(o, 'pending'),
    conflicts: jsonInt(o, 'conflicts'),
    hasSecret: jsonBool(o, 'has_secret'),
    joined: jsonBool(o, 'joined'),
    hasKey: jsonBool(o, 'has_key'),
    keyState: keyStateOf(jsonString(o, 'key_state'), jsonBool(o, 'has_key')),
    circle: jsonString(o, 'circle'),
    device: jsonString(o, 'device'),
    deviceName: jsonString(o, 'device_name'),
    group: jsonString(o, 'group'),
    groupName: jsonString(o, 'group_name'),
    needsIdentity: jsonBool(o, 'needs_identity'),
    sameIdDefault: sameId.length > 0 ? sameId : SAME_ID_NEW_DEVICE,
    removedWithData: removed,
    usage: usage === null ? null : parseUsage(usage),
    official: official === null ? null : parseOfficial(official),
    login: login === null ? null : parseLogin(login),
    usageBusy: jsonBool(o, 'usage_busy'),
    usageError: usageError,
  });
}

/** 官方同步「已用空间」行的值：`已用 / 总量` */
export function officialUsageLine(o: SyncOfficial): string {
  return usageSize(o.used) + ' / ' + usageSize(o.quota);
}

/** 官方同步的明细各行：与「已用空间」同一份账号用量；服务端不给分项，不列文件数据等分类 */
export function officialUsageRows(o: SyncOfficial): SyncPair<string, string>[] {
  return [
    pair('已用', usageSize(o.used)),
    pair('剩余', usageSize(Math.max(o.quota - o.used, 0))),
    pair('总容量', usageSize(o.quota)),
  ];
}

function dateOf(ts: number | null, zone: SyncZone): string | null {
  return ts === null ? null : formatDate(zonedParts(ts, zone).date);
}

/** 官方同步「已用空间」行的说明：按账号状态给出到期、已满或只读提示；日期按 zone（today 保留，同安卓未使用） */
export function officialUsageDesc(o: SyncOfficial, today: LocalDate, zone: SyncZone = SyncZone.system()): string {
  switch (o.state) {
    case 'none':
      return '尚未开通官方同步，请到账号中心查看';
    case 'read_only': {
      const d = dateOf(o.purgeAt, zone);
      return d !== null ? '官方同步已到期，云端数据只读，' + d + ' 删除' : '官方同步已到期，云端数据只读';
    }
    case 'active': {
      if (o.quota > 0 && o.used >= o.quota) {
        return '云端空间已满，新改动暂不上传';
      }
      const d = dateOf(o.expiresAt, zone);
      return d !== null ? '到期日 ' + d : '';
    }
    default:
      return '';
  }
}

/** 「已用空间」的说明要用警示色：云端只读，或空间已满 */
export function officialUsageWarns(o: SyncOfficial): boolean {
  return o.state === 'read_only' || (o.state === 'active' && o.quota > 0 && o.used >= o.quota);
}

/** 云端能写（重置远端等）：只读、已删除、未开通时不能 */
export function officialWritable(o: SyncOfficial): boolean {
  return o.state !== 'read_only' && o.state !== 'purged' && o.state !== 'none';
}

/** 官方同步需要（重新）登录：从没登录过（没有令牌），或同步进程报令牌失效 */
export function needsLogin(saved: SyncForm, s: SyncStatus): boolean {
  return saved.kind === BackendKind.OFFICIAL && (!s.hasSecret || s.lastError === RELOGIN);
}

/** 账号中心的网址：只有官方同步、且是 https 才给（行才出现），否则 null */
export function accountCenterUrl(saved: SyncForm, s: SyncStatus): string | null {
  const o = s.official;
  return o !== null && saved.kind === BackendKind.OFFICIAL && isHttpsUrl(o.manageUrl) ? o.manageUrl : null;
}

/** 「已用空间」整行可点进明细：统计过才有明细 */
export function usageHasDetail(s: SyncStatus): boolean {
  return s.usage !== null;
}

/** 已存官方账号时导入另一个官方账号的配置文本：同步只认已保存的账号，登录前就拦下 */
export function linkSwitchesAccount(saved: SyncForm, p: LinkInspectOk): boolean {
  return saved.kind === BackendKind.OFFICIAL && p.backendKind === BackendKind.OFFICIAL &&
    !isBlank(saved.officialAccountId) && saved.officialAccountId.trim() !== p.accountId.trim();
}

/** 授权页打不开时的提示，带原因 */
export function browserOpenFailed(reason: string): string {
  return '无法打开浏览器（' + reason + '），可改用验证码登录';
}

/** 登录失败时错误下方的补充说明：重新配置官方同步而登录到另一个账号时给 SWITCH_ACCOUNT_HINT；导入配置文本（linkMode）不加 */
export function loginErrorHint(saved: SyncForm, err: string, linkMode: boolean): string {
  return !linkMode && saved.kind === BackendKind.OFFICIAL && err.trim() === LINK_ERR_OTHER_ACCOUNT ? SWITCH_ACCOUNT_HINT : '';
}

// ───────────────────────────── 回跳与外链 ─────────────────────────────
//
// 安卓用 java.net.URI 判定；这里手写等价的最小解析：只回答「scheme 与路径都对上、没有主机」。
// 非法字符（空格、引号、尖括号、反斜杠等）与 Java 一样直接判不合格。

function isAsciiAlnum(c: number): boolean {
  return (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);
}

/** URI 各部件里允许出现的非保留 / 保留标点（Java URI 的 L_UNRESERVED / L_RESERVED 取并） */
const URI_MARKS = "-_.!~*'()";
const URI_PCHAR_EXTRA = ':@&=+$,;/';

function isOtherChar(c: number): boolean {
  // Java 的 "other"：非 ASCII、且不是控制字符与空白分隔符
  if (c < 0x80) {
    return false;
  }
  if (c >= 0x80 && c <= 0x9F) {
    return false;
  }
  return !(c === 0x00A0 || c === 0x1680 || (c >= 0x2000 && c <= 0x200A) || c === 0x2028 || c === 0x2029 ||
    c === 0x202F || c === 0x205F || c === 0x3000);
}

/** 部件文本是否由合法字符与 `%XX` 转义组成。extra 是该部件额外允许的 ASCII 标点 */
function uriPartValid(text: string, extra: string): boolean {
  for (let i = 0; i < text.length; i++) {
    const c = text.charCodeAt(i);
    const ch = text.charAt(i);
    if (ch === '%') {
      // 后面要有两位十六进制
      if (i + 2 >= text.length) {
        return false;
      }
      const h = text.substring(i + 1, i + 3);
      if (!/^[0-9A-Fa-f]{2}$/.test(h)) {
        return false;
      }
      i += 2;
      continue;
    }
    if (isAsciiAlnum(c) || URI_MARKS.includes(ch) || extra.includes(ch) || isOtherChar(c)) {
      continue;
    }
    return false;
  }
  return true;
}

class ParsedUri {
  scheme: string | null = null;
  /** 有（非空）authority 的原文；没有为 null */
  authority: string | null = null;
  /** 层次式 URI 的原始路径；不透明 URI 为 null */
  path: string | null = null;

  constructor(scheme: string | null, authority: string | null, path: string | null) {
    this.scheme = scheme;
    this.authority = authority;
    this.path = path;
  }
}

/** 仅解析到本模块需要的程度；非法返回 null（对应 URISyntaxException） */
function parseUri(text: string): ParsedUri | null {
  let rest = text;
  let scheme: string | null = null;
  const colon = text.indexOf(':');
  const firstDelim = text.search(/[/?#]/);
  if (colon > 0 && (firstDelim < 0 || colon < firstDelim)) {
    const sc = text.substring(0, colon);
    if (!/^[A-Za-z][A-Za-z0-9+.-]*$/.test(sc)) {
      return null;
    }
    scheme = sc;
    rest = text.substring(colon + 1);
    if (rest.length === 0) {
      return null;
    }
    if (!rest.startsWith('/')) {
      // 不透明 URI（scheme:ssp），整段按 URIC 校验
      return uriPartValid(rest, ':@&=+$,;/?[]') ? new ParsedUri(scheme, null, null) : null;
    }
  } else if (colon === 0) {
    return null;
  }
  // 拆片段与查询
  let frag: string | null = null;
  const hash = rest.indexOf('#');
  if (hash >= 0) {
    frag = rest.substring(hash + 1);
    rest = rest.substring(0, hash);
  }
  let query: string | null = null;
  const q = rest.indexOf('?');
  if (q >= 0) {
    query = rest.substring(q + 1);
    rest = rest.substring(0, q);
  }
  if (frag !== null && !uriPartValid(frag, ':@&=+$,;/?[]')) {
    return null;
  }
  if (query !== null && !uriPartValid(query, ':@&=+$,;/?[]')) {
    return null;
  }
  let authority: string | null = null;
  let path = rest;
  if (rest.startsWith('//')) {
    let end = rest.indexOf('/', 2);
    if (end < 0) {
      end = rest.length;
    }
    const auth = rest.substring(2, end);
    path = rest.substring(end);
    if (auth.length > 0) {
      authority = auth;
    } else if (path.length === 0 && query === null && frag === null) {
      // 「scheme://」后什么都没有：Java 报缺 authority
      return null;
    }
  }
  if (!uriPartValid(path, URI_PCHAR_EXTRA)) {
    return null;
  }
  if (authority !== null && !uriPartValid(authority, ':@&=+$,;[]')) {
    return null;
  }
  return new ParsedUri(scheme, authority, path);
}

/**
 * 是授权回跳：scheme 与路径都对上、没有主机。安卓的 Manifest 只按 scheme 过滤，任何
 * `com.windinput.ime:` 链接都会进来（安卓特有，鸿蒙端的回跳入口待定）
 */
export function isOAuthCallback(uri: string): boolean {
  const u = parseUri(uri);
  return u !== null && u.scheme === 'com.windinput.ime' && u.authority === null && u.path === '/oauth/callback';
}

/** authority 里的主机是否合法（IPv4 / IPv6 方括号 / 域名）；Java 在主机不合规时 host 为 null */
function hostOf(authority: string): string | null {
  let a = substringAfterLast(authority, '@');
  let host = a;
  if (a.startsWith('[')) {
    const e = a.indexOf(']');
    if (e < 0) {
      return null;
    }
    host = a.substring(0, e + 1);
    const port = a.substring(e + 1);
    if (port.length > 0 && !/^:[0-9]*$/.test(port)) {
      return null;
    }
    return host.length > 2 ? host : null;
  }
  const c = a.lastIndexOf(':');
  if (c >= 0) {
    const port = a.substring(c + 1);
    if (!/^[0-9]*$/.test(port)) {
      return null;
    }
    host = a.substring(0, c);
  }
  if (host.length === 0) {
    return null;
  }
  if (/^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/.test(host)) {
    return host;
  }
  const labels = (host.endsWith('.') ? host.substring(0, host.length - 1) : host).split('.');
  for (let i = 0; i < labels.length; i++) {
    if (!/^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?$/.test(labels[i])) {
      return null;
    }
  }
  // 末段（顶级域）要以字母开头
  if (!/^[A-Za-z]/.test(labels[labels.length - 1])) {
    return null;
  }
  return host;
}

/** 外部打开的网址（账号中心、验证码页）只放行 https */
export function isHttpsUrl(url: string): boolean {
  const u = parseUri(url.trim());
  if (u === null || u.scheme === null || u.scheme.toLowerCase() !== 'https' || u.authority === null) {
    return false;
  }
  return hostOf(u.authority) !== null;
}

// ───────────────────────────── 登录进度 ─────────────────────────────

/** 向导里官方同步登录的进度 */
export enum LoginPhase {
  IDLE,
  /** `login_start` 已发、回执未到：这时的状态可能还是上一次登录的，不看 */
  STARTING,
  /** 等用户授权；状态里的 `login` 变成 ok / error 再往下走 */
  WAITING,
  /** 登录成功，正在存设置并测试连接（或导入配置文本） */
  BINDING,
  FAILED,
}

/** 状态里的登录进度对本次登录意味着什么 */
export abstract class LoginEvent {
  readonly kind: string;

  constructor(kind: string) {
    this.kind = kind;
  }
}

export class LoginEventNone extends LoginEvent {
  constructor() {
    super('none');
  }
}

export class LoginEventOk extends LoginEvent {
  accountId: string;
  account: string;

  constructor(accountId: string, account: string) {
    super('ok');
    this.accountId = accountId;
    this.account = account;
  }
}

export class LoginEventFailed extends LoginEvent {
  error: string;

  constructor(error: string) {
    super('failed');
    this.error = error;
  }
}

/** 截止时间已过仍在等：按超时失败，并取消核心里的这次登录 */
export class LoginEventExpired extends LoginEvent {
  constructor() {
    super('expired');
  }
}

/**
 * 只看本向导发起（编号 loginId 与方式都相同）、回执已到（WAITING）的这次登录；
 * 成功时有命令在途先不动，结束后的刷新会再带来。now 为当前 Unix 秒
 */
export function loginEvent(phase: LoginPhase, method: string, l: SyncLogin | null, busy: boolean,
  loginId: number = 0, now: number = 0): LoginEvent {
  if (l === null || phase !== LoginPhase.WAITING || l.method !== method || l.id !== loginId) {
    return new LoginEventNone();
  }
  if (l.state === 'waiting' && l.expiresAt > 0 && now >= l.expiresAt) {
    return new LoginEventExpired();
  }
  if (l.state === 'ok' && !busy) {
    return new LoginEventOk(l.accountId, l.account);
  }
  if (l.state === 'error') {
    return new LoginEventFailed(l.error);
  }
  return new LoginEventNone();
}

// ───────────────────────────── 空间占用显示 ─────────────────────────────

/** 空间大小：1024 进制，B 取整，KB 起一位小数 */
export function usageSize(n: number): string {
  if (n < 1024) {
    return String(n) + ' B';
  }
  const units: string[] = ['KB', 'MB', 'GB'];
  let v = n / 1024.0;
  let i = 0;
  while (v >= 1024.0 && i + 1 < units.length) {
    v /= 1024.0;
    i++;
  }
  return v.toFixed(1) + ' ' + units[i];
}

/** 存储卡「已用空间」行的值 */
export function usageLine(s: SyncStatus): string {
  if (s.usageBusy) {
    return '统计中…';
  }
  const u = s.usage;
  if (u === null) {
    return '未统计';
  }
  const free = u.providerFree;
  return '已用 ' + usageSize(u.total) + (free !== null ? ' · 网盘剩余 ' + usageSize(free) : '');
}

/** 「已用空间」行的说明：统计时间与上次失败原因 */
export function usageDesc(s: SyncStatus, today: LocalDate, zone: SyncZone = SyncZone.system()): string {
  const parts: string[] = [];
  if (s.usage !== null) {
    parts.push('统计于' + lastSeenText(s.usage.computedAt, today, zone));
  }
  if (s.usageError !== null) {
    parts.push('上次统计失败：' + s.usageError);
  }
  return parts.join('；');
}

/** 「刷新」可点：没有命令在途、不在统计、也不在同步 */
export function canRefreshUsage(s: SyncStatus, busy: boolean): boolean {
  return !busy && !s.usageBusy && s.phase !== 'syncing';
}

/** 明细里的设备名：名册显示名；名册没取到显示设备号；取到但没有它的标为已移除 */
export function deviceUsageLabel(id: string, roster: SyncDevice[]): string {
  if (roster.length === 0) {
    return id;
  }
  let d: SyncDevice | null = null;
  for (let i = 0; i < roster.length; i++) {
    if (roster[i].id === id) {
      d = roster[i];
      break;
    }
  }
  if (d === null) {
    return '已移除的设备（' + id + '）';
  }
  return d.readable && !isBlank(d.name) ? d.name : id;
}

/** 明细的值够短就放在行右侧，长的（各设备的两项）放副标题，免得把标题挤成多行 */
export function usageValueInline(value: string): boolean {
  return value.length <= 12;
}

/** 明细页的各行 (名称, 值) */
export function usageRows(u: SyncUsage, roster: SyncDevice[]): SyncPair<string, string>[] {
  const rows: SyncPair<string, string>[] = [
    pair('合计', usageSize(u.total)),
    pair('文件数据', usageSize(u.blobs)),
    pair('其中等待回收的旧版本', u.blobsUnreferenced !== null ? usageSize(u.blobsUnreferenced) : UNREFERENCED_UNKNOWN),
  ];
  const r = u.resources;
  if (r !== null) {
    rows.push(pair('其中方案', usageSize(r.schemas)));
    rows.push(pair('其中主题', usageSize(r.themes)));
    rows.push(pair('其中扩展', usageSize(r.extensions)));
  }
  for (let i = 0; i < u.devices.length; i++) {
    const d = u.devices[i];
    rows.push(pair(deviceUsageLabel(d.id, roster), '学习数据 ' + usageSize(d.learned) + ' · 打字统计 ' + usageSize(d.stats)));
  }
  rows.push(pair('其他', usageSize(u.other)));
  const p = u.provider;
  if (p !== null) {
    rows.push(pair('此目录已用', usageSize(p.used)));
    const free = u.providerFree;
    if (free !== null) {
      rows.push(pair('网盘剩余', usageSize(free)));
    }
    if (p.quota !== null) {
      rows.push(pair('总容量', usageSize(p.quota)));
    }
  }
  return rows;
}

// ───────────────────────────── 已移除设备的数据 ─────────────────────────────

/** 设备列表页末行的值；没有已移除设备的数据返回空串（行隐藏） */
export function purgeSummary(devs: string[]): string {
  return devs.length === 0 ? '' : '已移除设备的数据：' + devs.length + ' 台';
}

/**
 * 「设备」卡里进设备列表那一行的摘要：共几台（多于一组时带组数），有已移除设备的数据待清理时补一句；
 * 名册没到时说读取中或读取失败
 */
export function devicesSummary(devs: SyncDevice[], err: string, removedWithData: number): string {
  if (devs.length === 0) {
    return err.length > 0 ? '读取失败' : '读取中…';
  }
  const seen = new Set<string>();
  for (let i = 0; i < devs.length; i++) {
    seen.add(devs[i].group);
  }
  const head = seen.size > 1 ? '共 ' + devs.length + ' 台 · ' + seen.size + ' 组' : '共 ' + devs.length + ' 台';
  return removedWithData > 0 ? head + ' · 有数据待清理' : head;
}

export function purgeConfirmText(n: number): string {
  return '将清除 ' + n + ' 台设备留在存储里的数据，无法恢复。';
}

/** 逐个清除：每台设备一条 `purge_device` */
export function purgeSteps(devs: string[]): SyncStep[] {
  const out: SyncStep[] = [];
  for (let i = 0; i < devs.length; i++) {
    const a: JsonObject = emptyObj();
    a['device'] = devs[i];
    out.push(new CommandStep('purge_device', JSON.stringify(a)));
  }
  return out;
}

/** 逐个清除中途失败：已清几台、哪台失败（同桌面 step_failure_for） */
export function purgeFailure(index: number, devs: string[], e: string): string {
  const which = index >= 0 && index < devs.length ? devs[index] : '?';
  return '已清除 ' + index + ' 台，' + which + ' 失败：' + e;
}

// ───────────────────────────── 同步内容 ─────────────────────────────

export interface ContentInit {
  learned?: boolean;
  completion?: boolean;
  stats?: boolean;
  schemas?: boolean;
  themes?: boolean;
  extensions?: boolean;
}

/** 各类内容是否参与同步（本机设置，不随同步传播），缺省全开 */
export class SyncContent {
  learned: boolean = true;
  completion: boolean = true;
  stats: boolean = true;
  /** 体量较大的资源类：关闭即整类退出同步（本机文件保留） */
  schemas: boolean = true;
  themes: boolean = true;
  extensions: boolean = true;

  constructor(init: ContentInit = {}, base: SyncContent | null = null) {
    this.learned = pickOr<boolean>(init.learned, base !== null ? base.learned : true);
    this.completion = pickOr<boolean>(init.completion, base !== null ? base.completion : true);
    this.stats = pickOr<boolean>(init.stats, base !== null ? base.stats : true);
    this.schemas = pickOr<boolean>(init.schemas, base !== null ? base.schemas : true);
    this.themes = pickOr<boolean>(init.themes, base !== null ? base.themes : true);
    this.extensions = pickOr<boolean>(init.extensions, base !== null ? base.extensions : true);
  }

  copy(init: ContentInit = {}): SyncContent {
    return new SyncContent(init, this);
  }

  equals(o: SyncContent): boolean {
    return this.learned === o.learned && this.completion === o.completion && this.stats === o.stats &&
      this.schemas === o.schemas && this.themes === o.themes && this.extensions === o.extensions;
  }
}

/** 本机用户目录里各类资源的体量（字节），只读元数据；皮肤在 `themes/` 与 `mobile/skins/` */
export class LocalSizes {
  schemas: number;
  themes: number;
  extensions: number;

  constructor(schemas: number = 0, themes: number = 0, extensions: number = 0) {
    this.schemas = schemas;
    this.themes = themes;
    this.extensions = extensions;
  }
}

/** 目录体量读取（递归求和，目录不存在为 0）：平台层实现，路径相对用户目录 */
export interface DirSizeReader {
  dirSize(relativePath: string): number;
}

export function localSizes(reader: DirSizeReader): LocalSizes {
  return new LocalSizes(
    reader.dirSize('schemas'),
    reader.dirSize('themes') + reader.dirSize('mobile/skins'),
    reader.dirSize('extensions'),
  );
}

/** 资源类开关的说明：基础说明加本机现有体量，较大时标出 */
export function resourceDesc(base: string, bytes: number): string {
  return base + ' · 本机 ' + usageSize(bytes) + (bytes >= LARGE_LOCAL_BYTES ? '，较大' : '');
}

/** 向导内容步顶上一行：云端已有什么。统计中或还没统计过时提示等待 */
export function cloudContentLine(u: SyncUsage | null, busy: boolean): string {
  if (u === null || busy) {
    return '正在统计云端内容…';
  }
  if (u.total === 0) {
    return '云端还没有数据。';
  }
  const r = u.resources;
  if (r !== null) {
    return '云端已有：方案 ' + usageSize(r.schemas) + ' · 主题 ' + usageSize(r.themes) + ' · ' +
      '扩展 ' + usageSize(r.extensions) + '（共 ' + usageSize(u.total) + '）';
  }
  return '云端已占用 ' + usageSize(u.total) + '。';
}

/** 收到剪贴板时的提示：完整（说明怎么取）/ 简短（只说来源）/ 不提示；线上为 `full` / `brief` / `off` */
export class ClipNotify {
  readonly wire: string;
  readonly label: string;

  private constructor(wire: string, label: string) {
    this.wire = wire;
    this.label = label;
  }

  static readonly FULL: ClipNotify = new ClipNotify('full', '完整');
  static readonly BRIEF: ClipNotify = new ClipNotify('brief', '简短');
  static readonly OFF: ClipNotify = new ClipNotify('off', '关闭');

  static readonly entries: ClipNotify[] = [ClipNotify.FULL, ClipNotify.BRIEF, ClipNotify.OFF];

  /** 不认识的值按完整（同核心） */
  static of(s: string): ClipNotify {
    for (let i = 0; i < ClipNotify.entries.length; i++) {
      if (ClipNotify.entries[i].wire === s) {
        return ClipNotify.entries[i];
      }
    }
    return ClipNotify.FULL;
  }
}

/** 越界的单张上限夹到 1..50 */
export function clampImageMb(v: number): number {
  return Math.min(Math.max(v, 1), CLIP_IMAGE_MAX_MB);
}

function clampTransferMb(v: number): number {
  return Math.min(Math.max(v, 1), TRANSFER_MB_MAX);
}

export interface ClipInit {
  enabled?: boolean;
  text?: boolean;
  files?: boolean;
  autoWrite?: boolean;
  images?: boolean;
  notify?: ClipNotify;
  imageMaxMb?: number;
  autoAcceptMb?: number;
  fileMaxMb?: number;
}

/**
 * 设备互联（设置里的 `clip`）；全关是缺省，不写出；提示方式与单张上限是缺省值时也不写出。
 * text（同步剪贴板）与 files（文件互传）缺省为开、开着不写出，只在总开关 enabled 开着时才生效
 */
export class SyncClip {
  enabled: boolean = false;
  text: boolean = true;
  files: boolean = true;
  autoWrite: boolean = false;
  images: boolean = false;
  notify: ClipNotify = ClipNotify.FULL;
  imageMaxMb: number = CLIP_IMAGE_DEFAULT_MB;
  /** 手机上没有设置项，但要原样写回（设置整份覆盖，丢了就回到默认） */
  autoAcceptMb: number = TRANSFER_AUTO_ACCEPT_DEFAULT_MB;
  fileMaxMb: number = TRANSFER_FILE_MAX_DEFAULT_MB;

  constructor(init: ClipInit = {}, base: SyncClip | null = null) {
    this.enabled = pickOr<boolean>(init.enabled, base !== null ? base.enabled : false);
    this.text = pickOr<boolean>(init.text, base !== null ? base.text : true);
    this.files = pickOr<boolean>(init.files, base !== null ? base.files : true);
    this.autoWrite = pickOr<boolean>(init.autoWrite, base !== null ? base.autoWrite : false);
    this.images = pickOr<boolean>(init.images, base !== null ? base.images : false);
    this.notify = pickOr<ClipNotify>(init.notify, base !== null ? base.notify : ClipNotify.FULL);
    this.imageMaxMb = pickOr<number>(init.imageMaxMb, base !== null ? base.imageMaxMb : CLIP_IMAGE_DEFAULT_MB);
    this.autoAcceptMb = pickOr<number>(init.autoAcceptMb,
      base !== null ? base.autoAcceptMb : TRANSFER_AUTO_ACCEPT_DEFAULT_MB);
    this.fileMaxMb = pickOr<number>(init.fileMaxMb, base !== null ? base.fileMaxMb : TRANSFER_FILE_MAX_DEFAULT_MB);
  }

  copy(init: ClipInit = {}): SyncClip {
    return new SyncClip(init, this);
  }

  equals(o: SyncClip): boolean {
    return this.enabled === o.enabled && this.text === o.text && this.files === o.files &&
      this.autoWrite === o.autoWrite && this.images === o.images && this.notify.wire === o.notify.wire &&
      this.imageMaxMb === o.imageMaxMb && this.autoAcceptMb === o.autoAcceptMb && this.fileMaxMb === o.fileMaxMb;
  }

  toJson(): JsonObject {
    const o: JsonObject = emptyObj();
    o['enabled'] = this.enabled;
    o['auto_write'] = this.autoWrite;
    o['images'] = this.images;
    if (!this.text) {
      o['text'] = false;
    }
    if (!this.files) {
      o['files'] = false;
    }
    if (this.notify.wire !== ClipNotify.FULL.wire) {
      o['notify'] = this.notify.wire;
    }
    if (this.imageMaxMb !== CLIP_IMAGE_DEFAULT_MB) {
      o['image_max_mb'] = this.imageMaxMb;
    }
    if (this.autoAcceptMb !== TRANSFER_AUTO_ACCEPT_DEFAULT_MB) {
      o['auto_accept_mb'] = this.autoAcceptMb;
    }
    if (this.fileMaxMb !== TRANSFER_FILE_MAX_DEFAULT_MB) {
      o['file_max_mb'] = this.fileMaxMb;
    }
    return o;
  }

  static parse(o: JsonObject): SyncClip {
    return new SyncClip({
      enabled: jsonBool(o, 'enabled'),
      text: jsonBool(o, 'text', true),
      files: jsonBool(o, 'files', true),
      autoWrite: jsonBool(o, 'auto_write'),
      images: jsonBool(o, 'images'),
      notify: ClipNotify.of(jsonString(o, 'notify')),
      imageMaxMb: clampImageMb(jsonInt(o, 'image_max_mb', CLIP_IMAGE_DEFAULT_MB)),
      autoAcceptMb: clampTransferMb(jsonInt(o, 'auto_accept_mb', TRANSFER_AUTO_ACCEPT_DEFAULT_MB)),
      fileMaxMb: clampTransferMb(jsonInt(o, 'file_max_mb', TRANSFER_FILE_MAX_DEFAULT_MB)),
    });
  }
}

/** 内容开关改动：只改 content，其余设置原样（setSettings 是整份覆盖） */
export function contentSwitchSteps(saved: SyncForm, content: SyncContent): SyncStep[] {
  return [new SetSettingsStep(saved.copy({ content: content }).toSettingsJson())];
}

/** 状态行的值：等确认身份或撞号时核心不同步，不能照阶段写「已是最新」 */
export function statusValue(s: SyncStatus): string {
  if (s.needsIdentity) {
    return '需要确认本机身份';
  }
  if (s.duplicateDevice) {
    return '需要给本机改号';
  }
  if (s.errorKind === ErrorKind.UPDATE) {
    return '需要更新清风输入法';
  }
  if (s.errorKind === ErrorKind.NOTICE) {
    return '稍后自动重试';
  }
  return phaseText(s.phase);
}

/** 「立即同步」可点：总开关开着，且不在确认身份前、撞号时（核心会拒绝） */
export function canSyncNow(s: SyncStatus): boolean {
  return s.enabled && !s.needsIdentity && !s.duplicateDevice;
}

export function pendingText(s: SyncStatus): string {
  return s.pending === 0 ? '没有待上传的改动' : s.pending + ' 项改动待上传';
}

/** 「上次成功」行的值 */
export function lastOkText(lastOk: number | null, zone: SyncZone = SyncZone.system()): string {
  if (lastOk === null || lastOk <= 0) {
    return '尚未同步过';
  }
  return formatDateTime(zonedParts(lastOk, zone));
}

// ───────────────────────────── 存储表单 ─────────────────────────────

/**
 * 存储类型，对应核心 `Backend` 的 `type`。UNKNOWN 是新版本才有的类型（核心按 `#[serde(other)]` 读成它）：
 * 本机不认识它的参数，只读，只能重新配置或清除。
 */
export class BackendKind {
  readonly type: string;
  readonly label: string;
  readonly desc: string;

  private constructor(type: string, label: string, desc: string) {
    this.type = type;
    this.label = label;
    this.desc = desc;
  }

  static readonly OFFICIAL: BackendKind = new BackendKind('official', '官方同步', '用清风账号登录，空间由清风托管');
  static readonly WEBDAV: BackendKind = new BackendKind('webdav', 'WebDAV', '坚果云、Nextcloud 等网盘');
  static readonly S3: BackendKind = new BackendKind('s3', 'S3 兼容存储', 'R2、阿里云 OSS 等对象存储');
  static readonly UNKNOWN: BackendKind = new BackendKind('', '未知存储类型', UNKNOWN_BACKEND_TEXT);

  /** 向导里可选的类型，按显示顺序 */
  static readonly selectable: BackendKind[] = [BackendKind.OFFICIAL, BackendKind.WEBDAV, BackendKind.S3];

  /** 设置或配置文本里的 `type`；核心读不懂的类型报成 `unknown`，其余不认识的同样算 UNKNOWN；缺失按未设置的 WebDAV */
  static of(type: string): BackendKind {
    if (type === '' || type === 'webdav') {
      return BackendKind.WEBDAV;
    }
    if (type === 's3') {
      return BackendKind.S3;
    }
    if (type === 'official') {
      return BackendKind.OFFICIAL;
    }
    return BackendKind.UNKNOWN;
  }
}

/** 同步页主页面的形态 */
export enum PageMode { UNKNOWN_BACKEND, SETUP, CONFIGURED }

/** 主页面走哪种形态。未知存储类型压过一切：降级后状态快照里可能还留着 joined=true、needs_identity，都不能信 */
export function pageMode(configured: boolean, saved: SyncForm): PageMode {
  if (saved.kind === BackendKind.UNKNOWN) {
    return PageMode.UNKNOWN_BACKEND;
  }
  return configured ? PageMode.CONFIGURED : PageMode.SETUP;
}

export interface FormInit {
  enabled?: boolean;
  kind?: BackendKind;
  wdUrl?: string;
  wdUser?: string;
  s3Endpoint?: string;
  s3Region?: string;
  s3Bucket?: string;
  s3Prefix?: string;
  s3AccessKeyId?: string;
  s3PathStyle?: boolean;
  skipCertVerify?: boolean;
  intervalMin?: number;
  deviceName?: string;
  content?: SyncContent;
  clip?: SyncClip;
  officialAccountId?: string;
  officialAccount?: string;
  raw?: string;
}

/**
 * 同步设置的纯数据形态，对应核心 `SyncSettings`。**不含机密**。
 * raw 是读到的 settings 对象原文：写回时只改认识的字段，新版核心加的字段原样带回。
 */
export class SyncForm {
  enabled: boolean = false;
  kind: BackendKind = BackendKind.WEBDAV;
  wdUrl: string = '';
  wdUser: string = '';
  s3Endpoint: string = '';
  s3Region: string = '';
  s3Bucket: string = '';
  s3Prefix: string = '';
  s3AccessKeyId: string = '';
  s3PathStyle: boolean = false;
  /** 不校验存储服务的 HTTPS 证书（自签名证书的自建服务）。不算换位置，不要求重填密码 */
  skipCertVerify: boolean = false;
  intervalMin: number = DEFAULT_INTERVAL_MIN;
  /** 本机在设备名册里显示的名称；设备本地，不随同步传播 */
  deviceName: string = '';
  /** 各类内容是否参与同步 */
  content: SyncContent = new SyncContent();
  /** 设备互联（不依赖存储） */
  clip: SyncClip = new SyncClip();
  /** 官方同步的账号号与显示用的打码邮箱 */
  officialAccountId: string = '';
  officialAccount: string = '';
  raw: string = '{}';

  constructor(init: FormInit = {}, base: SyncForm | null = null) {
    this.enabled = pickOr<boolean>(init.enabled, base !== null ? base.enabled : false);
    this.kind = pickOr<BackendKind>(init.kind, base !== null ? base.kind : BackendKind.WEBDAV);
    this.wdUrl = pickOr<string>(init.wdUrl, base !== null ? base.wdUrl : '');
    this.wdUser = pickOr<string>(init.wdUser, base !== null ? base.wdUser : '');
    this.s3Endpoint = pickOr<string>(init.s3Endpoint, base !== null ? base.s3Endpoint : '');
    this.s3Region = pickOr<string>(init.s3Region, base !== null ? base.s3Region : '');
    this.s3Bucket = pickOr<string>(init.s3Bucket, base !== null ? base.s3Bucket : '');
    this.s3Prefix = pickOr<string>(init.s3Prefix, base !== null ? base.s3Prefix : '');
    this.s3AccessKeyId = pickOr<string>(init.s3AccessKeyId, base !== null ? base.s3AccessKeyId : '');
    this.s3PathStyle = pickOr<boolean>(init.s3PathStyle, base !== null ? base.s3PathStyle : false);
    this.skipCertVerify = pickOr<boolean>(init.skipCertVerify, base !== null ? base.skipCertVerify : false);
    this.intervalMin = pickOr<number>(init.intervalMin, base !== null ? base.intervalMin : DEFAULT_INTERVAL_MIN);
    this.deviceName = pickOr<string>(init.deviceName, base !== null ? base.deviceName : '');
    this.content = pickOr<SyncContent>(init.content, base !== null ? base.content : new SyncContent());
    this.clip = pickOr<SyncClip>(init.clip, base !== null ? base.clip : new SyncClip());
    this.officialAccountId = pickOr<string>(init.officialAccountId, base !== null ? base.officialAccountId : '');
    this.officialAccount = pickOr<string>(init.officialAccount, base !== null ? base.officialAccount : '');
    this.raw = pickOr<string>(init.raw, base !== null ? base.raw : '{}');
  }

  copy(init: FormInit = {}): SyncForm {
    return new SyncForm(init, this);
  }

  get s3(): boolean {
    return this.kind === BackendKind.S3;
  }

  /** 选中后端的必填项是否全空；未知类型算已填（本机看不到它的参数） */
  get backendBlank(): boolean {
    if (this.kind === BackendKind.S3) {
      return isBlank(this.s3Endpoint) && isBlank(this.s3Bucket) && isBlank(this.s3AccessKeyId);
    }
    if (this.kind === BackendKind.WEBDAV) {
      return isBlank(this.wdUrl) && isBlank(this.wdUser);
    }
    if (this.kind === BackendKind.OFFICIAL) {
      return isBlank(this.officialAccountId);
    }
    return false;
  }

  /** `set_settings` 的入参。没启用且后端全空时不写后端（核心会拒绝空地址） */
  toSettingsJson(): string {
    const parsed = parseJsonObject(this.raw);
    let s: JsonObject = parsed !== null ? jsonCopy(parsed) : emptyObj();
    s['enabled'] = this.enabled;
    s['interval_min'] = this.intervalMin;
    s['device_name'] = this.deviceName.trim();
    if (this.skipCertVerify) {
      s['skip_cert_verify'] = true;
    } else {
      s = jsonWithout(s, 'skip_cert_verify');
    }
    // 全开是缺省，不写
    if (!this.content.equals(new SyncContent())) {
      const c: JsonObject = emptyObj();
      c['learned'] = this.content.learned;
      c['completion'] = this.content.completion;
      c['stats'] = this.content.stats;
      c['schemas'] = this.content.schemas;
      c['themes'] = this.content.themes;
      c['extensions'] = this.content.extensions;
      s['content'] = c;
    } else {
      s = jsonWithout(s, 'content');
    }
    if (!this.clip.equals(new SyncClip())) {
      s['clip'] = this.clip.toJson();
    } else {
      s = jsonWithout(s, 'clip');
    }
    // 旧版安卓页写过的范围开关，核心已不认
    s = jsonWithout(s, 'scope');
    if (this.kind === BackendKind.UNKNOWN) {
      // 只读：写回 unknown，核心会拒绝（BACKEND_UNKNOWN），不会落成空白 WebDAV
      const b: JsonObject = emptyObj();
      b['type'] = 'unknown';
      s['backend'] = b;
    } else if (this.enabled || !this.backendBlank) {
      const b: JsonObject = emptyObj();
      if (this.kind === BackendKind.OFFICIAL) {
        b['type'] = 'official';
        b['account_id'] = this.officialAccountId.trim();
        b['account'] = this.officialAccount.trim();
      } else if (this.s3) {
        b['type'] = 's3';
        b['endpoint'] = this.s3Endpoint.trim();
        b['region'] = this.s3Region.trim();
        b['bucket'] = this.s3Bucket.trim();
        b['prefix'] = this.s3Prefix.trim();
        b['access_key_id'] = this.s3AccessKeyId.trim();
        b['path_style'] = this.s3PathStyle;
      } else {
        b['type'] = 'webdav';
        b['url'] = this.wdUrl.trim();
        b['user'] = this.wdUser.trim();
      }
      s['backend'] = b;
    } else {
      s = jsonWithout(s, 'backend');
    }
    return JSON.stringify(s);
  }
}

/** 解析 `get_settings` 的回执（`{settings, has_secret}`，也接受裸 settings）；缺的字段按默认 */
export function parseForm(json: string): SyncForm {
  const root = parseJsonObject(json);
  if (root === null) {
    return new SyncForm();
  }
  const inner = jsonObject(root, 'settings');
  const s: JsonObject = inner !== null ? inner : root;
  const co = jsonObject(s, 'content');
  const cl = jsonObject(s, 'clip');
  let f = new SyncForm({
    enabled: jsonBool(s, 'enabled'),
    intervalMin: jsonInt(s, 'interval_min', DEFAULT_INTERVAL_MIN),
    deviceName: jsonString(s, 'device_name'),
    skipCertVerify: jsonBool(s, 'skip_cert_verify'),
    content: co !== null ?
      new SyncContent({
        learned: jsonBool(co, 'learned', true),
        completion: jsonBool(co, 'completion', true),
        stats: jsonBool(co, 'stats', true),
        schemas: jsonBool(co, 'schemas', true),
        themes: jsonBool(co, 'themes', true),
        extensions: jsonBool(co, 'extensions', true),
      }) :
      new SyncContent(),
    clip: cl !== null ? SyncClip.parse(cl) : new SyncClip(),
    raw: JSON.stringify(s),
  });
  const b = jsonObject(s, 'backend');
  if (b !== null) {
    const kind = BackendKind.of(jsonString(b, 'type'));
    if (kind === BackendKind.WEBDAV) {
      f = f.copy({ wdUrl: jsonString(b, 'url'), wdUser: jsonString(b, 'user') });
    } else if (kind === BackendKind.UNKNOWN) {
      f = f.copy({ kind: BackendKind.UNKNOWN });
    } else if (kind === BackendKind.OFFICIAL) {
      f = f.copy({
        kind: BackendKind.OFFICIAL,
        officialAccountId: jsonString(b, 'account_id'),
        officialAccount: jsonString(b, 'account'),
      });
    } else {
      f = f.copy({
        kind: BackendKind.S3,
        s3Endpoint: jsonString(b, 'endpoint'),
        s3Region: jsonString(b, 'region'),
        s3Bucket: jsonString(b, 'bucket'),
        s3Prefix: jsonString(b, 'prefix'),
        s3AccessKeyId: jsonString(b, 'access_key_id'),
        s3PathStyle: jsonBool(b, 'path_style'),
      });
    }
  }
  return f;
}

/** 存储地址的规范写法（同核心 normalize_url）：去首尾空白与末尾的 `/` */
export function normalizeUrl(url: string): string {
  return trimEndChar(url.trim(), '/');
}

function backendFingerprint(f: SyncForm): string[] {
  if (f.kind === BackendKind.OFFICIAL) {
    return ['official', f.officialAccountId.trim()];
  }
  if (f.kind === BackendKind.S3) {
    return ['s3', normalizeUrl(f.s3Endpoint), f.s3Bucket.trim(), f.s3AccessKeyId.trim()];
  }
  if (f.kind === BackendKind.WEBDAV) {
    return ['webdav', normalizeUrl(f.wdUrl), f.wdUser.trim()];
  }
  return ['unknown'];
}

/**
 * 存储位置是否变了，与核心 runner.rs 的 backend_fingerprint 同一规则：比类型、地址（去末尾 `/`）与账号
 * （WebDAV 用户名；S3 桶与 Access Key ID），区域、前缀、寻址方式不算。核心在位置变化时会清掉已存的密码；旧位置全空不算
 */
export function backendLocationChanged(old: SyncForm, current: SyncForm): boolean {
  if (old.backendBlank) {
    return false;
  }
  const a = backendFingerprint(old);
  const b = backendFingerprint(current);
  if (a.length !== b.length) {
    return true;
  }
  for (let i = 0; i < a.length; i++) {
    if (a[i] !== b[i]) {
      return true;
    }
  }
  return false;
}

/** 向导第 1 步的初始表单：已保存的存储；未配置或未知类型（不能编辑）默认选官方同步 */
export function wizardForm(saved: SyncForm): SyncForm {
  if (saved.kind === BackendKind.UNKNOWN || saved.backendBlank) {
    return saved.copy({ kind: BackendKind.OFFICIAL, wdUrl: '', wdUser: '', officialAccountId: '', officialAccount: '' });
  }
  return saved;
}

/**
 * 本机留有可清除的同步配置：机密或已存的存储设置。不看设备号：手机端核心在从未配置时也会按型号派生设备号
 * （wind-mobile 的 same_model_phones_get_readable_ids 加入前就断言了它）
 */
export function hasResidue(hasSecret: boolean, saved: SyncForm): boolean {
  return hasSecret || !saved.backendBlank;
}

/** 未加入但留有配置时，向导区首行的说明 */
export function residueText(saved: SyncForm): string {
  return saved.backendBlank ? '本机留有部分同步配置，可重新配置或清除' : storageBrief(saved) + ' · 未加入同步';
}

/** 改了已保存的存储位置、密码框还空着：显示 RELOCATED_HINT */
export function relocatedWithoutSecret(saved: SyncForm, current: SyncForm, secret: string): boolean {
  return secret.length === 0 && backendLocationChanged(saved, current);
}

/** 遮蔽名字或账号：保留首字符，邮箱保留域名（与官方同步的 `a***@example.com` 一致） */
export function maskWord(s: string): string {
  const t = s.trim();
  const at = t.indexOf('@');
  if (at > 0) {
    return maskPart(t.substring(0, at)) + t.substring(at);
  }
  return maskPart(t);
}

function maskPart(w: string): string {
  return w.length === 0 ? '' : w.charAt(0) + '***';
}

/** 遮蔽地址：协议与主机原样显示，路径各段只留首字符，去掉账号密码与查询串 */
export function maskUrl(url: string): string {
  const u = url.trim();
  const scheme = u.includes('://') ? substringBefore(u, '://') : '';
  let rest = substringAfter(u, '://', u);
  const qi = rest.search(/[?#]/);
  if (qi >= 0) {
    rest = rest.substring(0, qi);
  }
  const authority = substringBefore(rest, '/');
  const path = rest.includes('/') ? substringAfter(rest, '/', '') : '';
  let sb = '';
  if (scheme.length > 0) {
    sb += scheme + '://';
  }
  sb += substringAfterLast(authority, '@');
  if (path.length > 0) {
    const segs = path.split('/');
    for (let i = 0; i < segs.length; i++) {
      sb += '/' + maskWord(segs[i]);
    }
  }
  return sb;
}

function officialLabel(f: SyncForm): string {
  const a = f.officialAccount.trim();
  return a.length === 0 ? '官方同步' : '官方同步 · ' + a;
}

/** 地址里的主机（含端口）；不像地址的原样返回 */
export function urlHost(url: string): string {
  const u = url.trim();
  const rest = substringAfter(u, '://', u);
  const end = rest.search(/[/?#]/);
  const host = end >= 0 ? rest.substring(0, end) : rest;
  return substringAfterLast(host, '@');
}

/** 向导区的存储摘要：类型与主机（S3 另带桶名），不含路径；桶名遮蔽 */
export function storageBrief(f: SyncForm): string {
  if (f.kind === BackendKind.UNKNOWN) {
    return UNKNOWN_BACKEND_TEXT;
  }
  if (f.backendBlank) {
    return '未设置';
  }
  if (f.kind === BackendKind.OFFICIAL) {
    return officialLabel(f);
  }
  if (f.s3) {
    return 'S3 · ' + urlHost(f.s3Endpoint) + ' · ' + maskWord(f.s3Bucket);
  }
  return 'WebDAV · ' + urlHost(f.wdUrl);
}

/** 服务器卡已配置时的标题：「已配置 · 官方同步 / WebDAV / S3」 */
export function serverTitle(f: SyncForm): string {
  if (f.kind === BackendKind.OFFICIAL) {
    return '已配置 · 官方同步';
  }
  return f.s3 ? '已配置 · S3' : '已配置 · WebDAV';
}

function s3PrefixSuffix(f: SyncForm): string {
  const p = trimChar(f.s3Prefix.trim(), '/');
  return p.length === 0 ? '' : maskUrl('/' + p);
}

/** 服务器卡已配置时的副标题（存储信息）；官方同步没有账号时为空，非官方跳过证书验证时末尾标出 */
export function serverSubtitle(f: SyncForm): string {
  let base: string;
  if (f.kind === BackendKind.OFFICIAL) {
    const a = f.officialAccount.trim();
    base = a.length === 0 ? '' : '账号 ' + a;
  } else if (f.s3) {
    base = maskUrl(f.s3Endpoint) + ' · ' + maskWord(f.s3Bucket) + s3PrefixSuffix(f);
  } else {
    base = maskUrl(f.wdUrl) + ' · 用户 ' + maskWord(f.wdUser);
  }
  return f.skipCertVerify && f.kind !== BackendKind.OFFICIAL ? base + ' · 跳过证书验证' : base;
}

/** 存储区的摘要：类型与地址；跳过证书验证时标出来 */
export function storageSummary(f: SyncForm): string {
  let base: string;
  if (f.kind === BackendKind.UNKNOWN) {
    return UNKNOWN_BACKEND_TEXT;
  } else if (f.backendBlank) {
    base = '未设置';
  } else if (f.kind === BackendKind.OFFICIAL) {
    base = officialLabel(f);
  } else if (f.s3) {
    base = 'S3 · ' + maskUrl(f.s3Endpoint) + ' · ' + maskWord(f.s3Bucket) + s3PrefixSuffix(f);
  } else {
    base = 'WebDAV · ' + maskUrl(f.wdUrl) + ' · 用户 ' + maskWord(f.wdUser);
  }
  // 官方同步不用这个开关
  return f.skipCertVerify && !f.backendBlank && f.kind !== BackendKind.OFFICIAL ? base + ' · 跳过证书验证' : base;
}

/** 本次要提交的 `set_secret` 参数；**空的不发**（留空 = 不修改）。WebDAV 密码与 S3 secret 共用 password 字段 */
export function secretArgs(secret: string): string | null {
  if (secret.length === 0) {
    return null;
  }
  const a: JsonObject = emptyObj();
  a['password'] = secret;
  return JSON.stringify(a);
}

/** 机密输入框的占位：只反映「本机有没有」，从不带内容 */
export function secretPlaceholder(hasSecret: boolean, savedBackend: boolean): string {
  if (hasSecret) {
    return '已保存，留空则不修改';
  }
  // 只存了密码、还没同步密钥时 has_secret 也为假
  return savedBackend ? '如已保存过密码可留空' : '未设置';
}

/** Kotlin `String.toDoubleOrNull` 的常见子集：十进制与科学计数法，可带 d/f 后缀；其余 NaN */
function toDoubleOrNaN(text: string): number {
  const t = text.trim();
  if (/^[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?[dDfF]?$/.test(t)) {
    return Number(t.replace(/[dDfF]$/, ''));
  }
  if (t === 'NaN') {
    return NaN;
  }
  if (t === 'Infinity' || t === '+Infinity') {
    return Infinity;
  }
  if (t === '-Infinity') {
    return -Infinity;
  }
  return NaN;
}

/** 把输入的间隔收成合法整数（1 分钟到 24 小时）；不是数字时用默认值。文本先去首尾空白再解析 */
export function clampInterval(v: number | string): number {
  const n: number = typeof v === 'string' ? toDoubleOrNaN(v as string) : v as number;
  if (Number.isNaN(n) || !Number.isFinite(n)) {
    return DEFAULT_INTERVAL_MIN;
  }
  return Math.min(Math.max(Math.round(n), 1), MAX_INTERVAL_MIN);
}

/** 键盘弹出时两轮同步的最小间隔（秒）：取 `get_settings` 回执里的同步间隔，夹到 1–1440 分钟 */
export function intervalSecs(settingsJson: string): number {
  return clampInterval(parseForm(settingsJson).intervalMin) * 60;
}

/** 同步间隔改了才要保存：返回带新间隔的表单，其余原样 */
export function intervalChange(saved: SyncForm, v: number): SyncForm | null {
  const n = clampInterval(v);
  return n !== saved.intervalMin ? saved.copy({ intervalMin: n }) : null;
}

// ───────────────────────────── 命令步骤 ─────────────────────────────

/** 一步调用：写设置 / 发命令 / 读状态。界面在后台线程依次执行，遇错即停 */
export abstract class SyncStep {
  readonly kind: string;

  constructor(kind: string) {
    this.kind = kind;
  }
}

export class SetSettingsStep extends SyncStep {
  json: string;

  constructor(json: string) {
    super('set_settings');
    this.json = json;
  }
}

export class CommandStep extends SyncStep {
  op: string;
  args: string;

  constructor(op: string, args: string = '{}') {
    super('command');
    this.op = op;
    this.args = args;
  }
}

export class ReadStatusStep extends SyncStep {
  constructor() {
    super('read_status');
  }
}

/** 步骤序列或不能执行的原因 */
export abstract class SyncPlan {
  readonly kind: string;

  constructor(kind: string) {
    this.kind = kind;
  }
}

export class PlanRun extends SyncPlan {
  steps: SyncStep[];

  constructor(steps: SyncStep[]) {
    super('run');
    this.steps = steps;
  }
}

export class PlanInvalid extends SyncPlan {
  reason: string;

  constructor(reason: string) {
    super('invalid');
    this.reason = reason;
  }
}

/** 保存序列：**先写设置，再 `set_secret` / `test_connection`**。核心在位置变化时会清掉已存密码，顺序反了新密码会被清掉 */
export function saveSteps(settings: SyncForm, cmds: CommandStep[]): SyncStep[] {
  const out: SyncStep[] = [new SetSettingsStep(settings.toSettingsJson())];
  for (let i = 0; i < cmds.length; i++) {
    out.push(cmds[i]);
  }
  return out;
}

/** 官方同步登录：expect 是要求登录的账号（重新登录、导入配置文本）。默认 `app` 方式（回跳 App），兜底用 `device`（验证码） */
export function loginStartSteps(expect: string | null, method: string = 'app'): SyncStep[] {
  const args: JsonObject = emptyObj();
  args['method'] = method;
  if (expect !== null && expect.length > 0) {
    args['expect_account'] = expect;
  }
  return [new CommandStep('login_start', JSON.stringify(args))];
}

/**
 * 登录成功后：存设置（启用、切到这个账号）→ 测试连接 → 读状态。
 * keepEnabled 只在重新登录而总开关是关的时候传 true：只把新账号写回，开关原样、不测连接、不读状态，
 * 同步保持关闭；调用方之后自己刷新状态
 */
export function bindSteps(form: SyncForm, accountId: string, account: string, keepEnabled: boolean = false): SyncStep[] {
  const f = form.copy({
    kind: BackendKind.OFFICIAL,
    officialAccountId: accountId,
    officialAccount: account,
    enabled: keepEnabled ? form.enabled : true,
    // 官方同步不用这个开关
    skipCertVerify: false,
  });
  if (keepEnabled) {
    return [new SetSettingsStep(f.toSettingsJson())];
  }
  const steps = saveSteps(f, [new CommandStep('test_connection')]);
  steps.push(new ReadStatusStep());
  return steps;
}

/** 总开关：只改启用开关，存储设置、密钥与远端数据都保留 */
export function masterSwitchSteps(saved: SyncForm, on: boolean): SyncStep[] {
  return [new SetSettingsStep(saved.copy({ enabled: on }).toSettingsJson())];
}

function flag(json: string, key: string): boolean {
  const o = parseJsonObject(json);
  return o !== null ? jsonBool(o, key) : false;
}

/** 测试连接回执的提示 */
export function connectionText(reply: string): string {
  if (!flag(reply, 'remote_initialized')) {
    return '连接成功，存储里还没有同步库，下一步生成同步密钥';
  }
  if (flag(reply, 'joined')) {
    return '连接成功，本机已加入';
  }
  return '连接成功，存储里已有同步库，下一步粘贴同步密钥加入';
}

/** 生成同步密钥并建库。单发：后面再带一步的话，那一步失败会连同回执里的密钥一起丢掉 */
export function createKeySteps(): SyncStep[] {
  return [new CommandStep('create_key')];
}

/** 粘贴同步密钥加入，之后读一次状态（看是否待确认身份）。格式整理交给核心，原样转发 */
export function importKeySteps(key: string): SyncPlan {
  if (isBlank(key)) {
    return new PlanInvalid('请粘贴同步密钥');
  }
  const a: JsonObject = emptyObj();
  a['key'] = key;
  return new PlanRun([new CommandStep('import_key', JSON.stringify(a)), new ReadStatusStep()]);
}

/** 回执里的同步密钥；空串当作没有 */
export function keyFromReply(json: string): string | null {
  const o = parseJsonObject(json);
  if (o === null) {
    return null;
  }
  const k = jsonString(o, 'key');
  return k.length > 0 ? k : null;
}

/** 同步密钥相关的失败文案：密钥不对原样显示，其余带上动作名 */
export function keyErrorText(label: string, e: string): string {
  return e.trim() === WRONG_KEY ? WRONG_KEY : failureText(label, e).first;
}

/** 同步密钥按组分两行显示（前 7 组一行），手机屏一行放不下整串 */
export function keyLines(key: string): string {
  const groups = key.split('-');
  if (groups.length <= 7) {
    return key;
  }
  return groups.slice(0, 7).join('-') + '\n' + groups.slice(7).join('-');
}

/** 遮住的同步密钥：固定一串圆点，不透露长度与分组 */
export function maskKey(_key: string): string {
  return KEY_MASK;
}

export function removeDeviceArgs(id: string): string {
  const a: JsonObject = emptyObj();
  a['dev'] = id;
  a['confirm'] = true;
  return JSON.stringify(a);
}

export function conflictDesc(n: number): string {
  return '有 ' + n + ' 个冲突副本，请手动处理';
}

/** 照打的文字对上了才放行重置（忽略首尾空白） */
export function resetWordOk(typed: string): boolean {
  return typed.trim() === RESET_CONFIRM_WORD;
}

/** 「重置远端」按钮可点：确认词对上、指定的密钥（可空）合法、没有命令在途 */
export function resetReady(typed: string, key: string, busy: boolean): boolean {
  return !busy && resetWordOk(typed) && resetKeyCheck(key) instanceof CheckOk;
}

/** 清除同步配置：本机回到未配置，不动词库、学习数据与远端 */
export function clearConfigSteps(): SyncStep[] {
  const a: JsonObject = emptyObj();
  a['confirm'] = true;
  return [new CommandStep('clear_config', JSON.stringify(a))];
}

/** 清除失败的文案与是否只是提示：结果未知、正忙不算失败 */
export function clearFailure(e: string): SyncPair<string, boolean> {
  return e.trim() === CLEAR_UNKNOWN ? pair(CLEAR_UNKNOWN, true) : failureText('清除同步配置', e);
}

// ───────────────────────────── 向导 ─────────────────────────────

export enum WizStep {
  STORAGE,
  TEST,
  /** 官方同步代替测试连接：登录清风账号，成功后存设置、测连接 */
  LOGIN,
  /** 选要同步的内容：连上存储、看清云端有什么之后，第一次同步之前定下来 */
  CONTENT,
  KEY,
  IDENTITY,
  DONE,
}

export const WIZ_STEPS: WizStep[] = [
  WizStep.STORAGE, WizStep.TEST, WizStep.LOGIN, WizStep.CONTENT, WizStep.KEY, WizStep.IDENTITY, WizStep.DONE,
];

/**
 * 标题里的「n / 5」；完成页不编号（null）。contentFirst：内容步排在同步密钥之前（远端还没有库、或本机已加入）；
 * 否则先粘贴密钥、看到云端有什么，再选内容、确认身份。
 */
export function wizStepNumber(step: WizStep, contentFirst: boolean): number | null {
  switch (step) {
    case WizStep.STORAGE:
      return 1;
    case WizStep.TEST:
    case WizStep.LOGIN:
      return 2;
    case WizStep.CONTENT:
      return contentFirst ? 3 : 4;
    case WizStep.KEY:
      return contentFirst ? 4 : 3;
    case WizStep.IDENTITY:
      return contentFirst ? 4 : 5;
    default:
      return null;
  }
}

function identityOrDone(needs: boolean): WizStep {
  return needs ? WizStep.IDENTITY : WizStep.DONE;
}

/**
 * 当前步骤成功后去哪一步。joined 是测试连接时本机已加入（重新配置）；mode 是第 3 步的做法：
 * 生成同步密钥为 "init"（首台设备，核心自动确认身份，跳过确认身份），粘贴加入为 "import"；第 1 步选了官方同步为 "official"；
 * 测试通过时远端还没有同步库为 "empty"。
 *
 * 内容步在第一次同步之前：远端没有库时先选内容再生成密钥（此时还没有密钥，同步不会开跑）；
 * 加入已有库时先粘贴密钥、看到云端有什么，再选内容；内容步选完去哪由界面状态记着。
 */
export function nextStep(step: WizStep, joined: boolean, mode: string, needsIdentity: boolean): WizStep {
  switch (step) {
    case WizStep.STORAGE:
      return mode === 'official' ? WizStep.LOGIN : WizStep.TEST;
    case WizStep.TEST:
    case WizStep.LOGIN:
      return joined || mode === 'empty' ? WizStep.CONTENT : WizStep.KEY;
    case WizStep.KEY:
      return mode === 'init' ? WizStep.DONE : WizStep.CONTENT;
    case WizStep.CONTENT:
      return identityOrDone(needsIdentity);
    default:
      return WizStep.DONE;
  }
}

/** 「上一步」的去处：同步密钥生效之后、连接通过之后就回不去了（null） */
export function backStep(step: WizStep): WizStep | null {
  switch (step) {
    case WizStep.TEST:
    case WizStep.LOGIN:
    case WizStep.KEY:
      return WizStep.STORAGE;
    default:
      return null;
  }
}

/** 向导每一步页顶：加重的「第 N/5 步 · 步骤名」、一句短说明、ⓘ 里的长说明（可空） */
export class WizHead {
  heading: string;
  lead: string | null;
  info: string | null;

  constructor(heading: string, lead: string | null, info: string | null) {
    this.heading = heading;
    this.lead = lead;
    this.info = info;
  }
}

function wizHeadBase(step: WizStep, fromLink: boolean, remoteInit: boolean, reconfigure: boolean): WizHead {
  switch (step) {
    case WizStep.STORAGE:
      return new WizHead('连接存储', '同步数据在本机加密后存到你选的存储', reconfigure ? WIZ_INFO_RECONFIGURE : WIZ_INFO_FIRST);
    case WizStep.LOGIN:
      return new WizHead('登录清风账号', '同步数据仍在本机加密后才上传', null);
    case WizStep.TEST:
      return new WizHead('测试连接', '保存存储设置并检查能否连上', WIZ_INFO_TEST);
    case WizStep.CONTENT:
      return new WizHead('同步内容', '词库、短语和设置始终同步', null);
    case WizStep.KEY:
      return remoteInit ? new WizHead('加入同步库', '粘贴其他设备上的同步密钥', WIZ_INFO_JOIN) :
        new WizHead(fromLink ? '创建同步库' : '生成同步密钥', '存储里还没有同步库', WIZ_INFO_CREATE);
    case WizStep.IDENTITY:
      return new WizHead('本机身份', '选择本机以什么身份加入', WIZ_INFO_IDENTITY);
    default:
      return new WizHead('设置完成', null, null);
  }
}

export function wizHead(step: WizStep, contentFirst: boolean, fromLink: boolean, remoteInit: boolean,
  reconfigure: boolean): WizHead {
  const h = wizHeadBase(step, fromLink, remoteInit, reconfigure);
  const n = wizStepNumber(step, contentFirst);
  return n === null ? h : new WizHead('第 ' + n + '/5 步 · ' + h.heading, h.lead, h.info);
}

/**
 * 向导底部主按钮的文字；null = 没有主按钮（登录步成功后自动往下走）。
 * 远端没有库、还没生成密钥时，主按钮就是「生成 / 建库」本身；生成后要勾「已保存」才能下一步
 */
export function wizPrimaryText(step: WizStep, remoteInit: boolean, hasNewKey: boolean, ownKey: boolean,
  fromLink: boolean): string | null {
  switch (step) {
    case WizStep.LOGIN:
      return null;
    case WizStep.IDENTITY:
      return '确定';
    case WizStep.DONE:
      return '完成';
    case WizStep.KEY:
      if (remoteInit || hasNewKey) {
        return '下一步';
      }
      if (fromLink) {
        return '创建同步库';
      }
      return ownKey ? '用这把密钥建库' : '生成同步密钥';
    default:
      return '下一步';
  }
}

export function wizPrimaryEnabled(step: WizStep, busy: boolean, testOk: boolean, remoteInit: boolean, hasNewKey: boolean,
  keyAck: boolean, idLoaded: boolean): boolean {
  if (busy) {
    return false;
  }
  switch (step) {
    case WizStep.TEST:
      return testOk;
    case WizStep.LOGIN:
      return false;
    case WizStep.KEY:
      return remoteInit || !hasNewKey || keyAck;
    case WizStep.IDENTITY:
      return idLoaded;
    default:
      return true;
  }
}

/** 「上一步」：有上一步可回、且没在显示刚生成的密钥（那时只能往前） */
export function wizShowBack(step: WizStep, hasNewKey: boolean): boolean {
  return backStep(step) !== null && !hasNewKey;
}

/** 身份选项「作为新设备」的副标题 */
export function idNewDeviceDesc(myId: string): string {
  return '改用新设备号（如 ' + myId + '-2），单独成组';
}

/** 完成页的一句话，按从哪一步结束区分 */
export function doneText(from: WizStep, mode: string): string {
  if (from === WizStep.KEY && mode === 'init') {
    return '同步已开启。本机是第一台设备，其他设备加入时粘贴刚才的同步密钥即可。';
  }
  if (from === WizStep.LOGIN && mode === 'relogin_off') {
    return '已重新登录。同步仍处于关闭状态，需要时在状态区打开。';
  }
  if (from === WizStep.LOGIN && mode === 'relogin') {
    return '已重新登录，同步会继续。';
  }
  if (from === WizStep.TEST || from === WizStep.LOGIN || from === WizStep.CONTENT) {
    return '本机此前已加入，同步已重新开启。';
  }
  if (from === WizStep.IDENTITY) {
    return '已确认本机身份，同步会在后台开始。';
  }
  return '已加入同步库，同步会在后台开始。';
}

/** 第 1 步的校验：要有存储地址；换了位置、或此前没有存储参数又没存过机密时要填密码。返回错误，null = 通过 */
export function checkWizardStorage(saved: SyncForm, current: SyncForm, hasSecret: boolean, secret: string): string | null {
  // 官方同步没有地址与密码，登录代替
  if (current.kind === BackendKind.OFFICIAL) {
    return null;
  }
  if (current.backendBlank) {
    return '请填写存储地址';
  }
  const need = backendLocationChanged(saved, current) || (saved.backendBlank && !hasSecret);
  if (secret.length === 0 && need) {
    return current.s3 ? '请填写 Secret' : '请填写密码';
  }
  return null;
}

/** 第 2 步：存设置（启用）→ 存密码 → 测试连接 → 读状态（看是否待确认身份）。官方同步从不发密码，同 bindSteps */
export function wizardTestSteps(form: SyncForm, secret: string): SyncStep[] {
  if (form.kind === BackendKind.OFFICIAL) {
    return bindSteps(form, form.officialAccountId, form.officialAccount);
  }
  // 未知存储类型不发机密：本机不知道它要什么凭据
  const sec: string | null = form.kind === BackendKind.UNKNOWN ? null : secretArgs(secret);
  const cmds: CommandStep[] = [];
  if (sec !== null) {
    cmds.push(new CommandStep('set_secret', sec));
  }
  cmds.push(new CommandStep('test_connection'));
  const steps = saveSteps(form.copy({ enabled: true }), cmds);
  steps.push(new ReadStatusStep());
  return steps;
}

/** 第 3 步：远端为空时生成同步密钥（ownKey 时用输入框里的那把），已有时粘贴同步密钥加入 */
export function wizardKeySteps(remoteInitialized: boolean, key: string, ownKey: boolean = false): SyncPlan {
  if (remoteInitialized) {
    return importKeySteps(key);
  }
  if (!ownKey) {
    return new PlanRun(createKeySteps());
  }
  const c = precheck(key);
  if (c instanceof CheckBad) {
    return new PlanInvalid((c as CheckBad).reason);
  }
  return new PlanRun([new CommandStep('create_key', createKeyArgs((c as CheckOk).key))]);
}

/** 建库步用不用输入框里的密钥：手动选了「使用已有密钥」，或来自配置文本且框里有密钥（清空则随机） */
export function useOwnKey(chosen: boolean, fromLink: boolean, key: string): boolean {
  return chosen || (fromLink && !isBlank(key));
}

/** 测试连接失败后能否「重试」（不再带密码）：这次没发新密码，或 set_secret（第 secretStep 步）已成功 */
export function canRetryTest(secretStep: number | null, failedAt: number): boolean {
  return secretStep === null || failedAt > secretStep;
}

// ───────────────────────────── 设备与分组 ─────────────────────────────

export function isSameClass(platform: string): boolean {
  return MOBILE_PLATFORMS.indexOf(platform) >= 0;
}

export function platformText(p: string): string {
  switch (p) {
    case 'windows':
      return 'Windows';
    case 'macos':
      return 'macOS';
    case 'linux':
      return 'Linux';
    case 'android':
      return 'Android';
    case 'harmonyos':
      return 'HarmonyOS';
    case 'harmonyos_pc':
      return 'HarmonyOS 电脑';
    case 'ios':
      return 'iOS';
    case '':
      return '未知平台';
    default:
      return p;
  }
}

/** 「最后在线」：今天 / 昨天带时分，更早显示日期；ts <= 0 视为未知 */
export function lastSeenText(ts: number, today: LocalDate, zone: SyncZone = SyncZone.system()): string {
  if (ts <= 0) {
    return '最后在线未知';
  }
  const t = zonedParts(ts, zone);
  const days = today.toEpochDay() - t.date.toEpochDay();
  if (days === 0) {
    return '今天 ' + formatHm(t);
  }
  if (days === 1) {
    return '昨天 ' + formatHm(t);
  }
  return formatDate(t.date);
}

export interface DeviceInit {
  name?: string;
  platform?: string;
  appVersion?: string;
  lastSeen?: number;
  isSelf?: boolean;
  readable?: boolean;
  group?: string;
  groupName?: string;
  removable?: boolean;
  outdated?: boolean;
}

export class SyncDevice {
  id: string;
  name: string = '';
  platform: string = '';
  appVersion: string = '';
  lastSeen: number = 0;
  isSelf: boolean = false;
  /** false = 设备信息解不开（别的密钥写的或已损坏），名称为空 */
  readable: boolean = true;
  group: string = '';
  groupName: string = '';
  /** 核心给的可否移除：本机与（未确认身份时）同号的条目不可移除；缺字段按不可移除 */
  removable: boolean = false;
  /** 该设备版本比本机旧（核心给的 outdated），需要更新 */
  outdated: boolean = false;

  constructor(id: string, init: DeviceInit = {}) {
    this.id = id;
    this.name = pickOr<string>(init.name, '');
    this.platform = pickOr<string>(init.platform, '');
    this.appVersion = pickOr<string>(init.appVersion, '');
    this.lastSeen = pickOr<number>(init.lastSeen, 0);
    this.isSelf = pickOr<boolean>(init.isSelf, false);
    this.readable = pickOr<boolean>(init.readable, true);
    this.group = pickOr<string>(init.group, '');
    this.groupName = pickOr<string>(init.groupName, '');
    this.removable = pickOr<boolean>(init.removable, false);
    this.outdated = pickOr<boolean>(init.outdated, false);
  }

  get title(): string {
    return this.readable && !isBlank(this.name) ? this.name : '未知设备（无法解密）';
  }

  /** 副标题：平台 · 版本 · 最后在线；不可读的设备没有平台与版本 */
  detail(today: LocalDate, zone: SyncZone = SyncZone.system()): string {
    const parts: string[] = [];
    if (this.readable) {
      parts.push(platformText(this.platform));
      if (this.appVersion.length > 0) {
        parts.push('v' + (this.appVersion.startsWith('v') ? this.appVersion.substring(1) : this.appVersion));
      }
      if (this.outdated) {
        parts.push('需要更新');
      }
    }
    parts.push(lastSeenText(this.lastSeen, today, zone));
    return parts.join(' · ');
  }
}

/** 本机排最前，其余按最后在线从新到旧（稳定排序） */
function compareSelfThenRecent(a: SyncDevice, b: SyncDevice): number {
  const s = (b.isSelf ? 1 : 0) - (a.isSelf ? 1 : 0);
  if (s !== 0) {
    return s;
  }
  return b.lastSeen - a.lastSeen;
}

/** 解析 `list_devices` 回执；本机排最前，其余按最后在线从新到旧。任何一项不是对象就整体当空（同安卓） */
export function parseDevices(json: string): SyncDevice[] {
  const root = parseJsonObject(json);
  if (root === null) {
    return [];
  }
  const arr = jsonArray(root, 'devices');
  if (arr === null) {
    return [];
  }
  const out: SyncDevice[] = [];
  for (let i = 0; i < arr.length; i++) {
    const o = asJsonObject(arr[i]);
    if (o === null) {
      return [];
    }
    const id = jsonString(o, 'id');
    if (id.length === 0) {
      continue;
    }
    out.push(new SyncDevice(id, {
      name: jsonString(o, 'name'),
      platform: jsonString(o, 'platform'),
      appVersion: jsonString(o, 'app_version'),
      lastSeen: jsonInt(o, 'last_seen'),
      isSelf: jsonBool(o, 'is_self'),
      readable: jsonBool(o, 'readable', true),
      group: jsonString(o, 'group'),
      groupName: jsonString(o, 'group_name'),
      removable: jsonBool(o, 'removable'),
      outdated: jsonBool(o, 'outdated'),
    }));
  }
  out.sort(compareSelfThenRecent);
  return out;
}

export class SyncGroup {
  id: string;
  /** 组内第一个非空组名；没有就用组号 */
  name: string;
  devices: SyncDevice[];
  isMine: boolean;

  constructor(id: string, name: string, devices: SyncDevice[], isMine: boolean) {
    this.id = id;
    this.name = name;
    this.devices = devices;
    this.isMine = isMine;
  }
}

function groupRecent(g: SyncGroup): number {
  let m = 0;
  for (let i = 0; i < g.devices.length; i++) {
    m = Math.max(m, g.devices[i].lastSeen);
  }
  return m;
}

/** 按组归并设备：本组在前，其余组按组内最近活跃从新到旧；组内本机在前，其余同样按最近活跃 */
export function groupDevices(devs: SyncDevice[], myGroup: string): SyncGroup[] {
  const byId = new Map<string, SyncDevice[]>();
  for (let i = 0; i < devs.length; i++) {
    const d = devs[i];
    const list = byId.get(d.group);
    if (list === undefined) {
      byId.set(d.group, [d]);
    } else {
      list.push(d);
    }
  }
  const groups: SyncGroup[] = [];
  byId.forEach((list: SyncDevice[], id: string) => {
    let name = id;
    for (let i = 0; i < list.length; i++) {
      if (list[i].groupName.length > 0) {
        name = list[i].groupName;
        break;
      }
    }
    const sorted = list.slice();
    sorted.sort(compareSelfThenRecent);
    groups.push(new SyncGroup(id, name, sorted, id === myGroup));
  });
  groups.sort((a: SyncGroup, b: SyncGroup) => {
    const m = (b.isMine ? 1 : 0) - (a.isMine ? 1 : 0);
    return m !== 0 ? m : groupRecent(b) - groupRecent(a);
  });
  return groups;
}

function groupSize(group: string, devs: SyncDevice[]): number {
  const gs = groupDevices(devs, group);
  for (let i = 0; i < gs.length; i++) {
    if (gs[i].id === group) {
      return gs[i].devices.length;
    }
  }
  return 0;
}

/** 本机区「同步组」的值：组名（没有就用组号）· N 台设备；名册还没到时不写台数 */
export function groupLine(group: string, groupName: string, devs: SyncDevice[]): string {
  const name = groupName.length > 0 ? groupName : group;
  const n = groupSize(group, devs);
  return n === 0 ? name : name + ' · ' + n + ' 台设备';
}

function readableSameClass(devs: SyncDevice[]): SyncDevice[] {
  const out: SyncDevice[] = [];
  for (let i = 0; i < devs.length; i++) {
    if (devs[i].readable && isSameClass(devs[i].platform)) {
      out.push(devs[i]);
    }
  }
  return out;
}

/** 「加入已有组」可选的组：与本机同类设备所在的其他组（不含本组、无组号的） */
export function joinableGroups(myGroup: string, devs: SyncDevice[]): SyncGroup[] {
  return groupDevices(readableSameClass(devs), myGroup).filter((g: SyncGroup) => g.id.length > 0 && g.id !== myGroup);
}

// ───────────────────────────── 本机身份 ─────────────────────────────

/** 确认本机身份时可选的做法 */
export abstract class IdentityChoice {
  readonly kind: string;

  constructor(kind: string) {
    this.kind = kind;
  }
}

/** 恢复为远端已有的某台设备（设备号） */
export class IdentityRestore extends IdentityChoice {
  dev: string;

  constructor(dev: string) {
    super('restore');
    this.dev = dev;
  }
}

export class IdentityNewDevice extends IdentityChoice {
  constructor() {
    super('new_device');
  }
}

/** 加入已有的组（组号） */
export class IdentityJoin extends IdentityChoice {
  group: string;

  constructor(group: string) {
    super('join');
    this.group = group;
  }
}

export class IdentityNewGroup extends IdentityChoice {
  constructor() {
    super('new_group');
  }
}

/**
 * 身份选项与默认项。远端已有本机设备号 → 恢复或另作新设备，默认项按核心的 sameIdDefault
 * （设备号由型号派生时同号多半是另一台同型号设备，默认作为新设备，免得顶替它）；
 * 否则列出同类（android）设备可恢复、它们所在的组可加入、或新建组，默认新建组。
 */
export function identityOptions(myId: string, devs: SyncDevice[],
  sameIdDefault: string = SAME_ID_NEW_DEVICE): SyncPair<IdentityChoice[], IdentityChoice> {
  for (let i = 0; i < devs.length; i++) {
    if (devs[i].readable && devs[i].id === myId) {
      const restore = new IdentityRestore(myId);
      const dflt: IdentityChoice = sameIdDefault === SAME_ID_NEW_DEVICE ? new IdentityNewDevice() : restore;
      return pair<IdentityChoice[], IdentityChoice>([restore, new IdentityNewDevice()], dflt);
    }
  }
  const same = readableSameClass(devs);
  same.sort((a: SyncDevice, b: SyncDevice) => b.lastSeen - a.lastSeen);
  const opts: IdentityChoice[] = [];
  for (let i = 0; i < same.length; i++) {
    opts.push(new IdentityRestore(same[i].id));
  }
  const gs = groupDevices(same, '');
  for (let i = 0; i < gs.length; i++) {
    if (gs[i].id.length > 0) {
      opts.push(new IdentityJoin(gs[i].id));
    }
  }
  opts.push(new IdentityNewGroup());
  return pair<IdentityChoice[], IdentityChoice>(opts, new IdentityNewGroup());
}

/** 所选身份对应的命令；撞号时核心自动加后缀 */
export function identityCommands(c: IdentityChoice): CommandStep[] {
  if (c instanceof IdentityRestore) {
    const a: JsonObject = emptyObj();
    a['dev'] = (c as IdentityRestore).dev;
    return [new CommandStep('claim_device', JSON.stringify(a))];
  }
  if (c instanceof IdentityJoin) {
    // 核心的 join_group 自己处理未确认的身份；先 confirm 会建出单人组，加入失败就卡住
    const a: JsonObject = emptyObj();
    a['group'] = (c as IdentityJoin).group;
    a['mode'] = 'theirs';
    return [new CommandStep('join_group', JSON.stringify(a))];
  }
  return [new CommandStep('confirm_identity')];
}

/** 身份选项的界面形态 */
export class IdentityView {
  /** 远端已有本机设备号时「恢复为 …（上次活跃：…）」的文案；空 = 列表形态 */
  mine: string = '';
  myId: string = '';
  /** 列表形态：可恢复的设备 (设备号, 文案)、可加入的组 (组号, 「组名 · N 台」) */
  devices: SyncPair<string, string>[] = [];
  groups: SyncPair<string, string>[] = [];
  /** 预选项：「本机」形态 0 = 恢复 / 1 = 作为新设备；列表形态 0 = 恢复 / 1 = 加入组 / 2 = 新建组 */
  defaultMode: number = 0;
  /** 预选项落在子列表里时的下标 */
  defaultSub: number = 0;
}

function findDevice(devs: SyncDevice[], id: string): SyncDevice | null {
  for (let i = 0; i < devs.length; i++) {
    if (devs[i].id === id) {
      return devs[i];
    }
  }
  return null;
}

export function identityView(opts: IdentityChoice[], dflt: IdentityChoice, myId: string, devs: SyncDevice[],
  today: LocalDate, zone: SyncZone = SyncZone.system()): IdentityView {
  const v = new IdentityView();
  v.myId = myId;
  if (opts.some((o: IdentityChoice) => o instanceof IdentityNewDevice)) {
    const me = findDevice(devs, myId);
    const seen = me !== null ? me.lastSeen : 0;
    v.mine = '恢复为 ' + myId + '（上次活跃：' + lastSeenText(seen, today, zone) + '）';
    v.defaultMode = dflt instanceof IdentityNewDevice ? 1 : 0;
    return v;
  }
  // 组的台数按名册里全部可读设备算（与设备区一致）：加入后同步的就是这一组
  const readable = devs.filter((d: SyncDevice) => d.readable);
  const groups = groupDevices(readable, '');
  for (let i = 0; i < opts.length; i++) {
    const o = opts[i];
    if (o instanceof IdentityRestore) {
      const dev = (o as IdentityRestore).dev;
      const d = findDevice(devs, dev);
      if (d !== null) {
        v.devices.push(pair(dev, d.title + '（' + dev + '） · ' + d.detail(today, zone)));
      }
    } else if (o instanceof IdentityJoin) {
      const gid = (o as IdentityJoin).group;
      let g: SyncGroup | null = null;
      for (let k = 0; k < groups.length; k++) {
        if (groups[k].id === gid) {
          g = groups[k];
          break;
        }
      }
      v.groups.push(pair(gid, (g !== null ? g.name : gid) + ' · ' + (g !== null ? g.devices.length : 0) + ' 台'));
    }
  }
  if (dflt instanceof IdentityRestore) {
    const dev = (dflt as IdentityRestore).dev;
    v.defaultMode = 0;
    v.defaultSub = Math.max(v.devices.findIndex((p: SyncPair<string, string>) => p.first === dev), 0);
  } else if (dflt instanceof IdentityJoin) {
    const gid = (dflt as IdentityJoin).group;
    v.defaultMode = 1;
    v.defaultSub = Math.max(v.groups.findIndex((p: SyncPair<string, string>) => p.first === gid), 0);
  } else {
    v.defaultMode = 2;
    v.defaultSub = 0;
  }
  return v;
}

/** 界面上的选择 → 身份；下标对不上时不猜（null） */
export function identityPick(v: IdentityView, mode: number, dev: number, group: number): IdentityChoice | null {
  if (v.mine.length > 0) {
    if (mode === 0) {
      return new IdentityRestore(v.myId);
    }
    return mode === 1 ? new IdentityNewDevice() : null;
  }
  if (mode === 0) {
    return dev >= 0 && dev < v.devices.length ? new IdentityRestore(v.devices[dev].first) : null;
  }
  if (mode === 1) {
    return group >= 0 && group < v.groups.length ? new IdentityJoin(v.groups[group].first) : null;
  }
  return mode === 2 ? new IdentityNewGroup() : null;
}

// ───────────────────────────── 改号与更换组 ─────────────────────────────

/** 校验并规整设备名：去首尾空白，超长拒绝（不静默截断）。返回 (规整后的值, 错误) */
export function checkDeviceName(name: string): SyncPair<string, string | null> {
  const n = name.trim();
  return codePointCount(n) > DEVICE_NAME_MAX ? pair<string, string | null>(n, '设备名称不能超过 ' + DEVICE_NAME_MAX + ' 个字') :
    pair<string, string | null>(n, null);
}

/** 校验设备号：[a-z0-9-]、1–24 个、不以 - 开头或结尾 */
export function checkDeviceId(id: string): SyncPair<string, string | null> {
  const s = id.trim();
  let err: string | null = null;
  if (s.length === 0 || s.length > DEVICE_ID_MAX) {
    err = '设备号要 1 到 ' + DEVICE_ID_MAX + ' 个字符';
  } else {
    let ok = true;
    for (let i = 0; i < s.length; i++) {
      const c = s.charAt(i);
      if (!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c === '-')) {
        ok = false;
        break;
      }
    }
    if (!ok) {
      err = '设备号只能用小写字母、数字和短横线';
    } else if (s.startsWith('-') || s.endsWith('-')) {
      err = '设备号不能以短横线开头或结尾';
    }
  }
  return pair<string, string | null>(s, err);
}

/** 改设备号：变了发 `rename_device`，没变为空 */
export function deviceIdSteps(curId: string, newId: string): SyncPlan {
  const c = checkDeviceId(newId);
  if (c.second !== null) {
    return new PlanInvalid(c.second);
  }
  if (c.first === curId) {
    return new PlanRun([]);
  }
  const a: JsonObject = emptyObj();
  a['id'] = c.first;
  return new PlanRun([new CommandStep('rename_device', JSON.stringify(a))]);
}

/** 改显示名称：变了写设置，没变为空 */
export function deviceNameSteps(saved: SyncForm, newName: string): SyncPlan {
  const c = checkDeviceName(newName);
  if (c.second !== null) {
    return new PlanInvalid(c.second);
  }
  return new PlanRun(c.first === saved.deviceName.trim() ? [] :
    [new SetSettingsStep(saved.copy({ deviceName: c.first }).toSettingsJson())]);
}

/** 同步页里点开对话框改的单个值：标题、输入框标签、对话框里的一句说明、出错时的动作名 */
export class EditField {
  readonly title: string;
  readonly label: string;
  readonly hint: string;
  readonly action: string;

  private constructor(title: string, label: string, hint: string, action: string) {
    this.title = title;
    this.label = label;
    this.hint = hint;
    this.action = action;
  }

  static readonly NAME: EditField = new EditField('显示名称', '留空用系统设备名', '其他设备上看到的本机名字', '修改显示名称');
  static readonly DEVICE_ID: EditField =
    new EditField('设备号', '小写字母、数字、短横线', '区分同一存储里的各台设备；与另一台撞号时给本机换一个', '修改设备号');
  static readonly GROUP_NEW: EditField =
    new EditField('新建独立组', '组名（可不填）', '本机退出当前组，单独成组', '新建独立组');
  static readonly GROUP_RENAME: EditField =
    new EditField('重命名本组', '新的组名', '只改组的显示名，组内设备不变', '重命名本组');

  static readonly entries: EditField[] =
    [EditField.NAME, EditField.DEVICE_ID, EditField.GROUP_NEW, EditField.GROUP_RENAME];
}

/** 对话框打开时的初值 */
export function fieldInitial(f: EditField, device: string, saved: SyncForm, groupName: string): string {
  if (f === EditField.NAME) {
    return saved.deviceName;
  }
  if (f === EditField.DEVICE_ID) {
    return device;
  }
  return f === EditField.GROUP_RENAME ? groupName : '';
}

/** 对话框「确定」要发的步骤；没变为空（直接关框），不合法给原因（显示在框内） */
export function fieldPlan(f: EditField, input: string, device: string, saved: SyncForm, groupName: string): SyncPlan {
  if (f === EditField.NAME) {
    return deviceNameSteps(saved, input);
  }
  if (f === EditField.DEVICE_ID) {
    return device.length === 0 ? new PlanInvalid('还没读到本机设备号，请稍后再试') : deviceIdSteps(device, input);
  }
  const rename = f === EditField.GROUP_RENAME;
  const c = checkGroupName(input, rename);
  if (c.second !== null) {
    return new PlanInvalid(c.second);
  }
  if (!rename) {
    return new PlanRun(groupChangeCommands(new GroupNewGroup(c.first)));
  }
  return new PlanRun(c.first === groupName.trim() ? [] : groupChangeCommands(new GroupRename(c.first)));
}

/** 校验组名：去首尾空白，超长拒绝；required 时不能为空 */
export function checkGroupName(name: string, required: boolean): SyncPair<string, string | null> {
  const n = name.trim();
  let err: string | null = null;
  if (required && n.length === 0) {
    err = '组名不能为空';
  } else if (codePointCount(n) > GROUP_NAME_MAX) {
    err = '组名不能超过 ' + GROUP_NAME_MAX + ' 个字';
  }
  return pair<string, string | null>(n, err);
}

/** 更换组的三种做法 */
export abstract class GroupChange {
  readonly kind: string;

  constructor(kind: string) {
    this.kind = kind;
  }
}

/** 加入已有组；theirs = 用组内设置替换本机，否则用本机替换组内 */
export class GroupJoin extends GroupChange {
  group: string;
  theirs: boolean;

  constructor(group: string, theirs: boolean) {
    super('join');
    this.group = group;
    this.theirs = theirs;
  }
}

/** 退出成新的独立组，组名可空 */
export class GroupNewGroup extends GroupChange {
  name: string;

  constructor(name: string) {
    super('new_group');
    this.name = name;
  }
}

export class GroupRename extends GroupChange {
  name: string;

  constructor(name: string) {
    super('rename');
    this.name = name;
  }
}

export function groupChangeCommands(c: GroupChange): CommandStep[] {
  if (c instanceof GroupJoin) {
    const j = c as GroupJoin;
    const a: JsonObject = emptyObj();
    a['group'] = j.group;
    a['mode'] = j.theirs ? 'theirs' : 'mine';
    return [new CommandStep('join_group', JSON.stringify(a))];
  }
  if (c instanceof GroupNewGroup) {
    const n = (c as GroupNewGroup).name;
    if (n.length === 0) {
      return [new CommandStep('leave_group', '{}')];
    }
    const a: JsonObject = emptyObj();
    a['name'] = n;
    return [new CommandStep('leave_group', JSON.stringify(a))];
  }
  const a: JsonObject = emptyObj();
  a['name'] = (c as GroupRename).name;
  return [new CommandStep('set_group_name', JSON.stringify(a))];
}

/** 加入已有组前的确认文案 */
export function joinConfirmText(theirs: boolean): string {
  return theirs ? '本机设置将被组内设置替换（已备份）' : '组内其他设备的设置将被本机替换';
}

/** 同步组页顶部的当前组：组名（没有用组号）· N 台；名册没到时只写组名 */
export function currentGroupLine(group: string, groupName: string, devs: SyncDevice[]): string {
  const name = groupName.length > 0 ? groupName : group;
  const n = groupSize(group, devs);
  return n === 0 ? name : name + ' · ' + n + ' 台';
}

/** 「加入其他组」行的说明 */
export function joinableSummary(n: number): string {
  return n === 0 ? '没有可加入的其他组' : n + ' 个组可加入';
}

/** 「显示名称」行的值：名册里的显示名，还没有时退回设置里的名称 */
export function displayName(s: SyncStatus, saved: SyncForm): string {
  const a = s.deviceName.trim();
  if (a.length > 0) {
    return a;
  }
  const b = saved.deviceName.trim();
  return b.length > 0 ? b : '未设置';
}

/** 传给核心的型号：厂商 + 型号；型号已以厂商名开头时不重复（如 Google Pixel 8 而非 Google Google Pixel 8） */
export function deviceModel(manufacturer: string, model: string): string {
  const m = manufacturer.trim();
  const d = model.trim();
  if (m.length === 0 || d.toLowerCase().startsWith(m.toLowerCase())) {
    return d;
  }
  return (m + ' ' + d).trim();
}

// ───────────────────────────── 配置文本 ─────────────────────────────

/** 零宽与不换行类字符之外，Kotlin `isWhitespace` 认的空白（含 U+001C-001F） */
function isLinkNoise(c: number): boolean {
  if (c === 0x20 || (c >= 0x09 && c <= 0x0D) || (c >= 0x1C && c <= 0x1F)) {
    return true;
  }
  if (c === 0x00A0 || c === 0x3000 || c === 0x1680 || (c >= 0x2000 && c <= 0x200A) || c === 0x2028 ||
    c === 0x2029 || c === 0x202F || c === 0x205F || c === 0x0085) {
    return true;
  }
  return c === 0x200B || c === 0x200C || c === 0x200D || c === 0x2060 || c === 0xFEFF;
}

/** 去掉空白与零宽字符后的小写形态：与核心的宽松解析一致（聊天软件会插空格、换行） */
function linkCompact(text: string): string {
  let out = '';
  for (let i = 0; i < text.length; i++) {
    if (!isLinkNoise(text.charCodeAt(i))) {
      out += text.charAt(i);
    }
  }
  return out.toLowerCase();
}

/** 粘贴的文本里是否有配置文本（前缀前面可以有别的文字） */
export function looksLikeLink(text: string): boolean {
  return linkCompact(text).includes(LINK_PREFIX);
}

/** 配置文本设了口令（提前显示口令框；以 inspect_link 的结论为准） */
export function linkNeedsPassphrase(text: string): boolean {
  const c = linkCompact(text);
  const i = c.indexOf(LINK_PREFIX);
  return i >= 0 && c.startsWith(LINK_ENCRYPTED, i + LINK_PREFIX.length);
}

/** 口令规则（同核心）：去首尾空白后为空当不加口令，否则至少 PASSPHRASE_MIN 个字符。返回错误，null = 可用 */
export function checkPassphrase(p: string): string | null {
  const t = p.trim();
  return t.length === 0 || codePointCount(t) >= PASSPHRASE_MIN ? null : '口令至少 ' + PASSPHRASE_MIN + ' 个字符';
}

/** `export_link` 的参数：口令留空不加密（不发该字段）。口令原样，不去空白 */
export function exportLinkArgs(passphrase: string): string {
  if (isBlank(passphrase)) {
    return '{}';
  }
  const a: JsonObject = emptyObj();
  a['passphrase'] = passphrase;
  return JSON.stringify(a);
}

/** 导出前的校验与步骤 */
export function exportLinkSteps(passphrase: string): SyncPlan {
  const err = checkPassphrase(passphrase);
  if (err !== null) {
    return new PlanInvalid(err);
  }
  return new PlanRun([new CommandStep('export_link', exportLinkArgs(passphrase))]);
}

/** 导出回执：(配置文本, 是否加了口令)；没有文本为 null */
export function exportReply(json: string): SyncPair<string, boolean> | null {
  const o = parseJsonObject(json);
  if (o === null) {
    return null;
  }
  const link = jsonString(o, 'link');
  return link.length > 0 ? pair(link, jsonBool(o, 'encrypted')) : null;
}

/** 复制成功的提示，按有没有口令区分 */
export function exportCopiedText(encrypted: boolean): string {
  return encrypted ? '已复制配置文本（已加口令），导入时要输入同一个口令；粘贴后请清空剪贴板' :
    '已复制配置文本（未加口令），粘贴后请清空剪贴板';
}

function linkArgs(text: string, passphrase: string): string {
  const a: JsonObject = emptyObj();
  a['link'] = text;
  a['reveal'] = true;
  if (passphrase.length > 0) {
    a['passphrase'] = passphrase;
  }
  return JSON.stringify(a);
}

/** 解析配置文本：只解析不连接，带 `reveal` 取回存储密码与同步密钥，用来预填向导。口令框没显示时不带口令 */
export function inspectLinkSteps(text: string, passphrase: string): SyncPlan {
  if (isBlank(text)) {
    return new PlanInvalid('请粘贴配置文本');
  }
  if (!looksLikeLink(text)) {
    return new PlanInvalid(LINK_ERR_BROKEN);
  }
  return new PlanRun([new CommandStep('inspect_link', linkArgs(text, passphrase))]);
}

/** 导入配置文本后向导的起点：预填的存储表单、存储密码、同步密钥、官方账号 */
export class LinkStart {
  form: SyncForm;
  secret: string;
  key: string;
  expectAccount: string | null;

  constructor(form: SyncForm, secret: string, key: string, expectAccount: string | null) {
    this.form = form;
    this.secret = secret;
    this.key = key;
    this.expectAccount = expectAccount;
  }
}

/** 把解析结果铺到向导第 1 步：表单在 base（已保存的设置）上改存储字段，其余（间隔、内容等）原样保留 */
export function linkStart(p: LinkInspectOk, base: SyncForm): LinkStart {
  let f: SyncForm;
  let expect: string | null = null;
  if (p.backendKind === BackendKind.OFFICIAL) {
    f = base.copy({
      kind: p.backendKind,
      officialAccountId: p.accountId,
      officialAccount: p.location,
      skipCertVerify: false,
    });
    const id = p.accountId.trim();
    expect = id.length > 0 ? id : null;
  } else if (p.backendKind === BackendKind.S3) {
    f = base.copy({
      kind: p.backendKind,
      s3Endpoint: p.endpoint,
      s3Region: p.region,
      s3Bucket: p.bucket,
      s3Prefix: p.prefix,
      s3AccessKeyId: p.account,
      s3PathStyle: p.pathStyle,
      skipCertVerify: p.skipCertVerify,
    });
  } else {
    f = base.copy({ kind: p.backendKind, wdUrl: p.location, wdUser: p.account, skipCertVerify: p.skipCertVerify });
  }
  return new LinkStart(f, p.secret, p.key, expect);
}

/** inspect_link 的结论 */
export abstract class LinkInspect {
  readonly kind: string;

  constructor(kind: string) {
    this.kind = kind;
  }
}

export interface LinkDetailInit {
  endpoint?: string;
  region?: string;
  bucket?: string;
  prefix?: string;
  pathStyle?: boolean;
  secret?: string;
  key?: string;
}

/** 解析成功：确认框里显示存储信息；secret / key 只用来预填向导，不显示、不写日志 */
export class LinkInspectOk extends LinkInspect {
  encrypted: boolean;
  /** 存储类型（安卓 `LinkInspect.Ok.kind`；基类的 kind 是判别字段，故另名） */
  backendKind: BackendKind;
  /** WebDAV 地址；S3 为 endpoint · bucket[/prefix]；官方同步为打码邮箱 */
  location: string;
  /** WebDAV 用户名或 S3 Access Key ID */
  account: string;
  skipCertVerify: boolean;
  /** 官方同步的账号号（登录时作期望账号），其余为空 */
  accountId: string;
  /** S3 的各字段（location 是拼好的显示串） */
  endpoint: string;
  region: string;
  bucket: string;
  prefix: string;
  pathStyle: boolean;
  /** 存储密码，仅 reveal 解析才有，可为空 */
  secret: string;
  /** 同步密钥，仅 reveal 解析才有 */
  key: string;

  constructor(encrypted: boolean, kind: BackendKind, location: string, account: string, skipCertVerify: boolean,
    accountId: string = '', detail: LinkDetailInit = {}) {
    super('ok');
    this.encrypted = encrypted;
    this.backendKind = kind;
    this.location = location;
    this.account = account;
    this.skipCertVerify = skipCertVerify;
    this.accountId = accountId;
    this.endpoint = pickOr<string>(detail.endpoint, '');
    this.region = pickOr<string>(detail.region, '');
    this.bucket = pickOr<string>(detail.bucket, '');
    this.prefix = pickOr<string>(detail.prefix, '');
    this.pathStyle = pickOr<boolean>(detail.pathStyle, false);
    this.secret = pickOr<string>(detail.secret, '');
    this.key = pickOr<string>(detail.key, '');
  }

  withSkipCertVerify(skip: boolean): LinkInspectOk {
    const d: LinkDetailInit = {
      endpoint: this.endpoint,
      region: this.region,
      bucket: this.bucket,
      prefix: this.prefix,
      pathStyle: this.pathStyle,
      secret: this.secret,
      key: this.key,
    };
    return new LinkInspectOk(this.encrypted, this.backendKind, this.location, this.account, skip, this.accountId, d);
  }
}

/** 要口令（没给或给错了）：显示口令框并提示 */
export class LinkInspectNeedPassphrase extends LinkInspect {
  message: string;

  constructor(message: string) {
    super('need_passphrase');
    this.message = message;
  }
}

/** 不完整、版本过新等：改了文本才有用 */
export class LinkInspectBad extends LinkInspect {
  message: string;

  constructor(message: string) {
    super('bad');
    this.message = message;
  }
}

export function parseInspect(json: string): LinkInspect {
  const o = parseJsonObject(json);
  if (o === null) {
    return new LinkInspectBad(LINK_ERR_BROKEN);
  }
  const code = jsonString(o, 'error_code');
  const errRaw = jsonString(o, 'error');
  const err = errRaw.length > 0 ? errRaw : LINK_ERR_BROKEN;
  if (code === 'need_passphrase' || code === 'bad_passphrase') {
    return new LinkInspectNeedPassphrase(err);
  }
  if (code.length > 0) {
    return new LinkInspectBad(err);
  }
  const bo = jsonObject(o, 'backend');
  const b: JsonObject = bo !== null ? bo : emptyObj();
  const kind = BackendKind.of(jsonString(b, 'type'));
  const s3 = kind === BackendKind.S3;
  const official = kind === BackendKind.OFFICIAL;
  // 核心会把未知类型报成 too_new；万一没报，同样按版本过新提示
  if (kind === BackendKind.UNKNOWN) {
    return new LinkInspectBad(LINK_ERR_TOO_NEW);
  }
  let location: string;
  if (official) {
    location = jsonString(b, 'account');
  } else if (s3) {
    const prefix = jsonString(b, 'prefix');
    location = jsonString(b, 'endpoint') + ' · ' + jsonString(b, 'bucket') + (prefix.length === 0 ? '' : '/' + prefix);
  } else {
    location = jsonString(b, 'url');
  }
  const detail: LinkDetailInit = {
    endpoint: s3 ? jsonString(b, 'endpoint') : '',
    region: s3 ? jsonString(b, 'region') : '',
    bucket: s3 ? jsonString(b, 'bucket') : '',
    prefix: s3 ? jsonString(b, 'prefix') : '',
    pathStyle: s3 && jsonBool(b, 'path_style'),
    secret: jsonString(o, 'secret'),
    key: jsonString(o, 'key'),
  };
  return new LinkInspectOk(
    jsonBool(o, 'encrypted'),
    kind,
    location,
    official ? '' : (s3 ? jsonString(b, 'access_key_id') : jsonString(b, 'user')),
    jsonBool(o, 'skip_cert_verify'),
    official ? jsonString(b, 'account_id') : '',
    detail,
  );
}

/** 导入前的确认文案；configured = 本机已配置同步，要换掉 */
export function importConfirmText(p: LinkInspectOk, configured: boolean): string {
  const lines: string[] = [p.backendKind.label + '：' + p.location];
  if (p.backendKind !== BackendKind.OFFICIAL) {
    lines.push((p.backendKind === BackendKind.S3 ? 'Access Key ID：' : '用户名：') + p.account);
  }
  if (p.skipCertVerify && p.backendKind !== BackendKind.OFFICIAL) {
    lines.push('跳过证书验证：是');
  }
  lines.push('');
  lines.push(LINK_TRUST_WARN);
  if (configured) {
    lines.push(LINK_REPLACE_WARN);
  }
  return lines.join('\n');
}

/** 导入失败的文案与是否只是提示：结果未知、正忙不算失败；解析类与密钥不对原样；其余带动作名 */
export function importLinkFailure(e: string): SyncPair<string, boolean> {
  const t = e.trim();
  if (t === IMPORT_UNKNOWN) {
    return pair(IMPORT_UNKNOWN, true);
  }
  if (t === LINK_ERR_BROKEN || t === LINK_ERR_NEED_PASSPHRASE || t === LINK_ERR_BAD_PASSPHRASE ||
    t === LINK_ERR_TOO_NEW || t === WRONG_KEY || t === LINK_NEED_LOGIN || t === LINK_ERR_OTHER_ACCOUNT) {
    return pair(t, false);
  }
  // 配置其实已导入，只是读回设置失败：原文显示，不加「导入失败」前缀
  if (t.startsWith(LINK_IMPORT_ADOPT_FAILED)) {
    return pair(t, false);
  }
  return failureText('导入配置文本', e);
}

// ───────────────────────────── 子页路由 ─────────────────────────────

/**
 * 同步页的子页：title 即路由名与标题栏文字，走设置页统一的导航（进出动画、返回保留滚动位置）。
 * parent 非空的是二级子页（路由的 detail 层），只从它的上级进入，返回回到上级
 */
export class SyncFlow {
  readonly title: string;
  readonly parent: SyncFlow | null;

  private constructor(title: string, parent: SyncFlow | null = null) {
    this.title = title;
    this.parent = parent;
  }

  static readonly WIZARD: SyncFlow = new SyncFlow('配置向导');
  static readonly LINK_IMPORT: SyncFlow = new SyncFlow('从配置文本导入');
  static readonly LINK_EXPORT: SyncFlow = new SyncFlow('导出配置文本');
  static readonly IDENTITY: SyncFlow = new SyncFlow('确认本机身份');
  static readonly GROUP: SyncFlow = new SyncFlow('同步组');
  static readonly GROUP_JOIN: SyncFlow = new SyncFlow('加入其他组', SyncFlow.GROUP);
  static readonly KEY_VIEW: SyncFlow = new SyncFlow('同步密钥');
  static readonly RESET: SyncFlow = new SyncFlow('重置远端');
  static readonly DEVICES: SyncFlow = new SyncFlow('设备列表');
  static readonly PURGE: SyncFlow = new SyncFlow('清除已移除设备的数据', SyncFlow.DEVICES);
  static readonly USAGE: SyncFlow = new SyncFlow('空间占用');
  static readonly PAIR: SyncFlow = new SyncFlow('设备配对');
  static readonly PAIR_HOST: SyncFlow = new SyncFlow('添加设备', SyncFlow.PAIR);
  static readonly CLIP_OPTIONS: SyncFlow = new SyncFlow('更多选项');
  static readonly TRANSFER: SyncFlow = new SyncFlow('互传记录');

  static readonly entries: SyncFlow[] = [
    SyncFlow.WIZARD, SyncFlow.LINK_IMPORT, SyncFlow.LINK_EXPORT, SyncFlow.IDENTITY, SyncFlow.GROUP,
    SyncFlow.GROUP_JOIN, SyncFlow.KEY_VIEW, SyncFlow.RESET, SyncFlow.DEVICES, SyncFlow.PURGE, SyncFlow.USAGE,
    SyncFlow.PAIR, SyncFlow.PAIR_HOST, SyncFlow.CLIP_OPTIONS, SyncFlow.TRANSFER,
  ];

  static of(title: string | null): SyncFlow | null {
    for (let i = 0; i < SyncFlow.entries.length; i++) {
      if (SyncFlow.entries[i].title === title) {
        return SyncFlow.entries[i];
      }
    }
    return null;
  }

  /** 当前子页：二级子页取 detail，否则取 sub */
  static current(sub: string | null, detail: string | null): SyncFlow | null {
    return SyncFlow.of(detail !== null ? detail : sub);
  }

  /** 打开 f 后的 (sub, detail)：二级子页挂在它的上级之下，一级子页清掉 detail */
  static openFrom(f: SyncFlow): SyncPair<string, string | null> {
    const p = f.parent;
    return p !== null ? pair<string, string | null>(p.title, f.title) : pair<string, string | null>(f.title, null);
  }

  /** 关闭当前子页后的 (sub, detail)：二级回上级，一级回主页面 */
  static up(sub: string | null, detail: string | null): SyncPair<string | null, string | null> {
    return detail !== null ? pair<string | null, string | null>(sub, null) : pair<string | null, string | null>(null, null);
  }
}
