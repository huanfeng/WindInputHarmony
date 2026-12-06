// 最近使用（LRU，移植自安卓 core/RecentStore.kt）：表情面板、分类符号页各用一份。
// 对齐 fcitx5 RecentlyUsed 语义：最近使用分类自动置首。
//
// 安卓用 SharedPreferences（prefsName 区分 recent_emoji / recent_symbol）持久化；
// 这里把「读写一个字符串」抽成 RecentPrefs 注入，鸿蒙侧由服务用 preferences 或文件实现，
// 各自的存储名（沿用 recent_emoji / recent_symbol）由实现决定。

export interface RecentPrefs {
  getString(key: string): string | null;
  putString(key: string, value: string): void;
}

export class RecentStore {
  static readonly KEY: string = 'items';
  /** 条目分隔符：表情 / 符号里不会出现的控制字符 */
  static readonly SEPARATOR: string = '\u0001';
  static readonly DEFAULT_CAPACITY: number = 40;

  private prefs: RecentPrefs;
  private capacity: number;

  /** 无痕时暂停记录：「最近使用」也是一种输入历史，界面上亮着「🕶 无痕」就不该留下 */
  paused: boolean = false;

  constructor(prefs: RecentPrefs, capacity: number = RecentStore.DEFAULT_CAPACITY) {
    this.prefs = prefs;
    this.capacity = capacity;
  }

  list(): string[] {
    const raw = this.prefs.getString(RecentStore.KEY);
    if (raw === null) {
      return [];
    }
    return raw.split(RecentStore.SEPARATOR).filter((s: string): boolean => s.length !== 0);
  }

  /** 去重后置首，超出容量丢最旧的 */
  record(item: string): void {
    if (this.paused) {
      return;
    }
    const items = this.list().filter((s: string): boolean => s !== item);
    items.unshift(item);
    while (items.length > this.capacity) {
      items.pop();
    }
    this.prefs.putString(RecentStore.KEY, items.join(RecentStore.SEPARATOR));
  }
}
