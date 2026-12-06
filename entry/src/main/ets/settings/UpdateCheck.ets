// 「关于 → 检查更新」的解析与版本比较（移植自安卓 settings/UpdateCheck.kt）。
//
// 只在用户点了「检查更新」才联网：启动、打开设置页、键盘工作时都不会发任何请求。请求就是对官网静态文件的
// 一次 GET，不带输入内容，也不带设备标识。不自己下载安装：发现新版本只把 APK 直链交给浏览器。
//
// 清单与电脑版同构：顶层是最新正式版，更新的预发布放在 `beta` 子对象。默认只看正式版；
// 用户打开「接收测试版更新」（或当前装的本来就是测试构建）才把 `beta` 算进候选。
//
// 网络（安卓的 fetch / check 里的 HTTP 部分）留给 UI 层：它取回响应正文后调 evaluateUpdate，
// 并按下面两个常量约束超时与大小、按两条失败文案提示用户。

import { TomlTable, asTable } from '../common/Toml';
import { toIntOrNull } from './ItemValues';

/** 文档站产物里的 latest-android.json。用站点域名本身，不依赖 dl 域的路径改写 */
export const UPDATE_ENDPOINT: string = 'https://windinput.com/latest-android.json';

export const UPDATE_TIMEOUT_MS: number = 8000;

/** 元数据只有几百字节；对方异常返回大文件（或把 HTML 回落页当 JSON）时早点放弃 */
export const UPDATE_MAX_BYTES: number = 64 * 1024;

/** 网络层失败时给用户看的原因（UI 层按异常种类选） */
export const UPDATE_FAIL_NETWORK: string = '网络不可用或被系统限制联网';
export const UPDATE_FAIL_PERMISSION: string = '没有网络权限';
const UPDATE_FAIL_UNPARSABLE: string = '官网返回的内容无法识别，稍后再试';

export class Latest {
  version: string;
  apkUrl: string;
  size: number;
  releaseNotesUrl: string;
  /** 文档站清单里的 `beta` 子对象（比正式版更新的预发布）；顶层的正式版里才有 */
  beta: Latest | null;

  constructor(version: string, apkUrl: string, size: number, releaseNotesUrl: string, beta: Latest | null = null) {
    this.version = version;
    this.apkUrl = apkUrl;
    this.size = size;
    this.releaseNotesUrl = releaseNotesUrl;
    this.beta = beta;
  }

  get isBeta(): boolean {
    return substringBefore(this.version, '+').includes('-');
  }
}

export enum UpdateResultKind {
  UP_TO_DATE,
  AVAILABLE,
  FAILED,
}

/** 检查结果：UP_TO_DATE 看 current / latestVersion，AVAILABLE 看 latest，FAILED 看 reason */
export class UpdateResult {
  kind: UpdateResultKind;
  current: string = '';
  latestVersion: string = '';
  latest: Latest | null = null;
  reason: string = '';

  constructor(kind: UpdateResultKind) {
    this.kind = kind;
  }

  static upToDate(current: string, latestVersion: string): UpdateResult {
    const r = new UpdateResult(UpdateResultKind.UP_TO_DATE);
    r.current = current;
    r.latestVersion = latestVersion;
    return r;
  }

  static available(latest: Latest): UpdateResult {
    const r = new UpdateResult(UpdateResultKind.AVAILABLE);
    r.latest = latest;
    return r;
  }

  static failed(reason: string): UpdateResult {
    const r = new UpdateResult(UpdateResultKind.FAILED);
    r.reason = reason;
    return r;
  }
}

/** 取回响应正文之后的判定（安卓 check() 里 fetch 以后的部分） */
export function evaluateUpdate(body: string, currentVersion: string, includeBeta: boolean): UpdateResult {
  const latest = parseLatest(body);
  if (latest === null) {
    return UpdateResult.failed(UPDATE_FAIL_UNPARSABLE);
  }
  const pick = pickLatest(latest, includeBeta);
  return isNewer(currentVersion, pick.version) ? UpdateResult.available(pick)
    : UpdateResult.upToDate(currentVersion, pick.version);
}

function substringBefore(s: string, ch: string): string {
  const i = s.indexOf(ch);
  return i < 0 ? s : s.substring(0, i);
}

/** JSONObject.getString：字符串原样，数字 / 布尔转文字，缺失或 null 返回 null（安卓会抛，这里由调用方判） */
function jsonString(o: TomlTable, key: string): string | null {
  const v: Object | undefined = o[key];
  if (v === undefined || v === null) {
    return null;
  }
  if (typeof v === 'string' || typeof v === 'number' || typeof v === 'boolean') {
    return v.toString();
  }
  return null;
}

/** JSONObject.optLong：数字取整，数字文本解析，其余 0 */
function jsonLong(o: TomlTable, key: string): number {
  const v: Object | undefined = o[key];
  if (typeof v === 'number') {
    return Math.trunc(v as number);
  }
  if (typeof v === 'string') {
    const n = Number(v as string);
    return Number.isNaN(n) || (v as string).trim().length === 0 ? 0 : Math.trunc(n);
  }
  return 0;
}

function parseObject(o: TomlTable): Latest | null {
  const version = jsonString(o, 'version');
  const apk = jsonString(o, 'apkUrl');
  if (version === null || apk === null) {
    return null;
  }
  if (version.trim().length === 0 || !apk.startsWith('https://')) {
    return null;
  }
  // beta 条目坏了就当没有，不连累正式版
  const betaObj = asTable(o['beta']);
  const beta = betaObj === null ? null : parseObject(betaObj);
  return new Latest(version, apk, jsonLong(o, 'size'), jsonString(o, 'releaseNotesUrl') ?? '', beta);
}

/** 解析失败（含静态托管回落成 HTML 首页的情况）返回 null。只认 https 的 APK 直链。 */
export function parseLatest(json: string): Latest | null {
  let root: Object;
  try {
    root = JSON.parse(json) as Object;
  } catch (e) {
    return null;
  }
  const o = asTable(root);
  return o === null ? null : parseObject(o);
}

/** 候选里取最新的：开了测试版且 beta 比顶层新才选 beta */
export function pickLatest(latest: Latest, includeBeta: boolean): Latest {
  const beta = includeBeta ? latest.beta : null;
  if (beta === null) {
    return latest;
  }
  return isNewer(latest.version, beta.version) ? beta : latest;
}

/**
 * latest 是否比 current 新，按 semver 优先级：先比 `主.次.补丁`；核心相同时正式版新于预发布，
 * 预发布按 `.` 分段逐段比（数字段按数值，数字段小于字母段，字母段按字典序：alpha < beta < dev < rc，
 * 段多的大）。`+构建` 部分忽略。解析不出来的当作「不更新」，宁可漏提示也不误导。
 */
export function isNewer(current: string, latest: string): boolean {
  const c = parseVersion(current);
  if (c === null) {
    return false;
  }
  const l = parseVersion(latest);
  if (l === null) {
    return false;
  }
  return compareVersion(l, c) > 0;
}

class Ver {
  core: number[];
  pre: string[] | null;

  constructor(core: number[], pre: string[] | null) {
    this.core = core;
    this.pre = pre;
  }
}

function parseVersion(v: string): Ver | null {
  let s = v.trim();
  if (s.startsWith('v')) {
    s = s.substring(1);
  }
  s = substringBefore(s, '+');
  const nums: number[] = [];
  for (const part of substringBefore(s, '-').split('.')) {
    const n = toIntOrNull(part);
    if (n === null) {
      return null;
    }
    nums.push(n);
  }
  let pre: string[] | null = null;
  const dash = s.indexOf('-');
  if (dash >= 0) {
    pre = s.substring(dash + 1).split('.');
    if (pre.some((p: string) => p.length === 0)) {
      return null;
    }
  }
  return new Ver(nums, pre);
}

/** Kotlin `toLongOrNull()`（超过 2^53 的部分精度有损，预发布段里不会有这么大的数） */
function toLongOrNull(s: string): number | null {
  if (!/^[+-]?\d+$/.test(s)) {
    return null;
  }
  const n = Number(s);
  return Math.abs(n) < 9.223372036854775807e18 ? n : null;
}

function cmp(a: number, b: number): number {
  return a < b ? -1 : (a > b ? 1 : 0);
}

function compareVersion(a: Ver, b: Ver): number {
  const len = Math.max(a.core.length, b.core.length);
  for (let i = 0; i < len; i++) {
    const d = cmp(i < a.core.length ? a.core[i] : 0, i < b.core.length ? b.core[i] : 0);
    if (d !== 0) {
      return d;
    }
  }
  const ap = a.pre;
  const bp = b.pre;
  if (ap === null && bp === null) {
    return 0;
  }
  if (ap === null) {
    return 1;
  }
  if (bp === null) {
    return -1;
  }
  const n = Math.min(ap.length, bp.length);
  for (let i = 0; i < n; i++) {
    const x = ap[i];
    const y = bp[i];
    const xn = toLongOrNull(x);
    const yn = toLongOrNull(y);
    let d: number;
    if (xn !== null && yn !== null) {
      d = cmp(xn, yn);
    } else if (xn !== null) {
      d = -1;
    } else if (yn !== null) {
      d = 1;
    } else {
      d = x < y ? -1 : (x > y ? 1 : 0);
    }
    if (d !== 0) {
      return d;
    }
  }
  return cmp(ap.length, bp.length);
}
