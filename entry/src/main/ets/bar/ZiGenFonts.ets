// 字根字体的选择与注册（对应安卓 keyboard/ZiGenFont.kt）。
//
// 拆字段里的字根是私用区字符，系统字体里没有；各方案的字体对同一码位画的字形也不同，所以优先用当前方案
// 自带的那份，方案没配时才用随包的五笔 86 字根字体。
// 系统按注册名找字体，同名再注册不保证换掉旧字形：每个字体文件固定用自己的注册名，整个进程内不复用。

import { FontRun, splitPua } from './BarText';
import { TooltipRow } from './PopupLogic';

/** 注册一份字体；path 为 null 指随包的那份。注册不了就抛错 */
export type ZiGenRegister = (family: string, path: string | null) => void;

/** 随包字根字体的注册名；方案自带的在后面加序号 */
export const ZIGEN_FAMILY: string = 'WindZiGen';

/** 字体文件 → 注册名，全进程一份：界面重建后也不会把用过的名字给另一个文件 */
const familyOfPath: Map<string, string> = new Map<string, string>();

function familyNameOf(path: string | null): string {
  if (path === null) {
    return ZIGEN_FAMILY;
  }
  let name = familyOfPath.get(path);
  if (name === undefined) {
    name = ZIGEN_FAMILY + (familyOfPath.size + 1);
    familyOfPath.set(path, name);
  }
  return name;
}

export class ZiGenFonts {
  private register: ZiGenRegister | null = null;
  /** 注册名 → 是否注册成功；失败也记下，不每张提示卡都重试 */
  private done: Map<string, boolean> = new Map<string, boolean>();

  /** 界面出现时接上注册口（字体注册在界面上，界面重建要重新注册） */
  attach(register: ZiGenRegister): void {
    this.register = register;
    this.done.clear();
  }

  /** 一张提示卡该用的注册名；卡里没有字根时为空串，不去碰字体文件 */
  familyFor(rows: TooltipRow[], schemeFont: string | null): string {
    const has = rows.some((r: TooltipRow): boolean =>
      !r.head && splitPua(r.text).some((run: FontRun): boolean => run.pua));
    return has ? this.family(schemeFont) : '';
  }

  /** 该用的注册名，没注册过就先注册；字体用不了时为空串（字根显示为方框，不拿别的方案的字形顶替） */
  family(schemeFont: string | null): string {
    const register = this.register;
    if (register === null) {
      return '';
    }
    const path = schemeFont !== null && schemeFont.length > 0 ? schemeFont : null;
    const name = familyNameOf(path);
    let ok = this.done.get(name);
    if (ok === undefined) {
      try {
        register(name, path);
        ok = true;
      } catch (e) {
        ok = false;
      }
      this.done.set(name, ok);
    }
    return ok ? name : '';
  }
}
