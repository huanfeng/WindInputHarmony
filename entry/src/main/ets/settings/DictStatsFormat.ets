// 词库统计回包（核心 `dict_stats`，同电脑版 `dict.systemStats`）→ 显示用的文字
// （移植自安卓 settings/DictStatsFormat.kt）。
//
// 措辞与口径逐条照电脑版「词库统计」对话框（`wind-setting/src/pages/dict/stats_dialog.rs`），
// 两边说的是同一份数；手机屏窄，电脑版的表格在这里摊成「标题 + 一行摘要」。
// 入参是 JSON.parse 后的对象（安卓是 JSONObject）；下面的 opt* 助手复刻 JSONObject 的宽松取值：
// 缺键 / 类型不对给默认值，从不抛。

import { TomlTable, asTable } from '../common/Toml';
import { toIntOrNull } from './ItemValues';

/** 一行：标题 + 摘要（摘要可空） */
export class StatsLine {
  title: string;
  detail: string | null;

  constructor(title: string, detail: string | null) {
    this.title = title;
    this.detail = detail;
  }
}

/** 名称与数字（概览的一项） */
export class StatsPair {
  name: string;
  value: string;

  constructor(name: string, value: string) {
    this.name = name;
    this.value = value;
  }
}

// ── JSONObject 风格的取值 ─────────────────────────────────────────

function has(o: TomlTable | null, key: string): boolean {
  return o !== null && o[key] !== undefined;
}

/** JSONObject.isNull：缺键也算 null */
function isNull(o: TomlTable | null, key: string): boolean {
  if (o === null) {
    return true;
  }
  const v: Object | undefined = o[key];
  return v === undefined || v === null;
}

function optObj(o: TomlTable | null, key: string): TomlTable | null {
  return o === null ? null : asTable(o[key]);
}

function optArr(o: TomlTable | null, key: string): Object[] | null {
  if (o === null) {
    return null;
  }
  const v: Object | undefined = o[key];
  return Array.isArray(v) ? (v as Object[]) : null;
}

function optLong(o: TomlTable | null, key: string, def: number = 0): number {
  if (o === null) {
    return def;
  }
  const v: Object | undefined = o[key];
  if (typeof v === 'number') {
    return Math.trunc(v as number);
  }
  if (typeof v === 'string') {
    const n = Number(v as string);
    return (v as string).trim().length === 0 || Number.isNaN(n) ? def : Math.trunc(n);
  }
  return def;
}

function optString(o: TomlTable | null, key: string): string {
  if (o === null) {
    return '';
  }
  const v: Object | undefined = o[key];
  if (v === undefined || v === null) {
    return '';
  }
  if (typeof v === 'string' || typeof v === 'number' || typeof v === 'boolean') {
    return v.toString();
  }
  return '';
}

function optBool(o: TomlTable | null, key: string): boolean {
  if (o === null) {
    return false;
  }
  const v: Object | undefined = o[key];
  if (typeof v === 'boolean') {
    return v as boolean;
  }
  return typeof v === 'string' && (v as string).toLowerCase() === 'true';
}

/** 数组里的对象项（非对象跳过） */
function objects(a: Object[] | null): TomlTable[] {
  const out: TomlTable[] = [];
  if (a === null) {
    return out;
  }
  for (const x of a) {
    const t = asTable(x);
    if (t !== null) {
      out.push(t);
    }
  }
  return out;
}

function optDoubleOrNull(o: TomlTable, key: string): number | null {
  if (isNull(o, key)) {
    return null;
  }
  const v: Object | undefined = o[key];
  if (typeof v === 'number') {
    return Number.isNaN(v as number) ? null : (v as number);
  }
  if (typeof v === 'string') {
    const n = Number(v as string);
    return (v as string).trim().length === 0 || Number.isNaN(n) ? null : n;
  }
  return null;
}

// ── 数字格式 ──────────────────────────────────────────────────────

/** 千分位，与电脑版 `fmt_n` 一致（3,748） */
export function fmtN(v: number): string {
  const neg = v < 0;
  const digits = Math.abs(Math.trunc(v)).toString();
  let out = '';
  for (let i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 === 0) {
      out += ',';
    }
    out += digits.charAt(i);
  }
  return neg ? '-' + out : out;
}

/**
 * 定点小数，口径同 Java 的 `%.Nf`（按 Double 的最短十进制表示四舍五入，半数进位）。
 * 不直接用 toFixed：它按二进制精确值舍入，1.005 会得到 1.00，而 Java 给 1.01。
 */
export function fmtFixed(x: number, digits: number): string {
  const s = Math.abs(x).toString();
  if (s.includes('e') || s.includes('E') || !Number.isFinite(x)) {
    return x.toFixed(digits);
  }
  const dot = s.indexOf('.');
  const intPart = dot < 0 ? s : s.substring(0, dot);
  let frac = dot < 0 ? '' : s.substring(dot + 1);
  const roundUp = frac.length > digits && frac.charAt(digits) >= '5';
  frac = frac.substring(0, digits);
  while (frac.length < digits) {
    frac += '0';
  }
  let all = (intPart + frac).split('');
  if (roundUp) {
    let i = all.length - 1;
    while (i >= 0) {
      if (all[i] === '9') {
        all[i] = '0';
        i--;
      } else {
        all[i] = String.fromCharCode(all[i].charCodeAt(0) + 1);
        break;
      }
    }
    if (i < 0) {
      all = ['1'].concat(all);
    }
  }
  const joined = all.join('');
  const ip = joined.substring(0, joined.length - digits);
  const fp = joined.substring(joined.length - digits);
  const body = digits > 0 ? ip + '.' + fp : ip;
  const isZero = !/[1-9]/.test(body);
  return x < 0 && !isZero ? '-' + body : body;
}

function num(o: TomlTable | null, key: string): string {
  return fmtN(optLong(o, key, 0));
}

function engineType(v: TomlTable): string {
  return optString(v, 'engineType');
}

/** 各列：混输是 `members`（主码表 / 拼音并排），其余就是回包本身 */
export function statsColumns(v: TomlTable): TomlTable[] {
  const members = optArr(v, 'members');
  return engineType(v) === 'mixed' && members !== null ? objects(members) : [v];
}

/** 概览：(名称, 数字) */
export function statsOverview(v: TomlTable): StatsPair[] {
  const t = optObj(v, 'total');
  const by = optObj(t, 'byLen');
  const out: StatsPair[] = [new StatsPair('系统词库词条', num(t, 'entries'))];
  if (engineType(v) === 'english') {
    out.push(new StatsPair('单词（去重）', num(t, 'uniqueWords')));
    const keys = ['1', '2', '3', '4', '5+'];
    const labels = ['1 字母', '2 字母', '3 字母', '4 字母', '5 字母及以上'];
    for (let i = 0; i < keys.length; i++) {
      out.push(new StatsPair(labels[i], num(by, keys[i])));
    }
  } else {
    out.push(new StatsPair('单字（去重）', num(t, 'uniqueChars')));
    out.push(new StatsPair('词组（去重）', num(t, 'uniqueWords')));
    const keys = ['2', '3', '4', '5+'];
    const labels = ['二字', '三字', '四字', '五字及以上'];
    for (let i = 0; i < keys.length; i++) {
      out.push(new StatsPair(labels[i], num(by, keys[i])));
    }
    out.push(new StatsPair('其他', num(t, 'other')));
  }
  const u = optObj(v, 'user');
  if (u !== null) {
    out.push(new StatsPair('用户词', num(u, 'userWords')));
    out.push(new StatsPair('临时词', num(u, 'tempWords')));
  }
  return out;
}

function pick(items: StatsPair[], labels: string[]): string {
  return items.filter((it: StatsPair) => labels.includes(it.name))
    .map((it: StatsPair) => it.name + ' ' + it.value).join(' · ');
}

/**
 * 概览压成几行摘要（手机上一个数占一行太长）：词条总数 / 去重 / 按字数 / 其他与用户词。
 * 数字与 statsOverview 同一份，只是归组。
 */
export function statsOverviewLines(v: TomlTable): StatsLine[] {
  const items = statsOverview(v);
  const english = engineType(v) === 'english';
  const total = items[0].value;
  const scopeText = statsScope(v);
  const out: StatsLine[] = [new StatsLine('系统词库词条 ' + total, scopeText.startsWith('范围：') ? scopeText.substring(3) : scopeText)];
  if (english) {
    let word = '';
    for (const it of items) {
      if (it.name === '单词（去重）') {
        word = it.value;
        break;
      }
    }
    out.push(new StatsLine('单词（去重）', word));
    out.push(new StatsLine('按字母数', pick(items, ['1 字母', '2 字母', '3 字母', '4 字母', '5 字母及以上'])));
  } else {
    out.push(new StatsLine('去重', pick(items, ['单字（去重）', '词组（去重）']).split('（去重）').join('')));
    out.push(new StatsLine('词组按字数', pick(items, ['二字', '三字', '四字', '五字及以上'])));
  }
  const rest = pick(items, ['其他', '用户词', '临时词']);
  if (rest.length > 0) {
    out.push(new StatsLine('其他与个人词', rest));
  }
  return out;
}

/** 「范围：系统词库（已启用 2 / 3）」 */
export function statsScope(v: TomlTable): string {
  const layers = objects(optArr(v, 'layers'));
  const on = layers.filter((l: TomlTable) => optBool(l, 'enabled')).length;
  return '范围：系统词库（已启用 ' + on + ' / ' + layers.length + '）';
}

/** 各词库一行：停用 / 加载失败只给状态 */
export function statsLayers(v: TomlTable): StatsLine[] {
  return objects(optArr(v, 'layers')).map((l: TomlTable) => {
    const label = optString(l, 'label');
    const kind = optString(l, 'kind');
    let name: string;
    if (kind === 'main') {
      name = label + '（主）';
    } else if (kind === 'userLib') {
      name = '用户分库：' + label;
    } else {
      name = label;
    }
    let detail: string;
    if (!optBool(l, 'enabled')) {
      detail = '未启用';
    } else if (optBool(l, 'failed') || !has(l, 'entries')) {
      detail = '加载失败';
    } else {
      detail = '条目 ' + num(l, 'entries') + ' · 单字 ' + num(l, 'chars') + ' · 词组 ' + num(l, 'words') +
        ' · 其他 ' + num(l, 'other');
    }
    return new StatsLine(name, detail);
  });
}

/** 码长分布（只码表）：单字 / 词组各一行 */
export function statsCodeLen(v: TomlTable): StatsLine[] {
  const cl = optObj(v, 'codeLen');
  if (cl === null) {
    return [];
  }
  const names = ['单字', '词组'];
  const keys = ['char', 'word'];
  const bucket = ['1', '2', '3', '4', '5+'];
  const bucketLabel = ['1 码', '2 码', '3 码', '4 码', '≥5 码'];
  const out: StatsLine[] = [];
  for (let k = 0; k < names.length; k++) {
    const m = optObj(cl, keys[k]);
    const cells: string[] = [];
    for (let i = 0; i < bucket.length; i++) {
      cells.push(bucketLabel[i] + ' ' + num(m, bucket[i]));
    }
    out.push(new StatsLine(names[k], cells.join(' · ')));
  }
  return out;
}

const LEVEL_NAMES: string[] = ['一', '二', '三', '四', '五', '六', '七', '八', '九'];

function levelName(k: string): string {
  const n = toIntOrNull(k);
  return n !== null && n >= 1 && n <= 9 ? LEVEL_NAMES[n - 1] + '级' : k + ' 码';
}

/** 「简码：一级 50 · 二级 654（有简码的字 704）」；不是码表给 null */
export function statsShortCodes(v: TomlTable): string | null {
  const sc = optObj(v, 'shortCodes');
  if (sc === null) {
    return null;
  }
  const levels = optObj(sc, 'levels');
  const keys = levels === null ? [] : Object.keys(levels);
  const order = (k: string): number => {
    const n = toIntOrNull(k);
    return n === null ? 2147483647 : n;
  };
  const sorted = keys.slice().sort((a: string, b: string) => order(a) - order(b));
  const parts = sorted.map((k: string) => levelName(k) + ' ' + fmtN(optLong(levels, k)));
  const body = parts.length === 0 ? '无' : parts.join(' · ');
  return '简码：' + body + '（有简码的字 ' + num(sc, 'charsWithShort') + '）';
}

/** 重码摘要；拼音同音是常态，换个说法 */
export function statsDup(v: TomlTable): string {
  const d = optObj(v, 'dup');
  const maxCode = optString(d, 'maxCode');
  if (engineType(v) === 'pinyin') {
    return '同码多词的编码 ' + num(d, 'groups') + ' 个 · 最多一码 ' + num(d, 'max') + ' 个（' + maxCode + '）';
  }
  if (optLong(d, 'groups') === 0) {
    return '没有重码';
  }
  return '重码组 ' + num(d, 'groups') + ' · 涉及 ' + num(d, 'entries') + ' 条 · 最大 ' + num(d, 'max') +
    ' 个（编码 ' + maxCode + '）';
}

/** 主库这一行：合计含扩展库，单看主库才是方案本身的重码。只码表给 */
export function statsMainDup(v: TomlTable): string | null {
  if (engineType(v) !== 'codetable') {
    return null;
  }
  const m = optObj(optObj(v, 'dup'), 'main');
  if (m === null) {
    return null;
  }
  return '主库：重码组 ' + num(m, 'groups') + ' · 涉及 ' + num(m, 'entries') + ' 条 · 最大 ' + num(m, 'max') +
    ' 个（编码 ' + optString(m, 'maxCode') + '）';
}

/** 「单字全码：重码组 2,889 · 涉及 6,402 字 · 最大 12」；拼音给 null */
export function statsCharFull(v: TomlTable): string | null {
  const c = optObj(optObj(v, 'dup'), 'charFull');
  if (c === null) {
    return null;
  }
  return '单字全码：重码组 ' + num(c, 'groups') + ' · 涉及 ' + num(c, 'chars') + ' 字 · 最大 ' + num(c, 'max');
}

/** 码表多码字 / 拼音多音字 + 音节与零权重 */
export function statsExtra(v: TomlTable): string | null {
  const t = optObj(v, 'total');
  const type = engineType(v);
  if (type === 'codetable') {
    return '多码字 ' + num(t, 'multiCodeChars');
  }
  if (type === 'pinyin') {
    const p = optObj(v, 'pinyin');
    return '多音字 ' + num(t, 'multiCodeChars') + ' · 音节 ' + num(p, 'syllables') + ' · 零权重条目 ' + num(p, 'zeroWeight');
  }
  return null;
}

/** 重码 Top：标题是编码与组大小，摘要是成员（按序位） */
export function statsTop(v: TomlTable, limit: number): StatsLine[] {
  const groups = objects(optArr(optObj(v, 'dup'), 'top')).slice(0, limit);
  return groups.map((g: TomlTable) => {
    const texts = optArr(g, 'texts');
    const members: string[] = [];
    if (texts !== null) {
      for (const x of texts) {
        members.push(typeof x === 'string' ? (x as string) : (typeof x === 'number' || typeof x === 'boolean' ? x.toString() : ''));
      }
    }
    return new StatsLine(optString(g, 'code') + ' · ' + num(g, 'size') + ' 个', members.join(' '));
  });
}

/** 字集覆盖：码表另有静重、动态选重率、加权码长 */
export function statsCharsets(v: TomlTable): StatsLine[] {
  const codetable = engineType(v) === 'codetable';
  return objects(optArr(v, 'charsets')).map((c: TomlTable) => {
    const parts: string[] = ['字数 ' + num(c, 'size'), '未收 ' + num(c, 'missing')];
    if (codetable) {
      parts.push('静重 ' + (isNull(c, 'staticDup') ? '—' : num(c, 'staticDup')));
      const dyn = optDoubleOrNull(c, 'dynRate');
      parts.push('选重率 ' + (dyn === null ? '—' : fmtFixed(dyn * 100, 3) + '%'));
      const avg = optDoubleOrNull(c, 'avgCodeLen');
      parts.push('加权码长 ' + (avg === null ? '—' : fmtFixed(avg, 2)));
    }
    return new StatsLine(optString(c, 'label'), parts.join(' · '));
  });
}

/** 字频来源脚注（只码表）：没有字频时说明加权指标为何空着 */
export function statsFreq(v: TomlTable): string | null {
  if (engineType(v) !== 'codetable') {
    return null;
  }
  if (!isNull(v, 'freqSource')) {
    return '字频：' + optString(v, 'freqSource') + '（同字各读音权重之和）';
  }
  return '没有找到白霜拼音字表，动态选重率与加权码长不显示';
}

function pad2(n: number): string {
  return n < 10 ? '0' + n : n.toString();
}

/**
 * 「统计于 10:21:05 · 用时 0.12 s」，全部命中缓存时注明。
 * utcOffsetMinutes：显示用的时区偏移（东正）；null = 用设备本地时区。安卓靠 SimpleDateFormat 默认时区，
 * 单测里固定成 UTC，这里把时区做成参数。
 */
export function statsStatus(v: TomlTable, utcOffsetMinutes: number | null = null): string {
  const cols = statsColumns(v);
  let at = '';
  if (cols.length > 0) {
    const ms = optLong(cols[0], 'computedAtMs', 0);
    if (ms > 0) {
      const d = new Date(ms);
      if (utcOffsetMinutes === null) {
        at = pad2(d.getHours()) + ':' + pad2(d.getMinutes()) + ':' + pad2(d.getSeconds());
      } else {
        const shifted = new Date(ms + utcOffsetMinutes * 60000);
        at = pad2(shifted.getUTCHours()) + ':' + pad2(shifted.getUTCMinutes()) + ':' + pad2(shifted.getUTCSeconds());
      }
    }
  }
  let elapsed = 0;
  for (const c of cols) {
    elapsed += optLong(c, 'elapsedMs', 0);
  }
  const cached = cols.length > 0 && cols.every((c: TomlTable) => optBool(c, 'cached'));
  return '统计于 ' + at + ' · 用时 ' + fmtFixed(elapsed / 1000.0, 2) + ' s' + (cached ? '（缓存）' : '');
}
