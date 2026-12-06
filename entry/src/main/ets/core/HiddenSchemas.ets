// 「在手机上隐藏」的方案（同安卓 core/HiddenSchemas.kt）：同步后方案可能很多，
// 用不上的不想占键盘里的切换列表。
//
// 只存在手机键盘侧配置（`ui.android.hidden_schemas`，逗号分隔的方案 id），不写核心用户层——
// 方案本身照常启用，电脑端与同步的数据不受影响。隐藏只影响手机上的两处显示：设置页方案列表与键盘里的
// 切换列表（长按中英键、键盘选择面板）；当前正在用的方案不会被藏掉，免得选中态对不上。
import { SchemaEntry } from './SchemaEntry';

export class HiddenSchemas {
  static readonly KEY: string = 'ui.android.hidden_schemas';

  static parse(raw: string): Set<string> {
    const out = new Set<string>();
    const parts = raw.split(',');
    for (let i = 0; i < parts.length; i++) {
      const p = parts[i].trim();
      if (p.length > 0) {
        out.add(p);
      }
    }
    return out;
  }

  static format(ids: Set<string>): string {
    const list: string[] = [];
    ids.forEach((id: string) => {
      list.push(id);
    });
    return list.sort().join(',');
  }

  /** 切换列表里该显示的：未隐藏的 + 正在用的 */
  static visible(schemas: SchemaEntry[], hidden: Set<string>): SchemaEntry[] {
    return schemas.filter((s: SchemaEntry): boolean => !hidden.has(s.id) || s.active);
  }

  /**
   * 把可见方案拖出的新顺序 newVisible 并回完整的启用顺序 order：隐藏的方案留在原位，
   * 其余位置按 newVisible 依次回填。数量对不上（列表在拖动期间变了）时原样返回。
   */
  static mergeVisibleOrder(order: string[], hidden: Set<string>, newVisible: string[]): string[] {
    const shown = order.filter((id: string): boolean => !hidden.has(id));
    if (newVisible.length !== shown.length) {
      return order;
    }
    // 成员须一致（Kotlin 里 newVisible.toSet() == shown.toSet()）
    const a = new Set<string>(newVisible);
    const b = new Set<string>(shown);
    if (a.size !== b.size) {
      return order;
    }
    let same = true;
    a.forEach((id: string) => {
      if (!b.has(id)) {
        same = false;
      }
    });
    if (!same) {
      return order;
    }
    let next = 0;
    return order.map((id: string): string => {
      if (hidden.has(id)) {
        return id;
      }
      const v = newVisible[next];
      next++;
      return v;
    });
  }
}
