// 词库备份的文件名与导入结果文案（移植自安卓 settings/DictBackup.kt）。
//
// 文件格式就是电脑版「词库 → 导出」的 WindDict（`.wdict.yaml`，多段：个人词 / 临时词 / 词频 / 候选调整），
// 由核心生成与解析——手机导出的文件电脑版能直接导入，反过来也一样。
// 这里只放与界面有关、不碰核心的部分。

import { stringMapOf } from './ItemValues';

/** 字节来源（安卓的 InputStream）：read 把数据读进 buf，返回读到的字节数，读完返回 -1 */
export interface ByteSource {
  read(buf: Uint8Array): number;
}

/** 导入文件大小上限：整份读进内存再交给核心，挡住误选的大文件把设置页撑爆 */
export const MAX_IMPORT_BYTES: number = 32 * 1024 * 1024;

/**
 * 读满 input，超过 max 字节就停下返回 null。
 *
 * 不信文件描述符报的长度：网盘一类提供方常报「未知」（-1），按长度判大小在那里等于没判，
 * 接着整份读进内存——选到一个几百 MB 的文件，设置页就内存溢出了。
 */
export function readLimited(input: ByteSource, max: number = MAX_IMPORT_BYTES): Uint8Array | null {
  const chunks: Uint8Array[] = [];
  const buf = new Uint8Array(64 * 1024);
  let total = 0;
  while (true) {
    const n = input.read(buf);
    if (n < 0) {
      break;
    }
    total += n;
    if (total > max) {
      return null;
    }
    chunks.push(buf.slice(0, n));
  }
  const out = new Uint8Array(total);
  let off = 0;
  for (const c of chunks) {
    out.set(c, off);
    off += c.length;
  }
  return out;
}

/** 本地日期时间（安卓的 LocalDateTime），只为拼文件名时间戳 */
export class LocalDateTime {
  year: number;
  month: number;
  day: number;
  hour: number;
  minute: number;
  second: number;

  constructor(year: number, month: number, day: number, hour: number, minute: number, second: number) {
    this.year = year;
    this.month = month;
    this.day = day;
    this.hour = hour;
    this.minute = minute;
    this.second = second;
  }

  static now(): LocalDateTime {
    const d = new Date();
    return new LocalDateTime(d.getFullYear(), d.getMonth() + 1, d.getDate(), d.getHours(), d.getMinutes(),
      d.getSeconds());
  }
}

function pad(n: number, width: number): string {
  let s = n.toString();
  while (s.length < width) {
    s = '0' + s;
  }
  return s;
}

/** 与电脑版同一套命名：`<方案>-<时间戳>.wdict.yaml`，连着导两次不会互相覆盖 */
export function dictBackupFileName(schemaId: string, now: LocalDateTime = LocalDateTime.now()): string {
  const stamp = pad(now.year, 4) + pad(now.month, 2) + pad(now.day, 2) + '-' +
    pad(now.hour, 2) + pad(now.minute, 2) + pad(now.second, 2);
  return schemaId + '-' + stamp + '.wdict.yaml';
}

/** 一段的导入结果（从绑定层的结构摊平，单测不用碰绑定类型） */
export class DictBackupSection {
  key: string;
  added: number;
  updated: number;
  unchanged: number;
  skipped: number;

  constructor(key: string, added: number, updated: number, unchanged: number, skipped: number) {
    this.key = key;
    this.added = added;
    this.updated = updated;
    this.unchanged = unchanged;
    this.skipped = skipped;
  }
}

const SECTION_LABELS: Map<string, string> = stringMapOf([
  'userWords', '个人词',
  'tempWords', '临时词',
  'freq', '词频',
  'shadow', '候选调整',
]);

/**
 * 「个人词新增 3、更新 1；词频 120 条」这样的一句话。
 * 全是零时明说「没有新内容」：用户导的是刚导出的同一份文件时，不该看起来像失败了。
 */
export function describeDictImport(sections: DictBackupSection[]): string {
  // 一条都没进、全被跳过：多半是文本词表的列写反了。「已导入：跳过 N」读起来像成功了
  let imported = 0;
  let skipped = 0;
  for (const s of sections) {
    imported += s.added + s.updated + s.unchanged;
    skipped += s.skipped;
  }
  if (imported === 0 && skipped > 0) {
    return '没有导入任何词条：' + skipped + ' 行认不出。文本词表每行写「编码<Tab>词」';
  }
  const parts: string[] = [];
  for (const s of sections) {
    const label = SECTION_LABELS.get(s.key) ?? s.key;
    const counts: string[] = [];
    // 个人词分新增 / 更新；其余段只有一个导入条数，写「N 条」
    if (s.added > 0) {
      counts.push(s.key === 'userWords' ? '新增 ' + s.added : ' ' + s.added + ' 条');
    }
    if (s.updated > 0) {
      counts.push('更新 ' + s.updated);
    }
    if (s.skipped > 0) {
      counts.push('跳过 ' + s.skipped);
    }
    if (counts.length > 0) {
      parts.push(label + counts.join('、'));
    }
  }
  return parts.length === 0 ? '导入完成，没有新内容' : '已导入：' + parts.join('；');
}
