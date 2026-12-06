// 「编辑工具栏」里对常驻列表的改动：移除、加入、拖动换位（同安卓 keyboard/ToolbarPinEdit.kt）。
//
// 不碰视图，纯函数；视图（快捷面板的工具栏预览）只负责把手势翻译成这几个调用。
import { ToolbarItem } from './ToolbarItem';

export class ToolbarPinEdit {
  static remove(pins: ToolbarItem[], item: ToolbarItem): ToolbarItem[] {
    return pins.filter((p: ToolbarItem): boolean => p !== item);
  }

  /** 加到末尾；已常驻则不变；已满 MAX_PINS 个返回 null（由调用方提示用户） */
  static add(pins: ToolbarItem[], item: ToolbarItem): ToolbarItem[] | null {
    if (pins.indexOf(item) >= 0) {
      return pins;
    }
    if (pins.length >= ToolbarItem.MAX_PINS) {
      return null;
    }
    return pins.concat([item]);
  }

  /** 把第 from 个挪到第 to 个的位置，其余依次让位 */
  static move(pins: ToolbarItem[], from: number, to: number): ToolbarItem[] {
    const m = pins.slice();
    const removed = m.splice(from, 1);
    m.splice(to, 0, removed[0]);
    return m;
  }

  /**
   * 拖动中被拖项该落到第几位：看它的中心落在哪个槽里（预览行等距排 MAX_PINS 个槽，
   * slotPitch 是相邻两槽左边的距离）。只能落在 count 个常驻之内——拖到后面的空位上也是排最后。
   */
  static dropIndex(centerX: number, slotPitch: number, count: number): number {
    if (count <= 0 || slotPitch <= 0) {
      return 0;
    }
    return Math.min(count - 1, Math.max(0, Math.floor(centerX / slotPitch)));
  }

  /**
   * 拖动中第 index 个（原位置）该让出几格：被拖项从 from 移到 to 时，两者之间的项朝空出来的
   * 那头挪一格（-1 左移、+1 右移）。被拖项自己跟手，不在此列，返回 0。
   */
  static shiftOf(index: number, from: number, to: number): number {
    if (index === from) {
      return 0;
    }
    if (from < to && index >= from + 1 && index <= to) {
      return -1;
    }
    if (from > to && index >= to && index < from) {
      return 1;
    }
    return 0;
  }
}
