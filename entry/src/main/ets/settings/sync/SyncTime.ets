// 同步页用到的日期时间换算（安卓用 java.time 的 LocalDate / ZoneId / DateTimeFormatter）。
//
// 纯逻辑不碰系统时钟：「今天」与时区都由调用方传入，测试里固定成 UTC。
// 运行时的默认时区取系统当前偏移（`Date.getTimezoneOffset`），含夏令时，按时刻逐个求。

/** 时区：固定偏移（秒，东为正），或随系统（null） */
export class SyncZone {
  private fixedOffsetSec: number | null;

  private constructor(fixedOffsetSec: number | null) {
    this.fixedOffsetSec = fixedOffsetSec;
  }

  static readonly UTC: SyncZone = new SyncZone(0);

  static ofOffsetSeconds(sec: number): SyncZone {
    return new SyncZone(sec);
  }

  static system(): SyncZone {
    return new SyncZone(null);
  }

  /** 该 Unix 秒时刻本时区相对 UTC 的偏移（秒） */
  offsetAt(epochSec: number): number {
    if (this.fixedOffsetSec !== null) {
      return this.fixedOffsetSec;
    }
    return -new Date(epochSec * 1000).getTimezoneOffset() * 60;
  }
}

/** 公历日期（无时区） */
export class LocalDate {
  readonly year: number;
  readonly month: number;
  readonly day: number;

  constructor(year: number, month: number, day: number) {
    this.year = year;
    this.month = month;
    this.day = day;
  }

  static of(year: number, month: number, day: number): LocalDate {
    return new LocalDate(year, month, day);
  }

  /** 自 1970-01-01 起的天数（Howard Hinnant 的 days_from_civil） */
  toEpochDay(): number {
    const y = this.month <= 2 ? this.year - 1 : this.year;
    const era = Math.floor(y / 400);
    const yoe = y - era * 400;
    const mp = (this.month + 9) % 12;
    const doy = Math.floor((153 * mp + 2) / 5) + this.day - 1;
    const doe = yoe * 365 + Math.floor(yoe / 4) - Math.floor(yoe / 100) + doy;
    return era * 146097 + doe - 719468;
  }

  static ofEpochDay(days: number): LocalDate {
    const z = days + 719468;
    const era = Math.floor(z / 146097);
    const doe = z - era * 146097;
    const yoe = Math.floor((doe - Math.floor(doe / 1460) + Math.floor(doe / 36524) - Math.floor(doe / 146096)) / 365);
    const doy = doe - (365 * yoe + Math.floor(yoe / 4) - Math.floor(yoe / 100));
    const mp = Math.floor((5 * doy + 2) / 153);
    const d = doy - Math.floor((153 * mp + 2) / 5) + 1;
    const m = mp < 10 ? mp + 3 : mp - 9;
    const y = yoe + era * 400 + (m <= 2 ? 1 : 0);
    return new LocalDate(y, m, d);
  }

  /** 该日 [hour]:[minute] 在 [zone] 里对应的 Unix 秒（测试造时间戳用） */
  epochSecondAt(hour: number, minute: number, zone: SyncZone): number {
    const local = this.toEpochDay() * 86400 + hour * 3600 + minute * 60;
    return local - zone.offsetAt(local);
  }
}

/** Unix 秒在 [zone] 里的本地日期与时分秒 */
export class ZonedParts {
  date: LocalDate;
  hour: number;
  minute: number;
  second: number;

  constructor(date: LocalDate, hour: number, minute: number, second: number) {
    this.date = date;
    this.hour = hour;
    this.minute = minute;
    this.second = second;
  }
}

export function zonedParts(epochSec: number, zone: SyncZone): ZonedParts {
  const local = epochSec + zone.offsetAt(epochSec);
  const day = Math.floor(local / 86400);
  const sod = local - day * 86400;
  return new ZonedParts(LocalDate.ofEpochDay(day), Math.floor(sod / 3600), Math.floor((sod % 3600) / 60), sod % 60);
}

function pad(n: number, width: number): string {
  let s = String(n);
  while (s.length < width) {
    s = '0' + s;
  }
  return s;
}

/** yyyy-MM-dd */
export function formatDate(d: LocalDate): string {
  return pad(d.year, 4) + '-' + pad(d.month, 2) + '-' + pad(d.day, 2);
}

/** HH:mm */
export function formatHm(p: ZonedParts): string {
  return pad(p.hour, 2) + ':' + pad(p.minute, 2);
}

/** yyyy-MM-dd HH:mm:ss */
export function formatDateTime(p: ZonedParts): string {
  return formatDate(p.date) + ' ' + pad(p.hour, 2) + ':' + pad(p.minute, 2) + ':' + pad(p.second, 2);
}

/** 现在在 [zone] 里的日期（界面取「今天」用；纯逻辑函数一律由调用方传入 today） */
export function todayIn(zone: SyncZone, nowMs: number): LocalDate {
  return zonedParts(Math.floor(nowMs / 1000), zone).date;
}
