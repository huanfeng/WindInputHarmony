// 「切换输入法」卡片列哪些项（纯逻辑）。列表来自系统的已启用输入法，卡片由键盘自己画：
// 系统的选择框接口已废弃，弹出来的样子也不是给用户看的。

/** 系统给的一个输入法（inputMethod.InputMethodProperty 里用得到的几项） */
export class ImeInfo {
  readonly name: string;
  readonly label: string;

  constructor(name: string, label: string) {
    this.name = name;
    this.label = label;
  }
}

export class ImeChoice {
  /** 在系统给的列表里的下标，切换时按它取回原对象 */
  readonly index: number;
  readonly label: string;
  readonly current: boolean;

  constructor(index: number, label: string, current: boolean) {
    this.index = index;
    this.label = label;
    this.current = current;
  }
}

/**
 * 已启用的输入法 → 卡片上的项。同一个应用只列一次（系统可能按扩展各报一条）；没有名字的用包名最后一段。
 */
export function imeChoices(list: ImeInfo[], currentName: string): ImeChoice[] {
  const seen = new Set<string>();
  const out: ImeChoice[] = [];
  list.forEach((it: ImeInfo, i: number): void => {
    if (it.name.length === 0 || seen.has(it.name)) {
      return;
    }
    seen.add(it.name);
    const label = it.label.trim();
    out.push(new ImeChoice(i, label.length > 0 ? label : it.name.substring(it.name.lastIndexOf('.') + 1),
      it.name === currentName));
  });
  return out;
}
