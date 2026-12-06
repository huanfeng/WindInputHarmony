// 哪些方案提供九宫格键盘布局（同安卓 keyboard/T9Availability.kt）：全拼 / 双拼方案设置里
// 「启用九宫格键盘布局」的开关。
//
// 键盘配置里记两份显式选择（逗号分隔的方案 id，配置文件只存标量）：KEY_ON 用户开过的、
// KEY_OFF 用户关过的。两份里都没有的方案按类型给默认：全拼类开、双拼类关——全拼九宫格是主流用法，
// 双拼九宫格少见，默认不让键盘列表多一项。只记显式选择，后来导入的全拼方案照样默认开。

/** 拨一个方案开关后的新配置值（安卓返回 Pair(on, off)） */
export class T9Toggle {
  on: string;
  off: string;

  constructor(on: string, off: string) {
    this.on = on;
    this.off = off;
  }
}

function parseIds(raw: string | null): string[] {
  const out: string[] = [];
  if (raw === null) {
    return out;
  }
  const parts = raw.split(',');
  for (let i = 0; i < parts.length; i++) {
    const p = parts[i].trim();
    if (p.length > 0 && out.indexOf(p) < 0) {
      out.push(p);
    }
  }
  return out;
}

/** 没选过时的默认：全拼类开 */
function byDefault(engineType: string | null): boolean {
  return engineType === 'pinyin';
}

export class T9Availability {
  static readonly KEY_ON: string = 'ui.android.t9.enabled_schemas';
  static readonly KEY_OFF: string = 'ui.android.t9.disabled_schemas';

  static enabled(on: string | null, off: string | null, id: string, engineType: string | null): boolean {
    if (parseIds(off).indexOf(id) >= 0) {
      return false;
    }
    if (parseIds(on).indexOf(id) >= 0) {
      return true;
    }
    return byDefault(engineType);
  }

  /**
   * 确定关着：用户关过，或没选过且**已知**类型默认关。类型读不到（核心忙）时不算关——
   * 键盘侧据此撤掉记着的九宫格布局，不能因为瞬时读不到就把刚选的九宫格撤了。
   */
  static disabled(on: string | null, off: string | null, id: string, engineType: string | null): boolean {
    if (parseIds(off).indexOf(id) >= 0) {
      return true;
    }
    if (parseIds(on).indexOf(id) >= 0) {
      return false;
    }
    return engineType !== null && !byDefault(engineType);
  }

  /** 拨一个方案的开关，返回新的 (on, off) 配置值 */
  static toggled(on: string | null, off: string | null, id: string, value: boolean): T9Toggle {
    const onList = parseIds(on).filter((x: string): boolean => x !== id);
    const offList = parseIds(off).filter((x: string): boolean => x !== id);
    if (value) {
      return new T9Toggle(onList.concat([id]).join(','), offList.join(','));
    }
    return new T9Toggle(onList.join(','), offList.concat([id]).join(','));
  }
}
