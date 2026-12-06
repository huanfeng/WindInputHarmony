// 键位输出里 `template` 的展开（移植自安卓 KeyTemplate.kt）：上屏时现算，纯函数
// （时间由调用方注入，单测固定时间）。
//
// 占位符（花括号里，其余文字原样保留；认不出的占位符原样输出，不吞掉）：
// `{date}` 2026-11-24 · `{date_cn}` 2026年11月24日 · `{time}` 15:30 · `{time_s}` 15:30:08 ·
// `{datetime}` 2026-11-24 15:30 · `{year}` `{month}` `{day}` `{hour}` `{minute}`（不补零，month/day 补零见 `_2`）·
// `{weekday}` 星期二 · `{timestamp}` 秒级时间戳（本地时区）。
//
// 平台差异：安卓的 java.time.LocalDateTime 换成本文件的 LocalDateTime（挂钟时间的各分量），
// 调用方用 LocalDateTime.fromDate(new Date()) 取本地时间；星期固定写「星期X」（Locale.CHINA 全称同形）。

/** 挂钟时间（无时区），分量含义同 java.time.LocalDateTime：month 1-12，dayOfWeek 1=周一 … 7=周日 */
export class LocalDateTime {
  readonly year: number;
  readonly monthValue: number;
  readonly dayOfMonth: number;
  readonly hour: number;
  readonly minute: number;
  readonly second: number;

  constructor(year: number, month: number, day: number, hour: number, minute: number, second: number) {
    this.year = year;
    this.monthValue = month;
    this.dayOfMonth = day;
    this.hour = hour;
    this.minute = minute;
    this.second = second;
  }

  static of(year: number, month: number, day: number, hour: number = 0, minute: number = 0,
    second: number = 0): LocalDateTime {
    return new LocalDateTime(year, month, day, hour, minute, second);
  }

  /** 取 Date 的本地时间分量 */
  static fromDate(d: Date): LocalDateTime {
    return new LocalDateTime(d.getFullYear(), d.getMonth() + 1, d.getDate(), d.getHours(), d.getMinutes(),
      d.getSeconds());
  }

  /** 1=周一 … 7=周日（与 java.time.DayOfWeek.getValue 一致） */
  get dayOfWeek(): number {
    const js = new Date(Date.UTC(this.year, this.monthValue - 1, this.dayOfMonth)).getUTCDay();
    return js === 0 ? 7 : js;
  }

  /** 按本地时区折成秒级时间戳（安卓 atZone(systemDefault).toEpochSecond()） */
  toEpochSecond(): number {
    const d = new Date(this.year, this.monthValue - 1, this.dayOfMonth, this.hour, this.minute, this.second);
    return Math.floor(d.getTime() / 1000);
  }
}

const WEEKDAY_NAMES: string[] = ['', '星期一', '星期二', '星期三', '星期四', '星期五', '星期六', '星期日'];

function isNameChar(c: string): boolean {
  return (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c === '_';
}

/** 在 s 的 start 处匹配 `{name}`（name 为 [a-z_0-9]+），返回占位符名与结束位置（含 `}`）；不匹配返回 null */
class Placeholder {
  readonly name: string;
  readonly end: number;

  constructor(name: string, end: number) {
    this.name = name;
    this.end = end;
  }
}

function matchPlaceholderAt(s: string, start: number): Placeholder | null {
  if (s.charAt(start) !== '{') {
    return null;
  }
  let i = start + 1;
  while (i < s.length && isNameChar(s.charAt(i))) {
    i++;
  }
  if (i === start + 1 || i >= s.length || s.charAt(i) !== '}') {
    return null;
  }
  return new Placeholder(s.substring(start + 1, i), i + 1);
}

function two(n: number): string {
  const s = n.toString();
  return s.length >= 2 ? s : '0' + s;
}

function value(name: string, t: LocalDateTime): string | null {
  switch (name) {
    case 'date':
      return `${t.year}-${two(t.monthValue)}-${two(t.dayOfMonth)}`;
    case 'date_cn':
      return `${t.year}年${t.monthValue}月${t.dayOfMonth}日`;
    case 'time':
      return `${two(t.hour)}:${two(t.minute)}`;
    case 'time_s':
      return `${two(t.hour)}:${two(t.minute)}:${two(t.second)}`;
    case 'datetime':
      return `${t.year}-${two(t.monthValue)}-${two(t.dayOfMonth)} ${two(t.hour)}:${two(t.minute)}`;
    case 'year':
      return t.year.toString();
    case 'month':
      return t.monthValue.toString();
    case 'month_2':
      return two(t.monthValue);
    case 'day':
      return t.dayOfMonth.toString();
    case 'day_2':
      return two(t.dayOfMonth);
    case 'hour':
      return t.hour.toString();
    case 'minute':
      return t.minute.toString();
    case 'weekday':
      return WEEKDAY_NAMES[t.dayOfWeek];
    case 'timestamp':
      return t.toEpochSecond().toString();
    default:
      return null;
  }
}

export class KeyTemplate {
  /** 角标上显示的名字：整条模板就是一个已知占位符时用中文名，否则取模板原文（截短） */
  static label(template: string): string {
    const m = matchPlaceholderAt(template, 0);
    const only: string | null = m !== null && m.end === template.length ? m.name : null;
    let name: string | null = null;
    switch (only) {
      case 'date':
      case 'date_cn':
        name = '日期';
        break;
      case 'time':
      case 'time_s':
        name = '时间';
        break;
      case 'datetime':
        name = '日期时间';
        break;
      case 'weekday':
        name = '星期';
        break;
      case 'year':
        name = '年';
        break;
      case 'month':
        name = '月';
        break;
      case 'day':
        name = '日';
        break;
      case 'timestamp':
        name = '时间戳';
        break;
      default:
        break;
    }
    if (name !== null) {
      return name;
    }
    return template.length > 4 ? template.substring(0, 4) + '…' : template;
  }

  static render(template: string, now: LocalDateTime): string {
    let out = '';
    let i = 0;
    while (i < template.length) {
      const m = matchPlaceholderAt(template, i);
      if (m === null) {
        out += template.charAt(i);
        i++;
        continue;
      }
      const v = value(m.name, now);
      out += v === null ? template.substring(i, m.end) : v;
      i = m.end;
    }
    return out;
  }
}
